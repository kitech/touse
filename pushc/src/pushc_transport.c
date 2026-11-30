#define _DEFAULT_SOURCE
#include "pushc_internal.h"
#include "cJSON.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(_WIN32)
#include <windows.h>
#endif

static int g_curl_inited = 0;

static pushc_err ensure_curl_global(void) {
    if (!g_curl_inited) {
        if (curl_global_init(CURL_GLOBAL_DEFAULT) != 0) return PUSHC_ERR_CURL;
        g_curl_inited = 1;
    }
    return PUSHC_OK;
}

static int has_proto(const char *const *protos, const char *name) {
    size_t i;
    if (!protos || !name) return 0;
    for (i = 0; protos[i]; i++) {
        if (strcmp(protos[i], name) == 0) return 1;
    }
    return 0;
}

PUSHC_API pushc_err pushc_curl_check(pushc_curl_info *out) {
    const curl_version_info_data *v;
    if (!out) return PUSHC_ERR_INVALID;
    memset(out, 0, sizeof(*out));
    v = curl_version_info(CURLVERSION_NOW);
    if (!v) return PUSHC_ERR_CURL;
    out->runtime_version_num = v->version_num;
    out->runtime_version = v->version ? v->version : "unknown";
    out->supports_https = has_proto(v->protocols, "https");
    out->supports_ws = has_proto(v->protocols, "ws");
    out->supports_wss = has_proto(v->protocols, "wss");
    out->meets_minimum = (v->version_num >= PUSHC_CURL_MIN_VERSION_NUM) &&
                         out->supports_ws && out->supports_wss;
    return PUSHC_OK;
}

static pushc_err runtime_ws_check(void) {
    pushc_curl_info ci;
    pushc_err err = pushc_curl_check(&ci);
    if (err != PUSHC_OK) return err;
    if (ci.runtime_version_num < PUSHC_CURL_MIN_VERSION_NUM) return PUSHC_ERR_UNSUPPORTED;
    if (!ci.supports_ws || !ci.supports_wss) return PUSHC_ERR_UNSUPPORTED;
    return PUSHC_OK;
}

struct buf { uint8_t *data; size_t len; size_t cap; };

static size_t write_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
    struct buf *b = (struct buf *)userdata;
    size_t n = size * nmemb;
    uint8_t *p;
    size_t ncap;
    if (n == 0) return 0;
    if (b->len + n + 1 > b->cap) {
        ncap = b->cap ? b->cap * 2 : 4096;
        while (ncap < b->len + n + 1) ncap *= 2;
        p = (uint8_t *)realloc(b->data, ncap);
        if (!p) return 0;
        b->data = p;
        b->cap = ncap;
    }
    memcpy(b->data + b->len, ptr, n);
    b->len += n;
    b->data[b->len] = 0;
    return n;
}

PUSHC_API void pushc_send_resp_free(pushc_send_resp *resp) {
    if (!resp) return;
    free(resp->body);
    memset(resp, 0, sizeof(*resp));
}

PUSHC_API pushc_err pushc_webpush_send(const pushc_send_req *req, pushc_send_resp *resp) {
    CURL *easy = NULL;
    struct curl_slist *hdrs = NULL;
    struct buf body = {0};
    uint8_t *cipher = NULL;
    size_t cipher_len = 0;
    char ttl_hdr[64], urg_hdr[64], topic_hdr[256];
    char auth_hdr[1200], ck_hdr[512], ah[1300], ch[600];
    pushc_err err;
    CURLcode cc;
    long status = 0;

    if (resp) memset(resp, 0, sizeof(*resp));
    if (!req || !req->endpoint || !req->p256dh_b64url || !req->auth_b64url)
        return PUSHC_ERR_INVALID;
    err = ensure_curl_global();
    if (err != PUSHC_OK) return err;
    {
        pushc_curl_info ci;
        if (pushc_curl_check(&ci) != PUSHC_OK) return PUSHC_ERR_CURL;
        if (ci.runtime_version_num < PUSHC_CURL_MIN_VERSION_NUM) return PUSHC_ERR_UNSUPPORTED;
        if (!ci.supports_https) return PUSHC_ERR_UNSUPPORTED;
    }

    err = pushc_webpush_encrypt(req->p256dh_b64url, req->auth_b64url,
                                req->payload ? req->payload : (const uint8_t *)"",
                                req->payload_len, &cipher, &cipher_len);
    if (err != PUSHC_OK) return err;

    easy = curl_easy_init();
    if (!easy) { free(cipher); return PUSHC_ERR_CURL; }

    hdrs = curl_slist_append(hdrs, "Content-Encoding: aes128gcm");
    hdrs = curl_slist_append(hdrs, "Content-Type: application/octet-stream");
    snprintf(ttl_hdr, sizeof(ttl_hdr), "TTL: %d", req->ttl > 0 ? req->ttl : 60);
    hdrs = curl_slist_append(hdrs, ttl_hdr);
    if (req->urgency && req->urgency[0]) {
        snprintf(urg_hdr, sizeof(urg_hdr), "Urgency: %s", req->urgency);
        hdrs = curl_slist_append(hdrs, urg_hdr);
    }
    if (req->topic && req->topic[0]) {
        snprintf(topic_hdr, sizeof(topic_hdr), "Topic: %s", req->topic);
        hdrs = curl_slist_append(hdrs, topic_hdr);
    }
    if (req->vapid) {
        uint64_t exp = (uint64_t)time(NULL) + 12 * 3600;
        if (!req->vapid_sub) { err = PUSHC_ERR_INVALID; goto done; }
        err = pushc_vapid_build_auth(req->vapid, req->endpoint, req->vapid_sub, exp,
                                     auth_hdr, sizeof(auth_hdr), ck_hdr, sizeof(ck_hdr));
        if (err != PUSHC_OK) goto done;
        snprintf(ah, sizeof(ah), "Authorization: %s", auth_hdr);
        snprintf(ch, sizeof(ch), "Crypto-Key: %s", ck_hdr);
        hdrs = curl_slist_append(hdrs, ah);
        hdrs = curl_slist_append(hdrs, ch);
    }

    curl_easy_setopt(easy, CURLOPT_URL, req->endpoint);
    curl_easy_setopt(easy, CURLOPT_POST, 1L);
    curl_easy_setopt(easy, CURLOPT_HTTPHEADER, hdrs);
    curl_easy_setopt(easy, CURLOPT_POSTFIELDS, (const char *)cipher);
    curl_easy_setopt(easy, CURLOPT_POSTFIELDSIZE, (long)cipher_len);
    curl_easy_setopt(easy, CURLOPT_WRITEFUNCTION, write_cb);
    curl_easy_setopt(easy, CURLOPT_WRITEDATA, &body);
    if (req->timeout_ms > 0) curl_easy_setopt(easy, CURLOPT_TIMEOUT_MS, req->timeout_ms);
    curl_easy_setopt(easy, CURLOPT_USERAGENT, "pushc/" PUSHC_VERSION);

    cc = curl_easy_perform(easy);
    if (cc != CURLE_OK) { err = PUSHC_ERR_CURL; goto done; }
    curl_easy_getinfo(easy, CURLINFO_RESPONSE_CODE, &status);
    if (resp) {
        resp->http_status = status;
        resp->body = (char *)body.data;
        resp->body_len = body.len;
        body.data = NULL;
    }
    err = (status >= 200 && status < 300) ? PUSHC_OK : PUSHC_ERR_PROTO;
done:
    if (err != PUSHC_OK || !resp) free(body.data);
    curl_slist_free_all(hdrs);
    curl_easy_cleanup(easy);
    free(cipher);
    return err;
}

#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
static void msleep_short(void) {
#if defined(_WIN32)
    Sleep(10);
#else
    struct timespec ts = {0, 10000000L};
    nanosleep(&ts, NULL);
#endif
}

static pushc_err ws_send_text(pushc_ws *ws, const char *text) {
    size_t len, off = 0;
    if (!ws || !ws->easy || !text) return PUSHC_ERR_INVALID;
    len = strlen(text);
    while (off < len) {
        size_t ns = 0;
        CURLcode cc = curl_ws_send(ws->easy, text + off, len - off, &ns, 0, CURLWS_TEXT);
        if (cc != CURLE_OK) return PUSHC_ERR_CURL;
        if (ns == 0) return PUSHC_ERR_IO;
        off += ns;
    }
    return PUSHC_OK;
}

static pushc_err ws_recv_json(pushc_ws *ws, char **json_out, long timeout_ms) {
    struct buf b = {0};
    char tmp[4096];
    size_t rlen = 0;
    const struct curl_ws_frame *meta = NULL;
    long waited = 0;
    if (!ws || !ws->easy || !json_out) return PUSHC_ERR_INVALID;
    *json_out = NULL;
    for (;;) {
        CURLcode cc = curl_ws_recv(ws->easy, tmp, sizeof(tmp), &rlen, &meta);
        if (cc == CURLE_AGAIN) {
            if (timeout_ms >= 0 && waited >= timeout_ms) { free(b.data); return PUSHC_ERR_TIMEOUT; }
            msleep_short();
            waited += 10;
            continue;
        }
        if (cc != CURLE_OK) { free(b.data); return PUSHC_ERR_CURL; }
        if (meta && (meta->flags & CURLWS_CLOSE)) { free(b.data); return PUSHC_ERR_CLOSED; }
        if (rlen > 0) {
            uint8_t *p;
            size_t ncap;
            if (b.len + rlen + 1 > b.cap) {
                ncap = b.cap ? b.cap * 2 : 4096;
                while (ncap < b.len + rlen + 1) ncap *= 2;
                p = (uint8_t *)realloc(b.data, ncap);
                if (!p) { free(b.data); return PUSHC_ERR_NOMEM; }
                b.data = p; b.cap = ncap;
            }
            memcpy(b.data + b.len, tmp, rlen);
            b.len += rlen;
            b.data[b.len] = 0;
        }
        if (meta && (meta->flags & CURLWS_CONT) == 0) break;
        if (meta && meta->bytesleft == 0) break;
    }
    if (!b.data) {
        b.data = (uint8_t *)pushc__strdup("");
        if (!b.data) return PUSHC_ERR_NOMEM;
    }
    *json_out = (char *)b.data;
    return PUSHC_OK;
}
#endif

PUSHC_API pushc_err pushc_ws_connect(const pushc_ws_cfg *cfg, pushc_ws **out) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    pushc_ws *ws;
    CURLcode cc;
    const char *url;
    if (!out) return PUSHC_ERR_INVALID;
    *out = NULL;
    if (runtime_ws_check() != PUSHC_OK) return PUSHC_ERR_UNSUPPORTED;
    if (ensure_curl_global() != PUSHC_OK) return PUSHC_ERR_CURL;
    ws = (pushc_ws *)calloc(1, sizeof(*ws));
    if (!ws) return PUSHC_ERR_NOMEM;
    ws->easy = curl_easy_init();
    if (!ws->easy) { free(ws); return PUSHC_ERR_CURL; }
    url = (cfg && cfg->endpoint) ? cfg->endpoint : "wss://push.services.mozilla.com/";
    curl_easy_setopt(ws->easy, CURLOPT_URL, url);
    curl_easy_setopt(ws->easy, CURLOPT_CONNECT_ONLY, 2L);
    if (cfg && cfg->connect_timeout_ms > 0)
        curl_easy_setopt(ws->easy, CURLOPT_CONNECTTIMEOUT_MS, cfg->connect_timeout_ms);
    curl_easy_setopt(ws->easy, CURLOPT_USERAGENT,
                     (cfg && cfg->user_agent) ? cfg->user_agent : "pushc/" PUSHC_VERSION);
    cc = curl_easy_perform(ws->easy);
    if (cc != CURLE_OK) { curl_easy_cleanup(ws->easy); free(ws); return PUSHC_ERR_CURL; }
    ws->connected = 1;
    *out = ws;
    return PUSHC_OK;
#else
    (void)cfg; (void)out;
    return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_hello(pushc_ws *ws, const char *uaid, char *uaid_out, size_t uaid_out_cap) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL, *resp = NULL;
    pushc_err err;
    cJSON *root, *v;
    if (!ws) return PUSHC_ERR_INVALID;
    err = pushc__proto_build_hello(uaid, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json); free(json);
    if (err != PUSHC_OK) return err;
    err = ws_recv_json(ws, &resp, 15000);
    if (err != PUSHC_OK) return err;
    root = cJSON_Parse(resp);
    if (!root) { free(resp); return PUSHC_ERR_PROTO; }
    v = cJSON_GetObjectItemCaseSensitive(root, "uaid");
    if (uaid_out && uaid_out_cap > 0) {
        uaid_out[0] = '\0';
        if (cJSON_IsString(v) && v->valuestring)
            snprintf(uaid_out, uaid_out_cap, "%s", v->valuestring);
    }
    free(ws->uaid);
    ws->uaid = (cJSON_IsString(v) && v->valuestring) ? pushc__strdup(v->valuestring) : NULL;
    cJSON_Delete(root);
    free(resp);
    return PUSHC_OK;
#else
    (void)ws; (void)uaid; (void)uaid_out; (void)uaid_out_cap;
    return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_register(pushc_ws *ws, const char *chid,
                                      char *endpoint_out, size_t endpoint_cap) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL, *resp = NULL;
    pushc_err err;
    cJSON *root, *status, *ep;
    if (!ws || !chid) return PUSHC_ERR_INVALID;
    err = pushc__proto_build_register(chid, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json); free(json);
    if (err != PUSHC_OK) return err;
    err = ws_recv_json(ws, &resp, 15000);
    if (err != PUSHC_OK) return err;
    root = cJSON_Parse(resp);
    if (!root) { free(resp); return PUSHC_ERR_PROTO; }
    status = cJSON_GetObjectItemCaseSensitive(root, "status");
    ep = cJSON_GetObjectItemCaseSensitive(root, "pushEndpoint");
    if (!cJSON_IsNumber(status) || (int)status->valuedouble != 200 || !cJSON_IsString(ep) || !ep->valuestring) {
        cJSON_Delete(root); free(resp); return PUSHC_ERR_PROTO;
    }
    if (endpoint_out && endpoint_cap > 0) snprintf(endpoint_out, endpoint_cap, "%s", ep->valuestring);
    cJSON_Delete(root); free(resp);
    return PUSHC_OK;
#else
    (void)ws; (void)chid; (void)endpoint_out; (void)endpoint_cap;
    return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_unregister(pushc_ws *ws, const char *chid) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL;
    pushc_err err;
    if (!ws || !chid) return PUSHC_ERR_INVALID;
    err = pushc__proto_build_unregister(chid, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json);
    free(json);
    return err;
#else
    (void)ws; (void)chid; return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_recv(pushc_ws *ws, pushc_msg *out, long timeout_ms) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL;
    pushc_err err;
    if (!ws || !out) return PUSHC_ERR_INVALID;
    err = ws_recv_json(ws, &json, timeout_ms);
    if (err != PUSHC_OK) return err;
    err = pushc__proto_parse(json, out);
    if (err == PUSHC_OK && !out->raw_json) out->raw_json = json;
    else free(json);
    return err;
#else
    (void)ws; (void)out; (void)timeout_ms; return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_ack(pushc_ws *ws, const char *chid, const char *version) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL;
    pushc_err err;
    if (!ws || !chid || !version) return PUSHC_ERR_INVALID;
    err = pushc__proto_build_ack(chid, version, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json);
    free(json);
    return err;
#else
    (void)ws; (void)chid; (void)version; return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_ping(pushc_ws *ws) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    if (!ws) return PUSHC_ERR_INVALID;
    return ws_send_text(ws, "{}");
#else
    (void)ws; return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API void pushc_ws_close(pushc_ws *ws) {
    if (!ws) return;
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    if (ws->easy) {
        size_t sent = 0;
        curl_ws_send(ws->easy, "", 0, &sent, 0, CURLWS_CLOSE);
        curl_easy_cleanup(ws->easy);
    }
#endif
    free(ws->uaid);
    free(ws);
}
