#include "pushc.h"

#include <stdio.h>
#include <string.h>
#include <time.h>

static int fail(const char *msg) {
    fprintf(stderr, "FAIL: %s\n", msg);
    return 1;
}

int main(void) {
    pushc_vapid_keys keys;
    char pub[128];
    char auth[1600], ck[512];
    pushc_err err;

    err = pushc_vapid_keys_generate(&keys);
    if (err != PUSHC_OK) return fail("vapid_keys_generate");
    err = pushc_vapid_public_b64url(&keys, pub, sizeof(pub));
    if (err != PUSHC_OK) return fail("vapid_public_b64url");
    if (strlen(pub) < 80) return fail("vapid pub too short");

    err = pushc_vapid_build_auth(&keys, "https://updates.push.services.mozilla.com/wpush/v2/token",
                                 "mailto:test@example.com", (uint64_t)time(NULL) + 3600,
                                 auth, sizeof(auth), ck, sizeof(ck));
    if (err != PUSHC_OK) return fail("vapid_build_auth");
    if (strstr(auth, "vapid t=") != auth) return fail("auth prefix");
    if (strstr(auth, ", k=") == NULL) return fail("auth k");
    if (strstr(ck, "p256ecdsa=") != ck) return fail("crypto-key prefix");

    printf("ok\n");
    return 0;
}
