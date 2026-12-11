//! Link label parsing and matching.

///|
/// Assumes the opening bracket has already been scanned. The line break
/// handler receives the suffix after a line break and returns the number of
/// code units to skip, or `None` to abort. The consumed range includes `]`.
fn scan_link_label_rest(
  text : StringView,
  start : Int32,
  linebreak_handler : ((StringView) -> Int32?)?,
  is_in_table : Bool,
) -> (Int32, String)? {
  let input = text.exact_view(start~)
  let mut ix = 0
  let mut only_white_space = true
  let mut codepoints = 0
  let label = StringBuilder()
  let mut mark = 0

  while true {
    guard codepoints < 1000 && ix < input.length() else { return None }
    let unit = input.unsafe_get(ix)
    guard unit != '[' else { return None }
    if unit == ']' {
      break
    }
    if is_in_table && unit == '|' && input.get(ix - 1) == Some('\\') {
      // Even number of backslashes: remove the final backslash before the pipe.
      write_range(label, input, mark, ix - 1)
      label.write_string("|")
      ix += 1
      only_white_space = false
      mark = ix
    } else if is_in_table && unit == '\\' && input.get(ix + 1) == Some('|') {
      write_range(label, input, mark, ix)
      label.write_string("|")
      ix += 2
      codepoints += 1
      only_white_space = false
      mark = ix
    } else if unit == '\\' &&
      ix + 1 < input.length() &&
      is_ascii_punctuation(input.unsafe_get(ix + 1).to_int()) {
      ix += 2
      codepoints += 2
      only_white_space = false
    } else if unit.is_ascii_whitespace() {
      let whitespace_start = ix
      let mut saw_linebreak = false
      while ix < input.length() && input.unsafe_get(ix).is_ascii_whitespace() {
        match scan_eol(input.exact_view(start=ix)) {
          Some(n) => {
            guard !saw_linebreak else { return None }
            saw_linebreak = true
            ix += n
            codepoints += n
            guard linebreak_handler is Some(handler) else { return None }
            guard handler(input.exact_view(start=ix)) is Some(skip) else {
              return None
            }
            ix += skip
          }
          None => {
            ix += 1
            codepoints += 1
          }
        }
      }
      if ix != whitespace_start + 1 || input.unsafe_get(whitespace_start) != ' ' {
        write_range(label, input, mark, whitespace_start)
        label.write_string(" ")
        mark = ix
      }
    } else {
      only_white_space = false
      ix += if unit.is_leading_surrogate() { 2 } else { 1 }
      codepoints += 1
    }
  }

  guard !only_white_space else { return None }
  let label_str = if mark == 0 {
    input.exact_view(end=ix).trim(chars=" \r\n\t").to_owned()
  } else {
    write_range(label, input, mark, ix)
    label.to_string().trim(chars=" \r\n\t").to_owned()
  }
  Some((ix + 1, label_str))
}
