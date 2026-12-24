//! Paragraph, table, and line parsing: leaf-block production inside the
//! first pass.

///|
/// Scanning modes for `parse_line`.
priv enum TableParseMode {
  /// Inside a paragraph, scanning for table headers.
  Scan
  /// Inside a table.
  Active
  /// Inside a paragraph, not scanning for table headers.
  Disabled
}

///|
/// footnote definitions and GFM quote markers can be "interrupted"
/// like paragraphs, but otherwise can't have other blocks after them.
fn FirstPass::scan_next_line_or_lazy_continuation(
  self : FirstPass,
  text : StringView,
) -> LineStart? {
  let line_start = LineStart::new(text)
  let tree_position = line_start.scan_containers(self.tree)
  let current_container = tree_position == self.tree.spine_len()
  let interrupted = !line_start.scan_space(4) &&
    self.scan_paragraph_interrupt(
      text.exact_view(start=line_start.offset()),
      current_container,
      tree_position,
    )
  let blank = scan_blank_line(text.exact_view(start=line_start.offset()))
    is Some(_)
  guard !(interrupted || blank) else { None }
  line_start.scan_all_space()
  Some(line_start)
}

///|
/// Returns the offset of the first line after the table.
fn FirstPass::parse_table(
  self : FirstPass,
  table_cols : Int32,
  head_start : Int32,
  body_start : Int32,
) -> Int32? {
  // One padding budget for the whole table bounds quadratic growth.
  let max_autocompleted_cells = 1 << 18
  guard self.parse_table_row_inner(
      head_start,
      table_cols,
      TableHead,
      max_autocompleted_cells,
    )
    is Some((_, head_remaining)) else {
    None
  }
  let ix = for ix = body_start, remaining = head_remaining {
    match self.parse_table_row(ix, table_cols, remaining) {
      Some((next_ix, next_remaining)) => continue next_ix, next_remaining
      None => break ix
    }
  }

  self.pop(ix)
  Some(ix)
}

///|
/// Call this when containers are taken care of.
fn FirstPass::parse_table_row_inner(
  self : FirstPass,
  ix : Int32,
  row_cells : Int32,
  row_body : ItemBody,
  remaining : Int32,
) -> (Int32, Int32)? {
  let mut ix = ix

  let input = self.text
  let row_start = ix
  let row_end = ix +
    scan_while(input.exact_view(start=ix), c => c != '\r' && c != '\n')
  let pipes = self.table_pipes(
    input.exact_view(start=ix, end=row_end),
    preview=self.preview && row_end == input.length(),
  )
  let mut pipe = 0
  let mut cells = 0
  let mut final_cell_ix : Int32? = None

  let old_cur = self.tree.cur()
  ignore(self.tree.append(Item::{ start: ix, end: 0, body: row_body, }))
  ignore(self.tree.push())

  while true {
    if pipes.get(pipe) == Some(ix - row_start) {
      ix += 1
      pipe += 1
    }
    let start_ix = ix
    ix += scan_whitespace_no_nl(input.exact_view(start=ix))

    if scan_eol(input.exact_view(start=ix)) is Some(eol_len) {
      ix += eol_len
      break
    }

    let cell_ix = self.tree.append(Item::{
      start: start_ix,
      end: ix,
      body: TableCell,
    })
    ignore(self.tree.push())
    let cell_end = pipes.get(pipe).map_or(row_end, p => row_start + p)
    self.brace_context_stack.clear()
    self.brace_context_next = 0
    let (next_ix, _brk) = self.parse_line(ix, Some(cell_end), Active)

    self.tree.nodes[cell_ix].item.end = next_ix
    ignore(self.tree.pop())

    ix = next_ix
    cells += 1

    if cells == row_cells {
      final_cell_ix = Some(cell_ix)
    }
  }

  if old_cur is Some(cur) {
    if cells == 0 {
      ignore(self.pop(ix))
      self.tree.nodes[cur].next = None
      return None
    }
  }

  // fill empty cells if needed
  let mut remaining = remaining
  for _ in cells..<row_cells {
    guard remaining > 0 else { return None }
    remaining -= 1
    ignore(self.tree.append(Item::{ start: ix, end: ix, body: TableCell, }))
  }

  // drop excess cells
  if final_cell_ix is Some(cell_ix) {
    self.tree.nodes[cell_ix].next = None
  }

  ignore(self.pop(ix))

  Some((ix, remaining))
}

///|
/// Returns the first offset after the row and the remaining padding budget.
fn FirstPass::parse_table_row(
  self : FirstPass,
  ix : Int32,
  row_cells : Int32,
  remaining : Int32,
) -> (Int32, Int32)? {
  let mut ix = ix
  let input = self.text
  let line_start = LineStart::new(input.exact_view(start=ix))
  let tree_position = line_start.scan_containers(self.tree)
  let current_container = tree_position == self.tree.spine_len()
  guard current_container else { return None }
  line_start.scan_all_space()
  ix += line_start.offset()
  guard !scan_paragraph_interrupt_no_table(
    input.exact_view(start=ix),
    current_container,
    self.options.contains(enable_footnotes()),
    self.options.contains(enable_definition_list()),
    self.tree,
    tree_position,
  ) else {
    return None
  }

  self.parse_table_row_inner(ix, row_cells, TableRow, remaining)
}

///|
/// Returns offset of line start after paragraph.
fn FirstPass::parse_paragraph(
  self : FirstPass,
  start_ix : Int32,
  tasklist_marker : Item?,
) -> Int32 {
  let body = {
    guard self.tree.peek_up() is Some(idx) else {
      self.finish_list(start_ix)
      Paragraph
    }
    let is_deflist = self.tree.nodes[idx].item.body is DefinitionList(_)
    let cur_is_def = self.tree
      .cur()
      .map_or(true, idx2 => {
        self.tree.nodes[idx2].item.body is DefinitionListDefinition(_)
      })
    if is_deflist && cur_is_def {
      // blank lines between the previous definition and this one don't count
      self.last_line_blank = false
      MaybeDefinitionListTitle
    } else {
      self.finish_list(start_ix)
      Paragraph
    }
  }
  let node_ix = self.tree.append(Item::{ start: start_ix, end: 0, body, })
  ignore(self.tree.push())

  if tasklist_marker is Some(item) {
    ignore(self.tree.append(item))
  }

  let input = self.text
  let mut ix = start_ix
  let mut protected_until = start_ix
  while true {
    let scan_mode = if self.options.contains(enable_tables()) && ix == start_ix {
      Scan
    } else {
      Disabled
    }
    let (next_ix, brk) = self.parse_line(ix, None, scan_mode)

    // break out when we find a table
    if brk is Some(brk_item) {
      if brk_item.body is Table(alignment) {
        let table_cols = alignment.length()
        self.tree.nodes[node_ix].item.body = Table(alignment)
        // this clears out any stuff we may have appended
        self.tree.nodes[node_ix].child = None
        ignore(self.tree.pop())
        let is_maybe_title = body is MaybeDefinitionListTitle
        if is_maybe_title {
          self.finish_list(ix)
        }
        ignore(self.tree.push())
        if self.parse_table(table_cols, ix, next_ix) is Some(result) {
          return result
        }
      }
    }

    ix = next_ix
    let line_start = LineStart::new(input.exact_view(start=ix))
    let tree_position = line_start.scan_containers(self.tree)
    let current_container = tree_position == self.tree.spine_len()

    let trailing_backslash_pos = if brk is Some(brk_item) &&
      brk_item.body is HardBreak(true) &&
      input.length() > brk_item.start &&
      input.unsafe_get(brk_item.start) == '\\' {
      Some(brk_item.start)
    } else {
      None
    }
    let interrupted = ix >= protected_until &&
      !line_start.scan_space(4) &&
      self.scan_paragraph_interrupt(
        input.exact_view(start=ix + line_start.offset()),
        current_container,
        tree_position,
      )
    line_start.scan_all_space()
    if ix >= protected_until && (interrupted || line_start.is_at_eol()) {
      if current_container {
        protected_until = self.display_math_end(start_ix, ix).unwrap_or(ix)
      }
      if ix >= protected_until {
        if trailing_backslash_pos is Some(pos) {
          self.tree.append_text(pos, pos + 1)
        }
        break
      }
    }

    ix = next_ix + line_start.offset()
    if brk is Some(item) {
      ignore(self.tree.append(item))
    }
  }

  self.pop(ix)
  ix
}

///|
/// Mutable state for `parse_line`.
priv struct LineState {
  mut begin_text : Int32
}

///|
/// Parse a line of input, appending text and items to tree.
/// Returns: index after line and an item representing the break.
fn FirstPass::parse_line(
  self : FirstPass,
  start : Int32,
  end : Int32?,
  mode : TableParseMode,
) -> (Int32, Item?) {
  let input = self.text
  let limit = end.unwrap_or(input.length())
  let state = LineState::{ begin_text: start, }

  let (final_ix, brk) = for ix = start; ix < limit; {
    let unit = input.unsafe_get(ix)
    guard unit < 128 && self.special_ascii[unit.to_int()] else {
      continue ix + 1
    }
    match self.handle_special_ascii(ix, unit, mode, limit, start, state) {
      Continue(skip) => continue ix + 1 + skip
      BreakWith(end_ix, item) => break (end_ix, item)
    }
  } nobreak {
    (limit, None)
  }

  if brk is None {
    let trailing_whitespace = scan_rev_while(
      input.exact_view(start=state.begin_text, end=final_ix),
      c => c.is_ascii_whitespace_no_nl(),
    )
    // need to close text at eof
    self.tree.append_text(state.begin_text, final_ix - trailing_whitespace)
  }
  (final_ix, brk)
}

///|
priv enum ParseLineAction {
  Continue(Int32)
  BreakWith(Int32, Item?)
}
