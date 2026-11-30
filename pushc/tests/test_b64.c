#include "pushc.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fail(const char *msg) {
    fprintf(stderr, "FAIL: %s\n", msg);
    return 1;
}

int main(void) {
    const uint8_t raw[] = {0xfb, 0xff, 0x00, 0x10, 0x41};
    char enc[64];
    uint8_t dec[64];
    size_t n = 0;
    pushc_err err;

    err = pushc_b64url_encode(raw, sizeof(raw), enc, sizeof(enc), &n);
    if (err != PUSHC_OK) return fail("b64url_encode");
    if (strcmp(enc, "-_8AEEE") != 0) {
        fprintf(stderr, "got: %s\n", enc);
        return fail("b64url_encode value");
    }
    err = pushc_b64url_decode(enc, dec, sizeof(dec), &n);
    if (err != PUSHC_OK) return fail("b64url_decode");
    if (n != sizeof(raw) || memcmp(dec, raw, sizeof(raw)) != 0) return fail("b64url roundtrip");

    err = pushc_b64url_decode("-_8AEEE=", dec, sizeof(dec), &n);
    if (err != PUSHC_OK) return fail("b64url_decode padding");
    if (n != sizeof(raw) || memcmp(dec, raw, sizeof(raw)) != 0) return fail("b64url padding roundtrip");

    {
        uint8_t bin[32];
        char b64[128];
        size_t i;
        for (i = 0; i < sizeof(bin); i++) bin[i] = (uint8_t)i;
        err = pushc_b64url_encode(bin, sizeof(bin), b64, sizeof(b64), &n);
        if (err != PUSHC_OK) return fail("encode 32");
        memset(dec, 0, sizeof(dec));
        err = pushc_b64url_decode(b64, dec, sizeof(dec), &n);
        if (err != PUSHC_OK || n != 32 || memcmp(dec, bin, 32) != 0) return fail("roundtrip 32");
    }

    printf("ok\n");
    return 0;
}
