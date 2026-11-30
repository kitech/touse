#include "pushc.h"

#include <stdio.h>

int main(void) {
    pushc_sub_keys sub;
    pushc_vapid_keys vapid;
    char p256dh[128], auth[64], vapid_pub[128];
    size_t n;
    pushc_err err;

    err = pushc_sub_keys_generate(&sub);
    if (err != PUSHC_OK) { fprintf(stderr, "sub keygen failed: %s\n", pushc_errstr(err)); return 1; }
    err = pushc_vapid_keys_generate(&vapid);
    if (err != PUSHC_OK) { fprintf(stderr, "vapid keygen failed: %s\n", pushc_errstr(err)); return 1; }

    pushc_b64url_encode(sub.p256dh_public, 65, p256dh, sizeof(p256dh), &n);
    pushc_b64url_encode(sub.auth, 16, auth, sizeof(auth), &n);
    pushc_vapid_public_b64url(&vapid, vapid_pub, sizeof(vapid_pub));

    printf("p256dh=%s\n", p256dh);
    printf("auth=%s\n", auth);
    printf("vapid_public=%s\n", vapid_pub);
    printf("NOTE: private keys are in memory only; persist securely if needed.\n");
    return 0;
}
