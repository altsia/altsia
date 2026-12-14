//! Canonical event dump used as the unit-test oracle.
//!
//! The output format is a line-per-event canonical dump.

///|
/// Parses `source` and returns a line-per-event canonical dump.
pub fn event_dump(source : String, options : Options) -> String {
  parse(source, options).map(dump_event).join("\n")
}

///|
fn dump_escape(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    match c {
      '\\' => buf.write_string("\\\\")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      '|' => buf.write_string("\\|")
      _ => buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn dump_event(ev : Event) -> String {
  match ev {
    Start(tag) => dump_tag(tag)
    End(tag_end) => dump_tag_end(tag_end)
    Text(s) => "Text|" + dump_escape(s)
    Code(s) => "Code|" + dump_escape(s)
    InlineMath(s) => "InlineMath|" + dump_escape(s)
    DisplayMath(s) => "DisplayMath|" + dump_escape(s)
    Html(s) => "Html|" + dump_escape(s)
    InlineHtml(s) => "InlineHtml|" + dump_escape(s)
    FootnoteReference(s) => "FootnoteReference|" + dump_escape(s)
    SoftBreak => "SoftBreak"
    HardBreak => "HardBreak"
    Rule => "Rule"
    TaskListMarker(b) => "TaskListMarker|\{b}"
  }
}

///|
fn dump_tag(tag : Tag) -> String {
  match tag {
    Paragraph => "Start|Paragraph"
    Heading(level~, id~, classes~, attrs~) => {
      let id = id.map_or("None", s => "Some(\{dump_escape(s)})")
      let classes = classes.map(dump_escape).join(",")
      let attrs = attrs.map(dump_attr).join(",")
      "Start|Heading|H\{level.to_int()}|\{id}|\{classes}|\{attrs}"
    }
    BlockQuote(kind) => "Start|BlockQuote|" + blockquote_str(kind)
    CodeBlock(info) => "Start|CodeBlock|Fenced(\{dump_escape(info)})"
    HtmlBlock => "Start|HtmlBlock"
    List(start) => "Start|List|" + start.map_or("None", n => "Some(\{n})")
    Item => "Start|Item"
    FootnoteDefinition(s) => "Start|FootnoteDefinition|" + dump_escape(s)
    DefinitionList => "Start|DefinitionList"
    DefinitionListTitle => "Start|DefinitionListTitle"
    DefinitionListDefinition => "Start|DefinitionListDefinition"
    Table(a) => "Start|Table|" + a.map(alignment_str).join(",")
    TableHead => "Start|TableHead"
    TableRow => "Start|TableRow"
    TableCell => "Start|TableCell"
    Emphasis => "Start|Emphasis"
    Strong => "Start|Strong"
    Strikethrough => "Start|Strikethrough"
    Link(link_type~, dest_url~, title~, id~)
    | Image(link_type~, dest_url~, title~, id~) => {
      let name = if tag is Link(..) { "Link" } else { "Image" }
      let dest = dump_escape(dest_url)
      let title = dump_escape(title)
      "Start|\{name}|\{linktype_str(link_type)}|\{dest}|\{title}|\{dump_escape(id)}"
    }
    MetadataBlock(kind) => "Start|MetadataBlock|" + metadata_str(kind)
  }
}

///|
fn dump_tag_end(te : TagEnd) -> String {
  match te {
    Paragraph => "End|Paragraph"
    Heading(level) => "End|Heading|H\{level.to_int()}"
    BlockQuote(kind) => "End|BlockQuote|" + blockquote_str(kind)
    CodeBlock => "End|CodeBlock"
    HtmlBlock => "End|HtmlBlock"
    List(b) => "End|List|\{b}"
    Item => "End|Item"
    FootnoteDefinition => "End|FootnoteDefinition"
    DefinitionList => "End|DefinitionList"
    DefinitionListTitle => "End|DefinitionListTitle"
    DefinitionListDefinition => "End|DefinitionListDefinition"
    Table => "End|Table"
    TableHead => "End|TableHead"
    TableRow => "End|TableRow"
    TableCell => "End|TableCell"
    Emphasis => "End|Emphasis"
    Strong => "End|Strong"
    Strikethrough => "End|Strikethrough"
    Link => "End|Link"
    Image => "End|Image"
    MetadataBlock(kind) => "End|MetadataBlock|" + metadata_str(kind)
  }
}

///|
fn dump_attr(attr : (String, String?)) -> String {
  match attr {
    (k, Some(v)) => "\{dump_escape(k)}=\{dump_escape(v)}"
    (k, None) => dump_escape(k)
  }
}

///|
fn alignment_str(a : Alignment) -> String {
  match a {
    None => "None"
    Left => "Left"
    Center => "Center"
    Right => "Right"
  }
}

///|
fn blockquote_str(kind : BlockQuoteKind?) -> String {
  guard kind is Some(kind) else { return "None" }
  match kind {
    Note => "Note"
    Tip => "Tip"
    Important => "Important"
    Warning => "Warning"
    Caution => "Caution"
  }
}

///|
fn metadata_str(kind : MetadataBlockKind) -> String {
  match kind {
    YamlStyle => "YamlStyle"
    PlusesStyle => "PlusesStyle"
  }
}

///|
fn linktype_str(lt : LinkType) -> String {
  match lt {
    Inline => "Inline"
    Reference => "Reference"
    ReferenceUnknown => "ReferenceUnknown"
    Collapsed => "Collapsed"
    CollapsedUnknown => "CollapsedUnknown"
    Shortcut => "Shortcut"
    ShortcutUnknown => "ShortcutUnknown"
    Autolink => "Autolink"
    Email => "Email"
    WikiLink(b) => "WikiLink(\{b})"
  }
}
