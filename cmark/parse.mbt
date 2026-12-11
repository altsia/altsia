//! Second pass: resolve inline markup and emit events.

// Allowing arbitrary depth nested parentheses inside link destinations
// can create denial of service vulnerabilities. The simplest countermeasure
// is to limit their depth.

///|
const LINK_MAX_NESTED_PARENS : Int32 = 32

///|
/// Markdown event and source range iterator.
pub struct Parser {
  text : StringView
  options : Options
  tree : Tree[Item]
  allocs : Allocations
  html_scan_guard : HtmlScanGuard
  mut failed : Bool
  // https://github.com/pulldown-cmark/pulldown-cmark/issues/844
  mut link_ref_expansion_limit : Int32
  // used by inline passes
  inline_stack : InlineStack
  link_stack : LinkStack
  wikilink_stack : LinkStack
  code_delims : CodeDelims
  math_delims : MathDelims
}

///|
pub fn parse(
  source : String,
  options : Options,
) -> Array[Event] raise SyntaxError {
  let parser = new_parser(source, options)
  let events : Array[Event] = []
  while true {
    guard parser.next_event() is Some(event) else { break }
    events.push(event)
  }
  events
}

///|
/// Creates a new event parser for a markdown string with given options.
pub fn new_parser(source : String, options : Options) -> Parser {
  let text = source[:]
  let options : Options = { flags: options.flags, }
  let (tree, allocs) = run_first_pass(text, options)
  tree.reset()
  Parser::{
    text,
    options,
    tree,
    allocs,
    html_scan_guard: html_scan_guard_default(),
    failed: false,
    link_ref_expansion_limit: text.length().max(100_000),
    inline_stack: [],
    link_stack: LinkStack::new(),
    wikilink_stack: LinkStack::new(),
    code_delims: CodeDelims::new(),
    math_delims: MathDelims::new(),
  }
}

///|
/// Returns the next event, or `None` when the document is exhausted.
pub fn Parser::next_event(self : Parser) -> Event? raise SyntaxError {
  self.next_event_range().map(ev => ev.0)
}

///|
/// Returns the next event and its half-open UTF-16 range in the source string.
pub fn Parser::next_event_range(
  self : Parser,
) -> (Event, Int32, Int32)? raise SyntaxError {
  guard !self.failed else { return None }
  while true {
    if self.tree.cur() is Some(ix) {
      if self.tree.nodes[ix].item.body is TightParagraph {
        ignore(self.tree.push())
        continue
      }
      if item_body_is_maybe_inline(self.tree.nodes[ix].item.body) {
        errdefer {
          self.failed = true
          self.tree.release_nodes()
        }
        self.handle_inline()
      }
      let item = self.tree.nodes[ix].item
      let event = item_to_event(item, self.text)
      match event {
        Start(_) => ignore(self.tree.push())
        _ => {
          item.body = Consumed
          ignore(self.tree.next_sibling(ix))
        }
      }
      return Some((event, item.start, item.end))
    }
    guard self.tree.pop() is Some(ix) else {
      self.tree.release_nodes()
      return None
    }
    ignore(self.tree.next_sibling(ix))
    let item = self.tree.nodes[ix].item
    if item.body is TightParagraph {
      continue
    }
    let tag = body_to_tag_end(item.body)
    item.body = Consumed
    return Some((End(tag), item.start, item.end))
  } nobreak {
    None
  }
}

///|
fn body_to_tag_end(body : ItemBody) -> TagEnd {
  match body {
    Paragraph => TagEnd::Paragraph
    Emphasis => TagEnd::Emphasis
    Strong => TagEnd::Strong
    Strikethrough => TagEnd::Strikethrough
    Link(_) => TagEnd::Link
    Image(_) => TagEnd::Image
    Heading(level, _) => TagEnd::Heading(level)
    FencedCodeBlock(_) => TagEnd::CodeBlock
    BlockQuote(kind) => TagEnd::BlockQuote(kind)
    HtmlBlock => TagEnd::HtmlBlock
    List(_, c, _) => TagEnd::List(c == '.' || c == ')')
    ListItem(_) => TagEnd::Item
    TableHead => TagEnd::TableHead
    TableCell => TagEnd::TableCell
    TableRow => TagEnd::TableRow
    Table(_) => TagEnd::Table
    FootnoteDefinition(_) => TagEnd::FootnoteDefinition
    MetadataBlock(kind) => TagEnd::MetadataBlock(kind)
    DefinitionList(_) => TagEnd::DefinitionList
    DefinitionListTitle => TagEnd::DefinitionListTitle
    DefinitionListDefinition(_) => TagEnd::DefinitionListDefinition
    _ => abort("unexpected item body")
  }
}

///|
fn item_to_event(item : Item, text : StringView) -> Event {
  let tag = match item.body {
    Text => return Text(text[item.start:item.end].to_owned())
    Code(s) => return Code(s)
    SynthesizeText(s) => return Text(s)
    SynthesizeChar(c) => return Text(c.to_string())
    HtmlBlock => Tag::HtmlBlock
    Html => return Html(text[item.start:item.end].to_owned())
    InlineHtml => return InlineHtml(text[item.start:item.end].to_owned())
    OwnedInlineHtml(s) => return InlineHtml(s)
    SoftBreak => return SoftBreak
    HardBreak(_) => return HardBreak
    FootnoteReference(label) => return FootnoteReference(label)
    TaskListMarker(checked) => return TaskListMarker(checked)
    Rule => return Rule
    Paragraph => Tag::Paragraph
    Emphasis => Tag::Emphasis
    Strong => Tag::Strong
    Strikethrough => Tag::Strikethrough
    Link({ link_type, dest_url, title, id, }) =>
      Tag::Link(link_type~, dest_url~, title~, id~)
    Image({ link_type, dest_url, title, id, }) =>
      Tag::Image(link_type~, dest_url~, title~, id~)
    Heading(level, Some(attrs)) =>
      Tag::Heading(
        level~,
        id=attrs.id,
        classes=attrs.classes,
        attrs=attrs.attrs,
      )
    Heading(level, None) => Tag::Heading(level~, id=None, classes=[], attrs=[])
    FencedCodeBlock(info) => Tag::CodeBlock(info)
    BlockQuote(kind) => Tag::BlockQuote(kind)
    List(_, c, listitem_start) =>
      if c == '.' || c == ')' {
        Tag::List(Some(listitem_start))
      } else {
        Tag::List(None)
      }
    ListItem(_) => Tag::Item
    TableHead => Tag::TableHead
    TableCell => Tag::TableCell
    TableRow => Tag::TableRow
    Table(alignment) => Tag::Table(alignment)
    FootnoteDefinition(label) => Tag::FootnoteDefinition(label)
    MetadataBlock(kind) => Tag::MetadataBlock(kind)
    Math(s, is_display) =>
      return if is_display { DisplayMath(s) } else { InlineMath(s) }
    DefinitionList(_) => Tag::DefinitionList
    DefinitionListTitle => Tag::DefinitionListTitle
    DefinitionListDefinition(_) => Tag::DefinitionListDefinition
    _ => abort("unexpected item body")
  }
  Start(tag)
}
