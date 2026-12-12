//! Inline resolution pass 3: emphasis matching, hard breaks, and the
//! delimiter stacks.

///|
type InlineStack = Array[(Int32, Int32)]

///|
fn EmphasisMarker::strong_delimiter(self : EmphasisMarker) -> String {
  match self {
    Asterisk => "**"
    Underscore => "__"
  }
}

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
  while true {
    guard self.inner.get(count) is Some(q) else { return None }
    guard q.pop_front() is Some(ix) else { return None }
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
  while true {
    guard self.inner.get(brace_context) is Some(q) else { return None }
    guard q.pop_front() is Some((ix, delim_is_display)) else { return None }
    if ix <= open_ix || (is_display && tree.nodes[open_ix].next == Some(ix)) {
      continue
    }
    let nonempty = tree.nodes[open_ix].item.end != tree.nodes[ix].item.start
    guard !((!is_display && nonempty) || (is_display && delim_is_display)) else {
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

  while true {
    guard cur is Some(cur_ix) else { break }
    let item = self.tree.nodes[cur_ix].item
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
      }
      MaybeSmartQuote(c, can_open, can_close) => {
        let body = if c == '\'' {
          if single_quote_open is Some(_) && can_close {
            let open_ix = single_quote_open.unwrap()
            self.tree.nodes[open_ix].item.body = SynthesizeChar('‘')
            single_quote_open = None
            SynthesizeChar('’')
          } else {
            if can_open {
              single_quote_open = Some(cur_ix)
            }
            SynthesizeChar('’')
          }
          // double quote
        } else if can_close && double_quote_open {
          double_quote_open = false
          SynthesizeChar('”')
        } else {
          if can_open && !double_quote_open {
            double_quote_open = true
          }
          SynthesizeChar('“')
        }
        self.tree.nodes[cur_ix].item.body = body
        prev = cur
        cur = self.tree.nodes[cur_ix].next
      }
      HardBreak(true) => {
        if self.tree.nodes[cur_ix].next is None {
          self.tree.nodes[cur_ix].item.body = SynthesizeChar('\\')
        }
        prev = cur
        cur = self.tree.nodes[cur_ix].next
      }
      _ => {
        prev = cur
        cur = self.tree.nodes[cur_ix].next
      }
    }
  }
  discard_strike_runs(stack, self.tree, 0)
}

///|
fn Parser::handle_flat_emphasis(self : Parser) -> Unit raise SyntaxError {
  let mut strong : (Int32, EmphasisMarker)? = None
  let mut star : Int32? = None
  let mut underscore : Int32? = None
  let mut last_pair : (Int32, Int32)? = None
  let mut cur = self.tree.cur()
  let mut prev : Int32? = None
  while cur is Some(ix) {
    let node = self.tree.nodes[ix]
    if node.item.body is MaybeEmphasis(marker, count) {
      let item = node.item
      guard count <= 2 else {
        raise SyntaxError::InvalidEmphasisRun(item.start, item.end)
      }
      let opening = if count == 2 {
        if strong is Some((opening, expected)) {
          guard expected == marker else {
            raise SyntaxError::MismatchedEmphasis(
              item.start,
              item.end,
              expected=expected.strong_delimiter(),
              found=marker.strong_delimiter(),
            )
          }
          strong = None
          Some(opening)
        } else {
          strong = Some((ix, marker))
          None
        }
      } else if strong is Some(_) {
        // Resolve single markers in the Strong node's own inline scope.
        None
      } else {
        item.body = Text
        let pending = if marker == Asterisk { star } else { underscore }
        if pending is None {
          if marker == Asterisk {
            star = Some(ix)
          } else {
            underscore = Some(ix)
          }
        }
        pending
      }
      if opening is Some(opening) {
        let opener = self.tree.nodes[opening]
        let start = opener.item.start
        if self.tree.spine.any(i => {
            self.tree.nodes[i].item.body is (Emphasis | Strong)
          }) {
          raise SyntaxError::NestedEmphasis(start, start + count)
        }
        if last_pair is Some((inner, end)) && inner > start {
          raise SyntaxError::NestedEmphasis(inner, end)
        }
        last_pair = Some((start, start + count))
        // A pending marker inside this pair cannot close outside it.
        if star is Some(i) && self.tree.nodes[i].item.start >= start {
          star = None
        }
        if underscore is Some(i) && self.tree.nodes[i].item.start >= start {
          underscore = None
        }
        let child = opener.next
        self.tree.nodes[prev.unwrap()].next = None
        opener.item.body = if count == 2 { Strong } else { Emphasis }
        opener.item.end = item.end
        opener.child = child
        opener.next = node.next
        prev = Some(opening)
        cur = node.next
        continue
      }
    }
    prev = cur
    cur = node.next
  }
  if strong is Some((ix, _)) {
    let item = self.tree.nodes[ix].item
    raise SyntaxError::UnclosedEmphasis(item.start, item.end)
  }
}
