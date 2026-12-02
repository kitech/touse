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

pushc_err pushc__proto_build_hello_ex(const char *uaid,
                                      const char *const *channel_ids, size_t n_channel_ids,
                                      char **json_out) {
    cJSON *obj = cJSON_CreateObject();
    cJSON *ids = cJSON_CreateArray();
    size_t i;
    if (!obj || !ids) { cJSON_Delete(obj); cJSON_Delete(ids); return PUSHC_ERR_NOMEM; }
    cJSON_AddStringToObject(obj, "messageType", "hello");
    cJSON_AddStringToObject(obj, "uaid", uaid ? uaid : "");
    for (i = 0; i < n_channel_ids; i++) {
        cJSON *s;
        if (!channel_ids || !channel_ids[i]) { cJSON_Delete(obj); cJSON_Delete(ids); return PUSHC_ERR_INVALID; }
        s = cJSON_CreateString(channel_ids[i]);
        if (!s) { cJSON_Delete(obj); cJSON_Delete(ids); return PUSHC_ERR_NOMEM; }
        cJSON_AddItemToArray(ids, s);
    }
    cJSON_AddItemToObject(obj, "channelIDs", ids);
    cJSON_AddBoolToObject(obj, "use_webpush", 1);
    return json_to_str(obj, json_out);
}

pushc_err pushc__proto_build_hello(const char *uaid, char **json_out) {
    return pushc__proto_build_hello_ex(uaid, NULL, 0, json_out);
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
    pushc_ack ack;
    if (!chid || !version) return PUSHC_ERR_INVALID;
    ack.chid = chid;
    ack.version = version;
    return pushc__proto_build_ack_many(&ack, 1, json_out);
}

pushc_err pushc__proto_build_ack_many(const pushc_ack *acks, size_t n, char **json_out) {
    cJSON *obj, *updates;
    size_t i;
    if (!json_out || (!acks && n > 0)) return PUSHC_ERR_INVALID;
    if (n == 0) return PUSHC_ERR_INVALID;
    obj = cJSON_CreateObject();
    updates = cJSON_CreateArray();
    if (!obj || !updates) { cJSON_Delete(obj); cJSON_Delete(updates); return PUSHC_ERR_NOMEM; }
    cJSON_AddStringToObject(obj, "messageType", "ack");
    for (i = 0; i < n; i++) {
        cJSON *u;
        if (!acks[i].chid || !acks[i].version) { cJSON_Delete(obj); cJSON_Delete(updates); return PUSHC_ERR_INVALID; }
        u = cJSON_CreateObject();
        if (!u) { cJSON_Delete(obj); cJSON_Delete(updates); return PUSHC_ERR_NOMEM; }
        cJSON_AddStringToObject(u, "channelID", acks[i].chid);
        cJSON_AddStringToObject(u, "version", acks[i].version);
        cJSON_AddItemToArray(updates, u);
    }
    cJSON_AddItemToObject(obj, "updates", updates);
    return json_to_str(obj, json_out);
}

static char *jstr(cJSON *obj, const char *key) {
    cJSON *v = cJSON_GetObjectItemCaseSensitive(obj, key);
    if (cJSON_IsString(v) && v->valuestring) return pushc__strdup(v->valuestring);
    return NULL;
}

static int get_status(cJSON *root, int *status_out) {
    cJSON *s = cJSON_GetObjectItemCaseSensitive(root, "status");
    if (!cJSON_IsNumber(s)) return 0;
    if (status_out) *status_out = (int)s->valuedouble;
    return 1;
}

int pushc__proto_is_error(const char *json) {
    cJSON *root, *mt;
    int ok = 0;
    if (!json) return 0;
    root = cJSON_Parse(json);
    if (!root) return 0;
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    ok = cJSON_IsString(mt) && mt->valuestring && strcmp(mt->valuestring, "error") == 0;
    cJSON_Delete(root);
    return ok;
}

pushc_err pushc__proto_parse_hello(const char *json, char **uaid_out, int *status_out) {
    cJSON *root, *mt, *uaid;
    char *copy = NULL;
    int status = 200;
    if (!json || !uaid_out) return PUSHC_ERR_INVALID;
    *uaid_out = NULL;
    root = cJSON_Parse(json);
    if (!root) return PUSHC_ERR_PROTO;
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    uaid = cJSON_GetObjectItemCaseSensitive(root, "uaid");
    if (!cJSON_IsString(mt) || !mt->valuestring || strcmp(mt->valuestring, "hello") != 0 ||
        !cJSON_IsString(uaid) || !uaid->valuestring || uaid->valuestring[0] == '\0') {
        cJSON_Delete(root);
        return PUSHC_ERR_PROTO;
    }
    /* status 在部分实现中可省略；出现时必须是 200。 */
    if (get_status(root, &status) && status != 200) {
        cJSON_Delete(root);
        return PUSHC_ERR_PROTO;
    }
    if (status_out) *status_out = status;
    copy = pushc__strdup(uaid->valuestring);
    cJSON_Delete(root);
    if (!copy) return PUSHC_ERR_NOMEM;
    *uaid_out = copy;
    return PUSHC_OK;
}

pushc_err pushc__proto_parse_register(const char *json, char **endpoint_out, int *status_out) {
    cJSON *root, *mt, *chid, *ep;
    char *copy = NULL;
    int status = 0;
    if (!json || !endpoint_out) return PUSHC_ERR_INVALID;
    *endpoint_out = NULL;
    root = cJSON_Parse(json);
    if (!root) return PUSHC_ERR_PROTO;
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    chid = cJSON_GetObjectItemCaseSensitive(root, "channelID");
    ep = cJSON_GetObjectItemCaseSensitive(root, "pushEndpoint");
    if (!cJSON_IsString(mt) || !mt->valuestring || strcmp(mt->valuestring, "register") != 0 ||
        !cJSON_IsString(chid) || !chid->valuestring ||
        !get_status(root, &status) || status != 200 ||
        !cJSON_IsString(ep) || !ep->valuestring || ep->valuestring[0] == '\0') {
        cJSON_Delete(root);
        return PUSHC_ERR_PROTO;
    }
    if (status_out) *status_out = status;
    copy = pushc__strdup(ep->valuestring);
    cJSON_Delete(root);
    if (!copy) return PUSHC_ERR_NOMEM;
    *endpoint_out = copy;
    return PUSHC_OK;
}

pushc_err pushc__proto_parse_unregister(const char *json, int *status_out) {
    cJSON *root, *mt, *chid;
    int status = 0;
    if (!json) return PUSHC_ERR_INVALID;
    root = cJSON_Parse(json);
    if (!root) return PUSHC_ERR_PROTO;
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    chid = cJSON_GetObjectItemCaseSensitive(root, "channelID");
    if (!cJSON_IsString(mt) || !mt->valuestring || strcmp(mt->valuestring, "unregister") != 0 ||
        !cJSON_IsString(chid) || !chid->valuestring ||
        !get_status(root, &status) || status != 200) {
        cJSON_Delete(root);
        return PUSHC_ERR_PROTO;
    }
    if (status_out) *status_out = status;
    cJSON_Delete(root);
    return PUSHC_OK;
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
    } else if (type && strcmp(type, "error") == 0) {
        out->type = PUSHC_MSG_ERROR;
        out->chid = jstr(root, "channelID");
        out->version = jstr(root, "version");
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
