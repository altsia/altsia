//! Inline resolution pass 3: emphasis matching, hard breaks, and the
//! delimiter stacks.

///|
type InlineStack = Array[(Int32, Int32)]

///|
fn discard_strike_runs(
  stack : InlineStack,
  tree : Tree[Item],
  keep : Int32,
) -> Unit {
  while stack.length() > keep {
    let (start, count) = stack.pop().unwrap()
    for i in 0..<count {
      tree.nodes[start + i].item.body = Text
    }
  }
}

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
  let stack = self.inline_stack

  let mut single_quote_open : Int32? = None
  let mut double_quote_open = false

  while cur is Some(cur_ix) {
    let node = self.tree.nodes[cur_ix]
    let item = node.item
    match item.body {
      MaybeStrikethrough(count) => {
        let last = cur_ix + count - 1
        cur = self.tree.nodes[last].next
        let mut i = stack.length() - 1
        while i >= 0 && stack[i].1 != count {
          i -= 1
        }
        if i >= 0 {
          discard_strike_runs(stack, self.tree, i + 1)
          let (open, _) = stack.pop().unwrap()
          if prev is Some(prev_ix) {
            self.tree.nodes[prev_ix].next = None
          }
          self.tree.nodes[open].item.body = Strikethrough
          self.tree.nodes[open].item.end = self.tree.nodes[last].item.end
          self.tree.nodes[open].child = Some(open + count)
          self.tree.nodes[open].next = cur
          prev = Some(open)
        } else {
          stack.push((cur_ix, count))
          prev = Some(last)
        }
        continue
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
  discard_strike_runs(stack, self.tree, 0)
}

///|
fn Parser::handle_emphasis(self : Parser) -> Unit {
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
}
