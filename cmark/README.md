# kokic/cmark

A MoonBit Markdown parser implementing
[Kodama Flavored CommonMark (KFC)](https://github.com/kodama-community/kodama/blob/main/vendor/KFC.md). See the linked
specification for syntax rules.

## Usage

```moonbit
let options = @cmark.Options::empty()
options.insert(@cmark.enable_tables())
options.insert(@cmark.enable_footnotes())
options.insert(@cmark.enable_math(Both))
let events = @cmark.parse(markdown, options)
```

Math is off by default. Choose `Dollar` for `$…$` and `$$…$$`, `Bracket`
for `\(…\)` and `\[…\]`, or `Both` to accept either style.

`parse` and `event_dump` raise `SyntaxError` for invalid emphasis. Streaming
parsers created with `new_parser` report errors during `next_event` or
`next_event_range`; consuming a prefix does not check the rest of the document.
Event and error ranges are half-open UTF-16 offsets: `source[start:end]`
selects the corresponding Markdown.
