#define _DEFAULT_SOURCE
#include "pushc_internal.h"
#include "cJSON.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(_WIN32)
#include <winsock2.h>
#include <windows.h>
#else
#include <sys/select.h>
#include <sys/time.h>
#endif

static int g_curl_inited = 0;

static pushc_err ensure_curl_global(void) {
    if (!g_curl_inited) {
        if (curl_global_init(CURL_GLOBAL_DEFAULT) != 0) return PUSHC_ERR_CURL;
        g_curl_inited = 1;
    }
    return PUSHC_OK;
}

static long now_ms(void) {
#if defined(_WIN32)
    return (long)GetTickCount64();
#else
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (long)(tv.tv_sec * 1000L + tv.tv_usec / 1000L);
#endif
}

static int scheme_is(const char *url, const char *scheme) {
    size_t i, n;
    if (!url || !scheme) return 0;
    n = strlen(scheme);
    for (i = 0; i < n; i++) {
        char c = url[i];
        if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
        if (c != scheme[i]) return 0;
    }
    return url[n] == ':';
}

static const char *env_proxy(const char *lower, const char *upper) {
    const char *v = getenv(lower);
    if (v && v[0]) return v;
    v = getenv(upper);
    if (v && v[0]) return v;
    return NULL;
}

const char *pushc__proxy_env_for_url(const char *url) {
    const char *p;
    if (scheme_is(url, "wss")) {
        p = env_proxy("wss_proxy", "WSS_PROXY");
        if (p) return p;
        p = env_proxy("https_proxy", "HTTPS_PROXY");
        if (p) return p;
    } else if (scheme_is(url, "ws")) {
        p = env_proxy("ws_proxy", "WS_PROXY");
        if (p) return p;
        p = env_proxy("http_proxy", "HTTP_PROXY");
        if (p) return p;
    } else if (scheme_is(url, "https")) {
        p = env_proxy("https_proxy", "HTTPS_PROXY");
        if (p) return p;
    } else {
        p = env_proxy("http_proxy", "HTTP_PROXY");
        if (p) return p;
    }
    return env_proxy("all_proxy", "ALL_PROXY");
}

static void q_clear(pushc_ws *ws) {
    pushc__qitem *it = ws->qhead;
    while (it) {
        pushc__qitem *n = it->next;
        free(it->json);
        free(it);
        it = n;
    }
    ws->qhead = ws->qtail = NULL;
    ws->qlen = 0;
}

static pushc_err q_push(pushc_ws *ws, char *json) { /* takes ownership */
    pushc__qitem *it;
    if (ws->qlen >= PUSHC_WS_QUEUE_MAX) return PUSHC_ERR_LIMIT;
    it = (pushc__qitem *)calloc(1, sizeof(*it));
    if (!it) return PUSHC_ERR_NOMEM;
    it->json = json;
    if (ws->qtail) ws->qtail->next = it;
    else ws->qhead = it;
    ws->qtail = it;
    ws->qlen++;
    return PUSHC_OK;
}

static char *q_pop(pushc_ws *ws) {
    pushc__qitem *it = ws->qhead;
    char *json;
    if (!it) return NULL;
    ws->qhead = it->next;
    if (!ws->qhead) ws->qtail = NULL;
    json = it->json;
    free(it);
    ws->qlen--;
    return json;
}

void pushc__ws_queue_clear(pushc_ws *ws) {
    if (ws) q_clear(ws);
}

pushc_err pushc__ws_enqueue(pushc_ws *ws, const char *json) {
    char *copy;
    pushc_err err;
    if (!ws || !json) return PUSHC_ERR_INVALID;
    copy = pushc__strdup(json);
    if (!copy) return PUSHC_ERR_NOMEM;
    err = q_push(ws, copy);
    if (err != PUSHC_OK) free(copy);
    return err;
}

int pushc__ws_update_uaid(pushc_ws *ws, const char *uaid) {
    int changed = 0;
    char *next = NULL;
    if (!ws) return 0;
    if (uaid && uaid[0]) {
        next = pushc__strdup(uaid);
        if (!next) return -1;
    }
    if (ws->uaid && ws->uaid[0] && (!uaid || strcmp(ws->uaid, uaid) != 0)) changed = 1;
    free(ws->uaid);
    ws->uaid = next;
    ws->uaid_changed = changed;
    return changed;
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
    if (req->proxy && req->proxy[0]) {
        curl_easy_setopt(easy, CURLOPT_PROXY, req->proxy);
    } else {
        const char *proxy_from_env = pushc__proxy_env_for_url(req->endpoint);
        if (proxy_from_env) curl_easy_setopt(easy, CURLOPT_PROXY, proxy_from_env);
    }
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

static pushc_err ws_wait_socket(pushc_ws *ws, int for_write, long timeout_ms) {
    curl_socket_t sock = CURL_SOCKET_BAD;
    fd_set fd;
    struct timeval tv;
    int rc;
    if (!ws || !ws->easy) return PUSHC_ERR_INVALID;
    if (curl_easy_getinfo(ws->easy, CURLINFO_ACTIVESOCKET, &sock) != CURLE_OK)
        return PUSHC_ERR_CURL;
    if (sock == CURL_SOCKET_BAD) return PUSHC_ERR_IO;
    FD_ZERO(&fd);
    FD_SET(sock, &fd);
    tv.tv_sec = (long)(timeout_ms / 1000);
    tv.tv_usec = (long)((timeout_ms % 1000) * 1000);
#if defined(_WIN32)
    rc = select(0, for_write ? NULL : &fd, for_write ? &fd : NULL, NULL, &tv);
#else
    rc = select((int)sock + 1, for_write ? NULL : &fd, for_write ? &fd : NULL, NULL, &tv);
#endif
    if (rc == 0) return PUSHC_ERR_TIMEOUT;
    if (rc < 0) return PUSHC_ERR_IO;
    return PUSHC_OK;
}

static pushc_err ws_send_text(pushc_ws *ws, const char *text) {
    size_t len, off = 0;
    long deadline;
    if (!ws || !ws->easy || !text) return PUSHC_ERR_INVALID;
    len = strlen(text);
    deadline = now_ms() + PUSHC_WS_SEND_TIMEOUT_MS;
    while (off < len) {
        size_t ns = 0;
        CURLcode cc = curl_ws_send(ws->easy, text + off, len - off, &ns, 0, CURLWS_TEXT);
        if (cc == CURLE_AGAIN || (cc == CURLE_OK && ns == 0)) {
            long remain = deadline - now_ms();
            pushc_err werr;
            if (remain <= 0) return PUSHC_ERR_TIMEOUT;
            werr = ws_wait_socket(ws, 1, remain > 100 ? 100 : remain);
            if (werr == PUSHC_ERR_TIMEOUT) continue;
            if (werr != PUSHC_OK) return werr;
            continue;
        }
        if (cc != CURLE_OK) return PUSHC_ERR_CURL;
        off += ns;
    }
    return PUSHC_OK;
}

static pushc_err ws_recv_json_socket(pushc_ws *ws, char **json_out, long timeout_ms) {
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

static pushc_err ws_recv_json(pushc_ws *ws, char **json_out, long timeout_ms) {
    char *q;
    if (!ws || !json_out) return PUSHC_ERR_INVALID;
    q = q_pop(ws);
    if (q) { *json_out = q; return PUSHC_OK; }
    return ws_recv_json_socket(ws, json_out, timeout_ms);
}

pushc_err pushc__ws_recv_expected(pushc_ws *ws, pushc__match_fn match, void *ctx,
                                  char **json_out, long timeout_ms) {
    long deadline = (timeout_ms > 0) ? (now_ms() + timeout_ms) : 0;
    /* scan queue first (preserve order for non-matching) */
    pushc__qitem *prev = NULL, *it = ws->qhead;
    while (it) {
        if (match(it->json, ctx)) {
            pushc__qitem *found = it;
            if (prev) prev->next = it->next; else ws->qhead = it->next;
            if (ws->qtail == it) ws->qtail = prev;
            *json_out = it->json;
            ws->qlen--;
            free(found);
            return PUSHC_OK;
        }
        if (pushc__proto_is_error(it->json)) return PUSHC_ERR_PROTO;
        prev = it;
        it = it->next;
    }
    for (;;) {
        char *json = NULL;
        long remain = timeout_ms;
        pushc_err err;
        if (deadline > 0) {
            remain = deadline - now_ms();
            if (remain <= 0) return PUSHC_ERR_TIMEOUT;
        }
        err = ws_recv_json_socket(ws, &json, remain > 0 ? remain : timeout_ms);
        if (err != PUSHC_OK) return err;
        if (match(json, ctx)) { *json_out = json; return PUSHC_OK; }
        if (pushc__proto_is_error(json)) {
            err = q_push(ws, json);
            if (err != PUSHC_OK) free(json);
            return PUSHC_ERR_PROTO;
        }
        err = q_push(ws, json);
        if (err != PUSHC_OK) { free(json); return err; }
    }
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
    if (cfg && cfg->proxy && cfg->proxy[0]) {
        curl_easy_setopt(ws->easy, CURLOPT_PROXY, cfg->proxy);
    } else {
        const char *proxy_from_env = pushc__proxy_env_for_url(url);
        if (proxy_from_env) curl_easy_setopt(ws->easy, CURLOPT_PROXY, proxy_from_env);
    }
    if (cfg && cfg->connect_timeout_ms > 0)
        curl_easy_setopt(ws->easy, CURLOPT_CONNECTTIMEOUT_MS, cfg->connect_timeout_ms);
    curl_easy_setopt(ws->easy, CURLOPT_USERAGENT,
                     (cfg && cfg->user_agent) ? cfg->user_agent : "pushc/" PUSHC_VERSION);
    cc = curl_easy_perform(ws->easy);
    if (cc != CURLE_OK) { curl_easy_cleanup(ws->easy); free(ws); return PUSHC_ERR_CURL; }
    ws->connected = 1;
    ws->qhead = ws->qtail = NULL;
    *out = ws;
    return PUSHC_OK;
#else
    (void)cfg; (void)out;
    return PUSHC_ERR_UNSUPPORTED;
#endif
}

static int match_hello(const char *json, void *ctx) {
    cJSON *root, *mt;
    int ok = 0;
    (void)ctx;
    root = cJSON_Parse(json);
    if (!root) return 0;
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    ok = cJSON_IsString(mt) && mt->valuestring && strcmp(mt->valuestring, "hello") == 0;
    cJSON_Delete(root);
    return ok;
}

PUSHC_API pushc_err pushc_ws_hello_ex(pushc_ws *ws, const char *uaid,
                                      const char *const *channel_ids, size_t n_channel_ids,
                                      char *uaid_out, size_t uaid_out_cap,
                                      long timeout_ms) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL, *resp = NULL, *new_uaid = NULL;
    pushc_err err;
    int changed;
    if (!ws) return PUSHC_ERR_INVALID;
    err = pushc__proto_build_hello_ex(uaid, channel_ids, n_channel_ids, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json); free(json);
    if (err != PUSHC_OK) return err;
    err = pushc__ws_recv_expected(ws, match_hello, NULL, &resp, timeout_ms > 0 ? timeout_ms : 15000);
    if (err != PUSHC_OK) return err;
    err = pushc__proto_parse_hello(resp, &new_uaid, NULL);
    free(resp);
    if (err != PUSHC_OK) return err;
    if (uaid_out && uaid_out_cap > 0)
        snprintf(uaid_out, uaid_out_cap, "%s", new_uaid);
    changed = pushc__ws_update_uaid(ws, new_uaid);
    free(new_uaid);
    if (changed < 0) return PUSHC_ERR_NOMEM;
    return PUSHC_OK;
#else
    (void)ws; (void)uaid; (void)channel_ids; (void)n_channel_ids; (void)uaid_out; (void)uaid_out_cap; (void)timeout_ms;
    return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API int pushc_ws_uaid_changed(const pushc_ws *ws) {
    return ws ? ws->uaid_changed : 0;
}

PUSHC_API const char *pushc_ws_uaid(const pushc_ws *ws) {
    return (ws && ws->uaid) ? ws->uaid : "";
}

PUSHC_API pushc_err pushc_ws_hello(pushc_ws *ws, const char *uaid, char *uaid_out, size_t uaid_out_cap) {
    return pushc_ws_hello_ex(ws, uaid, NULL, 0, uaid_out, uaid_out_cap, 15000);
}

typedef struct { const char *type; const char *chid; } match_resp_ctx;
static int match_resp(const char *json, void *ctx) {
    match_resp_ctx *c = (match_resp_ctx *)ctx;
    cJSON *root, *mt, *chid;
    int ok = 0;
    root = cJSON_Parse(json);
    if (!root) return 0;
    mt = cJSON_GetObjectItemCaseSensitive(root, "messageType");
    chid = cJSON_GetObjectItemCaseSensitive(root, "channelID");
    ok = cJSON_IsString(mt) && mt->valuestring && strcmp(mt->valuestring, c->type) == 0 &&
         cJSON_IsString(chid) && chid->valuestring && strcmp(chid->valuestring, c->chid) == 0;
    cJSON_Delete(root);
    return ok;
}

PUSHC_API pushc_err pushc_ws_register_ex(pushc_ws *ws, const char *chid,
                                         char *endpoint_out, size_t endpoint_cap,
                                         long timeout_ms) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL, *resp = NULL, *endpoint = NULL;
    pushc_err err;
    match_resp_ctx ctx;
    if (!ws || !chid) return PUSHC_ERR_INVALID;
    ctx.type = "register";
    ctx.chid = chid;
    err = pushc__proto_build_register(chid, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json); free(json);
    if (err != PUSHC_OK) return err;
    err = pushc__ws_recv_expected(ws, match_resp, &ctx, &resp,
                                  timeout_ms > 0 ? timeout_ms : 15000);
    if (err != PUSHC_OK) return err;
    err = pushc__proto_parse_register(resp, &endpoint, NULL);
    free(resp);
    if (err != PUSHC_OK) return err;
    if (endpoint_out && endpoint_cap > 0)
        snprintf(endpoint_out, endpoint_cap, "%s", endpoint);
    free(endpoint);
    return PUSHC_OK;
#else
    (void)ws; (void)chid; (void)endpoint_out; (void)endpoint_cap; (void)timeout_ms;
    return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_register(pushc_ws *ws, const char *chid,
                                      char *endpoint_out, size_t endpoint_cap) {
    return pushc_ws_register_ex(ws, chid, endpoint_out, endpoint_cap, 15000);
}

PUSHC_API pushc_err pushc_ws_unregister_ex(pushc_ws *ws, const char *chid, long timeout_ms) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL, *resp = NULL;
    pushc_err err;
    match_resp_ctx ctx;
    if (!ws || !chid) return PUSHC_ERR_INVALID;
    ctx.type = "unregister";
    ctx.chid = chid;
    err = pushc__proto_build_unregister(chid, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json); free(json);
    if (err != PUSHC_OK) return err;
    err = pushc__ws_recv_expected(ws, match_resp, &ctx, &resp,
                                  timeout_ms > 0 ? timeout_ms : 15000);
    if (err != PUSHC_OK) return err;
    err = pushc__proto_parse_unregister(resp, NULL);
    free(resp);
    return err;
#else
    (void)ws; (void)chid; (void)timeout_ms; return PUSHC_ERR_UNSUPPORTED;
#endif
}

PUSHC_API pushc_err pushc_ws_unregister(pushc_ws *ws, const char *chid) {
    return pushc_ws_unregister_ex(ws, chid, 15000);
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

PUSHC_API pushc_err pushc_ws_ack_many(pushc_ws *ws, const pushc_ack *acks, size_t n) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075600
    char *json = NULL;
    pushc_err err;
    if (!ws || !acks || n == 0) return PUSHC_ERR_INVALID;
    err = pushc__proto_build_ack_many(acks, n, &json);
    if (err != PUSHC_OK) return err;
    err = ws_send_text(ws, json);
    free(json);
    return err;
#else
    (void)ws; (void)acks; (void)n; return PUSHC_ERR_UNSUPPORTED;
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
    q_clear(ws);
    free(ws->uaid);
    free(ws);
}
