name = "gaato/discord"

version = "0.20.0"

readme = "README.md"

repository = "https://github.com/gaato/discord.mbt"

license = "Apache-2.0"

keywords = [ "discord", "bot", "gateway", "api", "interactions" ]

description = "An experimental Discord library for MoonBit: native/JS/Wasm REST, interactions, and gateway bots. Voice is in gaato/discord_voice."

source = "src"

preferred_target = "native"

// Trait methods are never promoted to regular methods implicitly; the
// dot-callable ones are declared with `pub extend` (scripts/gen_extends.py).

warnings = "-implicit_impl_as_method"

import {
  "gaato/mttp@0.6.0",
  "gaato/mttp_core@0.4.0",
  "hustcer/ed25519@0.6.2",
  "gaato/codec_bytes@0.1.3",
  "gaato/deflate@0.4.1",
  "gaato/zstd@0.6.1",
}
