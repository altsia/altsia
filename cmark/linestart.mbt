///|
/// Analysis of the beginning of a line, including indentation and container
/// markers.
priv struct LineStart {
  input : StringView
  mut ix : Int32

  // The index in `input` after the last tab we scanned; initially zero.
  mut tab_start : Int32

  // In contexts where spaces help to define block structure, tabs
  // behave as if they were replaced by spaces with a tab stop of 4
  // characters. If we have scanned past a tab character but not consumed all
  // the horizontal width it contributed, this is the number of spaces
  // logically remaining, before the character at `ix`.
  mut spaces_remaining : Int32

  // no thematic breaks can occur before this offset.
  mut min_hrule_offset : Int32
}

///|
fn LineStart::new(input : StringView) -> LineStart {
  { input, ix: 0, tab_start: 0, spaces_remaining: 0, min_hrule_offset: 0, }
}

///|
fn LineStart::clone(self : LineStart) -> LineStart {
  {
    input: self.input,
    ix: self.ix,
    tab_start: self.tab_start,
    spaces_remaining: self.spaces_remaining,
    min_hrule_offset: self.min_hrule_offset,
  }
}

///|
fn LineStart::restore(self : LineStart, save : LineStart) -> Unit {
  self.ix = save.ix
  self.tab_start = save.tab_start
  self.spaces_remaining = save.spaces_remaining
  self.min_hrule_offset = save.min_hrule_offset
}

///|
/// Try to scan a number of spaces.
/// Returns true if all spaces were consumed.
fn LineStart::scan_space(self : LineStart, n_space : Int32) -> Bool {
  self.scan_space_inner(n_space) == 0
}

///|
/// Scan a number of spaces up to a maximum.
/// Returns number of spaces scanned.
fn LineStart::scan_space_upto(self : LineStart, n_space : Int32) -> Int32 {
  n_space - self.scan_space_inner(n_space)
}

///|
/// Returns unused remainder of spaces.
fn LineStart::scan_space_inner(self : LineStart, n_space : Int32) -> Int32 {
  let mut n_space = n_space
  // Consume any common prefix between the number of spaces we
  // want and the number of unscanned tab-introduced spaces.
  let n_from_remaining = self.spaces_remaining.min(n_space)
  self.spaces_remaining -= n_from_remaining
  n_space -= n_from_remaining

  while n_space > 0 && self.ix < self.input.length() {
    let b = self.input.unsafe_get(self.ix)
    if b == ' ' {
      self.ix += 1
      n_space -= 1
    } else if b == '\t' {
      let spaces = 4 - (self.ix - self.tab_start) % 4
      self.ix += 1
      self.tab_start = self.ix
      let n = spaces.min(n_space)
      n_space -= n

      // Record the unscanned portion of the tab.
      self.spaces_remaining = spaces - n
    } else {
      break
    }
  }
  n_space
}

///|
/// Scan all available ASCII whitespace (not including eol).
fn LineStart::scan_all_space(self : LineStart) -> Unit {
  self.spaces_remaining = 0
  while self.ix < self.input.length() {
    let b = self.input.unsafe_get(self.ix)
    if b == ' ' || b == '\t' {
      self.ix += 1
    } else {
      break
    }
  }
}

///|
/// Determine whether we're at end of line (includes end of file).
fn LineStart::is_at_eol(self : LineStart) -> Bool {
  if self.ix < self.input.length() {
    let c = self.input.unsafe_get(self.ix)
    c == '\r' || c == '\n'
  } else {
    true
  }
}

///|
fn LineStart::scan_ch(self : LineStart, c : UInt16) -> Bool {
  if self.ix < self.input.length() && self.input.unsafe_get(self.ix) == c {
    self.ix += 1
    true
  } else {
    false
  }
}

///|
fn LineStart::scan_case_insensitive(self : LineStart, tag : StringView) -> Bool {
  guard matches_ascii_tag(self.input, self.ix, tag) else { return false }
  self.ix += tag.length()
  true
}

///|
fn matches_ascii_tag(
  text : StringView,
  start : Int32,
  tag : StringView,
) -> Bool {
  guard text.length() - start >= tag.length() else { return false }
  for i in 0..<tag.length() {
    let c = text.unsafe_get(start + i).to_int() | 0x20
    guard c == tag.unsafe_get(i).to_int() else { return false }
  }
  true
}

///|
fn LineStart::scan_blockquote_tag(self : LineStart) -> BlockQuoteKind? {
  let saved_ix = self.ix
  guard self.scan_ch('[') &&
    self.scan_ch('!') &&
    self.scan_blockquote_kind() is Some(kind) &&
    self.scan_ch(']') &&
    scan_blank_line(self.input.exact_view(start=self.ix)) is Some(nl) else {
    self.ix = saved_ix
    return None
  }
  self.ix += nl
  Some(kind)
}

///|
/// Scans one of the blockquote tag names; the caller restores `ix` on
/// failure.
fn LineStart::scan_blockquote_kind(self : LineStart) -> BlockQuoteKind? {
  if self.scan_case_insensitive("note".exact_view()) {
    Some(Note)
  } else if self.scan_case_insensitive("tip".exact_view()) {
    Some(Tip)
  } else if self.scan_case_insensitive("important".exact_view()) {
    Some(Important)
  } else if self.scan_case_insensitive("warning".exact_view()) {
    Some(Warning)
  } else if self.scan_case_insensitive("caution".exact_view()) {
    Some(Caution)
  } else {
    None
  }
}

///|
fn LineStart::scan_blockquote_marker(self : LineStart) -> Bool {
  if self.scan_ch('>') {
    ignore(self.scan_space(1))
    true
  } else {
    false
  }
}

///|
/// Scan a definition marker.
fn LineStart::scan_definition_list_definition_marker_with_indent(
  self : LineStart,
  indent : Int32,
) -> Int32? {
  guard self.scan_ch(':') else { return None }
  let after_marker = self.clone()
  let spaces = self.scan_space_upto(5)
  if spaces == 5 {
    self.restore(after_marker)
    ignore(self.scan_space(1))
    Some(indent + 2)
  } else {
    Some(indent + 1 + spaces)
  }
}

///|
/// Scan a list marker.
fn LineStart::scan_list_marker_with_indent(
  self : LineStart,
  indent : Int32,
) -> (UInt16, Int64, Int32)? {
  let save = self.clone()
  if self.ix < self.input.length() {
    let c = self.input.unsafe_get(self.ix)
    if c == '-' || c == '+' || c == '*' {
      if self.ix >= self.min_hrule_offset {
        // there could be an hrule here
        match scan_hrule(self.input.exact_view(start=self.ix)) {
          Ok(_) => {
            self.restore(save)
            return None
          }
          Err(min_offset) => self.min_hrule_offset = min_offset
        }
      }
      self.ix += 1
      guard !(self.scan_space(1) || self.is_at_eol()) else {
        return self.finish_list_marker(c, 0, indent + 2)
      }
    } else if c.is_ascii_digit() {
      let start_ix = self.ix
      let mut ix = self.ix + 1
      let mut val = (c.to_int() - 0x30).to_int64()
      while ix < self.input.length() && ix - start_ix < 10 {
        let c = self.input.unsafe_get(ix)
        ix += 1
        if c.is_ascii_digit() {
          val = val * 10 + (c.to_int() - 0x30).to_int64()
        } else if c == ')' || c == '.' {
          self.ix = ix
          guard !(self.scan_space(1) || self.is_at_eol()) else {
            return self.finish_list_marker(c, val, indent + 1 + ix - start_ix)
          }
          break
        } else {
          break
        }
      }
    }
  }
  self.restore(save)
  None
}

///|
fn LineStart::finish_list_marker(
  self : LineStart,
  c : UInt16,
  start : Int64,
  indent : Int32,
) -> (UInt16, Int64, Int32)? {
  let mut indent = indent
  let save = self.clone()

  // skip the rest of the line if it's blank
  guard scan_blank_line(self.input.exact_view(start=self.ix)) is None else {
    return Some((c, start, indent))
  }

  let post_indent = self.scan_space_upto(4)
  if post_indent < 4 {
    indent += post_indent
  } else {
    self.restore(save)
  }
  Some((c, start, indent))
}

///|
/// Returns Some(is_checked) when a task list marker was found.
fn LineStart::scan_task_list_marker(self : LineStart) -> Bool? {
  let cursor = self.clone()
  ignore(cursor.scan_space_upto(3))
  guard cursor.scan_ch('[') && cursor.input.get(cursor.ix) is Some(mark) else {
    return None
  }
  let checked = match mark {
    'x' | 'X' => true
    c if c.is_ascii_whitespace_no_nl() => false
    _ => return None
  }
  cursor.ix += 1
  guard cursor.scan_ch(']') else { return None }
  if cursor.input.get(cursor.ix) is Some(c) && !c.is_ascii_whitespace() {
    return None
  }
  self.restore(cursor)
  Some(checked)
}

///|
fn LineStart::offset(self : LineStart) -> Int32 {
  self.ix
}

///|
fn LineStart::remaining_space(self : LineStart) -> Int32 {
  self.spaces_remaining
}

///|
/// Returns number of containers scanned.
fn LineStart::scan_containers(
  self : LineStart,
  tree : Tree[Item],
  options : Options,
) -> Int32 {
  let mut i = 0
  for node_ix in tree.spine {
    let body = tree.nodes[node_ix].item.body
    match body {
      BlockQuote(_) => {
        let save = self.clone()
        ignore(self.scan_space(3))
        if !self.scan_blockquote_marker() {
          self.restore(save)
          break
        }
      }
      ListItem(indent) | DefinitionListDefinition(indent) => {
        let save = self.clone()
        if !self.scan_space(indent) && !self.is_at_eol() {
          self.restore(save)
          break
        }
      }
      FootnoteDefinition(_) if options.options_has_gfm_footnotes() => {
        let save = self.clone()
        if !self.scan_space(4) && !self.is_at_eol() {
          self.restore(save)
          break
        }
      }
      _ => ()
    }
    i += 1
  }
  i
}
