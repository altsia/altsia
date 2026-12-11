//! ATX headings, footnotes, reference definitions, and paragraph-interrupt
//! checks.

///|
/// Parse an ATX heading.
/// Returns index of start of next line.
fn FirstPass::parse_atx_heading(
  self : FirstPass,
  start : Int32,
  atx_level : HeadingLevel,
) -> Int32 {
  let mut ix = start
  let heading_ix = self.tree.append(Item::{
    start,
    end: 0,
    body: Heading(atx_level, None),
  })
  ix += atx_level.to_int()
  // next char is space or eol (guaranteed by scan_atx_heading)
  let input = self.text
  if scan_eol(input.exact_view(start=ix)) is Some(eol_len) {
    self.tree.nodes[heading_ix].item.end = ix + eol_len
    return ix + eol_len
  }
  // skip leading spaces
  let skip_spaces = scan_whitespace_no_nl(input.exact_view(start=ix))
  ix += skip_spaces

  // now handle the header text
  let header_start = ix
  ignore(self.tree.push()) // so that we can set the endpoint later

  // trim the trailing attribute block before parsing the entire line
  let (end, content_end, attrs) = if self.options.contains(
      enable_heading_attributes(),
    ) {
    // the start of the next line is the end of the header
    let header_end = header_start +
      scan_nextline(input.exact_view(start=header_start))
    let (content_end, attrs) = self.extract_and_parse_heading_attribute_block(
      header_start, header_end,
    )
    ignore(self.parse_line(ix, Some(content_end), Disabled))
    (header_end, content_end, attrs)
  } else {
    let (line_ix, line_brk) = self.parse_line(ix, None, Disabled)
    ix = line_ix
    // Backslash at end is actually hard line break
    if line_brk is Some(brk_item) {
      if brk_item.body is HardBreak(true) {
        self.tree.append_text(brk_item.start, brk_item.end)
      }
    }
    (ix, ix, None)
  }
  self.tree.nodes[heading_ix].item.end = end

  // remove trailing matter from header text
  let mut empty_text_node = false
  if self.tree.cur() is Some(cur_ix) {
    // remove closing of the ATX heading
    let header_text = input.exact_view(start=header_start, end=content_end)
    let mut limit = header_text.length() -
      scan_rev_while(header_text, c => c == ' ' || c == '\r' || c == '\n')
    let closer = limit -
      scan_rev_while(header_text.exact_view(end=limit), c => c == '#')
    if closer == 0 {
      limit = closer
    } else {
      let spaces = scan_rev_while(header_text.exact_view(start=0, end=closer), b => {
        b == ' '
      })
      if spaces > 0 {
        limit = closer - spaces
      }
    }
    // if text is only spaces, then remove them
    self.tree.nodes[cur_ix].item.end = limit + header_start

    // limit = 0 when text is empty after removing spaces
    if limit == 0 {
      empty_text_node = true
    }
  }

  if empty_text_node {
    ignore(self.tree.remove_node())
  } else {
    ignore(self.tree.pop())
  }
  self.tree.nodes[heading_ix].item.body = Heading(atx_level, attrs)

  end
}

///|
/// Returns the number of UTF-16 code units scanned on success.
fn FirstPass::parse_footnote(self : FirstPass, start : Int32) -> Int32? {
  let input = self.text.exact_view(start~)
  guard input.has_prefix("[^".exact_view()) else { return None }
  let (i, label) = if self.options.options_has_gfm_footnotes() {
    // GitHub doesn't allow footnote definition labels to contain line breaks.
    guard scan_link_label_rest(
        self.text,
        start + 2,
        None,
        self.tree.is_in_table(),
      )
      is Some((n, label)) else {
      return None
    }
    (n, label)
  } else {
    guard self.parse_refdef_label(start + 2) is Some((n, label)) else {
      return None
    }
    (n, label)
  }
  let mut i = i
  guard !(self.options.options_has_gfm_footnotes() && label.contains("\n")) else {
    // GitHub doesn't allow footnote definition labels to contain line breaks,
    // even if they're escaped.
    return None
  }
  i += 2
  guard input.length() > i && input.unsafe_get(i) == ':' else { return None }
  i += 1
  self.finish_list(start)
  if self.tree.peek_up() is Some(node_ix) {
    let is_footnote = self.tree.nodes[node_ix].item.body
      is FootnoteDefinition(_)
    if is_footnote {
      // finish previous footnote if it's still open
      self.pop(start)
    }
  }
  if self.options.options_has_gfm_footnotes() {
    i += scan_whitespace_no_nl(input.exact_view(start=i))
  }
  self.allocs.footdefs.insert(label)
  ignore(
    self.tree.append(Item::{
      start,
      end: 0, // will get set later
      body: FootnoteDefinition(label),
    }),
  )
  ignore(self.tree.push())
  Some(i)
}

///|
/// Tries to parse a reference label, which can be interrupted by new blocks.
fn FirstPass::parse_refdef_label(
  self : FirstPass,
  start : Int32,
) -> (Int32, String)? {
  scan_link_label_rest(
    self.text,
    start,
    Some((input : StringView) => {
      let line_start = LineStart::new(input)
      let tree_position = line_start.scan_containers(self.tree, self.options)
      let current_container = tree_position == self.tree.spine_len()
      guard !line_start.scan_space(4) else { return Some(line_start.offset()) }
      let offset = line_start.offset()
      let suffix = input.exact_view(start=offset)
      let interrupt = self.scan_paragraph_interrupt(
        suffix, current_container, tree_position,
      )
      guard !interrupt else { None }
      Some(offset)
    }),
    self.tree.is_in_table(),
  )
}

///|
/// Returns the consumed UTF-16 length, label and definition on success.
fn FirstPass::parse_refdef_total(
  self : FirstPass,
  start : Int32,
) -> (Int32, String, LinkDef)? {
  let input = self.text.exact_view(start~)
  guard input.length() > 0 && input.unsafe_get(0) == '[' else { return None }
  guard self.parse_refdef_label(start + 1) is Some((i, label)) else {
    return None
  }
  let mut i = i
  i += 1
  guard input.length() > i && input.unsafe_get(i) == ':' else { return None }
  i += 1
  guard self.scan_refdef(start + i) is Some((consumed, link_def)) else {
    return None
  }
  Some((consumed + i, label, link_def))
}

///|
/// Returns the ending offset and number of newlines.
fn FirstPass::scan_refdef_space(
  self : FirstPass,
  input : StringView,
  i : Int32,
) -> (Int32, Int32)? {
  let mut i = i
  let mut newlines = 0
  while true {
    let whitespaces = scan_whitespace_no_nl(input.exact_view(start=i))
    i += whitespaces
    guard scan_eol(input.exact_view(start=i)) is Some(eol_len) else { break }
    i += eol_len
    newlines += 1
    guard newlines <= 1 else { return None }
    let line_start = LineStart::new(input.exact_view(start=i))
    let tree_position = line_start.scan_containers(self.tree, self.options)
    let current_container = tree_position == self.tree.spine_len()
    if !line_start.scan_space(4) {
      let suffix = input.exact_view(start=i + line_start.offset())
      let interrupt = self.scan_paragraph_interrupt(
        suffix, current_container, tree_position,
      )
      guard !interrupt else { return None }
    }
    i += line_start.offset()
  }
  Some((i, newlines))
}

///|
/// Returns the consumed UTF-16 length and normalized title.
fn FirstPass::scan_refdef_title(
  self : FirstPass,
  text : StringView,
) -> (Int32, String)? {
  guard text.length() > 0 else { return None }
  let c = text.unsafe_get(0)
  let closing_delim : UInt16 = if c == '\'' {
    '\''
  } else if c == '"' {
    '"'
  } else if c == '(' {
    ')'
  } else {
    return None
  }
  let mut consumed = 1
  let mut linestart = 1

  let linebuf = StringBuilder()

  while consumed < text.length() {
    let c = text.unsafe_get(consumed)
    guard !(closing_delim == ')' && c == '(') else { return None }
    if c == '\n' || c == '\r' {
      write_range(linebuf, text, linestart, consumed)
      linebuf.write_char('\n') // normalize line breaks
      consumed += 1
      if c == '\r' &&
        consumed < text.length() &&
        text.unsafe_get(consumed) == '\n' {
        consumed += 1
      }
      let line_start = LineStart::new(text.exact_view(start=consumed))
      let tree_position = line_start.scan_containers(self.tree, self.options)
      let current_container = tree_position == self.tree.spine_len()
      if !line_start.scan_space(4) {
        let suffix = text.exact_view(start=consumed + line_start.offset())
        let interrupt = self.scan_paragraph_interrupt(
          suffix, current_container, tree_position,
        )
        guard !interrupt else { return None }
      }
      line_start.scan_all_space()
      consumed += line_start.offset()
      linestart = consumed
      guard scan_blank_line(text.exact_view(start=consumed)) is None else {
        // blank line - not allowed
        return None
      }
    } else if c == '\\' {
      consumed += 1
      if consumed < text.length() {
        let next = text.unsafe_get(consumed)
        if next != '\r' && next != '\n' {
          consumed += 1
        }
      }
    } else if c == closing_delim {
      write_range(linebuf, text, linestart, consumed)
      return Some((consumed + 1, linebuf.to_string()))
    } else {
      consumed += 1
    }
  }
  None
}

///|
/// Returns the consumed UTF-16 length and definition.
/// Assumes the label of the reference including colon has already been scanned.
fn FirstPass::scan_refdef(self : FirstPass, start : Int32) -> (Int32, LinkDef)? {
  let input = self.text.exact_view(start=0)

  // whitespace between label and url (including up to one newline)
  guard self.scan_refdef_space(input, start) is Some((i, _newlines)) else {
    return None
  }
  let mut i = i

  // scan link dest
  guard scan_link_dest(self.text, i, 32)
    is Some((dest_length, dest_start, dest_end)) else {
    return None
  }
  guard dest_length != 0 else { return None }
  let dest = unescape(self.text, dest_start, dest_end, self.tree.is_in_table())
  i += dest_length

  // no title
  let backup = (i - start, LinkDef::{ dest, title: "", })

  // scan whitespace between dest and label
  guard self.scan_refdef_space(input, i) is Some((new_i, newlines)) else {
    return Some(backup)
  }
  let newlines = if i == self.text.length() { newlines + 1 } else { newlines }
  guard !(new_i == i && newlines == 0) else { return None }
  guard newlines <= 1 else { return Some(backup) }
  let mut i = new_i

  // scan title
  if self.scan_refdef_title(input.exact_view(start=i))
    is Some((title_length, title_cow)) {
    i += title_length
    if scan_blank_line(input.exact_view(start=i)) is Some(_) {
      let title = unescape(
        title_cow[:],
        0,
        title_cow.length(),
        self.tree.is_in_table(),
      )
      return Some((i - start, { dest, title, }))
    }
  }
  guard newlines <= 0 else { Some(backup) }
  None
}

///|
/// Checks whether we should break a paragraph on the given input.
fn FirstPass::scan_paragraph_interrupt(
  self : FirstPass,
  input : StringView,
  current_container : Bool,
  tree_position : Int32,
) -> Bool {
  guard !scan_paragraph_interrupt_no_table(
    input,
    current_container,
    self.options.contains(enable_footnotes()),
    self.options.contains(enable_definition_list()),
    self.tree,
    tree_position,
  ) else {
    return true
  }
  // Tables with a `|` on the header row are allowed to interrupt paragraphs.
  let not_table = !self.options.contains(enable_tables()) ||
    input.length() <= 0 ||
    input.unsafe_get(0) != '|'
  guard !not_table else { return false }

  // Checking if something's a valid table or not requires looking at two lines.
  let mut pipes = 0
  let mut next_line_ix = 0
  let mut bsesc = false
  let mut last_pipe_ix = 0
  for i in 0..<input.length() {
    let unit = input.unsafe_get(i)
    if unit == '\\' {
      bsesc = true
      continue
    }
    if unit == '|' && !bsesc {
      pipes += 1
      last_pipe_ix = i
    }
    if unit == '\r' || unit == '\n' {
      next_line_ix = i + scan_eol(input.exact_view(start=i)).unwrap()
      break
    }
    bsesc = false
  }

  // scan_eol can't return 0, so this can't be zero
  guard next_line_ix != 0 else { return false }

  let line_start = LineStart::new(input.exact_view(start=next_line_ix))
  guard line_start.scan_containers(self.tree, self.options) ==
    self.tree.spine_len() else {
    return false
  }
  let table_head_ix = next_line_ix + line_start.offset()
  let (separator_len, alignment) = scan_table_head(
    input.exact_view(start=table_head_ix),
  )

  guard separator_len != 0 else { return false }

  let header_count = count_header_cols(input, pipes, 0, last_pipe_ix)

  alignment.length() == header_count
}

///|
/// Extracts and parses a heading attribute block if exists.
fn FirstPass::extract_and_parse_heading_attribute_block(
  self : FirstPass,
  header_start : Int32,
  header_end : Int32,
) -> (Int32, HeadingAttributes?) {
  guard self.options.contains(enable_heading_attributes()) else {
    return (header_end, None)
  }

  // extract the trailing attribute block
  let header_text = self.text.exact_view(start=header_start, end=header_end)
  let (content_len, attr_block_range_rel) = extract_attribute_block_content_from_header_text(
    header_text,
  )
  let content_end = header_start + content_len
  let attrs = attr_block_range_rel.bind(range => {
    let (r_start, r_end) = range
    parse_inside_attribute_block(
      header_text.exact_view(start=r_start, end=r_end),
    )
  })
  (content_end, attrs)
}

///|
/// Checks whether we should break a paragraph on the given input.
fn scan_paragraph_interrupt_no_table(
  input : StringView,
  current_container : Bool,
  has_footnote : Bool,
  definition_list : Bool,
  tree : Tree[Item],
  tree_position : Int32,
) -> Bool {
  guard scan_eol(input) is None else { return true }
  guard scan_hrule(input) is Err(_) else { return true }
  guard scan_atx_heading(input) is None else { return true }
  guard scan_code_fence(input) is None else { return true }
  guard scan_blockquote_start(input) is None else { return true }
  let list_interrupt = scan_listitem(input).map_or(false, marker => {
    let (ix, delim, index, _) = marker
    !current_container ||
    tree.is_in_table() ||
    (
      (delim == '*' || delim == '-' || delim == '+' || index == 1) &&
      scan_blank_line(input.exact_view(start=ix)) is None
    )
  })
  guard !list_interrupt else { return true }
  let html_interrupt = input.length() > 0 &&
    input.unsafe_get(0) == '<' &&
    (
      get_html_end_tag(input.exact_view(start=1)) is Some(_) ||
      starts_html_block_type_6(input.exact_view(start=1))
    )
  guard !html_interrupt else { return true }
  let deflist_current = current_container &&
    tree
    .peek_up()
    .map_or(false, cur => {
      tree.nodes[cur].item.body
      is (Paragraph | TightParagraph | MaybeDefinitionListTitle)
    })
  let deflist_spine_item = tree.spine.get(tree_position) is Some(ix) &&
    tree.nodes[ix].item.body is DefinitionListDefinition(_)
  let deflist_interrupt = definition_list &&
    (deflist_current || deflist_spine_item) &&
    input.length() > 0 &&
    input.unsafe_get(0) == ':'
  guard !deflist_interrupt else { return true }
  let has_foot_prefix = has_footnote && input.has_prefix("[^".exact_view())
  let foot_label_ok = if has_foot_prefix {
    scan_link_label_rest(input, 2, None, tree.is_in_table()).map_or(false, label => {
      let (len, _) = label
      input.length() > 2 + len && input.unsafe_get(2 + len) == ':'
    })
  } else {
    false
  }
  guard !foot_label_ok else { return true }
  false
}

///|
/// Assumes `tag_text` is preceded by `<`.
fn get_html_end_tag(tag_text : StringView) -> String? {
  let begin_tags = ["pre", "style", "script", "textarea"]
  let end_tags = ["</pre>", "</style>", "</script>", "</textarea>"]
  for idx in 0..<begin_tags.length() {
    let beg_tag = begin_tags[idx]
    let tag_len = beg_tag.length()

    guard matches_ascii_tag(tag_text, 0, beg_tag[:]) else { continue }

    // Must either be the end of the line...
    guard tag_text.length() != tag_len else { return Some(end_tags[idx]) }

    // ...or be followed by whitespace, newline, or '>'.
    let s = tag_text.unsafe_get(tag_len)
    guard !(s.is_ascii_whitespace() || s == '>') else {
      return Some(end_tags[idx])
    }
  }

  let st_begin_tags = ["!--", "?", "![CDATA["]
  let st_end_tags = ["-->", "?>", "]]>"]
  for idx in 0..<st_begin_tags.length() {
    guard !tag_text.has_prefix(st_begin_tags[idx].exact_view()) else {
      return Some(st_end_tags[idx])
    }
  }

  let is_decl = tag_text.length() > 1 &&
    tag_text.unsafe_get(0) == '!' &&
    tag_text.unsafe_get(1).is_ascii_alphabetic()
  guard !is_decl else { Some(">") }
  None
}

///|
fn surgerize_tight_list(tree : Tree[Item], list_ix : Int32) -> Unit {
  let mut list_item = tree.nodes[list_ix].child
  while true {
    guard list_item is Some(listitem_ix) else { break }
    let mut node_ix = tree.nodes[listitem_ix].child
    while true {
      guard node_ix is Some(node) else { break }
      if tree.nodes[node].item.body is Paragraph {
        tree.nodes[node].item.body = TightParagraph
      }
      node_ix = tree.nodes[node].next
    }
    list_item = tree.nodes[listitem_ix].next
  }
}

///|
fn fixup_end_of_definition_list(tree : Tree[Item], list_ix : Int32) -> Unit {
  let mut list_item = tree.nodes[list_ix].child
  let mut previous_list_item : Int32? = None
  while true {
    guard list_item is Some(listitem_ix) else { break }
    match tree.nodes[listitem_ix].item.body {
      DefinitionListTitle | DefinitionListDefinition(_) => {
        previous_list_item = Some(listitem_ix)
        list_item = tree.nodes[listitem_ix].next
      }
      MaybeDefinitionListTitle => {
        tree.nodes[listitem_ix].item.body = Paragraph
        break
      }
      _ => break
    }
  }
  if previous_list_item is Some(prev) {
    tree.truncate_to_parent(prev)
  }
}
