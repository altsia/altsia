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
  match unit {
    '\n' | '\r' => {
      guard !is_active_mode(mode) else { return BreakWith(ix, None) }

      let mut i = ix
      let eol_len = scan_eol(input.exact_view(start=ix)).unwrap()

      let end_ix = ix + eol_len
      let trailing_backslashes = scan_rev_while(
        input.exact_view(start=0, end=ix),
        b => b == '\\',
      )
      if trailing_backslashes % 2 == 1 && end_ix < limit {
        i -= 1
        self.tree.append_text(state.begin_text, i)
        return BreakWith(
          end_ix,
          Some(Item::{ start: i, end: end_ix, body: HardBreak(true), }),
        )
      }

      let is_scan = is_scan_mode(mode)
      if is_scan && state.pipes > 0 {
        // check if we may be parsing a table
        let next_line_ix = ix + eol_len
        let line_start = LineStart::new(input.exact_view(start=next_line_ix))
        if line_start.scan_containers(self.tree) == self.tree.spine_len() {
          let table_head_ix = next_line_ix + line_start.offset()
          let (separator_len, alignment) = scan_table_head(
            input.exact_view(start=table_head_ix),
          )

          if separator_len > 0 {
            // computing header count from number of pipes
            let header_count = count_header_cols(
              input,
              state.pipes,
              start,
              state.last_pipe_ix,
            )

            // make sure they match the number of columns
            if alignment.length() == header_count {
              let end_ix = table_head_ix + separator_len
              return BreakWith(
                end_ix,
                Some(Item::{ start: i, end: end_ix, body: Table(alignment), }),
              )
            }
          }
        }
      }

      let trailing_whitespace = scan_rev_while(
        input.exact_view(start=0, end=ix),
        c => c.is_ascii_whitespace_no_nl(),
      )
      if trailing_whitespace >= 2 {
        i -= trailing_whitespace
        self.tree.append_text(state.begin_text, i)
        return BreakWith(
          end_ix,
          Some(Item::{ start: i, end: end_ix, body: HardBreak(false), }),
        )
      }

      self.tree.append_text(state.begin_text, ix - trailing_whitespace)

      BreakWith(end_ix, Some(Item::{ start: i, end: end_ix, body: SoftBreak, }))
    }
    '\\' => {
      let is_escape = ix + 1 < limit &&
        is_ascii_punctuation(input.unsafe_get(ix + 1).to_int())
      guard is_escape else { return Continue(0) }
      self.tree.append_text(state.begin_text, ix)
      let escaped = input.unsafe_get(ix + 1)
      if self.options.contains(enable_math(Bracket)) {
        let delimiter : ItemBody? = match escaped {
          '(' => Some(MaybeBracketMathOpen(Round))
          ')' => Some(MaybeBracketMathClose(Round))
          '[' => Some(MaybeBracketMathOpen(Square))
          ']' => Some(MaybeBracketMathClose(Square))
          _ => None
        }
        if delimiter is Some(body) {
          ignore(self.tree.append(Item::{ start: ix, end: ix + 2, body, }))
          state.begin_text = ix + 2
          return Continue(1)
        }
      }
      if escaped == '`' {
        let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 2), '`')
        ignore(
          self.tree.append(Item::{
            start: ix + 1,
            end: ix + count + 1,
            body: MaybeCode(count, true),
          }),
        )
        state.begin_text = ix + 1 + count
        Continue(count)
      } else {
        let in_table = is_active_mode(mode)
        if escaped == '|' && in_table {
          // backslash escaped pipes in tables aren't "real" backslash escapes
          state.begin_text = ix + 1
          Continue(1)
        } else {
          let is_double_escape = ix + 2 < limit &&
            escaped == '\\' &&
            input.unsafe_get(ix + 2) == '|' &&
            in_table
          if is_double_escape {
            // To parse `\\|`, discard the backslashes and parse the `|` that follows it.
            state.begin_text = ix + 2
            Continue(2)
          } else {
            state.begin_text = ix + 1
            Continue(1)
          }
        }
      }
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
      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append({
          start: ix,
          end: ix + count,
          body: MaybeEmphasis(marker, can_open, can_close),
        }),
      )
      state.begin_text = ix + count
      Continue(count - 1)
    }
    '~' => {
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), unit)
      if count <= 2 {
        self.tree.append_text(state.begin_text, ix)
        for k in 0..<count {
          ignore(
            self.tree.append(Item::{
              start: ix + k,
              end: ix + k + 1,
              body: MaybeStrikethrough(count - k),
            }),
          )
        }
        state.begin_text = ix + count
      }
      Continue(count - 1)
    }
    '$' => {
      // 0xFF represents the root brace context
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

      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{
          start: ix,
          end: ix + 1,
          body: MaybeMath(brace_context),
        }),
      )
      state.begin_text = ix + 1
      Continue(0)
    }
    '{' => {
      if self.brace_context_stack.length() == MATH_BRACE_CONTEXT_MAX_NESTING {
        self.brace_context_stack.push(self.brace_context_next & 0xff)
        self.brace_context_next = MATH_BRACE_CONTEXT_MAX_NESTING
      } else if self.brace_context_stack.length() >
        MATH_BRACE_CONTEXT_MAX_NESTING {
        // When we reach the limit of nesting, switch from actually matching
        // braces to just counting them.
        self.brace_context_next += 1
      } else if !self.brace_context_stack.is_empty() {
        // Store nothing if no math environment has been reached yet.
        self.brace_context_stack.push(self.brace_context_next & 0xff)
        self.brace_context_next += 1
      }
      Continue(0)
    }
    '}' => {
      if self.brace_context_stack.length() == 1 {
        // Unbalanced Braces
        self.brace_context_stack[0] = (self.brace_context_stack[0] - 1) & 0xff
      } else if self.brace_context_stack.length() >
        MATH_BRACE_CONTEXT_MAX_NESTING {
        if self.brace_context_next <= MATH_BRACE_CONTEXT_MAX_NESTING {
          ignore(self.brace_context_stack.pop())
        } else {
          self.brace_context_next -= 1
        }
      } else {
        ignore(self.brace_context_stack.pop())
      }
      Continue(0)
    }
    '`' => {
      self.tree.append_text(state.begin_text, ix)
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), '`')
      ignore(
        self.tree.append(Item::{
          start: ix,
          end: ix + count,
          body: MaybeCode(count, false),
        }),
      )
      state.begin_text = ix + count
      Continue(count - 1)
    }
    '<' => {
      let not_backslash = limit <= ix + 1 || input.unsafe_get(ix + 1) != '\\'
      guard not_backslash else { return Continue(0) }
      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{ start: ix, end: ix + 1, body: MaybeHtml, }),
      )
      state.begin_text = ix + 1
      Continue(0)
    }
    '!' => {
      guard ix + 1 < limit && input.unsafe_get(ix + 1) == '[' else {
        return Continue(0)
      }
      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{ start: ix, end: ix + 2, body: MaybeImage, }),
      )
      state.begin_text = ix + 2
      Continue(1)
    }
    '[' => {
      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{ start: ix, end: ix + 1, body: MaybeLinkOpen, }),
      )
      state.begin_text = ix + 1
      Continue(0)
    }
    ']' => {
      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{
          start: ix,
          end: ix + 1,
          body: MaybeLinkClose(true),
        }),
      )
      state.begin_text = ix + 1
      Continue(0)
    }
    '|' =>
      if ix != 0 && input.unsafe_get(ix - 1) == '\\' {
        Continue(0)
      } else {
        let in_table = is_active_mode(mode)
        if in_table {
          BreakWith(ix, None)
        } else {
          state.last_pipe_ix = ix
          state.pipes += 1
          Continue(0)
        }
      }
    '.' => {
      let is_ellipsis = ix + 2 < limit &&
        input.unsafe_get(ix + 1) == '.' &&
        input.unsafe_get(ix + 2) == '.'
      guard is_ellipsis else { return Continue(0) }
      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{
          start: ix,
          end: ix + 3,
          body: SynthesizeChar('…'),
        }),
      )
      state.begin_text = ix + 3
      Continue(2)
    }
    '-' => {
      let count = 1 + scan_ch_repeat(input.exact_view(start=ix + 1), '-')
      if count == 1 {
        Continue(0)
      } else {
        let itembody = if count == 2 {
          SynthesizeChar('–')
        } else if count == 3 {
          SynthesizeChar('—')
        } else {
          let (ems, ens) = match count % 6 {
            0 | 3 => (count / 3, 0)
            2 | 4 => (0, count / 2)
            1 => (count / 3 - 1, 2)
            _ => (count / 3, 1)
          }
          let buf = StringBuilder()
          for _ in 0..<ems {
            buf.write_char('—')
          }
          for _ in 0..<ens {
            buf.write_char('–')
          }
          SynthesizeText(buf.to_string())
        }

        self.tree.append_text(state.begin_text, ix)
        ignore(
          self.tree.append(Item::{ start: ix, end: ix + count, body: itembody, }),
        )
        state.begin_text = ix + count
        Continue(count - 1)
      }
    }
    '\'' | '"' => {
      let (can_open, can_close) = delimiter_bounds(input, start, ix, 1, mode)

      self.tree.append_text(state.begin_text, ix)
      ignore(
        self.tree.append(Item::{
          start: ix,
          end: ix + 1,
          body: MaybeSmartQuote(unit, can_open, can_close),
        }),
      )
      state.begin_text = ix + 1

      Continue(0)
    }
    _ => Continue(0)
  }
}
