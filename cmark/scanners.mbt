//! Scanners for fragments of CommonMark syntax.
//!
//! All offsets and lengths are in UTF-16 code units.

///|
fn UInt16::is_ascii_whitespace(c : UInt16) -> Bool {
  c == ' ' || (c >= '\t' && c <= '\r')
}

///|
fn UInt16::is_ascii_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn UInt16::is_ascii_alphabetic(c : UInt16) -> Bool {
  (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
}

///|
fn UInt16::is_ascii_whitespace_no_nl(c : UInt16) -> Bool {
  c.is_ascii_whitespace() && c != '\n' && c != '\r'
}

///|
fn UInt16::is_ascii_alphanumeric(c : UInt16) -> Bool {
  c.is_ascii_alphabetic() || c.is_ascii_digit()
}

///|
fn UInt16::is_ascii_letterdigitdash(c : UInt16) -> Bool {
  c == '-' || c.is_ascii_alphanumeric()
}

///|
fn UInt16::is_valid_unquoted_attr_value_char(c : UInt16) -> Bool {
  !(c is ('\'' | '"' | ' ' | '=' | '>' | '<' | '`' | '\n' | '\r'))
}

///|
/// scan a single character
fn scan_ch(data : StringView, c : UInt16) -> Int32 {
  if !data.is_empty() && data.unsafe_get(0) == c {
    1
  } else {
    0
  }
}

///|
fn scan_while(data : StringView, f : (UInt16) -> Bool) -> Int32 {
  let mut i = 0
  while i < data.length() && f(data.unsafe_get(i)) {
    i += 1
  }
  i
}

///|
fn scan_rev_while(data : StringView, f : (UInt16) -> Bool) -> Int32 {
  let mut i = data.length()
  while i > 0 && f(data.unsafe_get(i - 1)) {
    i -= 1
  }
  data.length() - i
}

///|
fn scan_ch_repeat(data : StringView, c : UInt16) -> Int32 {
  scan_while(data, x => x == c)
}

// Note: this scans ASCII whitespace only, for Unicode whitespace use
// a different function.

///|
fn scan_whitespace_no_nl(data : StringView) -> Int32 {
  scan_while(data, c => c.is_ascii_whitespace_no_nl())
}

///|
fn scan_eol(view : StringView, start~ : Int32 = 0) -> Int32? {
  guard start < view.length() else { return Some(0) }
  match view[start:] {
    ['\r', '\n', ..] => Some(2)
    ['\r' | '\n', ..] => Some(1)
    _ => None
  }
}

///|
fn scan_blank_line(view : StringView) -> Int32? {
  let i = scan_whitespace_no_nl(view)
  scan_eol(view, start=i).map(n => i + n)
}

///|
fn scan_nextline(view : StringView) -> Int32 {
  let i = scan_while(view, c => c != '\r' && c != '\n')
  i + scan_eol(view, start=i).unwrap_or(0)
}

///|
fn closing_fence_end(view : StringView, width : Int32) -> Int32? {
  let end = width + scan_ch_repeat(view[width:], ' ')
  scan_eol(view, start=end).map(_ => end)
}

///|
fn scan_closing_code_fence(
  view : StringView,
  fence_char : UInt16,
  n_fence_char : Int32,
) -> Int32? {
  guard !view.is_empty() else { return Some(0) }
  let width = scan_ch_repeat(view, fence_char)
  guard width >= n_fence_char else { return None }
  closing_fence_end(view, width)
}

///|
fn scan_closing_metadata_block(
  view : StringView,
  fence_char : UInt16,
) -> Int32? {
  guard scan_ch_repeat(view, fence_char) == 3 ||
    (fence_char == '-' && scan_ch_repeat(view, '.') == 3) else {
    return None
  }
  closing_fence_end(view, 3)
}

// returned pair is (number of code units, number of spaces)

///|
fn calc_indent(text : StringView, max : Int32) -> (Int32, Int32) {
  let mut spaces = 0
  let mut offset = 0

  let mut i = 0
  while i < text.length() {
    offset = i
    let b = text.unsafe_get(i)
    if b == ' ' {
      spaces += 1
      if spaces == max {
        break
      }
    } else if b == '\t' {
      let new_spaces = spaces + 4 - (spaces & 3)
      if new_spaces > max {
        break
      }
      spaces = new_spaces
    } else {
      break
    }
    i += 1
  }

  (offset, spaces)
}

///|
/// Scan hrule opening sequence.
///
/// Returns Ok(x) when it finds an hrule, where x is the
/// size of line containing the hrule, including the trailing newline.
///
/// Returns Err(x) when it does ! find an hrule and x is
/// the offset in data before no hrule can appear.
fn scan_hrule(view : StringView) -> Result[Int32, Int32] {
  guard view.length() >= 3 else { return Err(0) }
  let c = view.unsafe_get(0)
  guard c == '-' else { return Err(0) }
  let mut n = 0
  let mut i = 0

  while i < view.length() {
    let b = view.unsafe_get(i)
    if b == '\n' || b == '\r' {
      i += scan_eol(view, start=i).unwrap_or(0)
      break
    } else if b == c {
      n += 1
    } else if b == ' ' || b == '\t' {
      ()
    } else {
      return Err(i)
    }
    i += 1
  }
  guard n >= 3 else { Err(i) }
  Ok(i)
}

///|
/// Scan an ATX heading opening sequence.
///
/// Returns number of code units in prefix and level.
fn scan_atx_heading(data : StringView) -> HeadingLevel? {
  let level = scan_ch_repeat(data, '#')
  let ok = if level < data.length() {
    data.unsafe_get(level).is_ascii_whitespace()
  } else {
    true
  }
  if ok {
    int_to_heading_level(level)
  } else {
    None
  }
}

// returns number of code units in line (including trailing
// newline) and column alignments

///|
fn scan_table_head(data : StringView) -> (Int32, Array[Alignment]) {
  let (i0, spaces) = calc_indent(data, 4)
  let mut i = i0
  guard !(spaces > 3 || i == data.length()) else { return (0, []) }
  let cols : Array[Alignment] = []
  let mut active_col : Alignment = None
  let mut start_col = true
  let mut found_pipe = false
  let mut found_hyphen = false
  let mut found_hyphen_in_col = false
  if data.unsafe_get(i) == '|' {
    i += 1
    found_pipe = true
  }
  while i < data.length() {
    if scan_eol(data, start=i) is Some(n) {
      i += n
      break
    }
    let c = data.unsafe_get(i)
    if c == ' ' {
      ()
    } else if c == ':' {
      active_col = match (start_col, active_col) {
        (true, None) => Left
        (false, Left) => Center
        (false, None) => Right
        _ => active_col
      }
      start_col = false
    } else if c == '-' {
      start_col = false
      found_hyphen = true
      found_hyphen_in_col = true
    } else if c == '|' {
      start_col = true
      found_pipe = true
      cols.push(active_col)
      active_col = None
      guard found_hyphen_in_col else {
        // It isn't a table head if it has back-to-back pipes.
        return (0, [])
      }
      found_hyphen_in_col = false
    } else {
      // It isn't a table head if it has characters outside the allowed set.
      return (0, [])
    }
    i += 1
  }

  if !start_col {
    cols.push(active_col)
  }
  guard found_pipe && found_hyphen else {
    // It isn't a table head if it doesn't have at least one pipe or hyphen.
    return (0, [])
  }

  (i, cols)
}

///|
/// Scan code fence.
///
/// Returns number of code units scanned and the char that is repeated to make the
/// code fence.
fn scan_code_fence(data : StringView) -> (Int32, UInt16)? {
  guard !data.is_empty() else { return None }
  let c = data.unsafe_get(0)
  guard c == '`' else { return None }
  let i = 1 + scan_ch_repeat(data.exact_view(start=1), c)
  if i >= 3 {
    let suffix = data.exact_view(start=i)
    let next_line = i + scan_nextline(suffix)
    let mut j = 0
    while j < next_line - i {
      guard suffix.unsafe_get(j) != '`' else { return None }
      j += 1
    }
    Some((i, c))
  } else {
    None
  }
}

///|
/// Scan metadata block, returning the number of delimiters
/// (always 3 for now) and the delimiter character.
fn FirstPass::scan_metadata_block(
  self : FirstPass,
  data : StringView,
  yaml_style_enabled : Bool,
  pluses_style_enabled : Bool,
) -> (Int32, UInt16)? {
  // Only if metadata blocks are enabled
  guard yaml_style_enabled || pluses_style_enabled else { None }
  guard !data.is_empty() else { return None }
  let c = data.unsafe_get(0)
  guard (c == '-' && yaml_style_enabled) || (c == '+' && pluses_style_enabled) else {
    return None
  }
  let i = 1 + scan_ch_repeat(data.exact_view(start=1), c)
  // Only trailing spaces after the delimiters in the line
  let next_line = scan_nextline(data.exact_view(start=i))
  let mut j = 0
  while j < next_line {
    guard data.unsafe_get(i + j).is_ascii_whitespace() else { return None }
    j += 1
  }
  guard i == 3 else { None }
  // Search the closing sequence
  let mut j = i
  let mut first_line = true
  while j < data.length() {
    j += scan_nextline(data.exact_view(start=j))
    let closed = scan_closing_metadata_block(data.exact_view(start=j), c)
      is Some(_)
    // The first line of the metadata block cannot be an empty line
    // nor the end of the block
    if first_line {
      guard !(closed || scan_blank_line(data.exact_view(start=j)) is Some(_)) else {
        return None
      }
      first_line = false
    }
    guard !closed else { return Some((i, c)) }
  }
  // A later closing delimiter can turn all intervening blocks into metadata.
  self.open_metadata = true
  None
}

///|
priv struct ListMarker {
  delimiter : UInt16
  start : Int64?
}

///|
/// The marker width excludes padding: only LineStart knows the current tab stop.
fn scan_list_marker(view : StringView) -> (ListMarker, Int32)? {
  guard !view.is_empty() else { return None }
  let first = view[0]
  if first is ('-' | '+' | '*') {
    return Some(({ delimiter: first, start: None, }, 1))
  }
  let mut start = 0L
  for i in 0..<view.length().min(10) {
    let c = view[i]
    if i > 0 && c is ('.' | ')') {
      return Some(({ delimiter: c, start: Some(start), }, i + 1))
    }
    guard c.is_ascii_digit() else { return None }
    start = start * 10 + (c.to_int() - 0x30).to_int64()
  }
  None
}

///|
fn scan_wikilink_pipe(
  data : StringView,
  start_ix : Int32,
  len : Int32,
) -> (Int32, Int32)? {
  let end_ix = (start_ix + len).min(data.length())
  let mut i = start_ix
  while i < end_ix {
    guard data.unsafe_get(i) != '|' else { return Some((i + 1, i)) }
    i += 1
  }
  None
}

// note: dest returned is raw, still needs to be unescaped
// returns (code units consumed, dest_start, dest_end)

///|
priv enum LinkDestination {
  Destination(Int32, Int32, Int32)
  Incomplete
  Invalid
}

///|
fn scan_link_dest(
  data : StringView,
  start_ix : Int32,
  max_next : Int32,
) -> LinkDestination {
  let view = data.exact_view(start=start_ix)
  let mut i = scan_ch(view, '<')

  if i != 0 {
    // pointy links
    while i < view.length() {
      let c = view.unsafe_get(i)
      guard !(c == '\n' || c == '\r' || c == '<') else { return Invalid }
      guard c != '>' else {
        return Destination(i + 1, start_ix + 1, start_ix + i)
      }
      if c == '\\' &&
        i + 1 < view.length() &&
        is_ascii_punctuation(view.unsafe_get(i + 1).to_int()) {
        i += 1
      }
      i += 1
    }
    Incomplete
  } else {
    // non-pointy links
    let mut nest = 0
    while i < view.length() {
      let c = view.unsafe_get(i)
      if c.to_int() >= 0x00 && c.to_int() <= 0x20 {
        break
      }
      if c == '(' {
        guard nest <= max_next else { return Invalid }
        nest += 1
      } else if c == ')' {
        if nest == 0 {
          break
        }
        nest -= 1
      } else if c == '\\' &&
        i + 1 < view.length() &&
        is_ascii_punctuation(view.unsafe_get(i + 1).to_int()) {
        i += 1
      }
      i += 1
    }
    guard nest == 0 else {
      return if i == view.length() { Incomplete } else { Invalid }
    }
    Destination(i, start_ix, start_ix + i)
  }
}

///|
fn scan_attribute_name(data : StringView) -> Int32? {
  guard data.get(0) is Some(c) && (c.is_ascii_alphabetic() || c is ('_' | ':')) else {
    return None
  }
  Some(
    1 +
    scan_while(data[1:], c => {
      c.is_ascii_letterdigitdash() || c is ('_' | '.' | ':')
    }),
  )
}

///|
priv struct AttrScanState {
  data : StringView
  newline_handler : ((StringView) -> Int32)?
  buffer : StringBuilder
  mut last_buf_index : Int32
}

///|
/// Both quoted values and inter-attribute whitespace can cross container
/// prefixes. Only copy text when a prefix actually needs to be removed.
fn AttrScanState::scan_while(
  self : AttrScanState,
  start : Int32,
  accept : (UInt16) -> Bool,
) -> Int32? {
  let mut i = start
  while self.data.get(i) is Some(c) && accept(c) {
    guard c is ('\n' | '\r') else {
      i += 1
      continue
    }
    guard self.newline_handler is Some(skip_prefix) else { return None }
    i += scan_eol(self.data, start=i).unwrap()
    let skipped = skip_prefix(self.data[i:])
    if skipped > 0 {
      self.buffer.write_stringview(self.data[self.last_buf_index:i])
      i += skipped
      self.last_buf_index = i
    }
  }
  Some(i)
}

///|
fn AttrScanState::spaces(self : AttrScanState, start : Int32) -> Int32? {
  self.scan_while(start, c => c.is_ascii_whitespace())
}

///|
fn AttrScanState::value(self : AttrScanState, start : Int32) -> Int32? {
  guard self.spaces(start) is Some(i) && self.data.get(i) is Some(c) else {
    return None
  }
  if c is ('"' | '\'') {
    guard self.scan_while(i + 1, ch => ch != c) is Some(end) &&
      end < self.data.length() else {
      return None
    }
    return Some(end + 1)
  }
  let width = scan_while(self.data[i:], ch => {
    ch.is_valid_unquoted_attr_value_char()
  })
  guard width > 0 else { return None }
  Some(i + width)
}

///|
fn AttrScanState::attributes(self : AttrScanState, start : Int32) -> Int32? {
  let mut end = start
  guard self.spaces(end) is Some(first) else { return None }
  let mut i = first
  while self.data.get(i) is Some(c) {
    if c is ('/' | '>') {
      return Some(i)
    }
    guard i > end && scan_attribute_name(self.data[i:]) is Some(width) else {
      return None
    }
    end = i + width
    guard self.spaces(end) is Some(next) else { return None }
    i = next
    if self.data.get(i) == Some('=') {
      guard self.value(i + 1) is Some(value_end) &&
        self.spaces(value_end) is Some(next) else {
        return None
      }
      end = value_end
      i = next
    }
  }
  None
}

///|
/// Remove backslash escapes without interpreting HTML character references.
fn unescape(
  view : StringView,
  from : Int32,
  to : Int32,
  is_in_table : Bool,
) -> String {
  let result = StringBuilder()
  let mut mark = from
  let mut i = from
  while i < to {
    let c = view.unsafe_get(i)
    // Tables are special, because they're parsed as-if the tables
    // were parsed in a discrete pass, changing `\|` to `|`, and then
    // passing the changed string to the inline parser.
    let is_table_double_escape = is_in_table &&
      c == '\\' &&
      i + 2 < to &&
      view.unsafe_get(i + 1) == '\\' &&
      view.unsafe_get(i + 2) == '|'
    if is_table_double_escape {
      // even number of `\`s before pipe
      // odd number is handled in the normal way below
      write_range(result, view, mark, i)
      mark = i + 2
      i += 3
    } else {
      let is_escape = c == '\\' &&
        i + 1 < to &&
        is_ascii_punctuation(view.unsafe_get(i + 1).to_int())
      if is_escape {
        write_range(result, view, mark, i)
        mark = i + 1
        i += 2
      } else if c == '\r' {
        write_range(result, view, mark, i)
        i += 1
        mark = i
      } else {
        i += 1
      }
    }
  }
  write_range(result, view, mark, to)
  result.to_string()
}

///|
fn write_range(
  buf : StringBuilder,
  view : StringView,
  from : Int32,
  to : Int32,
) -> Unit {
  if to > from {
    buf.write_stringview(view.exact_view(start=from, end=to))
  }
}

///|
/// Assumes `data` is preceded by `<`.
fn starts_html_block_type_6(data : StringView) -> Bool {
  let i = scan_ch(data, '/')
  let tail = data.exact_view(start=i)
  let n = scan_while(tail, c => c.is_ascii_alphanumeric())
  guard is_html_tag(tail.exact_view(start=0, end=n)) else { return false }

  // Starting condition says the next character must be either a space, a tab,
  // the end of the line, the string >, or the string />
  let tail = tail.exact_view(start=n)
  tail.is_empty() ||
  tail.unsafe_get(0) == ' ' ||
  tail.unsafe_get(0) == '\t' ||
  tail.unsafe_get(0) == '\r' ||
  tail.unsafe_get(0) == '\n' ||
  tail.unsafe_get(0) == '>' ||
  (tail.length() >= 2 && tail.unsafe_get(0) == '/' && tail.unsafe_get(1) == '>')
}

///|
fn is_html_tag(tag : StringView) -> Bool {
  let mut lo = 0
  let mut hi = html_tags().length() - 1
  while lo <= hi {
    let mid = (lo + hi) / 2
    let cmp = compare_case_insensitive(tag, html_tags()[mid].exact_view())
    guard cmp != 0 else { return true }
    if cmp < 0 {
      hi = mid - 1
    } else {
      lo = mid + 1
    }
  }
  false
}

///|
fn compare_case_insensitive(a : StringView, b : StringView) -> Int32 {
  let n = a.length().min(b.length())
  let mut i = 0
  while i < n {
    let x = a.unsafe_get(i).to_int() | 0x20
    let y = b.unsafe_get(i).to_int() | 0x20
    guard x == y else { return x - y }
    i += 1
  }
  a.length() - b.length()
}

// sorted for binary search

///|
fn html_tags() -> Array[String] {
  [
    "address", "article", "aside", "base", "basefont", "blockquote", "body", "caption",
    "center", "col", "colgroup", "dd", "details", "dialog", "dir", "div", "dl", "dt",
    "fieldset", "figcaption", "figure", "footer", "form", "frame", "frameset", "h1",
    "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html", "iframe", "legend",
    "li", "link", "main", "menu", "menuitem", "nav", "noframes", "ol", "optgroup",
    "option", "p", "param", "search", "section", "summary", "table", "tbody", "td",
    "tfoot", "th", "thead", "title", "tr", "track", "ul",
  ]
}

///|
/// Assumes that `data` starts with `<`.
/// Returns the index into data directly after the html tag on success.
fn scan_html_type_7(data : StringView) -> Int32? {
  guard scan_html_block_inner(data, None) is Some((_, i)) else { return None }
  scan_blank_line(data.exact_view(start=i)).map(_ => i)
}

///|
/// Assumes that `data` starts with `<`.
/// Returns the reconstructed tag and its end offset. An empty tag means
/// no text was skipped and the original slice can be used.
fn scan_html_block_inner(
  data : StringView,
  newline_handler : ((StringView) -> Int32)?,
) -> (String, Int32)? {
  let state : AttrScanState = {
    data,
    newline_handler,
    buffer: StringBuilder(),
    last_buf_index: 0,
  }

  let close_slash = scan_ch(data.exact_view(start=1), '/')
  let l = scan_while(data.exact_view(start=1 + close_slash), c => {
    c.is_ascii_alphabetic()
  })
  guard l != 0 else { return None }
  let mut i = 1 + close_slash + l
  i += scan_while(data.exact_view(start=i), c => c.is_ascii_letterdigitdash())

  if close_slash == 0 {
    guard state.attributes(i) is Some(end) else { return None }
    i = end + scan_ch(data[end:], '/')
  } else {
    i += scan_whitespace_no_nl(data[i:])
  }

  guard data.length() > i && data.unsafe_get(i) == '>' else { None }
  i += 1
  let buffer = if state.last_buf_index == 0 {
    ""
  } else {
    state.buffer.write_stringview(
      data.exact_view(start=state.last_buf_index, end=i),
    )
    state.buffer.to_string()
  }
  Some((buffer, i))
}

///|
/// Returns (next_offset, uri, type)
fn scan_autolink(
  text : StringView,
  start_ix : Int32,
) -> (Int32, String, LinkType)? {
  guard scan_uri(text, start_ix) is Some((end_ix, uri)) else {
    return scan_email(text, start_ix).map(link => {
      let (end_ix, uri) = link
      (end_ix, uri, Email)
    })
  }
  Some((end_ix, uri, Autolink))
}

///|
/// Returns (next_offset, uri)
fn scan_uri(text : StringView, start_ix : Int32) -> (Int32, String)? {
  let view = text.exact_view(start=start_ix)

  // scheme's first character must be an ascii letter
  guard !view.is_empty() && view.unsafe_get(0).is_ascii_alphabetic() else {
    return None
  }

  let mut i = 1

  while i < view.length() {
    let c = view.unsafe_get(i)
    i += 1
    guard c.is_ascii_alphanumeric() ||
      c == '.' ||
      c == '-' ||
      c == '+' ||
      c == ':' else {
      return None
    }
    if c == ':' {
      break
    }
  }

  // scheme length must be between 2 and 32 characters long. scheme
  // must be followed by colon
  guard i >= 3 && i <= 33 else { return None }

  while i < view.length() {
    let c = view.unsafe_get(i)
    guard c != '>' else {
      return Some((start_ix + i + 1, view.exact_view(end=i).to_owned()))
    }
    guard !((c.to_int() >= 0x00 && c.to_int() <= 0x20) || c == '<') else {
      return None
    }
    i += 1
  }

  None
}

///|
/// Returns (next_offset, email)
fn scan_email(text : StringView, start_ix : Int32) -> (Int32, String)? {
  // using a regex library would be convenient, but doing it by hand is not too bad
  let view = text.exact_view(start=start_ix)
  let mut i = 0

  while i < view.length() {
    let c = view.unsafe_get(i)
    i += 1
    if c.is_ascii_alphanumeric() {
      ()
    } else {
      let is_special = c == '.' ||
        c == '!' ||
        c == '#' ||
        c == '$' ||
        c == '%' ||
        c == '&' ||
        c == '\'' ||
        c == '*' ||
        c == '+' ||
        c == '/' ||
        c == '=' ||
        c == '?' ||
        c == '^' ||
        c == '_' ||
        c == '`' ||
        c == '{' ||
        c == '|' ||
        c == '}' ||
        c == '~' ||
        c == '-'
      if is_special {
        ()
      } else if c == '@' && i > 1 {
        break
      } else {
        return None
      }
    }
  }

  let mut label_ix = i
  while true {
    let label_start_ix = label_ix
    let mut fresh_label = true

    while label_ix < view.length() {
      let c = view.unsafe_get(label_ix)
      if c.is_ascii_alphanumeric() {
        ()
      } else if c == '-' && fresh_label {
        return None
      } else if c == '-' {
        ()
      } else {
        break
      }
      fresh_label = false
      label_ix += 1
    }

    guard label_ix > label_start_ix &&
      label_ix - label_start_ix <= 63 &&
      view.unsafe_get(label_ix - 1) != '-' else {
      return None
    }

    let has_dot = view.length() > label_ix && view.unsafe_get(label_ix) == '.'
    guard has_dot else {
      i = label_ix
      break
    }
    label_ix += 1
  }

  let has_gt = view.length() > i && view.unsafe_get(i) == '>'
  guard has_gt else { return None }

  Some((start_ix + i + 1, view.exact_view(end=i).to_owned()))
}

///|
/// Scan comment, declaration, or CDATA section, with initial "<!" already consumed.
/// Returns offset on match.
fn scan_inline_html_comment(
  view : StringView,
  ix : Int32,
  scan_guard : HtmlScanGuard,
) -> Int32? {
  let mut ix = ix
  guard ix < view.length() else { return None }
  let c = view.unsafe_get(ix)
  ix += 1
  if c == '-' && ix > scan_guard.comment {
    // HTML comment needs two hyphens after the !.
    guard ix < view.length() && view.unsafe_get(ix) == '-' else { return None }
    // Yes, we're intentionally going backwards.
    ix -= 1

    while true {
      guard find_code_unit(view, ix, '-') is Some(off) else { break }
      ix = off + 1
      scan_guard.comment = ix
      let is_close = view.length() > ix &&
        view.unsafe_get(ix) == '-' &&
        view.length() > ix + 1 &&
        view.unsafe_get(ix + 1) == '>'
      guard !is_close else { return Some(ix + 2) }
    }
    None
  } else {
    let is_cdata = c == '[' &&
      view.exact_view(start=ix).has_prefix("CDATA[") &&
      ix > scan_guard.cdata
    if is_cdata {
      ix += 6 // "CDATA[".len()
      ix = find_code_unit(view, ix, ']').unwrap_or(view.length())
      let close_brackets = scan_ch_repeat(view.exact_view(start=ix), ']')
      ix += close_brackets

      guard close_brackets != 0 &&
        view.length() > ix &&
        view.unsafe_get(ix) == '>' else {
        scan_guard.cdata = ix
        None
      }
      Some(ix + 1)
    } else {
      let is_decl = c.is_ascii_alphabetic() && ix > scan_guard.declaration
      guard is_decl else { None }
      ix = find_code_unit(view, ix, '>').unwrap_or(view.length())
      guard view.length() > ix && view.unsafe_get(ix) == '>' else {
        scan_guard.declaration = ix
        None
      }
      Some(ix + 1)
    }
  }
}

///|
fn find_code_unit(view : StringView, from : Int32, c : UInt16) -> Int32? {
  view.exact_view(start=from).find_code_unit(c).map(i => from + i)
}

///|
/// Scan processing directive, with initial "<?" already consumed.
/// Returns the next offset on success.
fn scan_inline_html_processing(
  view : StringView,
  ix : Int32,
  scan_guard : HtmlScanGuard,
) -> Int32? {
  let mut ix = ix
  guard ix > scan_guard.processing else { return None }
  while true {
    guard find_code_unit(view, ix, '?') is Some(off) else { break }
    ix = off + 1
    guard !(view.length() > ix && view.unsafe_get(ix) == '>') else {
      return Some(ix + 1)
    }
  }
  scan_guard.processing = ix
  None
}

// A struct containing information on the reachability of certain inline HTML
// elements.

///|
struct HtmlScanGuard {
  mut cdata : Int32
  mut processing : Int32
  mut declaration : Int32
  mut comment : Int32
}

///|
fn html_scan_guard_default() -> HtmlScanGuard {
  { cdata: 0, processing: 0, declaration: 0, comment: 0, }
}
