///|
/// Option flags for the parser.
///
/// Bit values are a stable ABI, so option sets are interchangeable.
pub struct Options {
  mut flags : UInt32
}

///|
pub fn Options::empty() -> Options {
  { flags: 0, }
}

///|
pub fn Options::kfc() -> Options {
  let options = Options::empty()
  options.insert(enable_tables())
  options.insert(enable_footnotes())
  options.insert(enable_strikethrough())
  options.insert(enable_tasklists())
  options.insert(enable_heading_attributes())
  options.insert(enable_yaml_style_metadata_blocks())
  options.insert(enable_pluses_delimited_metadata_blocks())
  options.insert(enable_math(Both))
  options.insert(enable_gfm())
  options.insert(enable_definition_list())
  options.insert(enable_wikilinks())
  options
}

///|
pub fn Options::insert(self : Options, other : Options) -> Unit {
  self.flags = self.flags | other.flags
}

///|
pub fn Options::contains(self : Options, other : Options) -> Bool {
  (self.flags & other.flags) == other.flags
}

///|
pub fn Options::is_empty(self : Options) -> Bool {
  self.flags == 0
}

///|
/// Enables GitHub-style tables.
pub fn enable_tables() -> Options {
  { flags: 1 << 1, }
}

///|
/// Enables GitHub-compatible footnote syntax.
pub fn enable_footnotes() -> Options {
  { flags: 1 << 2, }
}

///|
/// Enables strikethrough (GFM `~~x~~`).
pub fn enable_strikethrough() -> Options {
  { flags: 1 << 3, }
}

///|
/// Enables GitHub-style task lists.
pub fn enable_tasklists() -> Options {
  { flags: 1 << 4, }
}

///|
/// Enables smart punctuation.
pub fn enable_smart_punctuation() -> Options {
  { flags: 1 << 5, }
}

///|
/// Enables heading attributes (`# text {#id .class}`).
pub fn enable_heading_attributes() -> Options {
  { flags: 1 << 6, }
}

///|
/// Enables YAML-style metadata blocks.
pub fn enable_yaml_style_metadata_blocks() -> Options {
  { flags: 1 << 7, }
}

///|
/// Enables `+++`-delimited metadata blocks.
pub fn enable_pluses_delimited_metadata_blocks() -> Options {
  { flags: 1 << 8, }
}

// Bit 9 is reserved for ABI compatibility.

///|
pub(all) enum MathStyle {
  Dollar
  Bracket
  Both
}

///|
/// Enables inline and display math for the selected delimiters.
pub fn enable_math(style : MathStyle) -> Options {
  let dollar : UInt32 = 1 << 10
  let bracket : UInt32 = 1 << 16
  let flags = match style {
    Dollar => dollar
    Bracket => bracket
    Both => dollar | bracket
  }
  { flags, }
}

///|
/// Enables miscellaneous GFM features (blockquote tags).
pub fn enable_gfm() -> Options {
  { flags: 1 << 11, }
}

///|
/// Enables definition lists.
pub fn enable_definition_list() -> Options {
  { flags: 1 << 12, }
}

// Bits 13 and 14 were used by the removed script extensions.

///|
/// Enables Obsidian-style wikilinks.
pub fn enable_wikilinks() -> Options {
  { flags: 1 << 15, }
}
