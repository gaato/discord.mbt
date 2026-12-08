///|
async test "coordinator serializes identify and HTTP limits across clients" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(
      group,
      addr="127.0.0.1:0",
      identify_spacing_ms=40,
    )
    let first = RemoteIdentifyQueue::connect(coordinator.addr())
    let second = RemoteIdentifyQueue::connect(coordinator.addr())
    let remote_limiter = RemoteRateLimiter::connect(coordinator.addr())
    defer @async.protect_from_cancel(() => first.close())
    defer @async.protect_from_cancel(() => second.close())
    defer remote_limiter.close()
    first.ping()
    remote_limiter.ping()

    first.wait_for_identify(0)
    let first_admitted_at = @clock.now_ms()
    second.wait_for_identify(1)
    let second_admitted_at = @clock.now_ms()
    assert_true(second_admitted_at - first_admitted_at >= 25L)

    let admission_remote_limiter__POST__channels_1_messages_ = remote_limiter.acquire(
      "POST:/channels/1/messages",
      global_exempt=false,
    )
    remote_limiter.release(
      admission_remote_limiter__POST__channels_1_messages_,
      status=200,
      headers=@http.Headers::of([
        ("x-ratelimit-remaining", "0"),
        ("x-ratelimit-reset-after", "0.04"),
      ]),
    )
    let rate_wait_started = @clock.now_ms()
    let admission_remote_limiter__POST__channels_1_messages_ = remote_limiter.acquire(
      "POST:/channels/1/messages",
      global_exempt=false,
    )
    let rate_wait = @clock.now_ms() - rate_wait_started
    remote_limiter.release(
      admission_remote_limiter__POST__channels_1_messages_,
      status=200,
      headers=@http.Headers::of([("x-ratelimit-remaining", "1")]),
    )
    assert_true(rate_wait >= 25L)

    let concurrent_bucket = "POST:/channels/2/messages"
    let admission_remote_limiter_concurrent_bucket = remote_limiter.acquire(
      concurrent_bucket,
      global_exempt=false,
    )
    let blocked_acquire = group.spawn(() => {
      let started = @clock.now_ms()
      let admission_remote_limiter_concurrent_bucket = remote_limiter.acquire(
        concurrent_bucket,
        global_exempt=false,
      )
      let waited = @clock.now_ms() - started
      remote_limiter.release(
        admission_remote_limiter_concurrent_bucket,
        status=200,
        headers=@http.Headers::of([("x-ratelimit-remaining", "1")]),
      )
      waited
    })
    @async.sleep(10)
    remote_limiter.release(
      admission_remote_limiter_concurrent_bucket,
      status=200,
      headers=@http.Headers::of([("x-ratelimit-remaining", "1")]),
    )
    assert_true(blocked_acquire.wait() >= 8L)

    let raw = CoordinatorClient::connect(coordinator.addr())
    defer raw.close()
    try raw.request({ "op": "not_a_real_operation" }) catch {
      CoordinatorError::Remote(message~) =>
        assert_true(message.contains("unknown op"))
      error => fail("unexpected error: \{error}")
    } noraise {
      _ => fail("unknown op should fail")
    }
    raw.request({ "op": "ping" }) |> ignore

    coordinator.close()
    @async.sleep(10)
    try first.ping() catch {
      CoordinatorError::Disconnected | CoordinatorError::Transport(..) => ()
      error => fail("unexpected disconnect error: \{error}")
    } noraise {
      _ => fail("expected ping after shutdown to fail")
    }
  })
}

///|
async test "remote client reconnects after coordinator restart" {
  let address : Ref[String?] = Ref(None)
  let remote : Ref[RemoteIdentifyQueue?] = Ref(None)
  @async.with_task_group(first_group => {
    let first = Coordinator::serve(
      first_group,
      addr="127.0.0.1:0",
      identify_spacing_ms=0,
    )
    defer @async.protect_from_cancel(() => first.close())
    let first_remote = RemoteIdentifyQueue::connect(first.addr())
    first_remote.ping()
    address.val = Some(first.addr())
    remote.val = Some(first_remote)
  })
  guard address.val is Some(address) && remote.val is Some(remote) else {
    fail("coordinator restart fixture did not initialize")
  }
  defer remote.close()
  @async.with_task_group(second_group => {
    let second = Coordinator::serve(
      second_group,
      addr=address,
      identify_spacing_ms=0,
    )
    defer @async.protect_from_cancel(() => second.close())
    remote.ping()
    try remote.client.request({ "op": "not_a_real_operation" }) catch {
      CoordinatorError::Remote(message~) =>
        assert_true(message.contains("unknown op"))
      error => fail("unexpected error: \{error}")
    } noraise {
      _ => fail("server error should be fatal")
    }
  })
}

///|
async test "coordinator EOF releases a held HTTP bucket" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let first = RemoteRateLimiter::connect(coordinator.addr())
    let second = RemoteRateLimiter::connect(coordinator.addr())
    defer @async.protect_from_cancel(() => first.close())
    defer @async.protect_from_cancel(() => second.close())
    let bucket = "POST:/channels/9/messages"
    ignore(@runtime.RateLimiter::acquire(first, bucket, global_exempt=true))
    first.acquire_client.close()

    let admission = @async.with_timeout(1000, () => {
      @runtime.RateLimiter::acquire(second, bucket, global_exempt=true)
    })
    @runtime.RateLimiter::release(
      second,
      admission,
      status=0,
      headers=@http.Headers::empty(),
    )
  })
}

///|
#derive(Debug)
priv suberror CoordinatorConnectTestError {
  SecondConnectionFailed
}

///|
async test "remote rate limiter closes its first client when the second connection fails" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let warmup = RemoteIdentifyQueue::connect(coordinator.addr())
    defer warmup.close()
    warmup.ping()
    let attempts = Ref(0)
    let first_client : Ref[CoordinatorClient?] = Ref(None)
    try
      RemoteRateLimiter::connect_with(coordinator.addr(), addr => {
        attempts.val += 1
        if attempts.val == 2 {
          raise CoordinatorConnectTestError::SecondConnectionFailed
        }
        let client = CoordinatorClient::connect(addr)
        first_client.val = Some(client)
        client
      })
    catch {
      CoordinatorConnectTestError::SecondConnectionFailed => ()
      error => fail("unexpected connection error: \{Repr(error)}")
    } noraise {
      _ => fail("second connection unexpectedly succeeded")
    }
    assert_eq(attempts.val, 2)
    guard first_client.val is Some(client) else {
      fail("first coordinator client was not captured")
    }
    assert_true(client.conn.val is None)
  })
}

///|
async test "a stale HTTP release lease cannot release the current owner" {
  let state = CoordinatorState::{
    identify: InMemoryQueue(max_concurrency=1, spacing_ms=0),
    limiter: @ratelimit.rate_limiter(global_limit=50),
    cooldown: @cooldown.InMemoryCooldownStore(),
    owners: Map([]),
    next_connection_id: Ref(2),
    instance: "test",
    next_lease_id: Ref(0),
  }
  let first = ConnectionState::{ id: 0, held_buckets: Ref(Map([])), }
  let second = ConnectionState::{ id: 1, held_buckets: Ref(Map([])), }
  let bucket = "POST:/channels/lease-test/messages"
  let acquired_first = dispatch_request(
    {
      "op": "http_acquire",
      "bucket": bucket,
      "global_exempt": false,
      "leases": "string",
    },
    state,
    first,
  )
  guard acquired_first is { "lease": String(first_lease), .. } else {
    fail("first acquire did not return a lease")
  }
  dispatch_request(
    {
      "op": "http_release",
      "bucket": bucket,
      "lease": first_lease,
      "status": 200,
      "headers": {},
    },
    state,
    first,
  )
  |> ignore
  let acquired_second = dispatch_request(
    {
      "op": "http_acquire",
      "bucket": bucket,
      "global_exempt": false,
      "leases": "string",
    },
    state,
    second,
  )
  guard acquired_second is { "lease": String(second_lease), .. } else {
    fail("second acquire did not return a lease")
  }
  dispatch_request(
    {
      "op": "http_release",
      "bucket": bucket,
      "lease": first_lease,
      "status": 200,
      "headers": {},
    },
    state,
    first,
  )
  |> ignore
  guard state.owners.get(bucket) is Some(owner) else {
    fail("stale release removed the current owner")
  }
  assert_eq(owner.lease, second_lease)
  dispatch_request(
    {
      "op": "http_release",
      "bucket": bucket,
      "lease": second_lease,
      "status": 200,
      "headers": {},
    },
    state,
    second,
  )
  |> ignore
}

///|
async test "a closed remote client never reconnects" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let remote = RemoteIdentifyQueue::connect(coordinator.addr())
    remote.close()
    try remote.ping() catch {
      CoordinatorError::Disconnected => ()
      error => fail("unexpected close error: \{Repr(error)}")
    } noraise {
      _ => fail("closed client unexpectedly reconnected")
    }
  })
}

///|
async test "cooldown is shared across remote clients" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let first = RemoteCooldownStore::connect(coordinator.addr())
    let second = RemoteCooldownStore::connect(coordinator.addr())
    defer @async.protect_from_cancel(() => first.close())
    defer @async.protect_from_cancel(() => second.close())
    first.ping()
    let key = "1:limited|user:1"
    assert_eq(first.try_acquire(key, window_ms=10_000L), Acquired)
    guard second.try_acquire(key, window_ms=10_000L) is Active(retry_after_ms~) else {
      fail("another client did not observe the cooldown")
    }
    assert_true(retry_after_ms > 0L && retry_after_ms <= 10_000L)
    first.close()
    let third = RemoteCooldownStore::connect(coordinator.addr())
    defer third.close()
    assert_true(third.try_acquire(key, window_ms=10_000L) is Active(..))
    assert_eq(second.try_acquire("1:other|user:1", window_ms=10_000L), Acquired)
  })
}

///|
async fn with_silent_coordinator(
  run : async (String, Ref[Int32]) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    let connections = Ref(0)
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, conn => {
        connections.val += 1
        conn.read_until(b"\n") |> ignore
        @async.sleep(5_000)
      })
    })
    run(server.local_addr().to_string(), connections)
  })
}

///|
async test "an unreachable coordinator yields Unavailable within the deadline" {
  with_silent_coordinator((addr, connections) => {
    let timeout_ms = 100
    let remote = RemoteCooldownStore::connect(addr, timeout_ms~)
    defer remote.close()
    let started = @clock.now_ms()
    guard remote.try_acquire("global", window_ms=10_000L)
      is Unavailable(reason~) else {
      fail("expected Unavailable")
    }
    assert_true(reason.contains("TimeoutError"), msg=reason)
    let elapsed = @clock.now_ms() - started
    assert_true(elapsed < (2 * timeout_ms).to_int64())
    assert_eq(connections.val, 1)
    assert_true(remote.client.conn.val is None)
  })
}

///|
async test "cooldown outages cover disconnection and initial refusal" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    let connected = RemoteCooldownStore::connect(
      coordinator.addr(),
      timeout_ms=100,
    )
    defer connected.close()
    coordinator.close()
    @async.sleep(10)
    assert_true(
      connected.try_acquire("global", window_ms=10_000L) is Unavailable(_),
    )
    // A coordinator that is down at startup still yields a store.
    let offline = RemoteCooldownStore::connect(
      coordinator.addr(),
      timeout_ms=100,
    )
    defer offline.close()
    assert_true(
      offline.try_acquire("global", window_ms=10_000L) is Unavailable(_),
    )
  })
}

///|
async test "a blocked http_acquire does not delay cooldown_acquire" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let limiter = RemoteRateLimiter::connect(coordinator.addr())
    let cooldown = RemoteCooldownStore::connect(
      coordinator.addr(),
      timeout_ms=100,
    )
    defer limiter.close()
    defer cooldown.close()
    let bucket = "POST:/channels/cooldown-test/messages"
    let admission_limiter_bucket = limiter.acquire(bucket, global_exempt=true)
    let acquired = Ref(false)
    let blocked = group.spawn(() => {
      let _admission_limiter_bucket = limiter.acquire(
        bucket,
        global_exempt=true,
      )
      acquired.val = true
    })
    @async.sleep(10)
    @async.with_timeout(100, () => {
      assert_eq(cooldown.try_acquire("global", window_ms=10_000L), Acquired)
      assert_true(
        cooldown.try_acquire("global", window_ms=10_000L) is Active(..),
      )
    })
    assert_false(acquired.val)
    limiter.release(
      admission_limiter_bucket,
      status=200,
      headers=@http.Headers::empty(),
    )
    blocked.wait()
    limiter.release(
      admission_limiter_bucket,
      status=200,
      headers=@http.Headers::empty(),
    )
  })
}

///|
async test "cooldown cancellation always propagates without reporting an outage" {
  with_silent_coordinator((addr, _) => {
    let returned = Ref(false)
    let remote = RemoteCooldownStore::connect(addr, timeout_ms=1000)
    defer remote.close()
    try
      @async.with_timeout(20, () => {
        remote.try_acquire("global", window_ms=10_000L) |> ignore
        returned.val = true
      })
    catch {
      @async.TimeoutError => ()
      error => fail("unexpected cancellation result: \{Repr(error)}")
    } noraise {
      _ => fail("cancelled acquisition unexpectedly returned")
    }
    assert_false(returned.val)
    assert_true(remote.client.conn.val is None)
  })
}

///|
async test "cooldown deadline includes waiting for the connection gate" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let remote = RemoteCooldownStore::connect(
      coordinator.addr(),
      timeout_ms=100,
    )
    defer remote.close()
    remote.client.gate.acquire()
    let started = @clock.now_ms()
    assert_true(
      remote.try_acquire("global", window_ms=10_000L) is Unavailable(_),
    )
    assert_true(@clock.now_ms() - started < 200L)
    remote.client.gate.release()
    remote.ping()
    assert_eq(remote.try_acquire("global", window_ms=10_000L), Acquired)
  })
}

///|
test "cooldown wire values preserve Int64 precision" {
  let value = 9_007_199_254_740_993L
  let request = @json.parse(
    cooldown_acquire_request("global", value).stringify(),
  )
  guard request is { "window_ms": window, .. } else { fail("missing window") }
  assert_eq(json_nonnegative_int64(window), Some(value))
  let response = @json.parse(
    cooldown_response(Active(retry_after_ms=value)).stringify(),
  )
  guard response is { "retry_after_ms": retry, .. } else {
    fail("missing retry")
  }
  assert_eq(json_nonnegative_int64(retry), Some(value))
  assert_eq(
    json_nonnegative_int64("9223372036854775807"),
    Some(9_223_372_036_854_775_807L),
  )
  for invalid in [Json::number(1000.0), "-1", "1.5", "9223372036854775808"] {
    assert_eq(json_nonnegative_int64(invalid), None)
  }
}

///|
async test "remote cooldown store rejects a non-positive timeout" {
  try
    RemoteCooldownStore::connect("127.0.0.1:1", timeout_ms=0) |> ignore
  catch {
    CoordinatorError::InvalidConfig(message~) =>
      assert_eq(message, "timeout_ms must be positive")
    error => fail("unexpected error: \{Repr(error)}")
  } noraise {
    _ => fail("expected an invalid configuration error")
  }
}

///|
async test "an acquire waiting through a coordinator restart lands on the new one" {
  let bucket = "POST:/channels/restart/messages"
  @async.with_task_group(group => {
    let address : Ref[String] = Ref("")
    let holder : Ref[RemoteRateLimiter?] = Ref(None)
    let waiter : Ref[RemoteRateLimiter?] = Ref(None)
    let acquired = Ref(false)
    let waiting : Ref[@async.Task[@runtime.Admission]?] = Ref(None)
    let held : Ref[@runtime.Admission?] = Ref(None)
    // The first coordinator's group ends with its listener closed, so the
    // second can bind the same address.
    @async.with_task_group(first_group => {
      let first = Coordinator::serve(first_group, addr="127.0.0.1:0")
      address.val = first.addr()
      let first_holder = RemoteRateLimiter::connect(address.val)
      let first_waiter = RemoteRateLimiter::connect(address.val)
      holder.val = Some(first_holder)
      waiter.val = Some(first_waiter)
      let admission_first_holder_bucket = first_holder.acquire(
        bucket,
        global_exempt=true,
      )
      held.val = Some(admission_first_holder_bucket)
      waiting.val = Some(
        group.spawn(() => {
          let admission_first_waiter_bucket = first_waiter.acquire(
            bucket,
            global_exempt=true,
          )
          acquired.val = true
          admission_first_waiter_bucket
        }),
      )
      @async.sleep(20)
      assert_false(acquired.val)
      first.close()
    })
    guard holder.val is Some(holder) &&
      waiter.val is Some(waiter) &&
      waiting.val is Some(waiting) else {
      fail("restart fixture did not initialize")
    }
    defer holder.close()
    defer waiter.close()
    // The restart dropped the waiter's connection; its retry reaches the new
    // coordinator, which knows nothing of the old holder.
    let second = Coordinator::serve(group, addr=address.val)
    defer @async.protect_from_cancel(() => second.close())
    guard @async.with_timeout_opt(5000, () => waiting.wait())
      is Some(admission_waiter_bucket) else {
      fail("the waiting acquire never reached the new coordinator")
    }
    waiter.release(
      admission_waiter_bucket,
      status=200,
      headers=@http.Headers::empty(),
    )
    holder.release(
      held.val.unwrap(),
      status=200,
      headers=@http.Headers::empty(),
    )
  })
}

///|
/// A coordinator stand-in that answers every request line with `reply`
/// verbatim, then closes the connection when `close_after` is set.
async fn with_scripted_coordinator(
  reply : String,
  close_after~ : Bool,
  run : async (String) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, conn => {
        while true {
          conn.read_until(b"\n") |> ignore
          conn.write(@utf8.encode(reply))
          if close_after {
            break
          }
        }
      })
    })
    run(server.local_addr().to_string())
  })
}

///|
async test "malformed and truncated coordinator responses" {
  with_scripted_coordinator("not json\n", close_after=false, addr => {
    let remote = RemoteCooldownStore::connect(addr, timeout_ms=1000)
    defer remote.close()
    try remote.try_acquire("global", window_ms=10_000L) |> ignore catch {
      CoordinatorError::InvalidResponse(..) => ()
      error => fail("unexpected \{Repr(error)}")
    } noraise {
      _ => fail("a malformed response was accepted")
    }
  })
  // Two lines for one request put the stream out of step with the requests.
  with_scripted_coordinator(
    "{\"ok\":true,\"retry_after_ms\":\"0\"}\n{\"ok\":true}\n",
    close_after=false,
    addr => {
      let remote = RemoteCooldownStore::connect(addr, timeout_ms=1000)
      defer remote.close()
      try remote.try_acquire("global", window_ms=10_000L) |> ignore catch {
        CoordinatorError::InvalidResponse(message~) =>
          assert_eq(message, "data after the response line")
        error => fail("unexpected \{Repr(error)}")
      } noraise {
        _ => fail("a second response line was accepted")
      }
      assert_true(remote.client.conn.val is None)
    },
  )
  // A response cut off by the connection closing is an outage, not a value.
  with_scripted_coordinator("{\"ok\":tr", close_after=true, addr => {
    let remote = RemoteCooldownStore::connect(addr, timeout_ms=1000)
    defer remote.close()
    assert_true(
      remote.try_acquire("global", window_ms=10_000L) is Unavailable(_),
    )
  })
}

///|
async test "a lease from before a coordinator restart cannot release a new owner" {
  let bucket = "POST:/channels/restart-lease/messages"
  let address : Ref[String?] = Ref(None)
  let stale : Ref[RemoteRateLimiter?] = Ref(None)
  let stale_admission : Ref[@runtime.Admission?] = Ref(None)
  @async.with_task_group(first_group => {
    let first = Coordinator::serve(first_group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => first.close())
    let limiter = RemoteRateLimiter::connect(first.addr())
    for _ in 0..<2 {
      let admission_limiter_bucket = limiter.acquire(bucket, global_exempt=true)
      limiter.release(
        admission_limiter_bucket,
        status=200,
        headers=@http.Headers::empty(),
      )
    }
    let admission_limiter_bucket = limiter.acquire(bucket, global_exempt=true)
    stale_admission.val = Some(admission_limiter_bucket)
    address.val = Some(first.addr())
    stale.val = Some(limiter)
  })
  guard address.val is Some(address) && stale.val is Some(stale) else {
    fail("coordinator restart fixture did not initialize")
  }
  defer stale.close()
  @async.with_task_group(second_group => {
    let second = Coordinator::serve(second_group, addr=address)
    defer @async.protect_from_cancel(() => second.close())
    let owner = RemoteRateLimiter::connect(address)
    let waiter = RemoteRateLimiter::connect(address)
    defer owner.close()
    defer waiter.close()
    // The restarted coordinator counts leases from zero again, so after two
    // rounds the owner's lease carries the stale client's count.
    for _ in 0..<2 {
      let admission_owner_bucket = owner.acquire(bucket, global_exempt=true)
      owner.release(
        admission_owner_bucket,
        status=200,
        headers=@http.Headers::empty(),
      )
    }
    let admission_owner_bucket = owner.acquire(bucket, global_exempt=true)
    stale.release(
      stale_admission.val.unwrap(),
      status=200,
      headers=@http.Headers::empty(),
    )
    let acquired = Ref(false)
    let blocked = second_group.spawn(() => {
      let admission_waiter_bucket = waiter.acquire(bucket, global_exempt=true)
      acquired.val = true
      admission_waiter_bucket
    })
    @async.sleep(20)
    assert_false(acquired.val)
    owner.release(
      admission_owner_bucket,
      status=200,
      headers=@http.Headers::empty(),
    )
    waiter.release(blocked.wait(), status=200, headers=@http.Headers::empty())
  })
}

///|
async test "a client still works with an older coordinator's integer leases" {
  @async.with_task_group(group => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    let released : Array[Json] = []
    let omit_lease = Ref(false)
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, conn => {
        while conn.read_until(b"\n") is Some(bytes) {
          let line = @utf8.decode(bytes)
          let request = @json.parse(line)
          let reply : Json = match request {
            { "op": "http_acquire", .. } if omit_lease.val => { "ok": true }
            { "op": "http_acquire", .. } => { "ok": true, "lease": 7 }
            { "op": "http_release", "lease": lease, .. } => {
              released.push(lease)
              { "ok": true }
            }
            _ => { "ok": true }
          }
          conn.write(@utf8.encode(reply.stringify() + "\n"))
        }
      })
    })
    let limiter = RemoteRateLimiter::connect(server.local_addr().to_string())
    defer limiter.close()
    let bucket = "POST:/channels/old-coordinator/messages"
    let admission_limiter_bucket = limiter.acquire(bucket, global_exempt=true)
    limiter.release(
      admission_limiter_bucket,
      status=200,
      headers=@http.Headers::empty(),
    )
    // The integer comes back exactly as the older coordinator issued it.
    assert_eq(released, [7])
    omit_lease.val = true
    try limiter.acquire(bucket, global_exempt=true) catch {
      CoordinatorError::InvalidResponse(message="missing lease") => ()
      error => fail("unexpected \{Repr(error)}")
    } noraise {
      _ => fail("an acquire without a lease was accepted")
    }
  })
}

///|
async test "a legacy client is refused before it can hold a bucket" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let legacy = CoordinatorClient(coordinator.addr())
    defer legacy.close()
    let bucket = "POST:/channels/legacy/messages"
    try
      legacy.request({
        "op": "http_acquire",
        "bucket": bucket,
        "global_exempt": false,
      })
      |> ignore
    catch {
      CoordinatorError::Remote(message~) =>
        assert_true(message.contains("without string leases"), msg=message)
      error => fail("unexpected \{Repr(error)}")
    } noraise {
      _ => fail("a legacy acquire was granted")
    }
    // Nothing was reserved: a current client takes the bucket at once.
    let current = RemoteRateLimiter::connect(coordinator.addr())
    defer current.close()
    let admission_current_bucket = @async.with_timeout(1000, () => {
      current.acquire(bucket, global_exempt=false)
    })
    current.release(
      admission_current_bucket,
      status=200,
      headers=@http.Headers::empty(),
    )
  })
}

///|
async test "the coordinator answers an over-long request line and hangs up" {
  @async.with_task_group(group => {
    let coordinator = Coordinator::serve(group, addr="127.0.0.1:0")
    defer @async.protect_from_cancel(() => coordinator.close())
    let conn = @socket.Tcp::connect(@socket.Addr::parse(coordinator.addr()))
    defer conn.close()
    // One byte past the limit and no newline: the coordinator rejects the
    // line once it has read every byte, so it closes with nothing unread
    // and the client sees a clean end instead of a reset.
    conn.write(Bytes::make(MAX_LINE_BYTES + 1, b'x'))
    let reader = LineReader::new()
    guard reader.next(chunk => conn.read_into(chunk.mut_view())) is Line(line) else {
      fail("no answer to an over-long line")
    }
    assert_eq(
      decode_error_message(line),
      "request line longer than \{MAX_LINE_BYTES} bytes",
    )
    assert_true(reader.next(chunk => conn.read_into(chunk.mut_view())) is Ended)
  })
}

///|
fn decode_error_message(line : String) -> String raise {
  guard @json.parse(line) is { "ok": False, "error": String(message), .. } else {
    fail("not an error response: \{line}")
  }
  message
}

///|
/// A coordinator stand-in that records each request's op. It answers pings
/// when `answer_pings` is set, and other requests after `stall_ms`, or never.
async fn with_stalling_coordinator(
  answer_pings~ : Bool,
  stall_ms? : Int32,
  run : async (String, Array[String]) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    let ops : Array[String] = []
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(allow_failure=true, conn => {
        while conn.read_until(b"\n") is Some(bytes) {
          let line = @utf8.decode(bytes)
          guard @json.parse(line) is { "op": String(op), .. } else { break }
          ops.push(op)
          if op == "ping" {
            if answer_pings {
              conn.write(b"{\"ok\":true}\n")
            }
          } else if stall_ms is Some(stall_ms) {
            @async.sleep(stall_ms)
            conn.write(b"{\"ok\":true,\"lease\":\"l-1\"}\n")
          }
        }
      })
    })
    run(server.local_addr().to_string(), ops)
  })
}

///|
fn count_ops(ops : Array[String], op : String) -> Int32 {
  ops.iter().filter(seen => seen == op).count()
}

///|
async test "a long acquisition survives while the coordinator answers pings" {
  with_stalling_coordinator(answer_pings=true, stall_ms=400, (addr, ops) => {
    let identify = RemoteIdentifyQueue::{
      client: CoordinatorClient::connect(addr, liveness=(50, 200)),
    }
    defer identify.close()
    identify.wait_for_identify(0)
    let limiter = RemoteRateLimiter::connect_with(addr, addr => {
      CoordinatorClient::connect(addr, liveness=(50, 200))
    })
    defer limiter.close()
    let _admission_limiter__GET__gateway_ = limiter.acquire(
      "GET:/gateway",
      global_exempt=false,
    )
    // Each request was sent once, and the pings in between were answered.
    assert_eq(count_ops(ops, "identify_acquire"), 1)
    assert_eq(count_ops(ops, "http_acquire"), 1)
    assert_true(count_ops(ops, "ping") >= 4, msg=ops.join(","))
  })
}

///|
async test "an acquisition gives up on a coordinator that stops answering" {
  with_stalling_coordinator(answer_pings=false, (addr, ops) => {
    let client = CoordinatorClient::connect(addr, liveness=(50, 50))
    defer client.close()
    try
      client.request({ "op": "identify_acquire", "shard_id": 0 }, max_retry=1)
      |> ignore
    catch {
      CoordinatorError::Transport(message~) =>
        assert_true(
          message.has_prefix("coordinator did not answer a ping within 50 ms"),
          msg=message,
        )
      error => fail("unexpected \{Repr(error)}")
    } noraise {
      _ => fail("a hung coordinator answered")
    }
    // The first attempt was abandoned and retried on a fresh connection.
    assert_eq(count_ops(ops, "identify_acquire"), 2)
    assert_true(client.conn.val is None)
  })
}
