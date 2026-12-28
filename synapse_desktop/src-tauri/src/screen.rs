//! What a terminal shows, kept as the program draws it, so that a client that attaches later is given the
//! screen and its scrollback and not a replay of the last bytes: a harness draws with cursor movement and
//! alternate screens, and a replay would start in the middle of a sequence.

/// How many lines above the screen are kept.
pub const SCROLLBACK_LINES: usize = 100;

/// The screen and the scrollback of one terminal.
pub struct Screen {
    parser: vt100::Parser,
}

impl Screen {
    /// An empty screen of `cols` by `rows`.
    pub fn new(cols: u16, rows: u16) -> Screen {
        Screen {
            parser: vt100::Parser::new(rows, cols, SCROLLBACK_LINES),
        }
    }

    /// What the program printed.
    pub fn write(&mut self, text: &str) {
        self.parser.process(text.as_bytes());
    }

    /// Makes the screen another size. A screen with fewer rows keeps the cursor and the lines
    /// above it: the top lines go to the scrollback.
    pub fn resize(&mut self, cols: u16, rows: u16) {
        if rows < self.parser.screen().size().0 && rows > 0 {
            self.scroll_to_fit(rows);
        }
        self.parser.screen_mut().set_size(rows, cols);
    }

    /// Scrolls the screen up until the cursor's row is one of the first `rows`, which are the ones
    /// `set_size` keeps.
    fn scroll_to_fit(&mut self, rows: u16) {
        // A parser of its own, as the program's output may have stopped inside an escape sequence.
        let mut scratch = vt100::Parser::new(1, 1, 0);
        *scratch.screen_mut() = self.parser.screen().clone();
        if scratch.screen().alternate_screen() {
            let attributes = scratch.screen().attributes_formatted();
            scroll_cursor_above(&mut scratch, rows);
            // The main screen is under the alternate one, and its saved cursor is where the
            // program goes back to.
            scratch.process(b"\x1b[?47l");
            if scroll_cursor_above(&mut scratch, rows) {
                let (row, col) = scratch.screen().cursor_position();
                scratch.process(format!("\x1b8\x1b[{};{}H\x1b7", row + 1, col + 1).as_bytes());
            }
            scratch.process(b"\x1b[?47h");
            scratch.process(&attributes);
        } else {
            scroll_cursor_above(&mut scratch, rows);
        }
        *self.parser.screen_mut() = scratch.screen().clone();
    }

    /// The text of the screen and the lines above it, a wrapped line as one, without the empty
    /// lines at the end; on the alternate screen, the text of that screen.
    pub fn text(&mut self) -> String {
        let screen = self.parser.screen_mut();
        let (rows, cols) = screen.size();
        let mut lines: Vec<(String, bool)> = Vec::new();
        screen.set_scrollback(usize::MAX);
        for k in (1..=screen.scrollback()).rev() {
            screen.set_scrollback(k);
            let wrapped = screen.row_wrapped(0);
            lines.extend(screen.rows(0, cols).take(1).map(|line| (line, wrapped)));
        }
        screen.set_scrollback(0);
        let shown: Vec<String> = screen.rows(0, cols).collect();
        lines.extend(
            shown
                .into_iter()
                .zip((0..rows).map(|r| screen.row_wrapped(r))),
        );
        let mut text = String::new();
        for (line, wrapped) in lines {
            if wrapped {
                // A line that goes on keeps the spaces at its end.
                text.push_str(&line);
            } else {
                text.push_str(line.trim_end());
                text.push('\n');
            }
        }
        let shown = text.trim_end();
        if shown.is_empty() {
            String::new()
        } else {
            format!("{shown}\n")
        }
    }

    /// Text that draws the screen as it is: the lines above it and the screen, with the cursor, the
    /// attributes and the modes the program set. On the alternate screen it is that screen, since the
    /// program drew it there.
    pub fn snapshot(&mut self) -> String {
        let screen = self.parser.screen_mut();
        let (_, cols) = screen.size();
        let mut out: Vec<u8> = Vec::new();
        if screen.alternate_screen() {
            out.extend_from_slice(b"\x1b[?1049h");
            out.extend_from_slice(&screen.contents_formatted());
        } else {
            // The lines above the screen, the oldest first: with the view moved up by `k` lines, the
            // first row is the k-th line above the screen.
            screen.set_scrollback(usize::MAX);
            let above = screen.scrollback();
            let mut lines: Vec<Vec<u8>> = Vec::new();
            for k in (1..=above).rev() {
                screen.set_scrollback(k);
                lines.extend(screen.rows_formatted(0, cols).take(1));
            }
            screen.set_scrollback(0);
            lines.extend(screen.rows_formatted(0, cols));
            out.extend_from_slice(b"\x1b[m");
            // Printed one after the other, the lines above the screen scroll off the top, which is
            // where a terminal keeps them.
            for (i, line) in lines.iter().enumerate() {
                if i > 0 {
                    out.extend_from_slice(b"\r\n");
                }
                out.extend_from_slice(line);
            }
            let (row, col) = screen.cursor_position();
            out.extend_from_slice(format!("\x1b[m\x1b[{};{}H", row + 1, col + 1).as_bytes());
        }
        out.extend_from_slice(&screen.input_mode_formatted());
        out.extend_from_slice(&screen.attributes_formatted());
        out.extend_from_slice(&screen.cursor_state_formatted());
        String::from_utf8_lossy(&out).to_string()
    }
}

/// Scrolls what is shown until the cursor is within the first `rows` rows; false when it already is.
fn scroll_cursor_above(parser: &mut vt100::Parser, rows: u16) -> bool {
    let (row, col) = parser.screen().cursor_position();
    let excess = (row + 1).saturating_sub(rows);
    if excess == 0 {
        return false;
    }
    // Lines reach the scrollback only when the whole screen scrolls, so the scroll region is reset.
    let scroll = format!("\x1b[r\x1b[{excess}S\x1b[{};{}H", row - excess + 1, col + 1);
    parser.process(scroll.as_bytes());
    true
}
