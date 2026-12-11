//! Inline resolution pass 2: link and wikilink scanning, math and code
//! spans, and reference lookup.

///|
/// Returns next UTF-16 offset, url and title.
fn Parser::scan_inline_link(
  self : Parser,
  underlying : StringView,
  ix : Int32,
  node : Int32?,
) -> (Int32, String, String)? {
  let mut ix = ix
  guard underlying.length() > ix && underlying.unsafe_get(ix) == '(' else {
    return None
  }
  ix += 1

  let sep1 = self.scan_separator(underlying, ix)
  ix += sep1

  guard scan_link_dest(underlying, ix, LINK_MAX_NESTED_PARENS)
    is Some((dest_length, dest_start, dest_end)) else {
    return None
  }
  let dest = unescape(self.text, dest_start, dest_end, self.tree.is_in_table())
  ix += dest_length

  ix += self.scan_separator(underlying, ix)
  let title = if self.scan_link_title(underlying, ix, node) is Some((n, title)) {
    ix += n
    ix += self.scan_separator(underlying, ix)
    title
  } else {
    ""
  }
  guard underlying.length() > ix && underlying.unsafe_get(ix) == ')' else {
    return None
  }
  ix += 1
  Some((ix, dest, title))
}

///|
/// Scans whitespace (including a possible line break + container prefixes).
fn Parser::scan_separator(
  self : Parser,
  underlying : StringView,
  ix0 : Int32,
) -> Int32 {
  let start = ix0
  let mut i = ix0
  i += scan_while(underlying.exact_view(start=i), c => {
    c.is_ascii_whitespace_no_nl()
  })
  if scan_eol(underlying.exact_view(start=i)) is Some(bl) {
    i += bl
    i += skip_container_prefixes(
      self.tree,
      underlying.exact_view(start=i),
      self.options,
    )
  }
  i += scan_while(underlying.exact_view(start=i), c => {
    c.is_ascii_whitespace_no_nl()
  })
  i - start
}

///|
fn Parser::scan_link_title(
  self : Parser,
  text : StringView,
  start_ix : Int32,
  node : Int32?,
) -> (Int32, String)? {
  guard text.length() > start_ix else { return None }
  let open = text.unsafe_get(start_ix)
  guard open == '\'' || open == '"' || open == '(' else { return None }
  let close : UInt16 = if open == '(' { ')' } else { open }

  let title = StringBuilder()
  let mut mark = start_ix + 1
  let mut i = start_ix + 1

  while i < text.length() {
    let c = text.unsafe_get(i)

    if c == close {
      write_range(title, text, mark, i)
      return Some((i - start_ix + 1, title.to_string()))
    }
    guard c != open else { return None }

    if c == '\n' || c == '\r' {
      if scan_nodes_to_ix(self.tree, node, i + 1) is Some(node_ix) &&
        self.tree.nodes[node_ix].item.start > i {
        write_range(title, text, mark, i)
        title.write_char('\n')
        i = self.tree.nodes[node_ix].item.start
        mark = i
        continue
      }
    }
    let is_table_pipe_escape = self.tree.is_in_table() &&
      c == '\\' &&
      i + 2 < text.length() &&
      text.unsafe_get(i + 1) == '\\' &&
      text.unsafe_get(i + 2) == '|'
    if is_table_pipe_escape {
      // this runs if there are an even number of pipes in a table
      write_range(title, text, mark, i)
      i += 2
      mark = i
    }
    let is_backslash_escape = c == '\\' &&
      i + 1 < text.length() &&
      is_ascii_punctuation(text.unsafe_get(i + 1).to_int())
    if is_backslash_escape {
      write_range(title, text, mark, i)
      i += 1
      mark = i
    }

    i += 1
  }

  None
}

///|
fn Parser::make_math_span(self : Parser, open : Int32, close : Int32) -> Unit {
  let mut close = close
  let start_is_display = self.tree.nodes[open].next.map_or(false, next_ix => {
    next_ix != close && self.tree.nodes[next_ix].item.body is MaybeMath(_)
  })
  let end_is_display = self.tree.nodes[close].next.map_or(false, next_ix => {
    self.tree.nodes[next_ix].item.body is MaybeMath(_)
  })
  let is_display = start_is_display && end_is_display
  if is_display {
    // This unwrap() can't panic, because if the next variable were None, end_is_display would be None
    let next = self.tree.nodes[close].next.unwrap()
    close = next
    self.tree.nodes[open].item.end += 1
    self.tree.nodes[close].item.start -= 1
  } else if self.tree.nodes[open].item.end == self.tree.nodes[close].item.start {
    // inline math spans cannot be empty
    self.tree.nodes[open].item.body = Text
    return
  }
  self.finish_math_span(open, close, is_display)
}

///|
fn Parser::finish_math_span(
  self : Parser,
  open : Int32,
  close : Int32,
  is_display : Bool,
) -> Unit {
  let span_start = self.tree.nodes[open].item.end
  let span_end = self.tree.nodes[close].item.start

  let spanned_text = self.text.exact_view(start=span_start, end=span_end)
  let buf2 : StringBuilder = StringBuilder()
  let mut has_buf = false

  let mut start_ix = 0
  let mut ix = 0
  while ix < spanned_text.length() {
    let c = spanned_text.unsafe_get(ix)
    if c == '\r' || c == '\n' {
      ix += 1
      if !has_buf {
        has_buf = true
      }
      buf2.write_stringview(spanned_text.exact_view(start=start_ix, end=ix))
      ix += skip_container_prefixes(
        self.tree,
        spanned_text.exact_view(start=ix),
        self.options,
      )
      start_ix = ix
    } else {
      let is_escaped_pipe = c == '\\' &&
        spanned_text.length() > ix + 1 &&
        spanned_text.unsafe_get(ix + 1) == '|' &&
        self.tree.is_in_table()
      if is_escaped_pipe {
        if !has_buf {
          has_buf = true
        }
        buf2.write_stringview(spanned_text.exact_view(start=start_ix, end=ix))
        buf2.write_string("|")
        ix += 2
        start_ix = ix
      } else {
        ix += 1
      }
    }
  }

  let formula = if has_buf {
    buf2.write_stringview(spanned_text.exact_view(start=start_ix))
    buf2.to_string()
  } else {
    spanned_text.to_owned()
  }

  self.tree.nodes[open].item.body = Math(formula, is_display)
  self.tree.nodes[open].item.end = self.tree.nodes[close].item.end
  self.tree.nodes[open].next = self.tree.nodes[close].next
}

///|
/// Make a code span.
fn Parser::make_code_span(
  self : Parser,
  open : Int32,
  close : Int32,
  preceding_backslash : Bool,
) -> Unit {
  let span_start = self.tree.nodes[open].item.end
  let span_end = self.tree.nodes[close].item.start
  let buf = StringBuilder()
  let mut has_buf = false

  let spanned_text = self.text.exact_view(start=span_start, end=span_end)
  let mut start_ix = 0
  let mut ix = 0
  while ix < spanned_text.length() {
    let c = spanned_text.unsafe_get(ix)
    if c == '\r' || c == '\n' {
      if !has_buf {
        has_buf = true
      }
      buf.write_stringview(spanned_text.exact_view(start=start_ix, end=ix))
      buf.write_string(" ")
      ix += 1
      ix += skip_container_prefixes(
        self.tree,
        spanned_text.exact_view(start=ix),
        self.options,
      )
      start_ix = ix
    } else {
      let is_escaped_pipe = c == '\\' &&
        spanned_text.length() > ix + 1 &&
        spanned_text.unsafe_get(ix + 1) == '|' &&
        self.tree.is_in_table()
      if is_escaped_pipe {
        if !has_buf {
          has_buf = true
        }
        buf.write_stringview(spanned_text.exact_view(start=start_ix, end=ix))
        buf.write_string("|")
        ix += 2
        start_ix = ix
      } else {
        ix += 1
      }
    }
  }

  let content = if has_buf {
    buf.write_stringview(spanned_text.exact_view(start=start_ix))
    buf.to_string()
  } else {
    spanned_text.to_owned()
  }
  let code = if content.has_prefix(" ") &&
    content.has_suffix(" ") &&
    !content.trim(chars=" ").is_empty() {
    content.exact_view(start=1, end=content.length() - 1).to_owned()
  } else {
    content
  }

  if preceding_backslash {
    self.tree.nodes[open].item.body = Text
    self.tree.nodes[open].item.end = self.tree.nodes[open].item.start + 1
    self.tree.nodes[open].next = Some(close)
    self.tree.nodes[close].item.body = Code(code)
    self.tree.nodes[close].item.start = self.tree.nodes[open].item.start + 1
  } else {
    self.tree.nodes[open].item.body = Code(code)
    self.tree.nodes[open].item.end = self.tree.nodes[close].item.end
    self.tree.nodes[open].next = self.tree.nodes[close].next
  }
}

///|
/// An empty span tells the caller to reuse the original source range.
fn Parser::scan_inline_html(
  self : Parser,
  text : StringView,
  ix : Int32,
) -> (String, Int32)? {
  guard text.length() > ix else { return None }
  let c = text.unsafe_get(ix)
  if c == '!' {
    scan_inline_html_comment(text, ix + 1, self.html_scan_guard).map(n => {
      ("", n)
    })
  } else if c == '?' {
    scan_inline_html_processing(text, ix + 1, self.html_scan_guard).map(n => {
      ("", n)
    })
  } else {
    scan_html_block_inner(
      // Subtract 1 to include the < character
      text.exact_view(start=ix - 1),
      Some((text : StringView) => {
        skip_container_prefixes(self.tree, text, self.options)
      }),
    ).map(result => {
      let (span, i) = result
      (span, i + ix - 1)
    })
  }
}

///|
fn Parser::disable_all_links(self : Parser) -> Unit {
  self.link_stack.disable_all_links()
  self.wikilink_stack.disable_all_links()
}

///|
fn Parser::resolve_reference(
  self : Parser,
  id : String,
  link_type : LinkType,
) -> LinkData? {
  guard self.link_ref_expansion_limit != 0 &&
    self.allocs.refdefs.get(id) is Some(def) else {
    return None
  }
  let { dest: url, title, } = def

  // Limit expansion from link references.
  self.link_ref_expansion_limit = (0).max(
    self.link_ref_expansion_limit - url.length() - title.length(),
  )

  Some({ link_type, dest_url: url, title, id, })
}

///|
/// Skips forward within a block to a node which spans (ends inclusive) the given
/// index into the source.
fn skip_container_prefixes(
  tree : Tree[Item],
  text : StringView,
  options : Options,
) -> Int32 {
  let line_start = LineStart::new(text)
  ignore(line_start.scan_containers(tree, options))
  line_start.offset()
}

///|
/// Handles a wikilink.
fn Parser::handle_wikilink(
  self : Parser,
  block_text : StringView,
  cur_ix : Int32,
  prev : Int32?,
) -> Int32? {
  guard self.tree.nodes[cur_ix].next is Some(next_ix) else { return None }
  guard self.wikilink_stack.pop() is Some(tos) else { return None }
  guard !(tos.ty is Disabled) else { return None }
  // fetches the beginning of the wikilink body
  let body_node = self.tree.nodes[tos.node].next.bind(a => {
    self.tree.nodes[a].next
  })
  guard body_node is Some(body_node) else { return None }
  let start_ix = self.tree.nodes[body_node].item.start
  let end_ix = self.tree.nodes[cur_ix].item.start
  // bail early in case the link is malformed
  guard end_ix > start_ix else { return None }
  let wikilink = match
    scan_wikilink_pipe(block_text, start_ix, end_ix - start_ix) {
    Some((rest, pipe_pos)) => {
      let wikitext = block_text
        .exact_view(start=start_ix, end=pipe_pos)
        .to_owned()
      // bail early if the wikiname would be empty
      guard !wikitext.is_empty() else { return None }
      // [[WikiName|rest]]
      if rest >= end_ix {
        // Empty display text: the `|` is immediately followed by `]]`.
        let body_node = self.tree.create_node(Item::{
          start: rest,
          end: rest,
          body: Text,
        })
        Some((true, body_node, wikitext))
      } else {
        scan_nodes_to_ix(self.tree, Some(body_node), rest).bind(body_node => {
          // break node so passes can actually format the display text
          self.tree.nodes[body_node].item.start = rest
          Some((true, body_node, wikitext))
        })
      }
    }
    None => {
      let wikitext = block_text
        .exact_view(start=start_ix, end=end_ix)
        .to_owned()
      // bail early if the wikiname would be empty
      guard !wikitext.is_empty() else { return None }
      let body_node = self.tree.create_node(Item::{
        start: start_ix,
        end: end_ix,
        body: Text,
      })
      Some((false, body_node, wikitext))
    }
  }

  if wikilink is Some((has_pothole, body_node, wikiname)) {
    let link : LinkData = {
      link_type: WikiLink(has_pothole),
      dest_url: wikiname,
      title: "",
      id: "",
    }
    if prev is Some(prev_ix) {
      self.tree.nodes[prev_ix].next = None
    }
    self.tree.nodes[tos.node].item.body = if tos.ty is Image {
      Image(link)
    } else {
      Link(link)
    }
    self.tree.nodes[tos.node].child = Some(body_node)
    self.tree.nodes[tos.node].next = self.tree.nodes[next_ix].next
    self.tree.nodes[tos.node].item.end = end_ix + 2
    self.disable_all_links()
    return Some(tos.node)
  }

  None
}
