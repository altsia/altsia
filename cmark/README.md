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

`*` and `**` can open or close emphasis anywhere. `_` and `__` follow
CommonMark’s opening and closing conditions, so `foo_bar_baz` stays literal.
A closer pairs with the nearest identical opener. Pairs can nest but cannot
cross. Unmatched markers and runs of three or more stay literal.

`next_event_range` returns half-open UTF-16 offsets: `source[start:end]`
selects the corresponding Markdown.
