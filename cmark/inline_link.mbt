//! Inline resolution pass 2: link and wikilink scanning, math and code
//! spans, and reference lookup.

///|
priv enum InlineLinkScan {
  Complete(Int32, LinkData)
  Incomplete
  NoLink
}

///|
fn Parser::scan_inline_link(
  self : Parser,
  text : StringView,
  start : Int32,
  node : Int32?,
) -> InlineLinkScan {
  guard text.get(start) == Some('(') else { return NoLink }
  let dest = self.skip_separator(text, start + 1)
  let (length, from, to) = match
    scan_link_dest(text, dest, LINK_MAX_NESTED_PARENS) {
    Destination(length, from, to) => (length, from, to)
    Incomplete => return Incomplete
    Invalid => return NoLink
  }
  let ix = self.skip_separator(text, dest + length)
  let (close, title) = match self.scan_link_title(text, ix, node) {
    Some((n, title)) => (self.skip_separator(text, ix + n), title)
    None if text.get(ix) is Some('(' | '\'' | '"') => return Incomplete
    None => (ix, "")
  }
  guard text.get(close) == Some(')') else {
    return if close == text.length() { Incomplete } else { NoLink }
  }
  let dest_url = unescape(self.text, from, to, self.tree.is_in_table())
  Complete(close + 1, { link_type: Inline, dest_url, title, id: "", })
}

///|
fn Parser::skip_separator(
  self : Parser,
  text : StringView,
  start : Int32,
) -> Int32 {
  let ix = start + scan_whitespace_no_nl(text.exact_view(start~))
  guard scan_eol(text.exact_view(start=ix)) is Some(length) else { return ix }
  let next = ix + length
  let content = next +
    skip_container_prefixes(self.tree, text.exact_view(start=next))
  content + scan_whitespace_no_nl(text.exact_view(start=content))
}

///|
fn Parser::scan_link_title(
  self : Parser,
  text : StringView,
  start_ix : Int32,
  node : Int32?,
) -> (Int32, String)? {
  let close : UInt16 = match text.get(start_ix) {
    Some('(') => ')'
    Some('\'' | '"' as quote) => quote
    _ => return None
  }
  let title = StringBuilder()
  let mut mark = start_ix + 1
  let mut i = mark
  while i < text.length() {
    let c = text.unsafe_get(i)
    if c == close {
      write_range(title, text, mark, i)
      return Some((i - start_ix + 1, title.to_string()))
    }
    guard !(close == ')' && c == '(') else { return None }
    if c is ('\n' | '\r') &&
      scan_nodes_to_ix(self.tree, node, i + 1) is Some(node_ix) &&
      self.tree.nodes[node_ix].item.start > i {
      write_range(title, text, mark, i)
      title.write_char('\n')
      i = self.tree.nodes[node_ix].item.start
      mark = i
      continue
    }
    if c == '\\' {
      if self.tree.is_in_table() &&
        text.get(i + 1) == Some('\\') &&
        text.get(i + 2) == Some('|') {
        write_range(title, text, mark, i)
        i += 2
        mark = i
      }
      if text.get(i + 1) is Some(next) && is_ascii_punctuation(next.to_int()) {
        write_range(title, text, mark, i)
        i += 1
        mark = i
      }
    }
    i += 1
  }
  None
}

///|
fn Tree::second_dollar(self : Tree[Item], ix : Int32) -> Int32? {
  guard self.nodes[ix].next is Some(next) &&
    self.nodes[next].item.body is MaybeMath(_) else {
    return None
  }
  Some(next)
}

///|
fn Parser::make_math_span(self : Parser, open : Int32, close : Int32) -> Unit {
  if self.tree.second_dollar(open) is Some(second) &&
    second != close &&
    self.tree.second_dollar(close) is Some(last) {
    self.tree.nodes[open].item.end += 1
    self.tree.nodes[last].item.start -= 1
    self.finish_math_span(open, last, true)
  } else if self.tree.nodes[open].item.end == self.tree.nodes[close].item.start {
    self.tree.nodes[open].item.body = Text
  } else {
    self.finish_math_span(open, close, false)
  }
}

///|
priv enum SpanKind {
  MathSpan
  CodeSpan
}

///|
fn Parser::span_content(
  self : Parser,
  open : Int32,
  close : Int32,
  kind : SpanKind,
) -> String {
  let text = self.text.exact_view(
    start=self.tree.nodes[open].item.end,
    end=self.tree.nodes[close].item.start,
  )
  let buf = StringBuilder()
  let mut mark = 0
  let mut ix = 0
  while ix < text.length() {
    match text.unsafe_get(ix) {
      '\r' | '\n' => {
        match kind {
          MathSpan => write_range(buf, text, mark, ix + 1)
          CodeSpan => {
            write_range(buf, text, mark, ix)
            buf.write_char(' ')
          }
        }
        ix += 1
        ix += skip_container_prefixes(self.tree, text.exact_view(start=ix))
      }
      '\\' if kind is CodeSpan &&
        text.get(ix + 1) == Some('|') &&
        self.tree.is_in_table() => {
        write_range(buf, text, mark, ix)
        buf.write_char('|')
        ix += 2
      }
      _ => {
        ix += 1
        continue
      }
    }
    mark = ix
  }
  guard mark > 0 else { return text.to_owned() }
  write_range(buf, text, mark, ix)
  buf.to_string()
}

///|
fn Parser::finish_math_span(
  self : Parser,
  open : Int32,
  close : Int32,
  is_display : Bool,
) -> Unit {
  let node = self.tree.nodes[open]
  node.item.body = Math(self.span_content(open, close, MathSpan), is_display)
  node.item.end = self.tree.nodes[close].item.end
  node.next = self.tree.nodes[close].next
}

///|
fn Parser::make_code_span(
  self : Parser,
  open : Int32,
  close : Int32,
  preceding_backslash : Bool,
) -> Unit {
  let content = self.span_content(open, close, CodeSpan)
  let code = if content.has_prefix(" ") &&
    content.has_suffix(" ") &&
    !content.trim(chars=" ").is_empty() {
    content.exact_view(start=1, end=content.length() - 1).to_owned()
  } else {
    content
  }
  let node = self.tree.nodes[open]
  let tail = self.tree.nodes[close]
  if preceding_backslash {
    node.item.body = Text
    node.item.end = node.item.start + 1
    node.next = Some(close)
    tail.item.body = Code(code)
    tail.item.start = node.item.end
  } else {
    node.item.body = Code(code)
    node.item.end = tail.item.end
    node.next = tail.next
  }
}

///|
fn Parser::scan_inline_html(
  self : Parser,
  text : StringView,
  ix : Int32,
) -> (ItemBody, Int32)? {
  match text.get(ix) {
    None => None
    Some('!') =>
      scan_inline_html_comment(text, ix + 1, self.html_scan_guard).map(n => {
        (InlineHtml, n)
      })
    Some('?') =>
      scan_inline_html_processing(text, ix + 1, self.html_scan_guard).map(n => {
        (InlineHtml, n)
      })
    Some(_) => {
      let start = ix - 1
      guard scan_html_block_inner(
          text.exact_view(start~),
          Some((tail : StringView) => skip_container_prefixes(self.tree, tail)),
        )
        is Some((span, length)) else {
        return None
      }
      let body : ItemBody = if span.is_empty() {
        InlineHtml
      } else {
        OwnedInlineHtml(span)
      }
      Some((body, start + length))
    }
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
  let { dest: dest_url, title, } = def
  self.link_ref_expansion_limit = (0).max(
    self.link_ref_expansion_limit - dest_url.length() - title.length(),
  )
  Some({ link_type, dest_url, title, id, })
}

///|
fn skip_container_prefixes(tree : Tree[Item], text : StringView) -> Int32 {
  let line_start = LineStart::new(text)
  ignore(line_start.scan_containers(tree))
  line_start.offset()
}

///|
fn Parser::handle_wikilink(
  self : Parser,
  block_text : StringView,
  cur_ix : Int32,
  prev : Int32?,
) -> Int32? {
  let tree = self.tree
  guard tree.nodes[cur_ix].next is Some(next_ix) &&
    self.wikilink_stack.pop() is Some(tos) &&
    !(tos.ty is Disabled) else {
    return None
  }
  let open = tree.nodes[tos.node]
  guard open.next is Some(second) && tree.nodes[second].next is Some(body) else {
    return None
  }
  let start = tree.nodes[body].item.start
  let end = tree.nodes[cur_ix].item.start
  guard end > start else { return None }
  let pipe = scan_wikilink_pipe(block_text, start, end - start)
  let name_end = pipe.map_or(end, pair => pair.1)
  guard name_end > start else { return None }
  let child = match pipe {
    None => tree.create_node({ start, end, body: Text, })
    Some((rest, _)) if rest >= end =>
      tree.create_node({ start: rest, end: rest, body: Text, })
    Some((rest, _)) => {
      guard scan_nodes_to_ix(tree, Some(body), rest) is Some(ix) else {
        return None
      }
      tree.nodes[ix].item.start = rest
      ix
    }
  }
  let link : LinkData = {
    link_type: WikiLink(pipe is Some(_)),
    dest_url: block_text.exact_view(start~, end=name_end).to_owned(),
    title: "",
    id: "",
  }
  if prev is Some(prev_ix) {
    tree.nodes[prev_ix].next = None
  }
  open.item.body = if tos.ty is Image { Image(link) } else { Link(link) }
  open.child = Some(child)
  open.next = tree.nodes[next_ix].next
  open.item.end = end + 2
  self.disable_all_links()
  Some(tos.node)
}
