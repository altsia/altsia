//! ASCII marker handling for `parse_line`.

///|
fn FirstPass::handle_special_ascii(
  self : FirstPass,
  ix : Int32,
  unit : UInt16,
  mode : TableParseMode,
  limit : Int32,
  start : Int32,
  state : LineState,
) -> ParseLineAction {
  let input = self.text.exact_view(start=0, end=limit)
  fn emit(body : ItemBody, width : Int32) -> ParseLineAction {
    self.tree.append_text(state.begin_text, ix)
    ignore(self.tree.append({ start: ix, end: ix + width, body, }))
    state.begin_text = ix + width
    Continue(width - 1)
  }
  match unit {
    '\n' | '\r' => {
      guard !(mode is Active) else { return BreakWith(ix, None) }
      let end = ix + scan_eol(input.exact_view(start=ix)).unwrap()
      let prefix = input.exact_view(end=ix)
      if end < limit && scan_rev_while(prefix, b => b == '\\') % 2 == 1 {
        self.tree.append_text(state.begin_text, ix - 1)
        return BreakWith(
          end,
          Some({ start: ix - 1, end, body: HardBreak(true), }),
        )
      }
      if mode is Scan && state.pipes > 0 {
        let line = LineStart::new(input.exact_view(start=end))
        if line.scan_containers(self.tree) == self.tree.spine_len() {
          let head = end + line.offset()
          let (length, alignment) = scan_table_head(
            input.exact_view(start=head),
          )
          if length > 0 &&
            alignment.length() ==
            count_header_cols(input, state.pipes, start, state.last_pipe_ix) {
            let end = head + length
            return BreakWith(
              end,
              Some({ start: ix, end, body: Table(alignment), }),
            )
          }
        }
      }
      let spaces = scan_rev_while(prefix, c => c.is_ascii_whitespace_no_nl())
      self.tree.append_text(state.begin_text, ix - spaces)
      let item : Item = if spaces >= 2 {
        { start: ix - spaces, end, body: HardBreak(false), }
      } else {
        { start: ix, end, body: SoftBreak, }
      }
      BreakWith(end, Some(item))
    }
    '\\' => {
      guard input.get(ix + 1) is Some(escaped) &&
        is_ascii_punctuation(escaped.to_int()) else {
        return Continue(0)
      }
      if self.options.contains(enable_math(Bracket)) {
        match escaped {
          '(' => return emit(MaybeBracketMathOpen(Round), 2)
          ')' => return emit(MaybeBracketMathClose(Round), 2)
          '[' => return emit(MaybeBracketMathOpen(Square), 2)
          ']' => return emit(MaybeBracketMathClose(Square), 2)
          _ => ()
        }
      }
      self.tree.append_text(state.begin_text, ix)
      if escaped == '`' {
        let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 2), '`')
        ignore(
          self.tree.append({
            start: ix + 1,
            end: ix + count + 1,
            body: MaybeCode(count, true),
          }),
        )
        state.begin_text = ix + 1 + count
        return Continue(count)
      }
      // In a table, `\\|` drops both backslashes and keeps the pipe as text.
      let skip = if mode is Active &&
        escaped == '\\' &&
        input.get(ix + 2) == Some('|') {
        2
      } else {
        1
      }
      state.begin_text = ix + skip
      Continue(skip)
    }
    '*' | '_' => {
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), unit)
      let marker : EmphasisMarker = match (unit, count) {
        ('*', 1) => Asterisk
        ('*', 2) => DoubleAsterisk
        ('_', 1) => Underscore
        ('_', 2) => DoubleUnderscore
        _ => return Continue(count - 1)
      }
      let (can_open, can_close) = if unit == '_' {
        delimiter_bounds(input, start, ix, count, mode)
      } else {
        (true, true)
      }
      guard can_open || can_close else { return Continue(count - 1) }
      emit(MaybeEmphasis(marker, can_open, can_close), count)
    }
    '~' => {
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), unit)
      guard count <= 2 else { return Continue(count - 1) }
      self.tree.append_text(state.begin_text, ix)
      for k in 0..<count {
        ignore(
          self.tree.append({
            start: ix + k,
            end: ix + k + 1,
            body: MaybeStrikethrough(count - k),
          }),
        )
      }
      state.begin_text = ix + count
      Continue(count - 1)
    }
    '$' => {
      // 0xFF represents the root brace context.
      let brace_context = if self.brace_context_stack.length() >
        MATH_BRACE_CONTEXT_MAX_NESTING {
        self.brace_context_next & 0xff
      } else {
        self.brace_context_stack
        .last()
        .unwrap_or_else(() => {
          self.brace_context_stack.push(0xff)
          0xff
        })
      }
      emit(MaybeMath(brace_context), 1)
    }
    '{' => {
      let depth = self.brace_context_stack.length()
      if depth == MATH_BRACE_CONTEXT_MAX_NESTING {
        self.brace_context_stack.push(self.brace_context_next & 0xff)
        self.brace_context_next = MATH_BRACE_CONTEXT_MAX_NESTING
      } else if depth > MATH_BRACE_CONTEXT_MAX_NESTING {
        // Past the nesting limit, count braces without storing contexts.
        self.brace_context_next += 1
      } else if depth > 0 {
        self.brace_context_stack.push(self.brace_context_next & 0xff)
        self.brace_context_next += 1
      }
      Continue(0)
    }
    '}' => {
      let depth = self.brace_context_stack.length()
      if depth == 1 {
        self.brace_context_stack[0] = (self.brace_context_stack[0] - 1) & 0xff
      } else if depth > MATH_BRACE_CONTEXT_MAX_NESTING &&
        self.brace_context_next > MATH_BRACE_CONTEXT_MAX_NESTING {
        self.brace_context_next -= 1
      } else {
        ignore(self.brace_context_stack.pop())
      }
      Continue(0)
    }
    '`' => {
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), '`')
      emit(MaybeCode(count, false), count)
    }
    '<' if input.get(ix + 1) != Some('\\') => emit(MaybeHtml, 1)
    '!' if input.get(ix + 1) == Some('[') => emit(MaybeImage, 2)
    '[' => emit(MaybeLinkOpen, 1)
    ']' => emit(MaybeLinkClose(true), 1)
    '|' if input.get(ix - 1) != Some('\\') => {
      guard !(mode is Active) else { return BreakWith(ix, None) }
      state.last_pipe_ix = ix
      state.pipes += 1
      Continue(0)
    }
    '.' if input.get(ix + 1) == Some('.') && input.get(ix + 2) == Some('.') =>
      emit(SynthesizeChar('…'), 3)
    '-' => {
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), '-')
      let (ems, ens) = match count {
        1 => return Continue(0)
        2 => return emit(SynthesizeChar('–'), 2)
        3 => return emit(SynthesizeChar('—'), 3)
        _ =>
          match count % 6 {
            0 | 3 => (count / 3, 0)
            2 | 4 => (0, count / 2)
            1 => (count / 3 - 1, 2)
            _ => (count / 3, 1)
          }
      }
      let buf = StringBuilder()
      for _ in 0..<ems {
        buf.write_char('—')
      }
      for _ in 0..<ens {
        buf.write_char('–')
      }
      emit(SynthesizeText(buf.to_string()), count)
    }
    '\'' | '"' => {
      let (can_open, can_close) = delimiter_bounds(input, start, ix, 1, mode)
      emit(MaybeSmartQuote(unit, can_open, can_close), 1)
    }
    _ => Continue(0)
  }
}
