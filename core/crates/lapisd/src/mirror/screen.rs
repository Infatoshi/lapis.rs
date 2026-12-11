use super::snapshot::u64_field;
use lapis_core::{RenderFrameDto, StyledRunDto};
use serde_json::Value;

/// Parses `"#rrggbb"` (or `"rrggbb"`) into `0x00rrggbb`, returning `default` on invalid input.
pub fn parse_hex_rgb(hex: &str, default: u32) -> u32 {
    let trimmed = hex.trim();
    let raw = trimmed.strip_prefix('#').unwrap_or(trimmed);
    if raw.len() != 6 || !raw.bytes().all(|b| b.is_ascii_hexdigit()) {
        return default;
    }
    u32::from_str_radix(raw, 16)
        .map(|v| v & 0x00ff_ffff)
        .unwrap_or(default)
}

fn map_remote_style_flags(raw_flags: u8) -> u8 {
    // lapis_remote.py: BOLD=1, ITALIC=2, FAINT=4, UNDERLINE=8, STRIKE=16, CURSOR=32
    // lapis-vt / StyledRunDto: bit0=bold, bit1=italic, bit2=underline, bit3=inverse, bit4=faint
    let mut flags = 0u8;
    if (raw_flags & 1) != 0 {
        flags |= 1 << 0;
    }
    if (raw_flags & 2) != 0 {
        flags |= 1 << 1;
    }
    if (raw_flags & 8) != 0 {
        flags |= 1 << 2;
    }
    if (raw_flags & 4) != 0 {
        flags |= 1 << 4;
    }
    flags
}

/// Parses a `GET /api/agents/{id}/screen` JSON payload from `lapis_remote.py`
/// into `(revision, RenderFrameDto)`.
pub fn parse_remote_screen_frame_json(raw: &str) -> Option<(u64, RenderFrameDto)> {
    let val: Value = serde_json::from_str(raw).ok()?;
    if !val.is_object() {
        return None;
    }

    let revision = u64_field(&val, &["revision"]).unwrap_or(0);
    let cols = u64_field(&val, &["columns", "cols"]).and_then(|v| u16::try_from(v).ok())?;
    let rows = u64_field(&val, &["rows"]).and_then(|v| u16::try_from(v).ok())?;

    let cursor = val.get("cursor");
    let cursor_col = cursor
        .and_then(|c| u64_field(c, &["x", "col"]))
        .and_then(|v| u16::try_from(v).ok())
        .unwrap_or(0);
    let cursor_row = cursor
        .and_then(|c| u64_field(c, &["y", "row"]))
        .and_then(|v| u16::try_from(v).ok())
        .unwrap_or(0);
    let cursor_visible = cursor
        .and_then(|c| c.get("visible"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let app_cursor_keys = val
        .get("applicationCursor")
        .and_then(Value::as_bool)
        .unwrap_or(false);

    let default_fg = val
        .get("foreground")
        .and_then(Value::as_str)
        .map(|s| parse_hex_rgb(s, 0x00d9_dee8))
        .unwrap_or(0x00d9_dee8);
    let default_bg = val
        .get("background")
        .and_then(Value::as_str)
        .map(|s| parse_hex_rgb(s, 0x000d_131d))
        .unwrap_or(0x000d_131d);

    let raw_lines = val.get("lines").and_then(Value::as_array)?;
    let mut lines = Vec::with_capacity(raw_lines.len());
    for line_val in raw_lines {
        let Some(spans) = line_val.as_array() else {
            lines.push(Vec::new());
            continue;
        };
        let mut runs = Vec::with_capacity(spans.len());
        for span_val in spans {
            let Some(parts) = span_val.as_array() else {
                continue;
            };
            let text = parts
                .first()
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let fg = parts
                .get(1)
                .and_then(Value::as_str)
                .map(|s| parse_hex_rgb(s, default_fg))
                .unwrap_or(default_fg);
            let bg = parts
                .get(2)
                .and_then(Value::as_str)
                .map(|s| parse_hex_rgb(s, default_bg))
                .unwrap_or(default_bg);
            let raw_flags = parts
                .get(3)
                .and_then(Value::as_u64)
                .and_then(|f| u8::try_from(f).ok())
                .unwrap_or(0);
            runs.push(StyledRunDto {
                text,
                fg,
                bg,
                flags: map_remote_style_flags(raw_flags),
            });
        }
        lines.push(runs);
    }

    let scroll_rows = rows as u64;
    Some((
        revision,
        RenderFrameDto {
            cols,
            rows,
            cursor_col,
            cursor_row,
            cursor_visible,
            cursor_shape: 0,
            bracketed_paste: false,
            app_cursor_keys,
            scroll_total: scroll_rows,
            scroll_offset: 0,
            scroll_len: scroll_rows,
            default_fg,
            default_bg,
            lines,
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_hex_rgb_and_remote_screen_frame_json() {
        assert_eq!(parse_hex_rgb("#d9dee8", 0), 0x00d9_dee8);
        assert_eq!(parse_hex_rgb("0D131D", 0), 0x000d_131d);
        assert_eq!(parse_hex_rgb("bad", 0x0011_2233), 0x0011_2233);

        let sample = serde_json::json!({
            "revision": 42,
            "columns": 80,
            "rows": 24,
            "cursor": {"x": 12, "y": 5, "visible": true},
            "applicationCursor": true,
            "foreground": "#d9dee8",
            "background": "#0d131d",
            "lines": [
                [
                    ["hello ", "#71cf8a", null, 1, 0, 6],
                    ["world", null, "#1e2a3a", 10, 6, 5]
                ],
                [
                    ["faint", "#9ba5b2", null, 4, 0, 5]
                ]
            ]
        })
        .to_string();

        let (rev, frame) = parse_remote_screen_frame_json(&sample).expect("valid remote frame");
        assert_eq!(rev, 42);
        assert_eq!(frame.cols, 80);
        assert_eq!(frame.rows, 24);
        assert_eq!(frame.cursor_col, 12);
        assert_eq!(frame.cursor_row, 5);
        assert!(frame.cursor_visible);
        assert!(frame.app_cursor_keys);
        assert_eq!(frame.default_fg, 0x00d9_dee8);
        assert_eq!(frame.default_bg, 0x000d_131d);
        assert_eq!(frame.scroll_total, 24);
        assert_eq!(frame.scroll_len, 24);
        assert_eq!(frame.lines.len(), 2);

        assert_eq!(frame.lines[0][0].text, "hello ");
        assert_eq!(frame.lines[0][0].fg, 0x0071_cf8a);
        assert_eq!(frame.lines[0][0].bg, 0x000d_131d);
        assert_eq!(frame.lines[0][0].flags, 1); // bold

        assert_eq!(frame.lines[0][1].text, "world");
        assert_eq!(frame.lines[0][1].fg, 0x00d9_dee8);
        assert_eq!(frame.lines[0][1].bg, 0x001e_2a3a);
        assert_eq!(frame.lines[0][1].flags, (1 << 1) | (1 << 2)); // italic | underline

        assert_eq!(frame.lines[1][0].flags, 1 << 4); // faint
    }

}
