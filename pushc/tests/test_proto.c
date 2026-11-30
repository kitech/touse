#include "pushc.h"
#include "pushc_internal.h"
#include "cJSON.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fail(const char *msg) {
    fprintf(stderr, "FAIL: %s\n", msg);
    return 1;
}

static int has_str(cJSON *obj, const char *k, const char *v) {
    cJSON *it = cJSON_GetObjectItemCaseSensitive(obj, k);
    return cJSON_IsString(it) && it->valuestring && strcmp(it->valuestring, v) == 0;
}

int main(void) {
    char *json = NULL;
    cJSON *root;
    pushc_msg msg;
    pushc_err err;

    err = pushc__proto_build_hello("test-uaid", &json);
    if (err != PUSHC_OK) return fail("build hello");
    root = cJSON_Parse(json);
    if (!root) return fail("parse hello json");
    if (!has_str(root, "messageType", "hello")) return fail("hello type");
    if (!has_str(root, "uaid", "test-uaid")) return fail("hello uaid");
    cJSON_Delete(root);
    free(json); json = NULL;

    err = pushc__proto_build_register("chid-1", &json);
    if (err != PUSHC_OK) return fail("build register");
    root = cJSON_Parse(json);
    if (!root || !has_str(root, "messageType", "register") || !has_str(root, "channelID", "chid-1"))
        return fail("register json");
    cJSON_Delete(root); free(json); json = NULL;

    err = pushc__proto_build_unregister("chid-2", &json);
    if (err != PUSHC_OK) return fail("build unregister");
    root = cJSON_Parse(json);
    if (!root || !has_str(root, "messageType", "unregister") || !has_str(root, "channelID", "chid-2"))
        return fail("unregister json");
    cJSON_Delete(root); free(json); json = NULL;

    err = pushc__proto_build_ack("chid-3", "v1", &json);
    if (err != PUSHC_OK) return fail("build ack");
    root = cJSON_Parse(json);
    if (!root || !has_str(root, "messageType", "ack")) return fail("ack type");
    {
        cJSON *updates = cJSON_GetObjectItemCaseSensitive(root, "updates");
        cJSON *u = cJSON_GetArrayItem(updates, 0);
        if (!cJSON_IsArray(updates) || !u || !has_str(u, "channelID", "chid-3") || !has_str(u, "version", "v1"))
            return fail("ack updates");
    }
    cJSON_Delete(root); free(json); json = NULL;

    err = pushc__proto_parse("{\"messageType\":\"notification\",\"channelID\":\"c1\",\"version\":\"v2\",\"data\":\"aGVsbG8\"}", &msg);
    if (err != PUSHC_OK) return fail("parse notification");
    if (msg.type != PUSHC_MSG_NOTIFICATION) return fail("notif type");
    if (!msg.chid || strcmp(msg.chid, "c1") != 0) return fail("notif chid");
    if (!msg.version || strcmp(msg.version, "v2") != 0) return fail("notif version");
    if (msg.data_len != 5 || memcmp(msg.data, "hello", 5) != 0) return fail("notif data");
    pushc_msg_free(&msg);

    err = pushc__proto_parse("{}", &msg);
    if (err != PUSHC_OK || msg.type != PUSHC_MSG_PING) return fail("parse ping");
    pushc_msg_free(&msg);

    printf("ok\n");
    return 0;
}
