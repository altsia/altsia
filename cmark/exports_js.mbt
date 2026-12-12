///|
#export_name("render")
pub fn js_render(markdown : String, hooks : Hooks?) -> String {
  let events = parse(markdown, Options::kfc()) catch {
    error => abort(error.to_string())
  }
  render(events, hooks?)
}
