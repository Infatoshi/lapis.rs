use crate::State;
use lapis_core::DaemonRequest as Q;
use rune::{Key, KeyEvent, Tx};
fn control(c: char) -> Option<char> {
    Some(match c.to_ascii_uppercase() {
        'A'..='Z' => char::from(c as u8 & 31),
        '2' | ' ' | '@' => '\0',
        '3' | '[' => '\x1b',
        '4' | '\\' => '\x1c',
        '5' | ']' => '\x1d',
        '6' | '^' => '\x1e',
        '7' | '-' | '/' | '_' => '\x1f',
        '8' | '?' => '\x7f',
        _ => return None,
    })
}
fn mac_option_ascii(t: &str) -> Option<char> {
    let mut chars = t.chars();
    let ch = chars.next()?;
    if chars.next().is_some() {
        return None;
    }
    Some(match ch {
        'å' => 'a',
        '∫' => 'b',
        'ç' => 'c',
        '∂' => 'd',
        'ƒ' => 'f',
        '©' => 'g',
        '˙' => 'h',
        '∆' => 'j',
        '˚' => 'k',
        '¬' => 'l',
        'µ' => 'm',
        'ø' => 'o',
        'π' => 'p',
        'œ' => 'q',
        '®' => 'r',
        'ß' => 's',
        '†' => 't',
        '√' => 'v',
        '∑' => 'w',
        '≈' => 'x',
        '¥' => 'y',
        'Ω' => 'z',
        _ => return None,
    })
}
fn encode(e: &KeyEvent, application: bool) -> Option<String> {
    let m = e.mods;
    let modifier = 1 + u8::from(m.shift) + 2 * u8::from(m.alt) + 4 * u8::from(m.ctrl);
    let alt = if m.alt { "\x1b" } else { "" };
    let tilde = |n| {
        if modifier == 1 {
            format!("\x1b[{n}~")
        } else {
            format!("\x1b[{n};{modifier}~")
        }
    };
    let letter = |ch, ss3| {
        if modifier != 1 {
            format!("\x1b[1;{modifier}{ch}")
        } else if ss3 {
            format!("\x1bO{ch}")
        } else {
            format!("\x1b[{ch}")
        }
    };
    Some(match &e.key {
        Key::Text(t) if m.ctrl => format!("{alt}{}", control(t.chars().next()?)?),
        Key::Command(c) if m.ctrl && !m.cmd => format!("{alt}{}", control(*c)?),
        Key::Text(t) if m.alt && !m.cmd => {
            if let Some(base) = mac_option_ascii(t) {
                format!("\x1b{base}")
            } else {
                format!("{alt}{t}")
            }
        }
        Key::Text(t) => format!("{alt}{t}"),
        Key::Enter if m.shift && !m.alt && !m.ctrl => "\x1b\r".into(),
        Key::Enter => format!("{alt}\r"),
        Key::Escape => "\x1b".into(),
        Key::Tab if m.shift => "\x1b[Z".into(),
        Key::Tab => "\t".into(),
        Key::Backspace => format!("{alt}\x7f"),
        Key::Delete => tilde(3),
        Key::Insert => tilde(2),
        Key::PageUp => tilde(5),
        Key::PageDown => tilde(6),
        Key::Function(i @ 1..=4) => letter(char::from(b'P' + i - 1), true),
        Key::Function(i @ 5..=20) => tilde(
            [
                15, 17, 18, 19, 20, 21, 23, 24, 25, 26, 28, 29, 31, 32, 33, 34,
            ][*i as usize - 5],
        ),
        Key::Up => letter('A', application),
        Key::Down => letter('B', application),
        Key::Right => letter('C', application),
        Key::Left => letter('D', application),
        Key::Home => letter('H', application),
        Key::End => letter('F', application),
        _ => return None,
    })
}
fn paste(text: &str, bracketed: bool) -> String {
    if bracketed {
        format!("\x1b[200~{}\x1b[201~", text.replace('\x1b', ""))
    } else {
        text.replace("\r\n", "\n").replace('\n', "\r")
    }
}
impl State {
    pub fn terminal_key(&mut self, e: &KeyEvent, tx: &mut Tx) -> bool {
        if self.term.find {
            return match e.key {
                Key::Escape => {
                    self.term.find = false;
                    tx.blur();
                    true
                }
                Key::Enter => {
                    let n = if self.term.query.text.is_empty() {
                        1
                    } else {
                        self.data
                            .history
                            .terminal
                            .as_ref()
                            .map(|f| {
                                f.lines
                                    .iter()
                                    .map(|l| {
                                        super::line_text(l).matches(&self.term.query.text).count()
                                    })
                                    .sum::<usize>()
                            })
                            .unwrap_or(0)
                            .max(1)
                    };
                    self.term.hit = (self.term.hit + if e.mods.shift { n - 1 } else { 1 }) % n;
                    true
                }
                _ => false,
            };
        }
        let frame = self.data.history.terminal.as_ref();
        if e.mods.shift && !e.mods.cmd && !e.mods.ctrl && !e.mods.alt {
            let page = frame
                .map(|f| f.rows.saturating_sub(2).max(1) as i32)
                .unwrap_or(20);
            if matches!(e.key, Key::PageUp | Key::PageDown) {
                self.action(Q::Scroll {
                    id: self.data.selected.clone(),
                    delta: if e.key == Key::PageUp { -page } else { page },
                });
                tx.wake_after(std::time::Duration::from_millis(1));
                return true;
            }
        }
        let text = if e.mods.cmd && e.is_command('v') && self.desktop.is_some() && !cfg!(test) {
            arboard::Clipboard::new()
                .and_then(|mut cb| cb.get_text())
                .ok()
                .map(|t| paste(&t, frame.is_some_and(|f| f.bracketed_paste)))
        } else {
            encode(e, frame.is_some_and(|f| f.app_cursor_keys))
        };
        if let Some(text) = text {
            self.action(Q::Send {
                id: self.data.selected.clone(),
                text,
            });
            true
        } else {
            false
        }
    }
}
#[test]
fn bracketed_paste_and_arrows() {
    let e = KeyEvent {
        key: Key::Up,
        mods: Default::default(),
    };
    assert_eq!(encode(&e, true).unwrap(), "\x1bOA");
    assert_eq!(encode(&e, false).unwrap(), "\x1b[A");
    assert_eq!(paste("a\nb", true), "\x1b[200~a\nb\x1b[201~");
}
#[test]
fn xterm_modifiers_and_control_bytes() {
    let key = |key, alt, ctrl, shift| {
        encode(
            &KeyEvent {
                key,
                mods: rune::Mods {
                    alt,
                    ctrl,
                    shift,
                    ..Default::default()
                },
            },
            true,
        )
        .unwrap()
    };
    assert_eq!(key(Key::Left, true, false, false), "\x1b[1;3D");
    assert_eq!(key(Key::Right, true, false, false), "\x1b[1;3C");
    assert_eq!(key(Key::Backspace, true, false, false), "\x1b\x7f");
    assert_eq!(key(Key::Text("c".into()), true, true, false), "\x1b\x03");
    assert_eq!(key(Key::Text("µ".into()), true, false, false), "\x1bm");
    assert_eq!(key(Key::Text("∫".into()), true, false, false), "\x1bb");
    assert_eq!(key(Key::Enter, false, false, true), "\x1b\r");
    for (chars, byte) in [
        ("2 @", 0),
        ("3[", 27),
        ("4\\", 28),
        ("5]", 29),
        ("6^", 30),
        ("7-/_", 31),
        ("8?", 127),
    ] {
        for c in chars.chars() {
            assert_eq!(
                key(Key::Text(c.into()), false, true, false).as_bytes(),
                [byte]
            );
        }
    }
    for (k, suffix) in [
        (Key::Home, "1;8H"),
        (Key::End, "1;8F"),
        (Key::Delete, "3;8~"),
        (Key::PageUp, "5;8~"),
        (Key::PageDown, "6;8~"),
        (Key::Function(2), "1;8Q"),
        (Key::Function(12), "24;8~"),
    ] {
        assert_eq!(key(k, true, true, true), format!("\x1b[{suffix}"));
    }
}
