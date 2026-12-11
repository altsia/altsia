//! Delimiter-run flanking rules, heading attribute blocks, and the special
//! ASCII character lookup table.

///|
/// Opening boundary rules for smart quotes.
fn delim_run_can_open(
  s : StringView,
  start : Int32,
  ix : Int32,
  mode : TableParseMode,
) -> Bool {
  guard s.get_char(ix + 1) is Some(next_char) else { return false }
  guard !next_char.is_whitespace() else { return false }
  guard ix != start else { return true }
  guard char_before(s, ix) is Some(prev_char) else { return true }
  if mode is Active {
    guard !ends_with_pipe(s, start, ix) else { return true }
    guard next_char != '|' else { return false }
  }
  prev_char.is_whitespace() ||
  (
    is_punctuation(prev_char.to_int()) &&
    (s.unsafe_get(ix) != '\'' || !(prev_char == ']' || prev_char == ')'))
  )
}

///|
/// Closing boundary rules for smart quotes.
fn delim_run_can_close(
  s : StringView,
  start : Int32,
  ix : Int32,
  mode : TableParseMode,
) -> Bool {
  guard ix != start else { return false }
  guard char_before(s, ix) is Some(prev_char) else { return false }
  guard !prev_char.is_whitespace() else { return false }
  guard s.get_char(ix + 1) is Some(next_char) else { return true }
  if mode is Active {
    guard !ends_with_pipe(s, start, ix) else { return false }
    guard next_char != '|' else { return true }
  }
  next_char.is_whitespace() || is_punctuation(next_char.to_int())
}

///|
fn char_before(s : StringView, ix : Int32) -> Char? {
  guard s.get(ix - 1) is Some(unit) else { return None }
  s.get_char(if unit.is_trailing_surrogate() { ix - 2 } else { ix - 1 })
}

///|
fn ends_with_pipe(s : StringView, start : Int32, ix : Int32) -> Bool {
  let prefix = s.exact_view(start~, end=ix)
  prefix.has_suffix("|") && !prefix.has_suffix("\\|")
}

///|
fn special_ascii(options : Options) -> Array[Bool] {
  let special = Array::make(128, false)
  for marker in ['\n', '\r', '*', '_', '\\', '[', ']', '<', '!', '`'] {
    special[marker.to_int()] = true
  }
  if options.contains(enable_tables()) {
    special['|'.to_int()] = true
  }
  if options.contains(enable_strikethrough()) {
    special['~'.to_int()] = true
  }
  if options.contains(enable_math(Dollar)) {
    for marker in ['$', '{', '}'] {
      special[marker.to_int()] = true
    }
  }
  if options.contains(enable_smart_punctuation()) {
    for marker in ['.', '-', '"', '\''] {
      special[marker.to_int()] = true
    }
  }
  special
}

///|
/// Computes the number of header columns in a table line.
fn count_header_cols(
  text : StringView,
  pipes : Int32,
  start : Int32,
  last_pipe_ix : Int32,
) -> Int32 {
  let start = start + scan_whitespace_no_nl(text.exact_view(start~))
  let pipes = if text.get(start) == Some('|') { pipes - 1 } else { pipes }
  if scan_blank_line(text.exact_view(start=last_pipe_ix + 1)) is Some(_) {
    pipes
  } else {
    pipes + 1
  }
}

///|
/// Split the usual heading content range and the content inside the trailing attribute block.
fn extract_attribute_block_content_from_header_text(
  heading : StringView,
) -> (Int32, (Int32, Int32)?) {
  let heading_len = heading.length()
  let end = heading_len -
    scan_rev_while(heading, c => c is ('\n' | '\r' | ' ' | '\t'))
  let close = end - 1
  guard heading.get(close) == Some('}') else { return (heading_len, None) }
  let content_start = close -
    scan_rev_while(heading.exact_view(end=close), c => {
      !(c is ('{' | '}' | '<' | '>' | '\\' | '\n' | '\r'))
    })
  let open = content_start - 1
  guard heading.get(open) == Some('{') else { return (heading_len, None) }
  (open, Some((content_start, close)))
}

///|
/// Parses an attribute block content, such as `.class1 #id .class2`.
fn parse_inside_attribute_block(
  inside_attr_block : StringView,
) -> HeadingAttributes? {
  let mut id : String? = None
  let classes : Array[String] = []
  let attrs : Array[(String, String?)] = []
  let mut start = 0
  for i in 0..<=inside_attr_block.length() {
    // Attribute whitespace excludes vertical tab.
    if i == inside_attr_block.length() ||
      inside_attr_block.unsafe_get(i) is (' ' | '\t' | '\n' | '\u000C' | '\r') {
      if start < i {
        let attr = inside_attr_block.exact_view(start~, end=i)
        let first = attr.unsafe_get(0)
        if attr.length() > 1 || first > 127 {
          match first {
            '#' => id = Some(attr.exact_view(start=1).to_owned())
            '.' => classes.push(attr.exact_view(start=1).to_owned())
            _ =>
              attrs.push(
                match attr.split_once("=") {
                  Some((key, value)) => (key.to_owned(), Some(value.to_owned()))
                  None => (attr.to_owned(), None)
                },
              )
          }
        }
      }
      start = i + 1
    }
  }
  Some(HeadingAttributes::{ id, classes, attrs, })
}

///|
fn is_active_mode(mode : TableParseMode) -> Bool {
  mode is Active
}

///|
fn is_scan_mode(mode : TableParseMode) -> Bool {
  mode is Scan
}
