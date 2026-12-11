///|
let global_macros : @katex.Macros = @katex.Macros::make()

///|
pub(all) enum KatexTarget {
  Unicode
  Mathml
  Canonical
}

///|
/// Renders `latex` as Unicode text, MathML, or expanded KaTeX source (macros
/// already expanded); falls back to the raw source.
fn render_math(
  latex : String,
  display : Bool,
  target~ : KatexTarget,
  extra_specs~ : Array[@katex.FunctionSpec] = [],
  extra_env_specs~ : Array[@katex.EnvironmentSpec] = [],
) -> String raise @katex.ParseFailure {
  let settings = @katex.Settings::make(
    display_mode=display,
    global_group=true,
    macro_store=global_macros,
  )
  let nodes = @katex.parse(latex, settings~, extra_specs~, extra_env_specs~)
  match target {
    Unicode => @unicode.render(nodes)
    Mathml => @mathml.render(nodes)
    Canonical => @canonical.render(nodes)
  }
}
