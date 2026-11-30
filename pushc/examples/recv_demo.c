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
    char endpoint[1024] = {0};
    char chid[128] = "11111111-1111-1111-1111-111111111111";
    pushc_err err;
    pushc_msg msg;

    if (argc > 1) strncpy(chid, argv[1], sizeof(chid) - 1);
    err = pushc_sub_keys_generate(&sub);
    if (err != PUSHC_OK) { fprintf(stderr, "sub keygen: %s\n", pushc_errstr(err)); return 1; }

    memset(&cfg, 0, sizeof(cfg));
    cfg.endpoint = "wss://push.services.mozilla.com/";
    cfg.connect_timeout_ms = 15000;

    err = pushc_ws_connect(&cfg, &ws);
    if (err != PUSHC_OK) { fprintf(stderr, "connect: %s\n", pushc_errstr(err)); return 1; }
    err = pushc_ws_hello(ws, "", uaid, sizeof(uaid));
    if (err != PUSHC_OK) { fprintf(stderr, "hello: %s\n", pushc_errstr(err)); pushc_ws_close(ws); return 1; }
    printf("uaid=%s\n", uaid);

    err = pushc_ws_register(ws, chid, endpoint, sizeof(endpoint));
    if (err != PUSHC_OK) { fprintf(stderr, "register: %s\n", pushc_errstr(err)); pushc_ws_close(ws); return 1; }
    printf("endpoint=%s\n", endpoint);
    printf("waiting for notification...\n");

    memset(&msg, 0, sizeof(msg));
    err = pushc_ws_recv(ws, &msg, 30000);
    if (err == PUSHC_OK && msg.type == PUSHC_MSG_NOTIFICATION) {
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
        if (msg.chid && msg.version) pushc_ws_ack(ws, msg.chid, msg.version);
    } else {
        printf("recv: %s type=%d\n", pushc_errstr(err), msg.type);
    }

    pushc_msg_free(&msg);
    pushc_ws_close(ws);
    return 0;
}
