#define _DEFAULT_SOURCE
#include "pushc.h"
#include "pushc_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fail(const char *msg) {
    fprintf(stderr, "FAIL: %s\n", msg);
    return 1;
}

#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600

static const char *g_match;

static int match_type(const char *json, void *ctx) {
    (void)ctx;
    return g_match && strstr(json, g_match) != NULL;
}

static int test_demux(void) {
    pushc_ws ws;
    char *out = NULL;
    pushc_err err;
    pushc_msg msg;

    memset(&ws, 0, sizeof(ws));
    if (pushc__ws_enqueue(&ws, "{\"messageType\":\"notification\",\"channelID\":\"c1\",\"version\":\"v1\"}") != PUSHC_OK)
        return fail("enqueue notification");
    if (pushc__ws_enqueue(&ws, "{}") != PUSHC_OK) return fail("enqueue ping");
    if (pushc__ws_enqueue(&ws, "{\"messageType\":\"hello\",\"uaid\":\"u1\",\"status\":200}") != PUSHC_OK)
        return fail("enqueue hello");

    g_match = "\"messageType\":\"hello\"";
    err = pushc__ws_recv_expected(&ws, match_type, NULL, &out, 0);
    if (err != PUSHC_OK || !out || !strstr(out, "\"u1\"")) return fail("demux match hello");
    free(out); out = NULL;
    if (ws.qlen != 2) return fail("demux qlen");

    memset(&msg, 0, sizeof(msg));
    err = pushc_ws_recv(&ws, &msg, 0);
    if (err != PUSHC_OK || msg.type != PUSHC_MSG_NOTIFICATION ||
        !msg.chid || strcmp(msg.chid, "c1") != 0) return fail("demux notification order");
    pushc_msg_free(&msg);

    err = pushc_ws_recv(&ws, &msg, 0);
    if (err != PUSHC_OK || msg.type != PUSHC_MSG_PING) return fail("demux ping order");
    pushc_msg_free(&msg);
    if (ws.qlen != 0) return fail("demux drained");

    pushc__ws_queue_clear(&ws);
    return 0;
}

static int test_error_abort(void) {
    pushc_ws ws;
    char *out = NULL;
    pushc_err err;

    memset(&ws, 0, sizeof(ws));
    if (pushc__ws_enqueue(&ws, "{\"messageType\":\"error\",\"status\":500}") != PUSHC_OK)
        return fail("enqueue error");

    g_match = "\"messageType\":\"hello\"";
    err = pushc__ws_recv_expected(&ws, match_type, NULL, &out, 0);
    if (err != PUSHC_ERR_PROTO || out != NULL) return fail("error abort");
    if (ws.qlen != 1) return fail("error retained");

    pushc__ws_queue_clear(&ws);
    return 0;
}

static int test_queue_limit(void) {
    pushc_ws ws;
    pushc_err err;
    size_t i;

    memset(&ws, 0, sizeof(ws));
    for (i = 0; i < PUSHC_WS_QUEUE_MAX; i++) {
        if (pushc__ws_enqueue(&ws, "{}") != PUSHC_OK) return fail("queue fill");
    }
    if (ws.qlen != PUSHC_WS_QUEUE_MAX) return fail("queue len max");

    err = pushc__ws_enqueue(&ws, "{}");
    if (err != PUSHC_ERR_LIMIT) return fail("queue limit");

    pushc__ws_queue_clear(&ws);
    return 0;
}

static int test_uaid_change(void) {
    pushc_ws ws;

    memset(&ws, 0, sizeof(ws));
    if (pushc__ws_update_uaid(&ws, "u1") != 0 || ws.uaid_changed) return fail("uaid first");
    if (pushc__ws_update_uaid(&ws, "u1") != 0 || ws.uaid_changed) return fail("uaid same");
    if (pushc__ws_update_uaid(&ws, "u2") != 1 || !ws.uaid_changed) return fail("uaid change");
    if (!ws.uaid || strcmp(ws.uaid, "u2") != 0) return fail("uaid stored");
    if (strcmp(pushc_ws_uaid(&ws), "u2") != 0) return fail("uaid getter");
    if (!pushc_ws_uaid_changed(&ws)) return fail("uaid changed getter");

    free(ws.uaid);
    ws.uaid = NULL;
    return 0;
}

static void clear_proxy_env(void) {
    unsetenv("wss_proxy");
    unsetenv("WSS_PROXY");
    unsetenv("ws_proxy");
    unsetenv("WS_PROXY");
    unsetenv("https_proxy");
    unsetenv("HTTPS_PROXY");
    unsetenv("http_proxy");
    unsetenv("HTTP_PROXY");
    unsetenv("all_proxy");
    unsetenv("ALL_PROXY");
}

static int expect_proxy(const char *url, const char *want) {
    const char *got = pushc__proxy_env_for_url(url);
    if (!want) return got == NULL ? 0 : fail("proxy expected none");
    if (!got || strcmp(got, want) != 0) return fail("proxy mismatch");
    return 0;
}

static int test_proxy_env(void) {
    clear_proxy_env();
    if (expect_proxy("wss://example/", NULL) != 0) return 1;

    setenv("https_proxy", "http://https", 1);
    setenv("all_proxy", "http://all", 1);
    if (expect_proxy("wss://example/", "http://https") != 0) return 1;
    if (expect_proxy("https://example/", "http://https") != 0) return 1;

    setenv("wss_proxy", "http://wss", 1);
    if (expect_proxy("wss://example/", "http://wss") != 0) return 1;
    if (expect_proxy("WSS://example/", "http://wss") != 0) return 1;

    if (expect_proxy("ws://example/", "http://all") != 0) return 1;
    setenv("http_proxy", "http://http", 1);
    if (expect_proxy("ws://example/", "http://http") != 0) return 1;
    setenv("ws_proxy", "http://ws", 1);
    if (expect_proxy("ws://example/", "http://ws") != 0) return 1;

    unsetenv("https_proxy");
    unsetenv("http_proxy");
    unsetenv("wss_proxy");
    unsetenv("ws_proxy");
    if (expect_proxy("wss://example/", "http://all") != 0) return 1;
    if (expect_proxy("ws://example/", "http://all") != 0) return 1;

    setenv("ALL_PROXY", "http://ALL", 1);
    unsetenv("all_proxy");
    if (expect_proxy("wss://example/", "http://ALL") != 0) return 1;

    clear_proxy_env();
    return 0;
}

#endif

int main(void) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    if (test_demux() != 0) return 1;
    if (test_error_abort() != 0) return 1;
    if (test_queue_limit() != 0) return 1;
    if (test_uaid_change() != 0) return 1;
    if (test_proxy_env() != 0) return 1;
#endif
    printf("ok\n");
    return 0;
}
