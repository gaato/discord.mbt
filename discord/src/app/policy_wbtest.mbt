///|
#derive(Debug)
priv suberror PolicyTestFailure

///|
fn policy_test_embed(title : String) -> @model.Embed {
  {
    title: Some(title),
    typ: None,
    url: None,
    description: None,
    timestamp: None,
    color: None,
    footer: None,
    image: None,
    thumbnail: None,
    video: None,
    audio: None,
    provider: None,
    author: None,
    fields: None,
    components: None,
    flags: None,
  }
}

///|
fn policy_test_interaction(
  name : String,
  id : String,
) -> @model.Interaction raise {
  @json.from_json(
    @json.parse(
      (
        #|{"id":"INTERACTION_ID","application_id":"400000000000000001","type":2,"token":"interaction-token","version":1,"user":{"id":"200000000000000001","username":"nelly","discriminator":"0","global_name":"Nelly","avatar":null},"data":{"id":"600000000000000001","name":"COMMAND_NAME","type":1}}
      )
      .replace(old="INTERACTION_ID", new=id)
      .replace(old="COMMAND_NAME", new=name),
    ),
  )
}

///|
fn policy_test_framework(
  app : App,
  client : @dhttp.Client,
) -> @framework.Framework raise {
  let framework = @framework.Framework(
    client,
    @model.Id::parse("400000000000000001"),
  )
  app.attach(
    framework,
    client~,
    application_id=@model.Id::parse("400000000000000001"),
  )
  |> ignore
  framework
}

///|
async test "error policy exposes the user and sends a rich initial response" {
  let client = @dhttp.Client("test-token")
  defer client.close()
  let app = AppBuilder()
  app.command(
    slash(
      name="rich-failure",
      description="Fail richly",
      args=@interaction.Args::unit(),
      handler=Raw(_ => raise PolicyTestFailure),
    ),
  )
  app.error_policy((ctx, _) => {
    guard ctx.user() is Some(user) else { fail("expected invoking user") }
    assert_eq(user.id.to_string(), "200000000000000001")
    assert_true(ctx.response_state() is Some(Pending))
    assert_true(ctx.raw() is Some(RawCommand(_)))
    guard ctx.interaction() is Some(interaction) else {
      fail("expected interaction payload")
    }
    assert_eq(interaction.token, "interaction-token")
    ctx.respond_error(
      content="rich failure",
      embeds=[policy_test_embed("Failure")],
      components=[
        @interaction.action_row([
          @interaction.button(custom_id="ack", label="Acknowledge"),
        ]),
      ],
      files=[FileUpload("error.txt", b"error", content_type="text/plain")],
      allowed_mentions=@model.AllowedMentions::none(),
    )
  })
  let framework = policy_test_framework(app.build(), client)
  let interaction = policy_test_interaction(
    "rich-failure", "500000000000000701",
  )
  let (gate, capture) = @framework.ResponseGate::capture(interaction)
  assert_true(framework.process_with(interaction, gate~))
  let captured = capture.get()
  json_inspect(captured.response.to_json(), content={
    "type": 4,
    "data": {
      "content": "rich failure",
      "embeds": [{ "title": "Failure" }],
      "components": [
        {
          "components": [
            {
              "style": 1,
              "label": "Acknowledge",
              "custom_id": "ack",
              "type": 2,
            },
          ],
          "type": 1,
        },
      ],
      "flags": 64,
      "allowed_mentions": { "parse": [] },
      "attachments": [{ "id": 0, "filename": "error.txt" }],
    },
  })
  debug_inspect(
    captured.files,
    content=(
      #|Some([("error.txt", 5, "text/plain", None)])
    ),
  )
}

///|
async test "error policy edits a deferred placeholder" {
  let client = @dhttp.Client("test-token")
  defer client.close()
  let followup_path = Ref("")
  let followup_body = Ref(Json::null())
  client.middleware((request, _next) => {
    followup_path.val = request.route.path()
    followup_body.val = request.body.unwrap_or(Json::null())
    {
      status: 200,
      headers: Map([]),
      body: @json.parse(
        (
          #|{"id":"700000000000000001","channel_id":"800000000000000001","author":{"id":"200000000000000002","username":"bot","discriminator":"0","global_name":null,"avatar":null},"content":"followup failure","timestamp":"2025-06-01T10:00:00Z","edited_timestamp":null,"tts":false,"mention_everyone":false,"mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"pinned":false,"type":0}
        ),
      ),
    }
  })
  let app = AppBuilder()
  app.command(
    slash(
      name="deferred-failure",
      description="Fail after deferring",
      args=@interaction.Args::unit(),
      handler=Deferred(ephemeral=false, (_, _) => raise PolicyTestFailure),
    ),
  )
  app.error_policy((ctx, _) => {
    assert_true(
      ctx.response_state() is Some(Sent(DeferredChannelMessageWithSource)),
    )
    ctx.respond_error(content="followup failure")
  })
  let framework = policy_test_framework(app.build(), client)
  let interaction = policy_test_interaction(
    "deferred-failure", "500000000000000702",
  )
  let (gate, capture) = @framework.ResponseGate::capture(interaction)
  assert_true(framework.process_with(interaction, gate~))
  assert_true(capture.get().response.typ == DeferredChannelMessageWithSource)
  inspect(
    followup_path.val,
    content=(
      #|/webhooks/400000000000000001/interaction-token/messages/@original
    ),
  )
  json_inspect(followup_body.val, content={ "content": "followup failure" })
  assert_false(gate.placeholder_open())
}

///|
async test "non-interaction error responses warn with a payload summary" {
  let warnings : Array[String] = []
  let ctx = failure_context(Service(name="worker"), None, warning => {
    warnings.push(warning.to_string())
  })
  assert_true(ctx.raw() is None)
  assert_true(ctx.response_state() is None)
  assert_true(ctx.interaction() is None)
  assert_true(ctx.user() is None)
  ctx.respond_error(content="plain failure")
  ctx.respond_error(embeds=[policy_test_embed("Failure")])
  debug_inspect(
    warnings,
    content=(
      #|[
      #|  "cannot respond to a non-interaction failure: plain failure",
      #|  "cannot respond to a non-interaction failure: embeds-only error response",
      #|]
    ),
  )
}

///|
test "the default error policy tells the user about expected failures" {
  let origin = FailureOrigin::Command(name="ping")
  for
    row in [
      (
        HandlerError::UserMessage(message="Pick a channel.", ephemeral=false),
        "Pick a channel.",
        false,
      ),
      (
        HandlerError::UserMessage(message="Pick a channel.", ephemeral=true),
        "Pick a channel.",
        true,
      ),
      (GuildOnly, "This command can only be used in a server.", true),
      (DmOnly, "This command can only be used in a direct message.", true),
      (CheckFailed, "You cannot use this command.", true),
      (
        MissingPermission(@model.Permissions::from_bits(8)),
        "Missing required permission: 8",
        true,
      ),
      (
        OnCooldown(retry_after_ms=1500),
        "This command is on cooldown. Try again in 1500 ms.",
        true,
      ),
      (
        InvalidInput(name=Some("count"), message="must be positive"),
        "Invalid value for count: must be positive",
        true,
      ),
      (
        InvalidInput(name=None, message="must be positive"),
        "Invalid input: must be positive",
        true,
      ),
      (Busy, "The bot is busy right now. Please try again in a moment.", true),
    ] {
    let (error, content, ephemeral) = row
    guard default_reply(error, origin)
      is Tell(actual, ephemeral=actual_ephemeral) else {
      fail("expected a direct reply for \{Repr(error)}")
    }
    assert_eq(actual, content)
    assert_eq(actual_ephemeral, ephemeral)
  }
}

///|
test "the default error policy reports unexpected failures" {
  let origin = FailureOrigin::Component(custom_id="confirm")
  assert_true(
    default_reply(HandlerError::Malformed(reason="stale"), origin)
    is Report(
      MalformedInteraction(
        origin=Component(custom_id="confirm"),
        reason="stale",
      ),
      "This interaction is out of date. Please try again.",
    ),
  )
  assert_true(
    default_reply(PolicyTestFailure, origin)
    is Report(
      UnhandledFailure(
        origin=Component(custom_id="confirm"),
        error=PolicyTestFailure,
      ),
      "Something went wrong.",
    ),
  )
}
