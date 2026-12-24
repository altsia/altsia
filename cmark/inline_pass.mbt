//! Inline resolution pass 1: HTML, code spans, links, math, and the stacks
//! and link-label scanners they use.

///|
/// Handle inline markup.
fn Parser::handle_inline(self : Parser) -> Unit {
  let block = self.tree.nodes[self.tree.peek_up().unwrap()].item
  let preview = self.preview &&
    (
      block.end == self.text.length() ||
      (
        block.body is (Paragraph | TightParagraph) &&
        block.end + scan_whitespace_no_nl(self.text.exact_view(start=block.end)) ==
        self.text.length()
      )
    ) &&
    block.body
    is (Paragraph
    | TightParagraph
    | Heading(_, _)
    | TableCell
    | DefinitionListTitle)
  ignore(self.handle_inline_pass1(preview~))
  self.handle_decorations_and_hard_break()
  self.handle_emphasis(preview)
}

///|
/// Return the first unresolved math opener for the table row probe.
fn Parser::handle_inline_pass1(
  self : Parser,
  pipes~ : Array[Int32] = [],
  preview~ : Bool = false,
) -> Int32? {
  let mut open_math : Int32? = None
  let mut cur : Int32? = self.tree.cur()
  let mut prev : Int32? = None

  let block_end = self.tree.nodes[self.tree.peek_up().unwrap()].item.end
  let mut pipe = 0
  let mut no_round_close = false
  let mut no_square_close = false

  while cur is Some(cur_ix) {
    let node = self.tree.nodes[cur_ix]
    // Only math may consume candidate cell separators during a row probe.
    while pipe < pipes.length() && pipes[pipe] <= node.item.start {
      self.link_stack.clear()
      self.wikilink_stack.clear()
      self.code_delims.clear()
      pipe += 1
    }
    let cell_end = pipes.get(pipe).unwrap_or(block_end)
    let block_text = self.text.exact_view(start=0, end=cell_end)
    match node.item.body {
      MaybeHtml => {
        node.item.body = Text
        guard node.next is Some(next) else { () }
        let start = self.tree.nodes[next].item.start
        let (body, end) = match scan_autolink(block_text, start) {
          Some((end, dest_url, link_type)) => {
            node.child = Some(
              self.tree.create_node({
                start: node.item.start + 1,
                end: end - 1,
                body: Text,
              }),
            )
            (ItemBody::Link({ link_type, dest_url, title: "", id: "", }), end)
          }
          None => {
            guard self.scan_inline_html(block_text, start) is Some(html) else {
              continue
            }
            html
          }
        }
        node.item.body = body
        node.item.end = end
        node.next = self.tree.after_inline_span(node.next, end)
      }
      MaybeBracketMathOpen(kind) => {
        // After a failed search there is no closer of that kind in the remaining siblings.
        let exhausted = match kind {
          Round => no_round_close
          Square => no_square_close
        }
        let close = if exhausted {
          Option::None
        } else {
          bracket_math_close(self.tree, cur_ix, kind)
        }
        match close {
          Some(ix) if kind is Square ||
            self.tree.nodes[cur_ix].item.end != self.tree.nodes[ix].item.start =>
            self.finish_math_span(cur_ix, ix, kind is Square)
          Some(_) => self.tree.emit_escaped_bracket(cur_ix)
          None if preview => self.tree.hide_inline_tail(cur_ix)
          None => {
            if open_math is None {
              open_math = Some(node.item.start)
            }
            match kind {
              Round => no_round_close = true
              Square => no_square_close = true
            }
            self.tree.emit_escaped_bracket(cur_ix)
          }
        }
      }
      MaybeBracketMathClose(_) => self.tree.emit_escaped_bracket(cur_ix)
      MaybeMath(brace_context) => {
        let second = self.tree.second_dollar(cur_ix)
        let is_display = second is Some(_)
        let result = if self.math_delims.is_populated() {
          self.math_delims.find(self.tree, cur_ix, is_display, brace_context)
        } else {
          let mut scan = self.tree.nodes[second.unwrap_or(cur_ix)].next
          let mut invalid = false
          while scan is Some(scan_ix) {
            let candidate = self.tree.nodes[scan_ix]
            if candidate.item.body is MaybeMath(context) {
              let display = self.tree.second_dollar(scan_ix) is Some(_)
              if !invalid && context == brace_context {
                if !is_display || display {
                  self.math_delims.clear()
                  break
                }
                // A single dollar invalidates the display opener.
                invalid = true
              }
              self.math_delims.insert(display, context, scan_ix)
            }
            scan = candidate.next
          }
          scan
        }

        if result is Some(scan_ix) {
          self.make_math_span(cur_ix, scan_ix)
        } else if preview {
          self.tree.hide_inline_tail(cur_ix)
        } else {
          if open_math is None {
            open_math = Some(node.item.start)
          }
          self.tree.nodes[cur_ix].item.body = Text
        }
      }
      MaybeCode(count, escaped) => {
        let width = if escaped { count - 1 } else { count }
        let close : Int32? = if width == 0 {
          None
        } else if self.code_delims.is_populated() {
          self.code_delims.find(cur_ix, width)
        } else {
          for scan = node.next {
            guard scan is Some(ix) else { break None }
            let candidate = self.tree.nodes[ix]
            guard candidate.item.start < cell_end else { break None }
            if candidate.item.body is MaybeCode(length, _) {
              if length == width {
                self.code_delims.clear()
                break Some(ix)
              }
              self.code_delims.insert(length, ix)
            }
            continue candidate.next
          }
        }
        match close {
          Some(ix) => self.make_code_span(cur_ix, ix, escaped)
          None if preview && width > 0 && node.item.end == block_end => {
            node.item.body = Text
            node.item.end = node.item.start + (if escaped { 1 } else { 0 })
          }
          None if preview && width > 0 => {
            let close = self.tree.create_node({
              start: block_end,
              end: block_end,
              body: Text,
            })
            self.make_code_span(cur_ix, close, escaped)
          }
          None => node.item.body = Text
        }
      }
      MaybeLinkOpen | MaybeImage => {
        let ty : LinkStackTy = if node.item.body is MaybeImage {
          Image
        } else {
          Link
        }
        node.item.body = Text
        if self.options.contains(enable_wikilinks()) &&
          node.next is Some(next) &&
          self.tree.nodes[next].item.body is MaybeLinkOpen {
          self.wikilink_stack.push({ node: cur_ix, ty, })
        }
        self.link_stack.push({ node: cur_ix, ty, })
      }
      MaybeLinkClose(could_be_ref) => {
        node.item.body = Text
        let tos_link = self.link_stack.pop()
        let next = node.next
        if self.options.contains(enable_wikilinks()) &&
          next is Some(ix) &&
          self.tree.nodes[ix].item.body is MaybeLinkClose(_) {
          guard self.handle_wikilink(block_text, cur_ix, prev) is Some(node) else {
            ()
          }
          prev = Some(node)
          cur = self.tree.nodes[node].next
          continue
        }
        guard tos_link is Some(tos) else { () }
        guard !(tos.ty is Disabled) else { continue }
        guard tos.ty is Image ||
          !(self.tree.nodes[self.tree.peek_up().unwrap()].item.body is Link(_)) else {
          continue
        }
        let open = self.tree.nodes[tos.node]
        let (link, end, rest) = match
          self.scan_inline_link(block_text, node.item.end, next) {
          Complete(end, link) =>
            (link, end, self.tree.after_inline_span(next, end))
          Incomplete if preview => {
            open.item.start = open.item.end
            self.tree.hide_inline_tail(cur_ix)
            break
          }
          Incomplete | NoLink => {
            // Reference scanning sees the escaped `[` of an unmatched `\[`, not its backslash.
            if !preview &&
              next is Some(ix) &&
              self.tree.nodes[ix].item.body is MaybeBracketMathOpen(Square) &&
              (
                no_square_close ||
                bracket_math_close(self.tree, ix, Square) is None
              ) {
              no_square_close = true
              self.tree.emit_escaped_bracket(ix)
            }
            let reference = self.scan_reference(
              block_text,
              next,
              open.item.end - 1,
              node.item.end,
              could_be_ref,
            )
            if preview && node.item.end == block_end {
              open.item.end = open.item.start
              node.item.end = node.item.start
            }
            guard reference is Some((label, link_type, end, rest)) else {
              continue
            }
            match label {
              Link(id) => {
                guard self.resolve_reference(id, link_type) is Some(link) else {
                  continue
                }
                (link, end, rest)
              }
              Footnote(id) => {
                guard self.allocs.footdefs.contains(id) else { continue }
                let ix = if tos.ty is Image {
                  open.next = cur
                  open.child = None
                  open.item.body = SynthesizeChar('!')
                  open.item.end = open.item.start + 1
                  node.item.start = open.item.end
                  cur_ix
                } else {
                  tos.node
                }
                let footnote = self.tree.nodes[ix]
                footnote.next = next
                footnote.child = None
                footnote.item.body = FootnoteReference(id)
                footnote.item.end = end
                prev = Some(ix)
                cur = next
                self.link_stack.clear()
                continue
              }
            }
          }
        }
        if link.link_type is Inline || open.next != cur {
          if prev is Some(ix) {
            self.tree.nodes[ix].next = None
          }
          open.child = open.next
        }
        open.item.body = if tos.ty is Image { Image(link) } else { Link(link) }
        open.next = rest
        open.item.end = end
        if tos.ty is Link {
          self.disable_all_links()
        }
        prev = Some(tos.node)
        cur = rest
        continue
      }
      _ => ()
    }
    if node.item.body is Math(_, _) {
      while pipe < pipes.length() && pipes[pipe] < node.item.end {
        pipe += 1
      }
    }
    prev = cur
    cur = node.next
  }
  if preview {
    for el in self.link_stack.inner {
      if !(el.ty is Disabled) {
        let item = self.tree.nodes[el.node].item
        item.start = item.end
      }
    }
  }
  self.link_stack.clear()
  self.wikilink_stack.clear()
  self.code_delims.clear()
  self.math_delims.clear()
  open_math
}

///|
// The event iterator has already selected this node, so retain an empty text span.
fn Tree::hide_inline_tail(self : Tree[Item], ix : Int32) -> Unit {
  let node = self.nodes[ix]
  node.item.body = Text
  node.item.end = node.item.start
  node.next = None
}

///|
fn Tree::after_inline_span(
  self : Tree[Item],
  next : Int32?,
  end : Int32,
) -> Int32? {
  let rest = scan_nodes_to_ix(self, next, end)
  if rest is Some(ix) {
    let item = self.nodes[ix].item
    item.start = item.start.max(end)
  }
  rest
}

///|
fn Tree::emit_escaped_bracket(self : Tree[Item], ix : Int32) -> Unit {
  let node = self.nodes[ix]
  node.item.start += 1
  node.item.body = Text
  if node.next is Some(next) {
    let tail = self.nodes[next]
    if tail.item.body is Text && node.item.end == tail.item.start {
      node.item.end = tail.item.end
      node.next = tail.next
    }
  }
}

///|
fn bracket_math_close(
  tree : Tree[Item],
  open : Int32,
  kind : BracketMathKind,
) -> Int32? {
  for cursor = tree.nodes[open].next {
    guard cursor is Some(ix) else { break None }
    let node = tree.nodes[ix]
    if node.item.body is MaybeBracketMathClose(other) && other == kind {
      break Some(ix)
    }
    continue node.next
  }
}

///|
priv enum ReferenceLabel {
  Link(String)
  Footnote(String)
}

///|
/// Skips forward within a block to a node which spans (ends inclusive) the given
/// index into the source.
fn scan_nodes_to_ix(tree : Tree[Item], node : Int32?, ix : Int32) -> Int32? {
  for node = node {
    guard node is Some(node_ix) && tree.nodes[node_ix].item.end <= ix else {
      break node
    }
    continue tree.nodes[node_ix].next
  }
}

///|
/// Scans an inline link label, which cannot be interrupted.
fn scan_link_label(
  tree : Tree[Item],
  text : StringView,
  options : Options,
) -> (Int32, ReferenceLabel)? {
  guard text.length() >= 2 && text.unsafe_get(0) == '[' else { return None }
  if options.contains(enable_footnotes()) &&
    text.length() > 2 &&
    text.unsafe_get(1) == '^' &&
    text.unsafe_get(2) != ']' &&
    scan_link_label_rest(text, 2, None, tree.is_in_table())
    is Some((length, label)) {
    return Some((length + 2, Footnote(label)))
  }
  let handler : ((StringView) -> Int32?)? = Some((tail : StringView) => {
    Some(skip_container_prefixes(tree, tail))
  })
  scan_link_label_rest(text, 1, handler, tree.is_in_table()).map(result => {
    let (length, label) = result
    (length + 1, ReferenceLabel::Link(label))
  })
}

///|
fn Parser::scan_reference(
  self : Parser,
  text : StringView,
  next : Int32?,
  start : Int32,
  end : Int32,
  could_be_ref : Bool,
) -> (ReferenceLabel, LinkType, Int32, Int32?)? {
  let tree = self.tree
  let (kind, rest) = {
    guard next is Some(ix) else { (LinkType::Shortcut, next) }
    let offset = tree.nodes[ix].item.start
    let tail = text.exact_view(start=offset)
    let collapsed = tail.has_prefix("[]")
    if collapsed && tree.nodes[ix].next is Some(close) {
      (LinkType::Collapsed, tree.nodes[close].next)
    } else if !collapsed &&
      scan_link_label(tree, tail, self.options) is Some((length, Link(label))) {
      let end = offset + length
      guard scan_nodes_to_ix(tree, next, end - 1) is Some(close) else {
        return None
      }
      tree.nodes[close].item.body = MaybeLinkClose(false)
      return Some((Link(label), Reference, end, tree.nodes[close].next))
    } else {
      (Shortcut, next)
    }
  }
  guard could_be_ref else { return None }
  let source = self.text.exact_view(start~, end~)
  guard scan_link_label(tree, source, self.options) is Some((length, label)) &&
    start + length == end else {
    return None
  }
  Some((label, kind, end, rest))
}

///|
priv struct LinkStackEl {
  node : Int32
  mut ty : LinkStackTy
}

///|
priv enum LinkStackTy {
  Link
  Image
  Disabled
}

///|
struct LinkStack {
  inner : Array[LinkStackEl]
  mut disabled_ix : Int32
}

///|
fn LinkStack::new() -> LinkStack {
  { inner: [], disabled_ix: 0, }
}

///|
fn LinkStack::push(self : LinkStack, el : LinkStackEl) -> Unit {
  self.inner.push(el)
}

///|
fn LinkStack::pop(self : LinkStack) -> LinkStackEl? {
  let el = self.inner.pop()
  self.disabled_ix = self.disabled_ix.min(self.inner.length())
  el
}

///|
fn LinkStack::clear(self : LinkStack) -> Unit {
  self.inner.clear()
  self.disabled_ix = 0
}

///|
fn LinkStack::disable_all_links(self : LinkStack) -> Unit {
  for i in self.disabled_ix..<self.inner.length() {
    if self.inner[i].ty is Link {
      self.inner[i].ty = Disabled
    }
  }
  self.disabled_ix = self.inner.length()
}
