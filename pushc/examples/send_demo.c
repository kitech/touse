#include "pushc.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    pushc_send_req req;
    pushc_send_resp resp;
    pushc_vapid_keys vapid;
    pushc_err err;
    const char *endpoint, *p256dh, *auth, *payload;

    if (argc < 5) {
        fprintf(stderr, "usage: %s <endpoint> <p256dh_b64url> <auth_b64url> <payload>\n", argv[0]);
        return 2;
    }
    endpoint = argv[1];
    p256dh = argv[2];
    auth = argv[3];
    payload = argv[4];

    err = pushc_vapid_keys_generate(&vapid);
    if (err != PUSHC_OK) { fprintf(stderr, "vapid keygen: %s\n", pushc_errstr(err)); return 1; }

    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.endpoint = endpoint;
    req.p256dh_b64url = p256dh;
    req.auth_b64url = auth;
    req.payload = (const uint8_t *)payload;
    req.payload_len = strlen(payload);
    req.ttl = 60;
    req.vapid = &vapid;
    req.vapid_sub = "mailto:pushc-demo@example.com";
    req.timeout_ms = 15000;
    req.proxy = getenv("PUSHC_PROXY"); /* 非空时覆盖代理环境变量 */

    err = pushc_webpush_send(&req, &resp);
    printf("status=%ld err=%s\n", resp.http_status, pushc_errstr(err));
    if (resp.body && resp.body_len) printf("body=%.*s\n", (int)resp.body_len, resp.body);
    pushc_send_resp_free(&resp);
    return err == PUSHC_OK ? 0 : 1;
}
