///|
priv struct HtmlWriter {
  buf : StringBuilder
  mut end_newline : Bool
  numbers : Map[String, Int32]
  mut alignments : Array[Alignment]
  mut head : Bool
  mut column : Int32
}

///|
fn HtmlWriter::write_string(
  self : HtmlWriter,
  s : String,
  escape~ : Bool = false,
) -> Unit {
  // Kodama resets the line state for an empty Text event, but not for empty raw output.
  guard escape || !s.is_empty() else { return }
  if escape {
    write_escaped(self.buf, s)
  } else {
    self.buf.write_string(s)
  }
  self.end_newline = s.has_suffix("\n")
}

///|
fn HtmlWriter::start_line(self : HtmlWriter) -> Unit {
  if !self.end_newline {
    self.write_string("\n")
  }
}

///|
fn HtmlWriter::number(self : HtmlWriter, label : String) -> Int32 {
  if self.numbers.get(label) is Some(n) {
    return n
  }
  let n = self.numbers.length() + 1
  self.numbers[label] = n
  n
}

///|
/// Renders a balanced cmark event stream as an HTML fragment. Raw HTML and
/// hook output are included verbatim; this renderer does not sanitize input.
pub fn render(
  events : Array[Event],
  hooks~ : Hooks = Hooks::new(),
) -> String {
  let out : HtmlWriter = {
    buf: StringBuilder(),
    end_newline: true,
    numbers: {},
    alignments: [],
    head: true,
    column: 0,
  }
  let mut i = 0
  let mut metadata = false
  let mut inside_html_block = false
  while i < events.length() {
    let event = events[i]
    i += 1
    match event {
      Start(Image(dest_url~, title~, ..)) => {
        out.write_string("<img src=\"")
        write_href(out.buf, dest_url)
        out.write_string("\" alt=\"")
        i = out.image_alt(events, i)
        out.write_string("\"")
        write_title(out.buf, title)
        out.write_string(" />")
      }
      Start(CodeBlock(info)) =>
        if out.try_block_hook(events, i, hooks.code_block, info) is Some(next) {
          i = next
        } else {
          out.start_line()
          out.write_string("<pre><code")
          let language = info.before(" ").unwrap_or(info[:])
          if !language.is_empty() {
            write_attr(out.buf, "class", "language-\{language}")
          }
          out.write_string(">")
        }
      Start(HtmlBlock) =>
        if out.try_block_hook(events, i, hooks.raw_html, Block) is Some(next) {
          i = next
        } else {
          inside_html_block = true
        }
      End(HtmlBlock) => inside_html_block = false
      Start(MetadataBlock(_)) => metadata = true
      End(MetadataBlock(_)) => metadata = false
      Start(tag) => out.write_start(tag)
      End(tag) => out.write_end(tag)
      Text(s) => if !metadata { out.write_string(s, escape=true) }
      Code(s) => {
        out.write_string("<code>")
        out.write_string(s, escape=true)
        out.write_string("</code>")
      }
      InlineMath(s) => hooks.write_math(out, s, Inline)
      DisplayMath(s) => hooks.write_math(out, s, Display)
      Html(s) if inside_html_block => out.write_string(s)
      Html(s) => hooks.write_raw_html(out, s, Block)
      InlineHtml(s) => hooks.write_raw_html(out, s, Inline)
      FootnoteReference(label) => {
        out.write_string("<sup class=\"footnote-reference\"><a href=\"#")
        write_escaped(out.buf, label, attribute=true)
        out.write_string("\">\{out.number(label)}</a></sup>")
      }
      SoftBreak => out.write_string("\n")
      HardBreak => out.write_string("<br />\n")
      Rule => {
        out.start_line()
        out.write_string("<hr />\n")
      }
      TaskListMarker(checked) => {
        let attr = if checked { " checked=\"\"" } else { "" }
        out.write_string("<input disabled=\"\" type=\"checkbox\"\{attr}/>\n")
      }
    }
  }
  out.buf.to_string()
}

///|
fn HtmlWriter::write_start(out : HtmlWriter, tag : Tag) -> Unit {
  match tag {
    Paragraph
    | Heading(..)
    | BlockQuote(_)
    | List(_)
    | Item
    | FootnoteDefinition(_)
    | DefinitionList
    | DefinitionListTitle
    | DefinitionListDefinition => out.start_line()
    _ => ()
  }
  match tag {
    Heading(level~, id~, classes~, attrs~) => {
      out.write_string("<\{heading_tag(level)}")
      if id is Some(id) {
        write_attr(out.buf, "id", id)
      }
      if !classes.is_empty() {
        write_attr(out.buf, "class", classes.join(" "))
      }
      for attr in attrs {
        let (name, value) = attr
        write_attr(out.buf, name, value.unwrap_or(""))
      }
      out.write_string(">")
    }
    BlockQuote(kind) => {
      out.write_string("<blockquote")
      if kind is Some(kind) {
        let name = match kind {
          Note => "note"
          Tip => "tip"
          Important => "important"
          Warning => "warning"
          Caution => "caution"
        }
        write_attr(out.buf, "class", "markdown-alert-\{name}")
      }
      out.write_string(">\n")
    }
    List(Some(start)) => {
      out.write_string("<ol")
      if start != 1 {
        write_attr(out.buf, "start", start.to_string())
      }
      out.write_string(">\n")
    }
    FootnoteDefinition(label) => {
      out.write_string("<div class=\"footnote-definition\"")
      write_attr(out.buf, "id", label)
      out.write_string(
        "><sup class=\"footnote-definition-label\">\{out.number(label)}</sup>",
      )
    }
    Table(alignments) => {
      out.alignments = alignments
      out.write_string("<table>")
    }
    TableHead => {
      out.head = true
      out.column = 0
      out.write_string("<thead><tr>")
    }
    TableRow => {
      out.column = 0
      out.write_string("<tr>")
    }
    TableCell => {
      out.write_string(if out.head { "<th" } else { "<td" })
      out.write_string(
        match out.alignments.get(out.column) {
          Some(Left) => " style=\"text-align: left\">"
          Some(Center) => " style=\"text-align: center\">"
          Some(Right) => " style=\"text-align: right\">"
          _ => ">"
        },
      )
    }
    Link(link_type~, dest_url~, title~, ..) => {
      out.write_string("<a href=\"")
      if link_type is Email {
        out.write_string("mailto:")
      }
      write_href(out.buf, dest_url)
      out.write_string("\"")
      write_title(out.buf, title)
      out.write_string(">")
    }
    Paragraph => out.write_string("<p>")
    List(None) => out.write_string("<ul>\n")
    Item => out.write_string("<li>")
    DefinitionList => out.write_string("<dl>\n")
    DefinitionListTitle => out.write_string("<dt>")
    DefinitionListDefinition => out.write_string("<dd>")
    Emphasis => out.write_string("<em>")
    Strong => out.write_string("<strong>")
    Strikethrough => out.write_string("<del>")
    CodeBlock(_) | HtmlBlock | Image(..) | MetadataBlock(_) => ()
  }
}

///|
fn HtmlWriter::write_end(out : HtmlWriter, tag : TagEnd) -> Unit {
  out.write_string(
    match tag {
      Paragraph => "</p>\n"
      Heading(level) => "</\{heading_tag(level)}>\n"
      BlockQuote(_) => "</blockquote>\n"
      List(true) => "</ol>\n"
      List(false) => "</ul>\n"
      Item => "</li>\n"
      FootnoteDefinition => "</div>\n"
      DefinitionList => "</dl>\n"
      DefinitionListTitle => "</dt>\n"
      DefinitionListDefinition => "</dd>\n"
      Table => "</tbody></table>\n"
      TableHead => {
        out.head = false
        "</tr></thead><tbody>\n"
      }
      TableRow => "</tr>\n"
      TableCell => {
        out.column += 1
        if out.head {
          "</th>"
        } else {
          "</td>"
        }
      }
      Emphasis => "</em>"
      Strong => "</strong>"
      Strikethrough => "</del>"
      Link => "</a>"
      CodeBlock => "</code></pre>\n"
      HtmlBlock | Image | MetadataBlock(_) => ""
    },
  )
}

///|
fn[T] HtmlWriter::try_block_hook(
  self : HtmlWriter,
  events : Array[Event],
  start : Int32,
  hook : ((String, T) -> String?)?,
  kind : T,
) -> Int32? {
  guard hook is Some(hook) else { return None }
  let out = StringBuilder()
  let mut i = start
  while i < events.length() {
    let event = events[i]
    i += 1
    match event {
      End(CodeBlock | HtmlBlock) => break
      Text(s) | Html(s) => out.write_string(s)
      _ => ()
    }
  }
  guard hook(out.to_string(), kind) is Some(html) else { return None }
  self.write_string(html)
  Some(i)
}

///|
fn HtmlWriter::image_alt(
  out : HtmlWriter,
  events : Array[Event],
  start : Int32,
) -> Int32 {
  let mut depth = 1
  let mut i = start
  while i < events.length() && depth > 0 {
    match events[i] {
      Start(_) => depth += 1
      End(_) => depth -= 1
      Text(s) | Code(s) | InlineHtml(s) =>
        write_escaped(out.buf, s, attribute=true)
      InlineMath(s) | DisplayMath(s) => {
        let delim = if events[i] is InlineMath(_) { "$" } else { "$$" }
        out.buf.write_string(delim)
        write_escaped(out.buf, s, attribute=true)
        out.buf.write_string(delim)
      }
      FootnoteReference(s) => out.buf.write_string("[\{out.number(s)}]")
      TaskListMarker(checked) =>
        out.buf.write_string(if checked { "[x]" } else { "[ ]" })
      SoftBreak | HardBreak | Rule => out.buf.write_char(' ')
      Html(_) => ()
    }
    i += 1
  }
  i
}

///|
fn heading_tag(level : HeadingLevel) -> String {
  match level {
    H1 => "h1"
    H2 => "h2"
    H3 => "h3"
    H4 => "h4"
    H5 => "h5"
    H6 => "h6"
  }
}

///|
fn write_title(out : StringBuilder, title : String) -> Unit {
  if !title.is_empty() {
    write_attr(out, "title", title)
  }
}

///|
fn write_attr(out : StringBuilder, name : String, value : String) -> Unit {
  out.write_char(' ')
  write_escaped(out, name, attribute=true)
  out.write_string("=\"")
  write_escaped(out, value, attribute=true)
  out.write_char('"')
}
