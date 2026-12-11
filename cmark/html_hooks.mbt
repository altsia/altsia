///|
/// The Markdown delimiter form. `Display` (`$$`) can still occur inside a
/// paragraph; a math hook replaces the math event, not its parent.
pub(all) enum MathKind {
  Inline
  Display
}

///|
pub(all) enum RawHtmlKind {
  Inline
  Block
}

///|
/// The code block body before HTML escaping, without its fences.
pub type CodeBlockSource = String

///|
pub struct Hooks {
  math : ((String, MathKind) -> String?)?
  code_block : ((CodeBlockSource, CodeBlockInfo) -> String?)?
  raw_html : ((String, RawHtmlKind) -> String?)?
}

///|
/// Each hook gets the unescaped event text. `Some(html)` is inserted verbatim
/// instead of the node's built-in markup; `None` uses the built-in rendering.
/// The block hooks run once per block.
pub fn Hooks::new(
  math? : (String, MathKind) -> String?,
  code_block? : (CodeBlockSource, CodeBlockInfo) -> String?,
  raw_html? : (String, RawHtmlKind) -> String?,
) -> Hooks {
  { math, code_block, raw_html, }
}

///|
fn Hooks::write_math(
  self : Hooks,
  out : HtmlWriter,
  source : String,
  kind : MathKind,
) -> Unit {
  if self.math.bind(hook => hook(source, kind)) is Some(html) {
    out.write_string(html)
  } else {
    let name = if kind is Display { "display" } else { "inline" }
    out.write_string("<span class=\"math math-\{name}\">")
    write_escaped(out.buf, source, attribute=true)
    out.write_string("</span>")
  }
}

///|
fn Hooks::write_raw_html(
  self : Hooks,
  out : HtmlWriter,
  source : String,
  kind : RawHtmlKind,
) -> Unit {
  out.write_string(
    self.raw_html.bind(hook => hook(source, kind)).unwrap_or(source),
  )
}
