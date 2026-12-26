/* Tiny Markdown subset used by characters: *action*, **bold**, _italic_, `code`, ~~strike~~.
   Plain C on UTF-16 units (NSString's encoding) so it can be tested on a PC. */
#include <stddef.h>
#include <stdint.h>
enum { MD_ITALIC = 1, MD_BOLD = 2, MD_CODE = 4, MD_STRIKE = 8 };
/* out and style must hold len entries. Returns the number of units written. */
size_t md_parse(const uint16_t *in, size_t len, uint16_t *out, uint8_t *style);
