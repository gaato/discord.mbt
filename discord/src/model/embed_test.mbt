///|
test "embed decodes a rich fixture with every sub-object" {
  let fixture =
    #|{
    #|  "title": "Discord API",
    #|  "type": "rich",
    #|  "url": "https://discord.com/developers/docs/resources/message",
    #|  "description": "A rich embed example",
    #|  "timestamp": "2024-01-02T03:04:05.000000+00:00",
    #|  "color": 5793266,
    #|  "footer": {
    #|    "text": "Footer text",
    #|    "icon_url": "https://cdn.example/footer.png",
    #|    "proxy_icon_url": "https://proxy.example/footer.png"
    #|  },
    #|  "image": {
    #|    "url": "https://cdn.example/image.png",
    #|    "proxy_url": "https://proxy.example/image.png",
    #|    "height": 600,
    #|    "width": 800
    #|  },
    #|  "thumbnail": {
    #|    "url": "https://cdn.example/thumb.png",
    #|    "proxy_url": "https://proxy.example/thumb.png",
    #|    "height": 80,
    #|    "width": 80
    #|  },
    #|  "video": {
    #|    "url": "https://cdn.example/video.mp4",
    #|    "proxy_url": "https://proxy.example/video.mp4",
    #|    "height": 720,
    #|    "width": 1280
    #|  },
    #|  "provider": {
    #|    "name": "Discord",
    #|    "url": "https://discord.com"
    #|  },
    #|  "author": {
    #|    "name": "Nelly",
    #|    "url": "https://example.com/nelly",
    #|    "icon_url": "https://cdn.example/author.png",
    #|    "proxy_icon_url": "https://proxy.example/author.png"
    #|  },
    #|  "fields": [{
    #|    "name": "Status",
    #|    "value": "Operational",
    #|    "inline": true
    #|  }],
    #|  "brand_new_field_from_discord": true
    #|}
  let embed : @model.Embed = @json.from_json(@json.parse(fixture))
  debug_inspect(
    embed,
    content=(
      #|{
      #|  title: Some("Discord API"),
      #|  typ: Some(Rich),
      #|  url: Some("https://discord.com/developers/docs/resources/message"),
      #|  description: Some("A rich embed example"),
      #|  timestamp: Some("2024-01-02T03:04:05.000000+00:00"),
      #|  color: Some(5793266),
      #|  footer: Some(
      #|    {
      #|      text: "Footer text",
      #|      icon_url: Some("https://cdn.example/footer.png"),
      #|      proxy_icon_url: Some("https://proxy.example/footer.png"),
      #|    },
      #|  ),
      #|  image: Some(
      #|    {
      #|      url: "https://cdn.example/image.png",
      #|      proxy_url: Some("https://proxy.example/image.png"),
      #|      height: Some(600),
      #|      width: Some(800),
      #|      content_type: None,
      #|      placeholder: None,
      #|      placeholder_version: None,
      #|      description: None,
      #|      flags: None,
      #|    },
      #|  ),
      #|  thumbnail: Some(
      #|    {
      #|      url: "https://cdn.example/thumb.png",
      #|      proxy_url: Some("https://proxy.example/thumb.png"),
      #|      height: Some(80),
      #|      width: Some(80),
      #|    },
      #|  ),
      #|  video: Some(
      #|    {
      #|      url: Some("https://cdn.example/video.mp4"),
      #|      proxy_url: Some("https://proxy.example/video.mp4"),
      #|      height: Some(720),
      #|      width: Some(1280),
      #|      content_type: None,
      #|      placeholder: None,
      #|      placeholder_version: None,
      #|      description: None,
      #|      flags: None,
      #|    },
      #|  ),
      #|  audio: None,
      #|  provider: Some({ name: Some("Discord"), url: Some("https://discord.com") }),
      #|  author: Some(
      #|    {
      #|      name: "Nelly",
      #|      url: Some("https://example.com/nelly"),
      #|      icon_url: Some("https://cdn.example/author.png"),
      #|      proxy_icon_url: Some("https://proxy.example/author.png"),
      #|    },
      #|  ),
      #|  fields: Some([{ name: "Status", value: "Operational", inline: Some(true) }]),
      #|  components: None,
      #|  flags: None,
      #|}
    ),
  )
}

///|
test "embed decodes an empty object" {
  let embed : @model.Embed = @json.from_json(@json.parse("{}"))
  debug_inspect(
    embed,
    content=(
      #|{
      #|  title: None,
      #|  typ: None,
      #|  url: None,
      #|  description: None,
      #|  timestamp: None,
      #|  color: None,
      #|  footer: None,
      #|  image: None,
      #|  thumbnail: None,
      #|  video: None,
      #|  audio: None,
      #|  provider: None,
      #|  author: None,
      #|  fields: None,
      #|  components: None,
      #|  flags: None,
      #|}
    ),
  )
}

///|
test "embed encode omits absent optional fields" {
  let embed = @model.Embed::{
    title: None,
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
  inspect(
    embed.to_json().stringify(),
    content=(
      #|{}
    ),
  )
}

///|
test "embed constructors expose only outgoing fields and copy field arrays" {
  let fields = [@model.EmbedField("Status", "Operational", inline=true)]
  let embed = @model.Embed(
    title="Discord API",
    description="A rich embed example",
    url="https://discord.com/developers/docs/resources/message",
    timestamp=Timestamp("2024-01-02T03:04:05Z"),
    color=5793266,
    footer=EmbedFooter("Footer text", icon_url="https://cdn.example/footer.png"),
    image=EmbedImage("https://cdn.example/image.png"),
    thumbnail=EmbedThumbnail("https://cdn.example/thumb.png"),
    author=EmbedAuthor(
      "Nelly",
      url="https://example.com/nelly",
      icon_url="https://cdn.example/author.png",
    ),
    fields~,
  )
  fields.push(EmbedField("Late mutation", "not included"))
  json_inspect(embed, content={
    "title": "Discord API",
    "url": "https://discord.com/developers/docs/resources/message",
    "description": "A rich embed example",
    "timestamp": "2024-01-02T03:04:05Z",
    "color": 5793266,
    "footer": {
      "text": "Footer text",
      "icon_url": "https://cdn.example/footer.png",
    },
    "image": { "url": "https://cdn.example/image.png" },
    "thumbnail": { "url": "https://cdn.example/thumb.png" },
    "author": {
      "name": "Nelly",
      "url": "https://example.com/nelly",
      "icon_url": "https://cdn.example/author.png",
    },
    "fields": [{ "name": "Status", "value": "Operational", "inline": true }],
  })
}

///|
test "embed decodes a component embed link preview" {
  // A `components` embed as Discord documents it (2026-10-05): one Container
  // built from the linked page's `discord:component-embed` payload.
  let fixture =
    #|{
    #|  "type": "components",
    #|  "url": "https://example.com/patch-notes",
    #|  "components": [{
    #|    "type": 17,
    #|    "id": 1,
    #|    "components": [{ "type": 10, "id": 2, "content": "# Patch Notes" }]
    #|  }]
    #|}
  let embed : @model.Embed = @json.from_json(@json.parse(fixture))
  assert_true(embed.typ == Some(Components))
  guard embed.components is Some([Container(container)]) else {
    fail("expected one Container")
  }
  guard container.components is [TextDisplay(text)] else {
    fail("expected one Text Display")
  }
  inspect(text.content, content="# Patch Notes")
  inspect(
    embed.to_json().stringify(),
    content=(
      #|{"type":"components","url":"https://example.com/patch-notes","components":[{"id":1,"components":[{"id":2,"content":"# Patch Notes","type":10}],"type":17}]}
    ),
  )
}

///|
test "embed type string enum preserves unknown values" {
  let known : @model.EmbedType = @json.from_json(Json::string("gifv"))
  debug_inspect(
    known,
    content=(
      #|Gifv
    ),
  )
  let unknown : @model.EmbedType = @json.from_json(Json::string("future_card"))
  debug_inspect(
    unknown,
    content=(
      #|Unknown("future_card")
    ),
  )
  inspect(
    unknown.to_json().stringify(),
    content=(
      #|"future_card"
    ),
  )
  let round_trip : @model.EmbedType = @json.from_json(unknown.to_json())
  assert_true(round_trip == unknown)
  let components : @model.EmbedType = @json.from_json(
    Json::string("components"),
  )
  debug_inspect(
    components,
    content=(
      #|Components
    ),
  )
  assert_eq(components.to_string(), "components")
}

///|
test "audio link previews round trip and outbound embeds omit audio" {
  let wire : Json = {
    "type": "audio",
    "audio": {
      "url": "https://example.com/song.ogg",
      "proxy_url": "https://proxy.example/song.ogg",
      "content_type": "audio/ogg",
      "description": "Song",
    },
  }
  let preview : @model.Embed = @json.from_json(wire)
  assert_true(preview.typ == Some(Audio))
  assert_eq(preview.audio.unwrap().content_type, Some("audio/ogg"))
  assert_eq(preview.to_json(), wire)
  let partial : @model.Embed = @json.from_json({ "audio": {} })
  assert_eq(partial.audio.unwrap().url, None)
  assert_true(@model.Embed().audio is None)
}

///|
test "embed image and video decode media metadata" {
  let media : Json = {
    "url": "https://example.com/media",
    "content_type": "image/gif",
    "placeholder": "hash",
    "placeholder_version": 1,
    "description": "alt",
    "flags": 32,
  }
  let image : @model.EmbedImage = @json.from_json(media)
  let video : @model.EmbedVideo = @json.from_json(media)
  assert_eq(image.content_type, Some("image/gif"))
  assert_eq(image.placeholder, Some("hash"))
  assert_eq(image.placeholder_version, Some(1))
  assert_eq(image.description, Some("alt"))
  assert_eq(image.flags, Some(32))
  assert_eq(video.content_type, image.content_type)
  assert_eq(video.placeholder, image.placeholder)
  assert_eq(video.placeholder_version, image.placeholder_version)
  assert_eq(video.description, image.description)
  assert_eq(video.flags, image.flags)
  json_inspect(@model.EmbedImage("https://example.com/image"), content={
    "url": "https://example.com/image",
  })
}
