///|
struct Item {
  mut start : Int32
  mut end : Int32
  mut body : ItemBody
}

///|
priv enum EmphasisMarker {
  Asterisk
  DoubleAsterisk
  Underscore
  DoubleUnderscore
}

///|
#derive(Eq)
priv enum BracketMathKind {
  Round
  Square
}

///|
priv enum ItemBody {
  // Traversal has passed this node; its arena index stays valid without retaining its payload.
  Consumed
  // Inline candidates resolved in the second pass.
  MaybeEmphasis(EmphasisMarker, Bool, Bool) // marker, can_open, can_close
  MaybeStrikethrough(Int32)
  MaybeMath(Int32) // brace context
  MaybeBracketMathOpen(BracketMathKind)
  MaybeBracketMathClose(BracketMathKind)
  MaybeSmartQuote(UInt16, Bool, Bool) // quote marker, can_open, can_close
  MaybeCode(Int32, Bool) // number of backticks, preceded by backslash
  MaybeHtml
  MaybeLinkOpen
  MaybeLinkClose(Bool) // whether the preceding section could be a reference
  MaybeImage
  Emphasis
  Strong
  Strikethrough
  Math(String, Bool) // true for display math
  Code(String)
  Link(LinkData)
  Image(LinkData)
  FootnoteReference(String)
  TaskListMarker(Bool)
  InlineHtml
  OwnedInlineHtml(String)
  SynthesizeText(String)
  SynthesizeChar(Char)
  Html
  Text
  SoftBreak
  HardBreak(Bool) // true for backslash
  Paragraph
  TightParagraph
  Rule
  Heading(HeadingLevel, HeadingAttributes?)
  FencedCodeBlock(String)
  HtmlBlock
  BlockQuote(BlockQuoteKind?)
  List(Bool, UInt16, Int64) // is_tight, list character, list start index
  ListItem(Int32) // indent level
  FootnoteDefinition(String)
  MetadataBlock(MetadataBlockKind)
  DefinitionList(Bool) // is_tight
  MaybeDefinitionListTitle
  DefinitionListTitle
  DefinitionListDefinition(Int32)
  Table(Array[Alignment])
  TableHead
  TableRow
  TableCell
}

///|
fn item_body_is_maybe_inline(body : ItemBody) -> Bool {
  match body {
    MaybeEmphasis(_, _, _)
    | MaybeStrikethrough(_)
    | MaybeMath(_)
    | MaybeBracketMathOpen(_)
    | MaybeBracketMathClose(_)
    | MaybeSmartQuote(_, _, _)
    | MaybeCode(_, _)
    | MaybeHtml
    | MaybeLinkOpen
    | MaybeLinkClose(_)
    | MaybeImage => true
    _ => false
  }
}

///|
fn item_body_is_inline(body : ItemBody) -> Bool {
  match body {
    Emphasis
    | Strong
    | Strikethrough
    | Math(_, _)
    | Code(_)
    | Link(_)
    | Image(_)
    | FootnoteReference(_)
    | TaskListMarker(_)
    | InlineHtml
    | OwnedInlineHtml(_)
    | SynthesizeText(_)
    | SynthesizeChar(_)
    | Html
    | Text
    | SoftBreak
    | HardBreak(_) => true
    _ => item_body_is_maybe_inline(body)
  }
}

///|
priv struct LinkData {
  link_type : LinkType
  dest_url : String
  title : String
  id : String
}

///|
priv struct LinkDef {
  dest : String
  title : String
}

///|
priv struct HeadingAttributes {
  id : String?
  classes : Array[String]
  attrs : Array[(String, String?)]
}

///|
struct Allocations {
  refdefs : Map[String, LinkDef]
  footdefs : Set[String]
}
