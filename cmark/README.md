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

Inline emphasis pairs identical `*`, `_`, `**`, or `__` delimiters. Pairs can
nest. If pairs would cross, the first to close wins. Unmatched delimiters and
runs of three or more identical markers remain literal text.

`next_event_range` returns half-open UTF-16 offsets: `source[start:end]`
selects the corresponding Markdown.
