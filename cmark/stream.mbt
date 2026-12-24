///|
/// One growing Markdown document. Hooks must remain consistent across frames.
struct HtmlStream {
  hooks : Hooks
  mut source : String
  mut offset : Int32
  mut stable : String
  mut end_newline : Bool
}

///|
pub fn HtmlStream::new(hooks~ : Hooks = Hooks::new()) -> HtmlStream {
  { hooks, source: "", offset: 0, stable: "", end_newline: true, }
}

///|
/// `stable + pending` is the full preview, not a delta. Definitions or edits
/// can invalidate even the stable prefix.
pub struct HtmlFrame {
  stable : String
  pending : String
}

///|
pub fn HtmlStream::render(
  self : HtmlStream,
  source : String,
  done~ : Bool = false,
) -> HtmlFrame {
  let mut offset = if source.has_prefix(self.source) { self.offset } else { 0 }
  let options = Options::kfc()
  let mut pass = FirstPass::new(source[offset:], options, preview=!done)
  pass.run()
  let definitions = !pass.allocs.refdefs.is_empty() ||
    !pass.allocs.footdefs.is_empty()
  if definitions && offset > 0 {
    offset = 0
    pass = FirstPass::new(source[:], options, preview=!done)
    pass.run()
  }
  let boundary = if definitions || done { 0 } else { pass.stable_end }
  let parser = Parser::from_parts(
    pass.text,
    options,
    pass.tree,
    pass.allocs,
    preview=!done,
  )
  let completed = []
  let pending = []
  while parser.next_event_range() is Some((event, start, _)) {
    if start < boundary {
      completed.push(event)
    } else {
      pending.push(event)
    }
  }
  let previous = if offset == 0 { "" } else { self.stable }
  let (addition, newline) = render_fragment(
    completed,
    self.hooks,
    offset == 0 || self.end_newline,
  )
  let stable = previous + addition
  let (tail, _) = render_fragment(pending, self.hooks, newline)
  self.source = source
  self.offset = offset + boundary
  self.stable = stable
  self.end_newline = newline
  if done {
    { stable: stable + tail, pending: "", }
  } else {
    { stable, pending: tail, }
  }
}
