#include "pushc.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void print_hex(const uint8_t *p, size_t n) {
    size_t i;
    for (i = 0; i < n; i++) printf("%02x", p[i]);
}

int main(int argc, char **argv) {
    pushc_ws_cfg cfg;
    pushc_ws *ws = NULL;
    pushc_sub_keys sub;
    char uaid[128] = {0};
    char endpoint1[1024] = {0};
    char endpoint2[1024] = {0};
    char chid1[128] = "11111111-1111-1111-1111-111111111111";
    char chid2[128] = "22222222-2222-2222-2222-222222222222";
    pushc_err err;
    pushc_msg msg;
    int i;

    if (argc > 1) strncpy(chid1, argv[1], sizeof(chid1) - 1);
    if (argc > 2) strncpy(chid2, argv[2], sizeof(chid2) - 1);

    err = pushc_sub_keys_generate(&sub);
    if (err != PUSHC_OK) { fprintf(stderr, "sub keygen: %s\n", pushc_errstr(err)); return 1; }

    memset(&cfg, 0, sizeof(cfg));
    cfg.endpoint = getenv("PUSHC_WS_ENDPOINT");
    if (!cfg.endpoint || !cfg.endpoint[0]) cfg.endpoint = "wss://push.services.mozilla.com/";
    cfg.connect_timeout_ms = 15000;
    cfg.proxy = getenv("PUSHC_PROXY"); /* 非空时覆盖代理环境变量 */

    err = pushc_ws_connect(&cfg, &ws);
    if (err != PUSHC_OK) { fprintf(stderr, "connect: %s\n", pushc_errstr(err)); return 1; }

    err = pushc_ws_hello_ex(ws, "", NULL, 0, uaid, sizeof(uaid), 15000);
    if (err != PUSHC_OK) { fprintf(stderr, "hello: %s\n", pushc_errstr(err)); pushc_ws_close(ws); return 1; }
    printf("uaid=%s changed=%d\n", uaid, pushc_ws_uaid_changed(ws));
    if (pushc_ws_uaid_changed(ws)) {
        printf("UAID changed; discard old channelIDs/version and re-register\n");
    }

    err = pushc_ws_register_ex(ws, chid1, endpoint1, sizeof(endpoint1), 15000);
    if (err != PUSHC_OK) { fprintf(stderr, "register1: %s\n", pushc_errstr(err)); pushc_ws_close(ws); return 1; }
    printf("endpoint1=%s\n", endpoint1);

    err = pushc_ws_register_ex(ws, chid2, endpoint2, sizeof(endpoint2), 15000);
    if (err != PUSHC_OK) { fprintf(stderr, "register2: %s\n", pushc_errstr(err)); pushc_ws_close(ws); return 1; }
    printf("endpoint2=%s\n", endpoint2);

    for (i = 0; i < 3; i++) {
        printf("waiting for notification (%d/3)...\n", i + 1);
        memset(&msg, 0, sizeof(msg));
        err = pushc_ws_recv(ws, &msg, 15000);
        if (err != PUSHC_OK) {
            printf("recv: %s\n", pushc_errstr(err));
            pushc_msg_free(&msg);
            break;
        }
        if (msg.type == PUSHC_MSG_NOTIFICATION) {
            uint8_t *plain = NULL;
            size_t plain_len = 0;
            printf("notification chid=%s version=%s bytes=%zu\n",
                   msg.chid ? msg.chid : "", msg.version ? msg.version : "", msg.data_len);
            if (msg.data && msg.data_len > 0) {
                pushc_err derr = pushc_webpush_decrypt(&sub, msg.data, msg.data_len, &plain, &plain_len);
                if (derr == PUSHC_OK) {
                    printf("plaintext=");
                    fwrite(plain, 1, plain_len, stdout);
                    printf("\n");
                    pushc_free(plain);
                } else {
                    printf("decrypt failed: %s raw=", pushc_errstr(derr));
                    print_hex(msg.data, msg.data_len);
                    printf("\n");
                }
            }
            if (msg.chid && msg.version) {
                pushc_ack ack;
                ack.chid = msg.chid;
                ack.version = msg.version;
                err = pushc_ws_ack_many(ws, &ack, 1);
                if (err != PUSHC_OK) printf("ack: %s\n", pushc_errstr(err));
            }
        } else if (msg.type == PUSHC_MSG_ERROR) {
            printf("server error raw=%s\n", msg.raw_json ? msg.raw_json : "");
        } else if (msg.type == PUSHC_MSG_PING) {
            printf("ping\n");
            err = pushc_ws_ping(ws);
            if (err != PUSHC_OK) printf("ping reply: %s\n", pushc_errstr(err));
        } else {
            printf("message type=%d chid=%s\n", (int)msg.type, msg.chid ? msg.chid : "");
        }
        pushc_msg_free(&msg);
    }

    pushc_ws_close(ws);
    return 0;
}
