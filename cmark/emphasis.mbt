//! Inline resolution pass 3: emphasis matching, hard breaks, and the
//! delimiter stacks.

///|
/// Tracks tree indices of code span delimiters of each length.
struct CodeDelims {
  inner : @hashmap.HashMap[Int32, @deque.Deque[Int32]]
  mut seen_first : Bool
}

///|
fn CodeDelims::new() -> CodeDelims {
  { inner: @hashmap.HashMap([]), seen_first: false, }
}

///|
fn CodeDelims::insert(self : CodeDelims, count : Int32, ix : Int32) -> Unit {
  if self.seen_first {
    self.inner.get_or_init(count, () => @deque.Deque([])).push_back(ix)
  } else {
    // Skip the first insert, since that delimiter will always
    // be an opener and not a closer.
    self.seen_first = true
  }
}

///|
fn CodeDelims::is_populated(self : CodeDelims) -> Bool {
  !self.inner.is_empty()
}

///|
fn CodeDelims::find(
  self : CodeDelims,
  open_ix : Int32,
  count : Int32,
) -> Int32? {
  guard self.inner.get(count) is Some(q) else { return None }
  while q.pop_front() is Some(ix) {
    if ix > open_ix {
      return Some(ix)
    }
  }
  None
}

///|
fn CodeDelims::clear(self : CodeDelims) -> Unit {
  self.inner.clear()
  self.seen_first = false
}

///|
/// Tracks brace contexts and delimiter length for math delimiters.
struct MathDelims {
  inner : @hashmap.HashMap[Int32, @deque.Deque[(Int32, Bool)]]
}

///|
fn MathDelims::new() -> MathDelims {
  { inner: @hashmap.HashMap([]), }
}

///|
fn MathDelims::insert(
  self : MathDelims,
  delim_is_display : Bool,
  brace_context : Int32,
  ix : Int32,
) -> Unit {
  self.inner
  .get_or_init(brace_context, () => @deque.Deque([]))
  .push_back((ix, delim_is_display))
}

///|
fn MathDelims::is_populated(self : MathDelims) -> Bool {
  !self.inner.is_empty()
}

///|
fn MathDelims::find(
  self : MathDelims,
  tree : Tree[Item],
  open_ix : Int32,
  is_display : Bool,
  brace_context : Int32,
) -> Int32? {
  guard self.inner.get(brace_context) is Some(q) else { return None }
  while q.pop_front() is Some((ix, delim_is_display)) {
    if ix <= open_ix || (is_display && tree.nodes[open_ix].next == Some(ix)) {
      continue
    }
    let usable = if is_display {
      delim_is_display
    } else {
      tree.nodes[open_ix].item.end != tree.nodes[ix].item.start
    }
    if usable {
      return Some(ix)
    }
    // if we can't use it, leave it in the queue as a tombstone
    q.push_front((ix, delim_is_display))
    break
  }
  None
}

///|
fn MathDelims::clear(self : MathDelims) -> Unit {
  self.inner.clear()
}

///|
fn Parser::handle_decorations_and_hard_break(self : Parser) -> Unit {
  let mut prev : Int32? = None
  let mut cur = self.tree.cur()
  let mut strike_open : Int32? = None

  let mut single_quote_open : Int32? = None
  let mut double_quote_open = false

  while cur is Some(cur_ix) {
    let node = self.tree.nodes[cur_ix]
    let item = node.item
    match item.body {
      MaybeStrikethrough => {
        if strike_open is Some(open) {
          if prev is Some(prev_ix) {
            self.tree.nodes[prev_ix].next = None
          }
          let opener = self.tree.nodes[open]
          opener.item.body = Strikethrough
          opener.item.end = item.end
          opener.child = opener.next
          opener.next = node.next
          strike_open = None
          prev = Some(open)
          cur = node.next
          continue
        }
        item.body = Text
        strike_open = Some(cur_ix)
      }
      MaybeSmartQuote('\'', can_open, can_close) => {
        if can_close && single_quote_open is Some(open) {
          self.tree.nodes[open].item.body = SynthesizeChar('‘')
          single_quote_open = None
        } else if can_open {
          single_quote_open = Some(cur_ix)
        }
        item.body = SynthesizeChar('’')
      }
      MaybeSmartQuote(_, can_open, can_close) =>
        if can_close && double_quote_open {
          double_quote_open = false
          item.body = SynthesizeChar('”')
        } else {
          double_quote_open = double_quote_open || can_open
          item.body = SynthesizeChar('“')
        }
      HardBreak(true) if node.next is None => item.body = SynthesizeChar('\\')
      _ => ()
    }
    prev = cur
    cur = node.next
  }
}

///|
fn Parser::handle_emphasis(self : Parser, preview : Bool) -> Unit {
  // Underscores can open repeatedly. Keep a stack per marker to avoid rescanning.
  let pending : FixedArray[Array[Int32]] = [[], [], [], []]
  let mut cur = self.tree.cur()
  let mut prev : Int32? = None
  while cur is Some(ix) {
    let node = self.tree.nodes[ix]
    if node.item.body is MaybeEmphasis(marker, can_open, can_close) {
      let item = node.item
      item.body = Text
      let (stack, body) = match marker {
        Asterisk => (pending[0], ItemBody::Emphasis)
        DoubleAsterisk => (pending[1], ItemBody::Strong)
        Underscore => (pending[2], ItemBody::Emphasis)
        DoubleUnderscore => (pending[3], ItemBody::Strong)
      }
      if can_close && stack.pop() is Some(opening) {
        let opener = self.tree.nodes[opening]
        // Discard intervening openers to prevent crossing pairs.
        for other in pending {
          while other.last() is Some(index) && index > opening {
            ignore(other.pop())
          }
        }
        let child = opener.next
        self.tree.nodes[prev.unwrap()].next = None
        opener.item.body = body
        opener.item.end = item.end
        opener.child = child
        opener.next = node.next
        prev = Some(opening)
        cur = node.next
        continue
      }
      if can_open {
        stack.push(ix)
      }
    }
    prev = cur
    cur = node.next
  }
  guard preview && prev is Some(last) else { return }
  let end = self.tree.nodes[last].item.end
  // Every surviving opener extends to the same tail; their ranges nest.
  for i, stack in pending {
    for ix in stack {
      let opener = self.tree.nodes[ix]
      if opener.next is None {
        opener.item.end = opener.item.start
        continue
      }
      if self.text.get(opener.item.end) is Some(c) && c.is_ascii_whitespace() {
        continue
      }
      opener.item.body = if i == 0 || i == 2 { Emphasis } else { Strong }
      opener.item.end = end
      opener.child = opener.next
      opener.next = None
    }
  }
}
