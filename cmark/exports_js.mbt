///|
fn js_events(markdown : String, options : Options?) -> Array[Event] {
  parse(markdown, options.unwrap_or_else(Options::empty)) catch {
    error => abort(error.to_string())
  }
}

///|
#export_name("parse")
pub fn js_parse(markdown : String, options : Options?) -> FixedArray[Event] {
  FixedArray::from_array(js_events(markdown, options)[:])
}

///|
#export_name("render")
pub fn js_render(markdown : String, options : Options?) -> String {
  render(js_events(markdown, options))
}
