#include "pushc.h"

#include <stdio.h>
#include <string.h>

static int fail(const char *msg) {
    fprintf(stderr, "FAIL: %s\n", msg);
    return 1;
}

int main(void) {
    pushc_sub_keys sub;
    char p256dh[128], auth[64];
    const uint8_t msg[] = "hello webpush";
    uint8_t *cipher = NULL, *plain = NULL;
    size_t cipher_len = 0, plain_len = 0, n = 0;
    pushc_err err;

    err = pushc_sub_keys_generate(&sub);
    if (err != PUSHC_OK) return fail("sub_keys_generate");
    err = pushc_b64url_encode(sub.p256dh_public, 65, p256dh, sizeof(p256dh), &n);
    if (err != PUSHC_OK) return fail("encode p256dh");
    err = pushc_b64url_encode(sub.auth, 16, auth, sizeof(auth), &n);
    if (err != PUSHC_OK) return fail("encode auth");

    err = pushc_webpush_encrypt(p256dh, auth, msg, sizeof(msg) - 1, &cipher, &cipher_len);
    if (err != PUSHC_OK) return fail("webpush_encrypt");
    if (cipher_len < 21 + 65 + 16) return fail("cipher too short");

    err = pushc_webpush_decrypt(&sub, cipher, cipher_len, &plain, &plain_len);
    if (err != PUSHC_OK) return fail("webpush_decrypt");
    if (plain_len != sizeof(msg) - 1 || memcmp(plain, msg, plain_len) != 0) return fail("plaintext mismatch");

    pushc_free(cipher);
    pushc_free(plain);
    printf("ok\n");
    return 0;
}
