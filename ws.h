/* WebSocket frames (RFC 6455), in plain C so they can be tested on a PC. */
#include <stddef.h>
#include <stdint.h>
/* Writes a masked client frame into out (len + 14 bytes minimum). */
size_t ws_encode(uint8_t *out, int opcode, const uint8_t *data, size_t len, const uint8_t mask[4]);
/* Reads a server frame. Returns total size, 0 if incomplete, -1 if invalid. */
long ws_parse(const uint8_t *buf, size_t len, int *fin, int *opcode, size_t *off, size_t *plen);
