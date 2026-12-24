///|
/// Probe with the normal inline resolver, without recursively recognizing blocks.
fn FirstPass::inline_probe(
  self : FirstPass,
  text : StringView,
  start : Int32,
  body : ItemBody,
) -> Parser {
  let probe = FirstPass::{
    ..self,
    text,
    tree: Tree::new(),
    brace_context_stack: [],
    brace_context_next: 0,
  }
  ignore(probe.tree.append({ start, end: text.length(), body, }))
  ignore(probe.tree.push())
  let mut ix = start
  while ix < text.length() {
    if ix != start {
      let line = LineStart::new(text.exact_view(start=ix))
      ignore(line.scan_containers(self.tree))
      line.scan_all_space()
      ix += line.offset()
    }
    let (end, brk) = probe.parse_line(ix, None, Disabled)
    guard end < text.length() && brk is Some(item) else { break }
    ignore(probe.tree.append(item))
    ix = end
  }
  Parser::from_parts(text, self.options, probe.tree, probe.allocs)
}

///|
/// Header detection and cell splitting must see the same separators.
fn FirstPass::table_pipes(
  self : FirstPass,
  row : StringView,
  preview~ : Bool = false,
) -> Array[Int32] {
  let pipes = []
  for ix in 0..<row.length() {
    if row[ix] == '|' && row.get(ix - 1) != Some('\\') {
      pipes.push(ix)
    }
  }
  guard !pipes.is_empty() &&
    (
      (self.options.contains(enable_math(Dollar)) && row.contains("$")) ||
      (self.options.contains(enable_math(Bracket)) && row.contains("\\"))
    ) else {
    return pipes
  }
  let parser = self.inline_probe(row, 0, TableRow)
  ignore(parser.tree.push())
  let open_math = parser.handle_inline_pass1(pipes~)
  let mut index = 0
  let nodes = parser.tree.nodes
  pipes.filter(pipe => {
    if preview && open_math is Some(start) && pipe > start {
      return false
    }
    while index < nodes.length() {
      let item = nodes[index].item
      if item.body is Math(_, _) && item.end > pipe {
        return item.start > pipe
      }
      index += 1
    }
    true
  })
}

///|
fn FirstPass::display_math_end(
  self : FirstPass,
  start : Int32,
  boundary : Int32,
) -> Int32? {
  let text = self.text
  guard boundary < text.length() else { return None }
  let prefix = text.exact_view(start~, end=boundary)
  let mut dollars = self.options.contains(enable_math(Dollar)) &&
    prefix.contains("$$")
  let mut brackets = self.options.contains(enable_math(Bracket)) &&
    prefix.contains("\\[")
  guard dollars || brackets else { return None }
  let (last_dollar, last_bracket) = match self.last_display_closers {
    Some(last) => last
    None => {
      // Repeated unmatched openers must not each scan to an escaped closer at EOF.
      fn last_closer(marker : StringView) -> Int32 {
        let mut rest = text
        while rest.rev_find(marker) is Some(ix) {
          rest = rest.exact_view(end=ix)
          if scan_rev_while(rest, c => c == '\\') % 2 == 0 {
            return ix
          }
        }
        0
      }
      let last = (last_closer("$$"), last_closer("\\]"))
      self.last_display_closers = Some(last)
      last
    }
  }
  let mut end = boundary
  let mut container_end = text.length()
  // A stream may still supply a closer beyond a paragraph break. Probe the
  // opener even when no matching closer has arrived yet.
  let mut candidate = self.preview
  while (dollars && end <= last_dollar) ||
        (brackets && end <= last_bracket) ||
        candidate ||
        (self.preview && (dollars || brackets)) {
    if end == boundary ||
      (
        candidate &&
        self.scan_next_line_or_lazy_continuation(text.exact_view(start=end))
        is None
      ) {
      let parser = self.inline_probe(text.exact_view(end~), start, Paragraph)
      dollars = false
      brackets = false
      while parser.next_event_range() is Some((event, from, to)) {
        guard from < boundary else { continue }
        match event {
          DisplayMath(_) if to > boundary && to <= container_end =>
            return Some(to)
          Text(_) => {
            dollars = dollars || text.exact_view(start=from).has_prefix("$$")
            brackets = brackets ||
              (
                from > start &&
                text.get(from - 1) == Some('\\') &&
                text.get(from) == Some('[')
              )
          }
          _ => ()
        }
      }
      guard container_end == text.length() && (dollars || brackets) else {
        break
      }
      candidate = false
    }
    guard end < text.length() else { break }
    let rest = text.exact_view(start=end)
    let line = LineStart::new(rest)
    if line.scan_containers(self.tree) != self.tree.spine_len() {
      // A lazy line can finish an earlier code span, but not the display span.
      container_end = container_end.min(end)
      guard candidate else { break }
    }
    let width = scan_nextline(rest)
    let content = rest.exact_view(start=line.offset(), end=width)
    candidate = candidate ||
      (dollars && content.contains("$$")) ||
      (brackets && content.contains("\\]"))
    end += width
  }
  if self.preview && (dollars || brackets) && container_end == text.length() {
    Some(container_end)
  } else {
    None
  }
}
