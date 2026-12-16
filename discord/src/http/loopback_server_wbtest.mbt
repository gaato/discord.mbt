///|
priv struct RecordedExchange {
  meth : String
  path : String
  authorization : String?
  content_type : String?
  body : String
}

///|
/// Serves canned JSON per path on a loopback socket and records every
/// exchange, so tests can pin what `Client::perform` actually put on the wire.
async fn with_recording_server(
  respond : (String) -> (Int32, String),
  run : async (Client, Array[RecordedExchange]) -> Unit,
) -> Unit {
  let exchanges : Array[RecordedExchange] = []
  let server = @ahttp.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, (request, conn) => {
        exchanges.push({
          meth: @debug.to_string(request.meth),
          path: request.path,
          authorization: request.headers.get("authorization"),
          content_type: request.headers.get("content-type"),
          body: @utf8.decode(conn.read_all()),
        })
        let (status, body) = respond(request.path)
        if status == 204 {
          conn.send_response(204, "No Content")
        } else {
          conn.send_response(status, reason_of(status), extra_headers={
            "Content-Type": "application/json",
          })
          conn.write(@utf8.encode(body))
        }
        conn.end_response()
      })
    })
    let client = Client("test-token", base_url="http://\{server.local_addr()}")
    defer client.close()
    run(client, exchanges)
  })
}

///|
fn reason_of(status : Int32) -> String {
  match status {
    200 => "OK"
    502 => "Bad Gateway"
    _ => "Status \{status}"
  }
}

///|
async test "a stalled response body times out and releases the bucket once" {
  let server = @ahttp.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let limiter = TimeoutTestLimiter(() => ())
  let client = Client(
    "test-token",
    base_url="http://\{server.local_addr()}",
    limiter~,
    request_timeout_ms=200,
    // A timed-out GET may be sent again; this test is about one attempt.
    max_retries=0,
  )
  defer client.close()
  let attempts = Ref(0)
  let events : Array[@telemetry.TelemetryEvent] = []
  client.on_telemetry(event => events.push(event))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, (_, conn) => {
        attempts.val += 1
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "application/json",
        })
        conn.write(b"{")
        conn.flush_partial_data()
        @async.sleep(60000)
        conn.end_response()
      })
    })
    try client.request(GetGateway) catch {
      Timeout(phase~, timeout_ms~) => {
        // The client's whole-attempt timer and the backend's phase timer
        // share this limit. Only the backend timer can identify Body.
        assert_true(phase is (Body | Unknown))
        assert_eq(timeout_ms, 200)
      }
      error => fail("unexpected error: \{Repr(error)}")
    } noraise {
      _ => fail("expected timeout while reading the response body")
    }
  })
  assert_eq(attempts.val, 1)
  assert_eq(limiter.acquires, 1)
  guard limiter.releases is [(bucket, 200, headers)] else {
    fail("expected received response head")
  }
  assert_eq(bucket, GetGateway.bucket())
  assert_eq(headers.get("content-type"), Some("application/json"))
  guard events is [HttpRequest(status=200, retries=0, ..)] else {
    fail("expected one timed-out attempt event: \{Repr(events)}")
  }
}

///|
async test "mixed-case authorization override wins on the wire" {
  with_recording_server(_ => (200, "{}"), (client, exchanges) => {
    ignore(
      client.request(GetGateway, headers={
        "Authorization": "Bearer oauth-token",
      }),
    )
    guard exchanges is [exchange] else { fail("expected exactly one exchange") }
    guard exchange.authorization is Some(authorization) else {
      fail("expected authorization header")
    }
    inspect(authorization, content="Bearer oauth-token")
  })
}

///|
async test "create guild sticker sends one multipart form with named file" {
  with_recording_server(
    _ => {
      (
        200,
        (
          #|{"id":"900","name":"boing","description":null,"tags":"tag","type":2,"format_type":1}
        ),
      )
    },
    (client, exchanges) => {
      let sticker = client.create_guild_sticker(
        @model.Id::parse("100"),
        FileUpload("boing.png", b"PNGDATA", content_type="image/png"),
        name="boing",
        description="a description",
        tags="tag",
      )
      inspect(sticker.name, content="boing")
      guard exchanges is [exchange] else {
        fail("expected exactly one exchange")
      }
      inspect(exchange.meth, content="Post")
      inspect(exchange.path, content="/api/v10/guilds/100/stickers")
      guard exchange.content_type is Some(content_type) else {
        fail("expected a content type")
      }
      assert_true(content_type.has_prefix("multipart/form-data; boundary="))
      assert_true(exchange.body.contains("name=\"name\""))
      assert_true(exchange.body.contains("boing"))
      assert_true(exchange.body.contains("name=\"description\""))
      assert_true(exchange.body.contains("name=\"tags\""))
      assert_true(
        exchange.body.contains("name=\"file\"; filename=\"boing.png\""),
      )
      assert_true(exchange.body.contains("PNGDATA"))
      assert_false(exchange.body.contains("payload_json"))
    },
  )
}

///|
async test "create channel invite ships target users next to payload json" {
  with_recording_server(
    _ => {
      (
        200,
        (
          #|{"code":"moon"}
        ),
      )
    },
    (client, exchanges) => {
      let invite = client.create_channel_invite(
        @model.Id::parse("400"),
        max_age=60,
        target_users_file=FileUpload(
          "targets.csv",
          b"123456789012345678",
          content_type="text/csv",
        ),
      )
      inspect(invite.code, content="moon")
      guard exchanges is [exchange] else {
        fail("expected exactly one exchange")
      }
      inspect(exchange.meth, content="Post")
      inspect(exchange.path, content="/api/v10/channels/400/invites")
      guard exchange.content_type is Some(content_type) else {
        fail("expected a content type")
      }
      assert_true(content_type.has_prefix("multipart/form-data; boundary="))
      assert_true(exchange.body.contains("name=\"payload_json\""))
      assert_true(exchange.body.contains("\"max_age\":60"))
      assert_true(
        exchange.body.contains(
          "name=\"target_users_file\"; filename=\"targets.csv\"",
        ),
      )
    },
  )
}

///|
async test "update invite target users sends only the named file part" {
  with_recording_server(_ => (204, ""), (client, exchanges) => {
    client.update_invite_target_users(
      "moon",
      FileUpload("targets.csv", b"123456789012345678", content_type="text/csv"),
    )
    guard exchanges is [exchange] else { fail("expected exactly one exchange") }
    inspect(exchange.path, content="/api/v10/invites/moon/target-users")
    assert_true(
      exchange.body.contains(
        "name=\"target_users_file\"; filename=\"targets.csv\"",
      ),
    )
    assert_false(exchange.body.contains("payload_json"))
  })
}

///|
async test "plain json requests round-trip and non-json error bodies surface" {
  with_recording_server(
    path => {
      if path.contains("/channels/400/messages") {
        (
          200,
          (
            #|{"id":"500","channel_id":"400","author":{"id":"200","username":"nelly","discriminator":"0","avatar":null},"content":"hi","timestamp":"2024-01-02T03:04:05.000000+00:00","edited_timestamp":null,"tts":false,"mention_everyone":false,"mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"pinned":false,"type":0}
          ),
        )
      } else {
        // A status that is not resent, so the one answer surfaces.
        (404, "<html>not found</html>")
      }
    },
    (client, exchanges) => {
      // JSON-body arm.
      let message = client.create_message(@model.Id::parse("400"), content="hi")
      inspect(message.content, content="hi")
      guard exchanges is [posted] else { fail("expected one exchange so far") }
      assert_eq(posted.content_type, Some("application/json"))
      assert_true(posted.body.contains("\"content\":\"hi\""))

      // Body-less arm plus the non-JSON error body fallback: the HTML page
      // must survive into the Api error message instead of collapsing to null.
      try client.get_channel(@model.Id::parse("400")) catch {
        Api(status=404, error~) =>
          inspect(error.message, content="HTTP 404: <html>not found</html>")
        other => fail("unexpected error \{other}")
      } noraise {
        _ => fail("expected a 404 Api error")
      }
      guard exchanges is [_, fetched] else {
        fail("expected a second exchange")
      }
      inspect(fetched.meth, content="Get")
      inspect(fetched.path, content="/api/v10/channels/400")
    },
  )
}

///|
async test "the default transport times its phases on the client's clock" {
  let server = @ahttp.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let clock = @transport.VirtualClock()
  let client = Client(
    "test-token",
    base_url="http://\{server.local_addr()}",
    request_timeout_ms=30000,
    // A timed-out GET may be sent again; this test is about one attempt.
    max_retries=0,
    clock~,
  )
  defer client.close()
  let received : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  let release : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, (_, _) => {
        received.put(())
        release.get()
      })
    })
    let outcome : Ref[String?] = Ref(None)
    group.spawn_bg(() => {
      outcome.val = Some(
        try client.request(GetGateway) catch {
          Timeout(phase~, timeout_ms~) =>
            "Timeout \{@debug.to_string(phase)} \{timeout_ms}"
          error => "unexpected \{Repr(error)}"
        } noraise {
          _ => "answered"
        },
      )
    })
    // The server has the request; from here only the virtual clock moves.
    received.get()
    clock.settle(until=() => clock.next_deadline() is Some(_))
    clock.advance(29_999)
    assert_eq(outcome.val, None)
    clock.advance(1)
    clock.settle(until=() => outcome.val is Some(_))
    // The owned backend runs on the same clock, so its own deadline reports
    // the phase it was in rather than the client's outer `Unknown`.
    assert_eq(outcome.val, Some("Timeout Head 30000"))
    release.put(())
  })
}
