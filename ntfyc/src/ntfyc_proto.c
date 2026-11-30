#include "ntfyc_internal.h"
#include "cJSON.h"
#include <stdlib.h>
#include <string.h>

const char *ntfyc_errstr(ntfyc_err err) {
    switch (err) {
    case NTFYC_OK: return "ok";
    case NTFYC_ERR_INVALID: return "invalid";
    case NTFYC_ERR_NOMEM: return "nomem";
    case NTFYC_ERR_CURL: return "curl";
    case NTFYC_ERR_PROTO: return "proto";
    case NTFYC_ERR_HTTP: return "http";
    case NTFYC_ERR_IO: return "io";
    case NTFYC_ERR_TIMEOUT: return "timeout";
    case NTFYC_ERR_CLOSED: return "closed";
    default: return "unknown";
    }
}

const char *ntfyc_version(void) { return NTFYC_VERSION; }

char *ntfyc_strdup(const char *s) {
    size_t n;
    char *p;
    if (!s) return NULL;
    n = strlen(s);
    p = (char *)malloc(n + 1);
    if (!p) return NULL;
    memcpy(p, s, n + 1);
    return p;
}

int ntfyc_header_safe(const char *s) {
    if (!s) return 1;
    for (; *s; s++) {
        if (*s == '\r' || *s == '\n') return 0;
    }
    return 1;
}

int ntfyc_buf_append(ntfyc_buf *b, const void *data, size_t len) {
    size_t need;
    char *n;
    if (!b || (!data && len)) return 0;
    need = b->len + len + 1;
    if (need > b->cap) {
        size_t cap = b->cap ? b->cap * 2 : 4096;
        while (cap < need) cap *= 2;
        n = (char *)realloc(b->data, cap);
        if (!n) return 0;
        b->data = n;
        b->cap = cap;
    }
    if (len) memcpy(b->data + b->len, data, len);
    b->len += len;
    b->data[b->len] = '\0';
    return 1;
}

void ntfyc_buf_free(ntfyc_buf *b) {
    if (!b) return;
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

void ntfyc_msg_clear(ntfyc_msg *msg) {
    if (!msg) return;
    free(msg->id);
    free(msg->event);
    free(msg->topic);
    free(msg->message);
    free(msg->title);
    free(msg->tags);
    free(msg->click);
    free(msg->icon);
    free(msg->raw_json);
    memset(msg, 0, sizeof(*msg));
}

void ntfyc_msg_free(ntfyc_msg *msg) {
    if (!msg) return;
    ntfyc_msg_clear(msg);
}

void ntfyc_msgs_free(ntfyc_msg *msgs, size_t nmsgs) {
    size_t i;
    if (!msgs) return;
    for (i = 0; i < nmsgs; i++) ntfyc_msg_clear(&msgs[i]);
    free(msgs);
}

static char *json_strdup_field(cJSON *obj, const char *key) {
    cJSON *v = cJSON_GetObjectItemCaseSensitive(obj, key);
    if (!cJSON_IsString(v) || !v->valuestring) return NULL;
    return ntfyc_strdup(v->valuestring);
}

static long json_long_field(cJSON *obj, const char *key) {
    cJSON *v = cJSON_GetObjectItemCaseSensitive(obj, key);
    if (cJSON_IsNumber(v)) return (long)v->valuedouble;
    return 0;
}

ntfyc_err ntfyc_parse_msg_json(const char *json, ntfyc_msg *out) {
    cJSON *root;
    cJSON *tags;
    cJSON *t;
    ntfyc_buf tb = {0};
    if (!json || !out) return NTFYC_ERR_INVALID;
    memset(out, 0, sizeof(*out));
    root = cJSON_Parse(json);
    if (!root || !cJSON_IsObject(root)) {
        cJSON_Delete(root);
        return NTFYC_ERR_PROTO;
    }
    out->id = json_strdup_field(root, "id");
    out->event = json_strdup_field(root, "event");
    out->topic = json_strdup_field(root, "topic");
    out->message = json_strdup_field(root, "message");
    out->title = json_strdup_field(root, "title");
    out->click = json_strdup_field(root, "click");
    out->icon = json_strdup_field(root, "icon");
    out->time = json_long_field(root, "time");
    out->expires = json_long_field(root, "expires");
    out->priority = (int)json_long_field(root, "priority");
    tags = cJSON_GetObjectItemCaseSensitive(root, "tags");
    if (cJSON_IsArray(tags)) {
        cJSON_ArrayForEach(t, tags) {
            if (!cJSON_IsString(t) || !t->valuestring) continue;
            if (tb.len) {
                if (!ntfyc_buf_append(&tb, ",", 1)) { ntfyc_buf_free(&tb); cJSON_Delete(root); ntfyc_msg_clear(out); return NTFYC_ERR_NOMEM; }
            }
            if (!ntfyc_buf_append(&tb, t->valuestring, strlen(t->valuestring))) { ntfyc_buf_free(&tb); cJSON_Delete(root); ntfyc_msg_clear(out); return NTFYC_ERR_NOMEM; }
        }
        if (tb.data) out->tags = tb.data;
    }
    out->raw_json = ntfyc_strdup(json);
    cJSON_Delete(root);
    if (!out->raw_json) { ntfyc_msg_clear(out); return NTFYC_ERR_NOMEM; }
    return NTFYC_OK;
}
