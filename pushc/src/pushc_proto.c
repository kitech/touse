#include "pushc_internal.h"
#include "cJSON.h"

#include <stdlib.h>
#include <string.h>

static pushc_err json_to_str(cJSON *obj, char **out) {
    char *s;
    if (!obj || !out) return PUSHC_ERR_INVALID;
    s = cJSON_PrintUnformatted(obj);
    cJSON_Delete(obj);
    if (!s) return PUSHC_ERR_NOMEM;
    *out = s;
    return PUSHC_OK;
}

pushc_err pushc__proto_build_hello(const char *uaid, char **json_out) {
    cJSON *obj = cJSON_CreateObject();
    if (!obj) return PUSHC_ERR_NOMEM;
    cJSON_AddStringToObject(obj, "messageType", "hello");
    cJSON_AddStringToObject(obj, "uaid", uaid ? uaid : "");
    cJSON_AddItemToObject(obj, "channelIDs", cJSON_CreateArray());
    cJSON_AddBoolToObject(obj, "use_webpush", 1);
    return json_to_str(obj, json_out);
}

pushc_err pushc__proto_build_register(const char *chid, char **json_out) {
    cJSON *obj = cJSON_CreateObject();
    if (!obj || !chid) { cJSON_Delete(obj); return PUSHC_ERR_INVALID; }
    cJSON_AddStringToObject(obj, "messageType", "register");
    cJSON_AddStringToObject(obj, "channelID", chid);
    return json_to_str(obj, json_out);
}

pushc_err pushc__proto_build_unregister(const char *chid, char **json_out) {
    cJSON *obj = cJSON_CreateObject();
    if (!obj || !chid) { cJSON_Delete(obj); return PUSHC_ERR_INVALID; }
    cJSON_AddStringToObject(obj, "messageType", "unregister");
    cJSON_AddStringToObject(obj, "channelID", chid);
    return json_to_str(obj, json_out);
}

pushc_err pushc__proto_build_ack(const char *chid, const char *version, char **json_out) {
    cJSON *obj, *updates, *u;
    if (!chid || !version || !json_out) return PUSHC_ERR_INVALID;
    obj = cJSON_CreateObject();
    updates = cJSON_CreateArray();
    u = cJSON_CreateObject();
    if (!obj || !updates || !u) { cJSON_Delete(obj); cJSON_Delete(updates); cJSON_Delete(u); return PUSHC_ERR_NOMEM; }
    cJSON_AddStringToObject(obj, "messageType", "ack");
    cJSON_AddStringToObject(u, "channelID", chid);
    cJSON_AddStringToObject(u, "version", version);
    cJSON_AddItemToArray(updates, u);
    cJSON_AddItemToObject(obj, "updates", updates);
    return json_to_str(obj, json_out);
}

static char *jstr(cJSON *obj, const char *key) {
    cJSON *v = cJSON_GetObjectItemCaseSensitive(obj, key);
    if (cJSON_IsString(v) && v->valuestring) return pushc__strdup(v->valuestring);
    return NULL;
}

pushc_err pushc__proto_parse(const char *json, pushc_msg *out) {
    cJSON *root, *mt;
    const char *type;
    if (!json || !out) return PUSHC_ERR_INVALID;
    memset(out, 0, sizeof(*out));
    root = cJSON_Parse(json);
    if (!root) {
        /* Autopush ping can be {} */
        if (strcmp(json, "{}") == 0) { out->type = PUSHC_MSG_PING; return PUSHC_OK; }
        return PUSHC_ERR_PROTO;
    }
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    type = cJSON_IsString(mt) ? mt->valuestring : NULL;
    if (type && strcmp(type, "notification") == 0) {
        cJSON *data = cJSON_GetObjectItemCaseSensitive(root, "data");
        out->type = PUSHC_MSG_NOTIFICATION;
        out->chid = jstr(root, "channelID");
        out->version = jstr(root, "version");
        if (cJSON_IsString(data) && data->valuestring) {
            size_t dlen = 0;
            size_t slen = strlen(data->valuestring);
            uint8_t *buf = (uint8_t *)malloc(slen + 1);
            if (buf && pushc_b64url_decode(data->valuestring, buf, slen + 1, &dlen) == PUSHC_OK) {
                out->data = buf;
                out->data_len = dlen;
            } else {
                free(buf);
            }
        }
    } else if (type && strcmp(type, "register") == 0) {
        out->type = PUSHC_MSG_REGISTER;
        out->chid = jstr(root, "channelID");
        out->raw_json = pushc__strdup(json);
    } else if (type && strcmp(type, "hello") == 0) {
        out->type = PUSHC_MSG_HELLO;
        out->raw_json = pushc__strdup(json);
    } else if (type == NULL && cJSON_IsObject(root) && root->child == NULL) {
        out->type = PUSHC_MSG_PING;
    } else {
        out->type = PUSHC_MSG_NONE;
        out->raw_json = pushc__strdup(json);
    }
    cJSON_Delete(root);
    return PUSHC_OK;
}

PUSHC_API void pushc_msg_free(pushc_msg *msg) {
    if (!msg) return;
    free(msg->chid);
    free(msg->version);
    free(msg->data);
    free(msg->raw_json);
    memset(msg, 0, sizeof(*msg));
}
