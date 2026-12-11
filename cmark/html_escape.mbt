///|
fn write_href(out : StringBuilder, text : String) -> Unit {
  let hex = b"0123456789ABCDEF"
  let bytes = FixedArray::make(4, b'\x00')
  for c in text {
    match c {
      '&' => out.write_string("&amp;")
      '\'' => out.write_string("&#x27;")
      '!'
      | '#'..<='%'
      | '('..<=';'
      | '='
      | '?'..<='Z'
      | '^'
      | '_'
      | 'a'..<='z'
      | '~' => out.write_char(c)
      _ => {
        let count = bytes.set_utf8_char(0, c)
        for i in 0..<count {
          let b = bytes[i].to_int()
          out.write_char('%')
          out.write_char(hex[b >> 4].to_char())
          out.write_char(hex[b & 15].to_char())
        }
      }
    }
  }
}

///|
fn write_escaped(
  out : StringBuilder,
  text : String,
  attribute~ : Bool = false,
) -> Unit {
  for c in text {
    match c {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' if attribute => out.write_string("&quot;")
      '\'' if attribute => out.write_string("&#39;")
      _ => out.write_char(c)
    }
  }
}
