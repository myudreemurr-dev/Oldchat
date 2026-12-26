#include "md.h"
#include <stdlib.h>

static int space(uint16_t c) { return c == ' ' || c == '\n' || c == '\t' || c == '\r' || c == 0xA0; }
static int word(uint16_t c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c >= 0xC0;
}
static int punct(uint16_t c) { return c == '*' || c == '_' || c == '`' || c == '~' || c == '\\' || c == '#'; }

static size_t run(const uint16_t *s, size_t len, size_t i) {
    size_t n = 1;
    while (i + n < len && s[i + n] == s[i]) n++;
    return n;
}

/* Closing delimiter of n units, in the same paragraph. Returns len if none. */
static size_t closer(const uint16_t *s, size_t len, size_t from, uint16_t c, size_t n) {
    size_t i = from;
    while (i < len) {
        if (s[i] == '\n' && i + 1 < len && s[i + 1] == '\n') break;
        if (s[i] == '\\') { i += 2; continue; }
        if (s[i] == c) {
            size_t m = run(s, len, i);
            if (m >= n && !(n == 1 && m == 2) && !space(s[i - 1]) && (c != '_' || i + m == len || !word(s[i + m])))
                return i + m - n; /* use the end of the run, leftovers close inner styles */
            i += m;
            continue;
        }
        i++;
    }
    return len;
}

size_t md_parse(const uint16_t *s, size_t len, uint16_t *out, uint8_t *style) {
    uint8_t *mark = calloc(len ? len : 1, 1), *skip = calloc(len ? len : 1, 1);
    size_t i = 0, j, k, o = 0;
    if (!mark || !skip) { free(mark); free(skip); return 0; }
    while (i < len) {
        uint16_t c = s[i];
        size_t n, use, end;
        int bits;
        if (skip[i]) { i++; continue; }
        if (c == '\\' && i + 1 < len && punct(s[i + 1])) { skip[i] = 1; i += 2; continue; }
        if (c == '#' && (i == 0 || s[i - 1] == '\n')) { /* heading -> bold line */
            n = run(s, len, i);
            if (i + n < len && s[i + n] == ' ') {
                for (k = i; k <= i + n; k++) skip[k] = 1;
                for (k = i + n + 1; k < len && s[k] != '\n'; k++) mark[k] |= MD_BOLD;
                i += n + 1;
                continue;
            }
        }
        if (c != '*' && c != '_' && c != '`' && c != '~') { i++; continue; }
        n = run(s, len, i);
        if (i + n >= len || space(s[i + n]) || (c == '_' && i > 0 && word(s[i - 1])) || (c == '~' && n < 2)) {
            i += n;
            continue;
        }
        use = c == '~' ? 2 : (n > 3 ? 3 : n);
        end = closer(s, len, i + n, c, use);
        if (end == len && use > 1 && c != '~') { use = 1; end = closer(s, len, i + n, c, use); }
        if (end == len) { i += n; continue; }
        bits = c == '`' ? MD_CODE : c == '~' ? MD_STRIKE : c == '_' ? (use >= 2 ? MD_BOLD : MD_ITALIC)
             : use == 3 ? MD_BOLD | MD_ITALIC : use == 2 ? MD_BOLD : MD_ITALIC;
        for (j = i + n - use; j < i + n; j++) skip[j] = 1;
        for (j = end; j < end + use; j++) skip[j] = 1;
        for (j = i + n; j < end; j++) mark[j] |= (uint8_t)bits;
        if (c == '`') { i = end + use; continue; } /* nothing is parsed inside code */
        i += n;
    }
    for (k = 0; k < len; k++)
        if (!skip[k]) { out[o] = s[k]; style[o++] = mark[k]; }
    free(mark);
    free(skip);
    return o;
}
