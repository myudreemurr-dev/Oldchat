#include "ws.h"
#define WS_MAX (4u * 1024u * 1024u)

size_t ws_encode(uint8_t *out, int opcode, const uint8_t *data, size_t len, const uint8_t mask[4]) {
    size_t n = 0, i;
    out[n++] = (uint8_t)(0x80 | opcode);
    if (len < 126) {
        out[n++] = (uint8_t)(0x80 | len);
    } else if (len < 65536) {
        out[n++] = 0x80 | 126;
        out[n++] = (uint8_t)(len >> 8);
        out[n++] = (uint8_t)len;
    } else {
        out[n++] = 0x80 | 127;
        for (i = 0; i < 8; i++) out[n++] = (uint8_t)((uint64_t)len >> (56 - 8 * i));
    }
    for (i = 0; i < 4; i++) out[n++] = mask[i];
    for (i = 0; i < len; i++) out[n++] = data[i] ^ mask[i % 4];
    return n;
}

long ws_parse(const uint8_t *buf, size_t len, int *fin, int *opcode, size_t *off, size_t *plen) {
    size_t head = 2, i;
    uint64_t n;
    if (len < 2) return 0;
    if (buf[1] & 0x80) return -1; /* servers do not mask */
    *fin = buf[0] >> 7;
    *opcode = buf[0] & 0x0f;
    n = buf[1] & 0x7f;
    if (n == 126) {
        if (len < 4) return 0;
        n = ((uint64_t)buf[2] << 8) | buf[3];
        head = 4;
    } else if (n == 127) {
        if (len < 10) return 0;
        for (n = 0, i = 2; i < 10; i++) n = (n << 8) | buf[i];
        head = 10;
    }
    if (n > WS_MAX) return -1;
    if (len - head < n) return 0;
    *off = head;
    *plen = (size_t)n;
    return (long)(head + n);
}
