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
    {
        cJSON *ids = cJSON_GetObjectItemCaseSensitive(root, "channelIDs");
        if (!cJSON_IsArray(ids) || cJSON_GetArraySize(ids) != 0) return fail("hello channelIDs empty");
    }
    cJSON_Delete(root);
    free(json); json = NULL;

    {
        const char *chids[] = {"c1", "c2"};
        err = pushc__proto_build_hello_ex("uaid2", chids, 2, &json);
        if (err != PUSHC_OK) return fail("build hello_ex");
        root = cJSON_Parse(json);
        if (!root) return fail("parse hello_ex");
        if (!has_str(root, "uaid", "uaid2")) return fail("hello_ex uaid");
        {
            cJSON *ids = cJSON_GetObjectItemCaseSensitive(root, "channelIDs");
            cJSON *a = cJSON_GetArrayItem(ids, 0);
            cJSON *b = cJSON_GetArrayItem(ids, 1);
            if (!cJSON_IsArray(ids) || cJSON_GetArraySize(ids) != 2) return fail("hello_ex size");
            if (!cJSON_IsString(a) || strcmp(a->valuestring, "c1") != 0) return fail("hello_ex c1");
            if (!cJSON_IsString(b) || strcmp(b->valuestring, "c2") != 0) return fail("hello_ex c2");
        }
        cJSON_Delete(root); free(json); json = NULL;
    }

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

    {
        pushc_ack acks[2];
        acks[0].chid = "c1"; acks[0].version = "v1";
        acks[1].chid = "c2"; acks[1].version = "v2";
        err = pushc__proto_build_ack_many(acks, 2, &json);
        if (err != PUSHC_OK) return fail("build ack_many");
        root = cJSON_Parse(json);
        if (!root || !has_str(root, "messageType", "ack")) return fail("ack_many type");
        {
            cJSON *updates = cJSON_GetObjectItemCaseSensitive(root, "updates");
            cJSON *u0 = cJSON_GetArrayItem(updates, 0);
            cJSON *u1 = cJSON_GetArrayItem(updates, 1);
            if (!cJSON_IsArray(updates) || cJSON_GetArraySize(updates) != 2) return fail("ack_many size");
            if (!has_str(u0, "channelID", "c1") || !has_str(u0, "version", "v1")) return fail("ack_many u0");
            if (!has_str(u1, "channelID", "c2") || !has_str(u1, "version", "v2")) return fail("ack_many u1");
        }
        cJSON_Delete(root); free(json); json = NULL;
    }

    {
        char *uaid = NULL;
        int status = 0;
        err = pushc__proto_parse_hello("{\"messageType\":\"hello\",\"uaid\":\"u1\",\"status\":200}",
                                       &uaid, &status);
        if (err != PUSHC_OK || !uaid || strcmp(uaid, "u1") != 0 || status != 200)
            return fail("parse hello resp");
        free(uaid); uaid = NULL;

        err = pushc__proto_parse_hello("{\"messageType\":\"hello\",\"uaid\":\"u1\",\"status\":500}",
                                       &uaid, &status);
        if (err != PUSHC_ERR_PROTO || uaid != NULL) return fail("hello bad status");

        err = pushc__proto_parse_hello("{\"messageType\":\"hello\",\"status\":200}",
                                       &uaid, &status);
        if (err != PUSHC_ERR_PROTO || uaid != NULL) return fail("hello missing uaid");
    }

    {
        char *ep = NULL;
        int status = 0;
        err = pushc__proto_parse_register(
            "{\"messageType\":\"register\",\"channelID\":\"c1\",\"status\":200,"
            "\"pushEndpoint\":\"https://example/ep\"}", &ep, &status);
        if (err != PUSHC_OK || !ep || strcmp(ep, "https://example/ep") != 0 || status != 200)
            return fail("parse register resp");
        free(ep); ep = NULL;

        err = pushc__proto_parse_register(
            "{\"messageType\":\"register\",\"channelID\":\"c1\",\"status\":409,"
            "\"pushEndpoint\":\"https://example/ep\"}", &ep, &status);
        if (err != PUSHC_ERR_PROTO || ep != NULL) return fail("register bad status");

        err = pushc__proto_parse_register(
            "{\"messageType\":\"register\",\"channelID\":\"c1\",\"status\":200}", &ep, &status);
        if (err != PUSHC_ERR_PROTO || ep != NULL) return fail("register missing endpoint");
    }

    {
        int status = 0;
        err = pushc__proto_parse_unregister(
            "{\"messageType\":\"unregister\",\"channelID\":\"c1\",\"status\":200}", &status);
        if (err != PUSHC_OK || status != 200) return fail("parse unregister resp");

        err = pushc__proto_parse_unregister(
            "{\"messageType\":\"unregister\",\"channelID\":\"c1\",\"status\":500}", &status);
        if (err != PUSHC_ERR_PROTO) return fail("unregister bad status");

        err = pushc__proto_parse_unregister(
            "{\"messageType\":\"unregister\",\"channelID\":\"c1\"}", &status);
        if (err != PUSHC_ERR_PROTO) return fail("unregister missing status");
    }

    err = pushc__proto_parse("{\"messageType\":\"error\",\"status\":500,\"error\":\"boom\"}", &msg);
    if (err != PUSHC_OK || msg.type != PUSHC_MSG_ERROR) return fail("parse error type");
    if (!msg.raw_json || !strstr(msg.raw_json, "boom")) return fail("parse error raw");
    pushc_msg_free(&msg);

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
