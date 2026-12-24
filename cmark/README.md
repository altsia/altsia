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

## Streaming HTML

Use one `HtmlStream` per document, with the same hooks throughout. In JavaScript:

```js
const update = createHtmlStream(hooks);
const { stable, pending } = update('Intro.\n\n**Hello');
const done = update('Intro.\n\n**Hello**', true);
```

Each call takes the entire Markdown snapshot. `stable + pending` is the current
HTML, not a delta. Reuse the previous stable prefix only if it still matches:
edits and link or footnote definitions can invalidate it. KFC definition lists
can claim the preceding paragraph across blank lines, so a blank line alone
is not sufficient to commit that paragraph.

The preview hides open formulas, presents unfinished link labels without a
partial destination, and formats open code and emphasis. A literal `$` can
therefore hide text temporarily; escape it as `\$` when it is not math.
`stable` is a string prefix, not necessarily a balanced DOM fragment. Raw HTML
and hook output can open an element in one part and close it in the other.
For such output, parse the concatenated HTML before reconciling DOM nodes.

Pass `true` on completion or cancellation to render the original syntax
without preview repairs. The final frame has an empty `pending`.
