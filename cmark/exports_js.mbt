///|
#export_name("render")
pub fn js_render(markdown : String, hooks : Hooks?) -> String {
  let events = parse(markdown, Options::kfc())
  render(events, hooks?)
}

///|
#export_name("createHtmlStream")
pub fn js_create_html_stream(hooks : Hooks?) -> (String, Bool?) -> HtmlFrame {
  let stream = HtmlStream::new(hooks?)
  (source, done) => stream.render(source, done=done.unwrap_or(false))
}
