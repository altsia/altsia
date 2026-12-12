///|
test "unmatched and unsupported emphasis markers remain literal" {
  for source in ["*foo", "foo_bar", "**foo", "foo__", "**foo__", "**foo*", "***foo***", "___foo___"] {
    let events = @cmark.parse(source, @cmark.Options::kfc())
    assert_eq(@cmark.render(events), "<p>\{source}</p>\n")
  }
}

///|
test "matching pairs nest and the first closer wins across marker lengths" {
  for (source, expected) in [
    ("*foo_bar*", "<em>foo_bar</em>"),
    ("**foo *bar*", "**foo <em>bar</em>"),
    ("*a__b*c__", "<em>a__b</em>c__"),
    ("**a__b__c**", "<strong>a<strong>b</strong>c</strong>"),
    ("**foo *bar* baz**", "<strong>foo <em>bar</em> baz</strong>"),
  ] {
    let events = @cmark.parse(source, @cmark.Options::kfc())
    assert_eq(@cmark.render(events), "<p>\{expected}</p>\n")
  }
}
