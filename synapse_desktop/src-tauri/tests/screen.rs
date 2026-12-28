//! The screen a terminal keeps, so that a snapshot draws it as the program did.

use synapse_desktop_host::screen::Screen;

#[test]
fn a_snapshot_holds_the_lines_above_the_screen_the_screen_and_its_attributes() {
    let mut screen = Screen::new(20, 4);
    screen.write("one\r\ntwo\r\nthree\r\nfour\r\nfive\r\n\x1b[31mred\x1b[0m");
    let data = screen.snapshot();
    for needle in ["one\r\ntwo\r\nthree", "\x1b[31mred"] {
        assert!(data.contains(needle), "{data:?}");
    }
}

#[test]
fn the_alternate_screen_is_kept_with_the_mode_that_selects_it() {
    let mut screen = Screen::new(20, 4);
    screen.write("\x1b[?1049h\x1b[2J\x1b[HALT SCREEN");
    let data = screen.snapshot();
    assert!(data.starts_with("\x1b[?1049h"), "{data:?}");
    assert!(data.contains("ALT SCREEN"));
}

#[test]
fn a_resize_changes_what_the_next_snapshot_is_drawn_at() {
    let mut screen = Screen::new(20, 4);
    screen.write("abc");
    screen.resize(40, 10);
    assert!(screen.snapshot().contains("abc"));
}

fn numbered(screen: &mut Screen, count: u16) {
    let lines: Vec<String> = (1..=count).map(|n| format!("line {n}")).collect();
    screen.write(&lines.join("\r\n"));
}

fn lines(count: u16) -> String {
    (1..=count).map(|n| format!("line {n}\n")).collect()
}

#[test]
fn fewer_rows_keep_the_cursor_and_move_the_top_lines_into_the_scrollback() {
    let mut screen = Screen::new(20, 8);
    numbered(&mut screen, 6);
    screen.resize(20, 3);
    assert_eq!(screen.text(), lines(6));
    // The cursor is still at the end of the last line.
    screen.write("!");
    assert!(screen.text().ends_with("line 6!\n"));
}

#[test]
fn fewer_rows_drop_the_empty_ones_under_the_cursor_first() {
    let mut screen = Screen::new(20, 8);
    numbered(&mut screen, 2);
    screen.resize(20, 3);
    assert!(!screen.snapshot().contains("line 1\r\nline 2\r\n\r\n\r\n"));
    screen.write("\x1b[1;1Htop ");
    assert_eq!(screen.text(), "top  1\nline 2\n");
}

#[test]
fn fewer_rows_keep_the_newest_lines_when_the_program_has_a_scroll_region() {
    let mut screen = Screen::new(20, 8);
    screen.write("\x1b[1;7r");
    numbered(&mut screen, 6);
    screen.resize(20, 3);
    assert_eq!(screen.text(), lines(6));
}

#[test]
fn fewer_rows_under_the_alternate_screen_keep_the_newest_lines_of_the_main_one() {
    let mut screen = Screen::new(20, 8);
    numbered(&mut screen, 6);
    screen.write("\x1b[?1049h\x1b[31m\x1b[8;1Hbottom");
    screen.resize(20, 3);
    assert_eq!(screen.text(), "\n\nbottom\n");
    // The program goes on in the colour it had.
    screen.write("er");
    assert!(screen.snapshot().contains("\x1b[31mbottomer"));
    screen.write("\x1b[?1049l");
    assert_eq!(screen.text(), lines(6));
    screen.write("!");
    assert!(screen.text().ends_with("line 6!\n"));
}

#[test]
fn a_resize_in_the_middle_of_an_escape_sequence_leaves_the_sequence_whole() {
    let mut screen = Screen::new(20, 8);
    numbered(&mut screen, 6);
    screen.write("\x1b[3");
    screen.resize(20, 3);
    screen.write("1mred");
    assert!(screen.snapshot().contains("\x1b[31mred"));
}
