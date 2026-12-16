///|
/// Rich content embedded in a Discord message.
///
/// Use `Embed(...)` to construct outgoing embeds from fields Discord accepts
/// when sending. Embed models remain public records so received metadata can
/// be inspected. Pass outgoing values to
/// `Client::create_message(embeds=[...])`, `CommandReply::message(embeds=[...])`,
/// `ctx.respond`, or a followup method. Discord applies its documented embed
/// count and text-length limits.
///
/// ```mbt check
/// test "construct an outgoing embed" {
///   let embed = @model.Embed(
///     title="Build complete",
///     description="All checks passed.",
///     timestamp=Timestamp("2026-07-15T00:00:00Z"),
///     color=0x57F287,
///     footer=EmbedFooter("build 42"),
///     fields=[
///       EmbedField("Target", "native", inline=true),
///       EmbedField("Tests", "325 passed", inline=true),
///     ],
///   )
///   json_inspect(embed, content={
///     "title": "Build complete",
///     "description": "All checks passed.",
///     "timestamp": "2026-07-15T00:00:00Z",
///     "color": 5763719,
///     "footer": { "text": "build 42" },
///     "fields": [
///       { "name": "Target", "value": "native", "inline": true },
///       { "name": "Tests", "value": "325 passed", "inline": true },
///     ],
///   })
/// }
/// ```
#derive(ToJson(fields(typ(rename="type"))), FromJson(fields(typ(rename="type"))), Debug)
pub(all) struct Embed {
  title : String?
  typ : EmbedType?
  url : String?
  description : String?
  timestamp : Timestamp?
  color : Int32?
  footer : EmbedFooter?
  image : EmbedImage?
  thumbnail : EmbedThumbnail?
  video : EmbedVideo?
  /// Receive-only metadata of a linked audio file.
  audio : EmbedAudio?
  provider : EmbedProvider?
  author : EmbedAuthor?
  fields : Array[EmbedField]?
  /// The single Container that makes up a `Components` embed: a link preview
  /// that the linked page describes with a `discord:component-embed`
  /// payload. Receive-only and display-only; absent on every other type.
  components : Array[Component]?
  flags : EmbedFlags?
}

///|
/// Construct an embed containing only fields accepted in outgoing payloads.
/// Receive-only fields are left unset. The `fields` array is copied so later
/// mutations of the caller's array do not affect the embed.
pub fn Embed::Embed(
  title? : String,
  description? : String,
  url? : String,
  timestamp? : Timestamp,
  color? : Int32,
  footer? : EmbedFooter,
  image? : EmbedImage,
  thumbnail? : EmbedThumbnail,
  author? : EmbedAuthor,
  fields? : Array[EmbedField],
) -> Embed {
  {
    title,
    typ: None,
    url,
    description,
    timestamp,
    color,
    footer,
    image,
    thumbnail,
    video: None,
    audio: None,
    provider: None,
    author,
    fields: fields.map(values => values.copy()),
    components: None,
    flags: None,
  }
}

///|
/// Bit flags describing special rendering behavior of an embed.
#derive(Eq)
pub(all) struct EmbedFlags(UInt64)

///|
/// Flags from a raw bit field; unknown bits are kept.
pub fn EmbedFlags::from_bits(bits : UInt64) -> EmbedFlags {
  EmbedFlags(bits)
}

///|
/// The raw bit field.
pub fn EmbedFlags::bits(self : EmbedFlags) -> UInt64 {
  self.0
}

///|
/// Debug output is the raw bit field.
pub impl Debug for EmbedFlags with fn to_repr(self) {
  Repr(self.0)
}

///|
/// Encodes the flags as a JSON number.
pub impl ToJson for EmbedFlags with fn to_json(self) {
  Json::number(self.0.to_double(), repr=self.0.to_string())
}

///|
/// Decodes the flags from a JSON number; unknown bits are kept.
pub impl @json.FromJson for EmbedFlags with fn from_json(json, path) {
  match json {
    Number(_, repr=Some(repr)) =>
      EmbedFlags(
        @string.parse_uint64(repr.to_string()) catch {
          _ => raise JsonDecodeError((path, "expected embed flags (number)"))
        },
      )
    Number(value, repr=None) => EmbedFlags(value.to_uint64())
    _ => raise JsonDecodeError((path, "expected embed flags (number)"))
  }
}

///|
/// The embed's media was flagged as explicit content.
/// Discord's content scanning sets it, possibly after the message is sent:
/// check the message you send and any later Message Update.
pub fn EmbedFlags::contains_explicit_content() -> EmbedFlags {
  EmbedFlags(1UL << 4)
}

///|
/// The embed is a fallback for a reply to an activity card.
pub fn EmbedFlags::is_content_inventory_entry() -> EmbedFlags {
  EmbedFlags(1UL << 5)
}

///|
/// The embed's media was flagged as gore.
/// Discord's content scanning sets it, possibly after the message is sent:
/// check the message you send and any later Message Update.
pub fn EmbedFlags::contains_gore_content() -> EmbedFlags {
  EmbedFlags(1UL << 6)
}

///|
/// The embed's media was flagged as self-harm content.
/// Discord's content scanning sets it, possibly after the message is sent:
/// check the message you send and any later Message Update.
pub fn EmbedFlags::contains_self_harm_content() -> EmbedFlags {
  EmbedFlags(1UL << 7)
}

///|
/// The string discriminator describing an embed's rendering category.
#derive(Eq, Debug)
#non_exhaustive
pub(all) enum EmbedType {
  Rich
  Image
  Video
  Audio
  Gifv
  Article
  Link
  AutoModerationMessage
  PollResult
  /// A link preview built from Discord components; see `Embed.components`.
  Components
  Unknown(String)
}

///|
/// The Discord string value of this `EmbedType`.
pub fn EmbedType::to_string(self : EmbedType) -> String {
  match self {
    Rich => "rich"
    Image => "image"
    Video => "video"
    Audio => "audio"
    Gifv => "gifv"
    Article => "article"
    Link => "link"
    AutoModerationMessage => "auto_moderation_message"
    PollResult => "poll_result"
    Components => "components"
    Unknown(value) => value
  }
}

///|
/// The `EmbedType` for its Discord string value; unknown values become `Unknown(s)`.
pub fn EmbedType::from_string(value : String) -> EmbedType {
  match value {
    "rich" => Rich
    "image" => Image
    "video" => Video
    "audio" => Audio
    "gifv" => Gifv
    "article" => Article
    "link" => Link
    "auto_moderation_message" => AutoModerationMessage
    "poll_result" => PollResult
    "components" => Components
    value => Unknown(value)
  }
}

///|
/// Encodes the `EmbedType` as its Discord string value.
pub impl ToJson for EmbedType with fn to_json(self) {
  Json::string(self.to_string())
}

///|
/// Decodes the `EmbedType` from a JSON string; unknown values become `Unknown(s)`.
pub impl @json.FromJson for EmbedType with fn from_json(json, path) {
  match json {
    String(value) => EmbedType::from_string(value)
    _ => raise JsonDecodeError((path, "expected an embed type (string)"))
  }
}

///|
/// Footer text and optional icon URLs for an embed.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedFooter {
  text : String
  icon_url : String?
  proxy_icon_url : String?
}

///|
/// Construct footer content for an outgoing embed.
pub fn EmbedFooter::EmbedFooter(
  text : String,
  icon_url? : String,
) -> EmbedFooter {
  { text, icon_url, proxy_icon_url: None, }
}

///|
/// Image media displayed within an embed.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedImage {
  url : String
  proxy_url : String?
  height : Int32?
  width : Int32?
  content_type : String?
  placeholder : String?
  placeholder_version : Int32?
  description : String?
  /// Embed media flags; IS_ANIMATED is bit 5.
  flags : Int32?
}

///|
/// Construct image media for an outgoing embed.
pub fn EmbedImage::EmbedImage(url : String) -> EmbedImage {
  {
    url,
    proxy_url: None,
    height: None,
    width: None,
    content_type: None,
    placeholder: None,
    placeholder_version: None,
    description: None,
    flags: None,
  }
}

///|
/// Thumbnail media displayed beside an embed.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedThumbnail {
  url : String
  proxy_url : String?
  height : Int32?
  width : Int32?
}

///|
/// Construct thumbnail media for an outgoing embed.
pub fn EmbedThumbnail::EmbedThumbnail(url : String) -> EmbedThumbnail {
  { url, proxy_url: None, height: None, width: None, }
}

///|
/// Video media attached to an embed.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedVideo {
  url : String?
  proxy_url : String?
  height : Int32?
  width : Int32?
  content_type : String?
  placeholder : String?
  placeholder_version : Int32?
  description : String?
  /// Embed media flags; IS_ANIMATED is bit 5.
  flags : Int32?
}

///|
/// The media and description of an inline audio preview.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedAudio {
  url : String?
  proxy_url : String?
  content_type : String?
  description : String?
}

///|
/// Attribution information for the provider of an embed.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedProvider {
  name : String?
  url : String?
}

///|
/// Author information displayed at the top of an embed.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedAuthor {
  name : String
  url : String?
  icon_url : String?
  proxy_icon_url : String?
}

///|
/// Construct author information for an outgoing embed.
pub fn EmbedAuthor::EmbedAuthor(
  name : String,
  url? : String,
  icon_url? : String,
) -> EmbedAuthor {
  { name, url, icon_url, proxy_icon_url: None, }
}

///|
/// A named value displayed in an embed's field grid.
#derive(ToJson, FromJson, Debug)
pub(all) struct EmbedField {
  name : String
  value : String
  inline : Bool?
}

///|
/// Construct a field for an outgoing embed.
pub fn EmbedField::EmbedField(
  name : String,
  value : String,
  inline? : Bool,
) -> EmbedField {
  { name, value, inline, }
}
