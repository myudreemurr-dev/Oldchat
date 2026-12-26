#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "md.h"

/* style letters: . plain, i italic, b bold, x bold italic, c code, s strike */
static void check(const char *in, const char *text, const char *styles) {
    uint16_t a[256], o[256];
    uint8_t st[256];
    char got[256], gs[256];
    size_t n = strlen(in), i, m;
    for (i = 0; i < n; i++) a[i] = (unsigned char)in[i];
    m = md_parse(a, n, o, st);
    for (i = 0; i < m; i++) {
        got[i] = (char)o[i];
        gs[i] = st[i] == 0 ? '.' : st[i] == 1 ? 'i' : st[i] == 2 ? 'b' : st[i] == 3 ? 'x'
              : st[i] == 4 ? 'c' : st[i] == 8 ? 's' : '?';
    }
    got[m] = gs[m] = 0;
    if (strcmp(got, text) || strcmp(gs, styles)) {
        fprintf(stderr, "FAIL [%s] -> [%s] [%s]\n", in, got, gs);
        assert(0);
    }
}

int main(void) {
    check("*waves* hi", "waves hi", "iiiii...");
    check("**no** way", "no way", "bb....");
    check("***wow***", "wow", "xxx");
    check("**a *b* c**", "a b c", "bbxbb");
    check("*a **b** c*", "a b c", "iixii");
    check("2 * 3 * 4", "2 * 3 * 4", ".........");
    check("a*", "a*", "..");
    check("*open", "*open", ".....");
    check("snake_case_name", "snake_case_name", "...............");
    check("_soft_ ~~old~~", "soft old", "iiii.sss");
    check("`a*b*` *c*", "a*b* c", "cccc.i");
    check("\\*x\\*", "*x*", "...");
    check("# Title\nok", "Title\nok", "bbbbb...");
    check("*one\n\ntwo*", "*one\n\ntwo*", "..........");
    check("", "", "");
    puts("MD OK");
    return 0;
}
