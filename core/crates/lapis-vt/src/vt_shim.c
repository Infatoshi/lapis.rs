#include <ghostty/vt.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    GhosttyTerminal terminal;
    GhosttyFormatter formatter;
    GhosttyRenderState render;
    GhosttyRenderStateRowIterator row_iter;
    GhosttyRenderStateRowCells row_cells;
} LapisVt;

typedef struct {
    uint32_t codepoints[4];
    uint32_t fg_rgb;
    uint32_t bg_rgb;
    uint8_t codepoint_len; /* 1..=4 */
    uint8_t flags; /* bit0=bold, bit1=italic, bit2=underline, bit3=inverse, bit4=faint */
    uint8_t wide;  /* 0=narrow, 1=wide, 2=spacer_tail, 3=spacer_head */
    uint8_t _pad;
} LapisVtCell;

typedef struct {
    uint16_t cols;
    uint16_t rows;
    uint16_t cursor_col;
    uint16_t cursor_row;
    uint8_t cursor_visible;
    uint8_t cursor_shape;    /* 0=bar, 1=block, 2=underline */
    uint8_t bracketed_paste; /* 0/1 */
    uint8_t app_cursor_keys; /* 0/1 */
    uint32_t default_fg;
    uint32_t default_bg;
    uint32_t _reserved;
    uint64_t scroll_total;
    uint64_t scroll_offset;
    uint64_t scroll_len;
    size_t cell_count;
} LapisVtFrameMeta;

static uint32_t pack_rgb(GhosttyColorRgb c) {
    return ((uint32_t)c.r << 16) | ((uint32_t)c.g << 8) | (uint32_t)c.b;
}

static uint32_t resolve_style_color(GhosttyStyleColor sc, const GhosttyColorRgb palette[256], uint32_t fallback) {
    if (sc.tag == GHOSTTY_STYLE_COLOR_RGB) {
        return pack_rgb(sc.value.rgb);
    }
    if (sc.tag == GHOSTTY_STYLE_COLOR_PALETTE) {
        return pack_rgb(palette[sc.value.palette]);
    }
    return fallback;
}

LapisVt* lapis_vt_new(uint16_t cols, uint16_t rows) {
    if (cols == 0 || rows == 0) {
        return NULL;
    }
    LapisVt* vt = (LapisVt*)calloc(1, sizeof(LapisVt));
    if (!vt) {
        return NULL;
    }
    if (ghostty_terminal_new(NULL, &vt->terminal, cols, rows) != GHOSTTY_SUCCESS) {
        free(vt);
        return NULL;
    }
    GhosttyFormatterTerminalOptions opts;
    memset(&opts, 0, sizeof(opts));
    opts.size = sizeof(GhosttyFormatterTerminalOptions);
    opts.emit = GHOSTTY_FORMATTER_FORMAT_PLAIN;
    opts.unwrap = false;
    opts.trim = true;
    opts.extra.size = sizeof(GhosttyFormatterTerminalExtra);
    opts.extra.screen.size = sizeof(GhosttyFormatterScreenExtra);
    if (ghostty_formatter_terminal_new(NULL, &vt->formatter, vt->terminal, opts) != GHOSTTY_SUCCESS) {
        ghostty_terminal_free(vt->terminal);
        free(vt);
        return NULL;
    }
    if (ghostty_render_state_new(NULL, &vt->render) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_iterator_new(NULL, &vt->row_iter) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_cells_new(NULL, &vt->row_cells) != GHOSTTY_SUCCESS) {
        if (vt->row_cells) ghostty_render_state_row_cells_free(vt->row_cells);
        if (vt->row_iter) ghostty_render_state_row_iterator_free(vt->row_iter);
        if (vt->render) ghostty_render_state_free(vt->render);
        ghostty_formatter_free(vt->formatter);
        ghostty_terminal_free(vt->terminal);
        free(vt);
        return NULL;
    }
    return vt;
}

void lapis_vt_free(LapisVt* vt) {
    if (!vt) {
        return;
    }
    if (vt->row_cells) ghostty_render_state_row_cells_free(vt->row_cells);
    if (vt->row_iter) ghostty_render_state_row_iterator_free(vt->row_iter);
    if (vt->render) ghostty_render_state_free(vt->render);
    if (vt->formatter) ghostty_formatter_free(vt->formatter);
    if (vt->terminal) ghostty_terminal_free(vt->terminal);
    free(vt);
}

void lapis_vt_write(LapisVt* vt, const uint8_t* data, size_t len) {
    if (!vt || !vt->terminal || !data || len == 0) {
        return;
    }
    ghostty_terminal_vt_write(vt->terminal, data, len);
}

int lapis_vt_resize(LapisVt* vt, uint16_t cols, uint16_t rows) {
    if (!vt || !vt->terminal || cols == 0 || rows == 0) {
        return -1;
    }
    return ghostty_terminal_resize(vt->terminal, cols, rows, 8, 16) == GHOSTTY_SUCCESS ? 0 : -1;
}

void lapis_vt_scroll_viewport(LapisVt* vt, int32_t delta) {
    if (!vt || !vt->terminal) {
        return;
    }
    GhosttyTerminalScrollViewport behavior;
    memset(&behavior, 0, sizeof(behavior));
    behavior.tag = GHOSTTY_SCROLL_VIEWPORT_DELTA;
    behavior.value.delta = (intptr_t)delta;
    ghostty_terminal_scroll_viewport(vt->terminal, behavior);
}

void lapis_vt_scroll_to_bottom(LapisVt* vt) {
    if (!vt || !vt->terminal) {
        return;
    }
    GhosttyTerminalScrollViewport behavior;
    memset(&behavior, 0, sizeof(behavior));
    behavior.tag = GHOSTTY_SCROLL_VIEWPORT_BOTTOM;
    ghostty_terminal_scroll_viewport(vt->terminal, behavior);
}

int lapis_vt_format_plain(LapisVt* vt, uint8_t** out_ptr, size_t* out_len) {
    if (!vt || !vt->formatter || !out_ptr || !out_len) {
        return -1;
    }
    *out_ptr = NULL;
    *out_len = 0;
    return ghostty_formatter_format_alloc(vt->formatter, NULL, out_ptr, out_len) == GHOSTTY_SUCCESS
               ? 0
               : -1;
}

void lapis_vt_free_buf(uint8_t* ptr, size_t len) {
    if (ptr) {
        ghostty_free(NULL, ptr, len);
    }
}

int lapis_vt_extract_frame(LapisVt* vt, LapisVtFrameMeta* meta, LapisVtCell** out_cells) {
    if (!vt || !meta || !out_cells) {
        return -1;
    }
    *out_cells = NULL;
    memset(meta, 0, sizeof(*meta));

    if (ghostty_render_state_update(vt->render, vt->terminal) != GHOSTTY_SUCCESS) {
        return -1;
    }

    uint16_t cols = 0, rows = 0;
    ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_COLS, &cols);
    ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_ROWS, &rows);
    size_t total = (size_t)cols * (size_t)rows;
    if (total == 0) {
        ghostty_render_state_clean(vt->render);
        return -1;
    }

    GhosttyRenderStateColors colors;
    memset(&colors, 0, sizeof(colors));
    colors.size = sizeof(colors);
    ghostty_render_state_get(vt->render, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors);
    uint32_t default_fg = pack_rgb(colors.foreground);
    uint32_t default_bg = pack_rgb(colors.background);
    if (default_fg == 0 && default_bg == 0) {
        default_fg = 0xE5E7EB;
        default_bg = 0x111214;
    }

    GhosttyRenderStateCursor cursor;
    memset(&cursor, 0, sizeof(cursor));
    cursor.size = sizeof(cursor);
    ghostty_render_state_get(vt->render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor);

    LapisVtCell* cells = (LapisVtCell*)calloc(total, sizeof(LapisVtCell));
    if (!cells) {
        ghostty_render_state_clean(vt->render);
        return -1;
    }

    GhosttyRenderStateRowIterator iter = vt->row_iter;
    ghostty_render_state_get(vt->render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iter);

    size_t idx = 0;
    uint32_t cp_buf[16];
    while (ghostty_render_state_row_iterator_next(vt->row_iter)) {
        GhosttyRenderStateRowCells rc = vt->row_cells;
        ghostty_render_state_row_get(vt->row_iter, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &rc);
        while (ghostty_render_state_row_cells_next(vt->row_cells) && idx < total) {
            uint32_t glen = 0;
            ghostty_render_state_row_cells_get(
                vt->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &glen);
            uint32_t cps[4] = { ' ', 0, 0, 0 };
            uint8_t cp_len = 1;
            if (glen > 0) {
                uint32_t* read_buf = cp_buf;
                if (glen > 16) {
                    read_buf = (uint32_t*)malloc(glen * sizeof(uint32_t));
                }
                if (read_buf) {
                    if (ghostty_render_state_row_cells_get(
                            vt->row_cells,
                            GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF,
                            read_buf) == GHOSTTY_SUCCESS) {
                        uint32_t copy_n = glen > 4 ? 4 : glen;
                        for (uint32_t i = 0; i < copy_n; i++) {
                            cps[i] = read_buf[i];
                        }
                        cp_len = (uint8_t)copy_n;
                    }
                    if (read_buf != cp_buf) {
                        free(read_buf);
                    }
                }
            }

            GhosttyCell raw = 0;
            ghostty_render_state_row_cells_get(
                vt->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw);
            GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
            ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide);

            GhosttyStyle style;
            memset(&style, 0, sizeof(style));
            style.size = sizeof(style);
            ghostty_render_state_row_cells_get(
                vt->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);

            uint32_t fg = resolve_style_color(style.fg_color, colors.palette, default_fg);
            uint32_t bg = resolve_style_color(style.bg_color, colors.palette, default_bg);

            GhosttyCellContentTag ctag = GHOSTTY_CELL_CONTENT_CODEPOINT;
            ghostty_cell_get(raw, GHOSTTY_CELL_DATA_CONTENT_TAG, &ctag);
            if (ctag == GHOSTTY_CELL_CONTENT_BG_COLOR_PALETTE) {
                GhosttyColorPaletteIndex pidx = 0;
                ghostty_cell_get(raw, GHOSTTY_CELL_DATA_COLOR_PALETTE, &pidx);
                bg = pack_rgb(colors.palette[pidx]);
            } else if (ctag == GHOSTTY_CELL_CONTENT_BG_COLOR_RGB) {
                GhosttyColorRgb cbg = {0, 0, 0};
                ghostty_cell_get(raw, GHOSTTY_CELL_DATA_COLOR_RGB, &cbg);
                bg = pack_rgb(cbg);
            }

            uint8_t flags = 0;
            if (style.bold) flags |= 1u << 0;
            if (style.italic) flags |= 1u << 1;
            if (style.underline != GHOSTTY_SGR_UNDERLINE_NONE) flags |= 1u << 2;
            if (style.inverse) flags |= 1u << 3;
            if (style.faint) flags |= 1u << 4;

            if (style.inverse) {
                uint32_t tmp = fg;
                fg = bg;
                bg = tmp;
            }

            memcpy(cells[idx].codepoints, cps, sizeof(cps));
            cells[idx].fg_rgb = fg;
            cells[idx].bg_rgb = bg;
            cells[idx].codepoint_len = cp_len;
            cells[idx].flags = flags;
            cells[idx].wide = (uint8_t)wide;
            cells[idx]._pad = 0;
            idx++;
        }
    }

    ghostty_render_state_clean(vt->render);

    uint8_t cursor_shape = 1;
    switch (cursor.visual_style) {
        case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BAR:
            cursor_shape = 0;
            break;
        case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BLOCK:
        case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BLOCK_HOLLOW:
            cursor_shape = 1;
            break;
        case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_UNDERLINE:
            cursor_shape = 2;
            break;
        default:
            cursor_shape = 1;
            break;
    }

    GhosttyTerminalModeConfig mode_cfg;
    memset(&mode_cfg, 0, sizeof(mode_cfg));
    mode_cfg.mode = GHOSTTY_MODE_BRACKETED_PASTE;
    uint8_t bracketed_paste = 0;
    if (ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_MODE, &mode_cfg) == GHOSTTY_SUCCESS) {
        bracketed_paste = mode_cfg.value ? 1 : 0;
    }

    memset(&mode_cfg, 0, sizeof(mode_cfg));
    mode_cfg.mode = GHOSTTY_MODE_DECCKM;
    uint8_t app_cursor_keys = 0;
    if (ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_MODE, &mode_cfg) == GHOSTTY_SUCCESS) {
        app_cursor_keys = mode_cfg.value ? 1 : 0;
    }

    GhosttyTerminalScrollbar scrollbar;
    memset(&scrollbar, 0, sizeof(scrollbar));
    if (ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &scrollbar) == GHOSTTY_SUCCESS) {
        meta->scroll_total = scrollbar.total;
        meta->scroll_offset = scrollbar.offset;
        meta->scroll_len = scrollbar.len;
    }

    meta->cols = cols;
    meta->rows = rows;
    meta->cursor_col = cursor.viewport_has_value ? cursor.viewport_x : 0;
    meta->cursor_row = cursor.viewport_has_value ? cursor.viewport_y : 0;
    meta->cursor_visible = (cursor.visible && cursor.viewport_has_value) ? 1 : 0;
    meta->cursor_shape = cursor_shape;
    meta->bracketed_paste = bracketed_paste;
    meta->app_cursor_keys = app_cursor_keys;
    meta->default_fg = default_fg;
    meta->default_bg = default_bg;
    meta->cell_count = idx;
    *out_cells = cells;
    return 0;
}

void lapis_vt_free_cells(LapisVtCell* cells) {
    free(cells);
}

static int append_bytes(char* out, size_t cap, size_t* len, const char* src, size_t n) {
    if (*len + n > cap) {
        return -1;
    }
    memcpy(out + *len, src, n);
    *len += n;
    return 0;
}

/* Encode a wheel turn for a full-screen program, matching the C++ session
 * service: mouse wheel events in the program's requested format when mouse
 * tracking is on, arrow keys (3 per notch) on the alternate screen otherwise,
 * and nothing on the primary screen (the view scrolls history instead).
 * steps > 0 scrolls back (up), steps < 0 forward (down). Returns bytes written,
 * 0 when the program takes no wheel input, or -1 on error. */
long lapis_vt_encode_wheel(LapisVt* vt, int32_t steps, uint16_t col, uint16_t row,
                           char* out, size_t cap) {
    if (!vt || !vt->terminal || !out || steps == 0) {
        return 0;
    }
    const int32_t max_notches = 64;
    int32_t bounded = steps > max_notches ? max_notches : (steps < -max_notches ? -max_notches : steps);
    int32_t notches = bounded < 0 ? -bounded : bounded;
    size_t len = 0;

    bool reporting = false;
    ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &reporting);
    if (reporting) {
        uint16_t cols = 0, rows = 0;
        ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_COLS, &cols);
        ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_ROWS, &rows);
        GhosttyMouseEncoder enc = NULL;
        GhosttyMouseEvent ev = NULL;
        if (ghostty_mouse_encoder_new(NULL, &enc) != GHOSTTY_SUCCESS) {
            return -1;
        }
        if (ghostty_mouse_event_new(NULL, &ev) != GHOSTTY_SUCCESS) {
            ghostty_mouse_encoder_free(enc);
            return -1;
        }
        /* Positions are given in cells, so one cell is one pixel. */
        GhosttyMouseEncoderSize size;
        memset(&size, 0, sizeof(size));
        size.size = sizeof(size);
        size.screen_width = cols;
        size.screen_height = rows;
        size.cell_width = 1;
        size.cell_height = 1;
        ghostty_mouse_encoder_setopt_from_terminal(enc, vt->terminal);
        ghostty_mouse_encoder_setopt(enc, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size);
        ghostty_mouse_event_set_action(ev, GHOSTTY_MOUSE_ACTION_PRESS);
        ghostty_mouse_event_set_button(ev, steps > 0 ? GHOSTTY_MOUSE_BUTTON_FOUR : GHOSTTY_MOUSE_BUTTON_FIVE);
        ghostty_mouse_event_set_mods(ev, 0);
        uint16_t max_col = cols > 0 ? cols - 1 : 0;
        uint16_t max_row = rows > 0 ? rows - 1 : 0;
        GhosttyMousePosition pos;
        pos.x = (float)(col < max_col ? col : max_col) + 0.5f;
        pos.y = (float)(row < max_row ? row : max_row) + 0.5f;
        ghostty_mouse_event_set_position(ev, pos);
        long rc = 0;
        for (int32_t i = 0; i < notches; ++i) {
            char buf[64];
            size_t written = 0;
            if (ghostty_mouse_encoder_encode(enc, ev, buf, sizeof(buf), &written) != GHOSTTY_SUCCESS ||
                written > sizeof(buf) || append_bytes(out, cap, &len, buf, written) != 0) {
                rc = -1;
                break;
            }
        }
        ghostty_mouse_event_free(ev);
        ghostty_mouse_encoder_free(enc);
        return rc < 0 ? -1 : (long)len;
    }

    GhosttyTerminalScreen screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
    ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen);
    if (screen != GHOSTTY_TERMINAL_SCREEN_ALTERNATE) {
        return 0;
    }
    GhosttyTerminalModeConfig mode_cfg;
    memset(&mode_cfg, 0, sizeof(mode_cfg));
    mode_cfg.mode = GHOSTTY_MODE_DECCKM;
    bool app_cursor = false;
    if (ghostty_terminal_get(vt->terminal, GHOSTTY_TERMINAL_DATA_MODE, &mode_cfg) == GHOSTTY_SUCCESS) {
        app_cursor = mode_cfg.value;
    }
    const char* arrow = steps > 0 ? (app_cursor ? "\x1bOA" : "\x1b[A") : (app_cursor ? "\x1bOB" : "\x1b[B");
    for (int32_t i = 0; i < notches * 3; ++i) {
        if (append_bytes(out, cap, &len, arrow, 3) != 0) {
            return -1;
        }
    }
    return (long)len;
}
