///|
#export_name("render")
pub fn js_render(markdown : String, hooks : Hooks?) -> String {
  let events = parse(markdown, Options::kfc())
  render(events, hooks?)
}
