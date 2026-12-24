///|
test "stable HTML is reused until a definition changes earlier output" {
  let mut calls = 0
  let hooks = @cmark.Hooks::new(math=(_, _) => {
    calls += 1
    Some("M")
  })
  let stream = @cmark.HtmlStream::new(hooks~)
  let prefix = "$x$ [a][id]\n\n"
  let first = stream.render(prefix + "b")
  assert_eq(first.stable, "<p>M [a][id]</p>\n")
  let second = stream.render(prefix + "bc")
  assert_eq(second.stable, first.stable)
  assert_eq(calls, 1)
  let resolved = stream.render(prefix + "bc\n\n[id]: /url")
  assert_eq(resolved.stable, "")
  assert_true(resolved.pending.contains("<a href=\"/url\">a</a>"))
  assert_eq(calls, 2)
}

///|
test "previews never alter the final source" {
  for
    (source, expected) in [
      ("a $x", "<p>a </p>\n"),
      ("a $x\n ", "<p>a </p>\n"),
      ("a **x\n  ", "<p>a <strong>x</strong></p>\n"),
      ("a [x](url\n ", "<p>a x</p>\n"),
      ("a \\(x", "<p>a </p>\n"),
      ("a $$x\n\ny", "<p>a </p>\n"),
      ("🚀$$x\n\ny", "<p>🚀</p>\n"),
      ("a \\[x\n\ny", "<p>a </p>\n"),
      ("`$x", "<p><code>$x</code></p>\n"),
      ("**bold*", "<p><strong>bold</strong></p>\n"),
      ("*it", "<p><em>it</em></p>\n"),
      ("[label](https://", "<p>label</p>\n"),
      ("[label](a(b", "<p>label</p>\n"),
      ("[label](a(b text", "<p>[label](a(b text</p>\n"),
      ("```js\nx\n``", "<pre><code class=\"language-js\">x\n</code></pre>\n"),
    ] {
    let stream = @cmark.HtmlStream::new()
    assert_eq(stream.render(source).pending, expected)
    let done = stream.render(source, done=true)
    assert_eq(done.pending, "")
    assert_eq(
      done.stable,
      @cmark.render(@cmark.parse(source, @cmark.Options::kfc())),
    )
  }
}

///|
test "an open formula can still consume table separators" {
  let stream = @cmark.HtmlStream::new()
  let row = "|a|b|\n|---|---|\n|$x|y"
  assert_true(stream.render(row).pending.contains("<td></td><td></td>"))
  let closed = stream.render(row + "$")
  assert_true(closed.pending.contains(">x|y</span>"))
  let done = stream.render(row, done=true)
  assert_true(done.stable.contains("<td>$x</td><td>y</td>"))
}

///|
test "chunk boundaries do not affect the final HTML" {
  let stream = @cmark.HtmlStream::new()
  for
    source in [
      "开头\n\nterm\n\n: definition", "intro\n\n- a\n- b\n\n- c\n\nend", "intro\n\n$$x\n\ny$$\n\nend",
      "a[^a]\n\ntext\n\n[^a]: note", "---\nkey: value\n\nother: value\n---\n\nend",
    ] {
    for i in 1..<=source.length() {
      ignore(stream.render(source[:i].to_owned()))
    }
    let done = stream.render(source, done=true)
    assert_eq(
      done.stable,
      @cmark.render(@cmark.parse(source, @cmark.Options::kfc())),
    )
  }
}
