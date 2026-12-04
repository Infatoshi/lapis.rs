#include <ghostty/vt.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    GhosttyTerminal terminal;
    GhosttyFormatter formatter;
} LapisVt;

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
    return vt;
}

void lapis_vt_free(LapisVt* vt) {
    if (!vt) {
        return;
    }
    if (vt->formatter) {
        ghostty_formatter_free(vt->formatter);
    }
    if (vt->terminal) {
        ghostty_terminal_free(vt->terminal);
    }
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
