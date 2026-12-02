#include "ntfyc_internal.h"
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

static size_t write_buf_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
    ntfyc_buf *b = (ntfyc_buf *)userdata;
    size_t n = size * nmemb;
    if (!ntfyc_buf_append(b, ptr, n)) return 0;
    return n;
}

static void trim_crlf(char *s) {
    size_t n;
    if (!s) return;
    n = strlen(s);
    while (n > 0 && (s[n - 1] == '\n' || s[n - 1] == '\r')) s[--n] = '\0';
}

static int set_header(struct curl_slist **headers, const char *name, const char *value) {
    char h[4096];
    int n;
    struct curl_slist *next;
    if (!value) return 1;
    if (!ntfyc_header_safe(value) || !ntfyc_header_safe(name)) return 0;
    n = snprintf(h, sizeof(h), "%s: %s", name, value);
    if (n < 0 || (size_t)n >= sizeof(h)) return 0;
    next = curl_slist_append(*headers, h);
    if (!next) return 0;
    *headers = next;
    return 1;
}

static int append_query(CURL *curl, ntfyc_buf *url, int *first, const char *key, const char *value) {
    char *esc;
    if (!value || !*value) return 1;
    esc = curl_easy_escape(curl, value, 0);
    if (!esc) return 0;
    if (!ntfyc_buf_append(url, *first ? "?" : "&", 1)) { curl_free(esc); return 0; }
    if (!ntfyc_buf_append(url, key, strlen(key))) { curl_free(esc); return 0; }
    if (!ntfyc_buf_append(url, "=", 1)) { curl_free(esc); return 0; }
    if (!ntfyc_buf_append(url, esc, strlen(esc))) { curl_free(esc); return 0; }
    curl_free(esc);
    *first = 0;
    return 1;
}

static int is_topic_space(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

char *ntfyc__build_topics_path(CURL *curl, const char *topics) {
    const char *p;
    ntfyc_buf out = {0};
    int any = 0;

    if (!curl || !topics) return NULL;
    p = topics;
    while (*p) {
        const char *start;
        const char *end;
        char *seg;
        char *esc;
        size_t seg_len;

        while (*p == ',' || is_topic_space(*p)) p++;
        if (!*p) break;
        start = p;
        while (*p && *p != ',') p++;
        end = p;
        while (end > start && is_topic_space(end[-1])) end--;
        if (end > start) {
            seg_len = (size_t)(end - start);
            seg = (char *)malloc(seg_len + 1);
            if (!seg) { ntfyc_buf_free(&out); return NULL; }
            memcpy(seg, start, seg_len);
            seg[seg_len] = '\0';
            esc = curl_easy_escape(curl, seg, 0);
            free(seg);
            if (!esc) { ntfyc_buf_free(&out); return NULL; }
            if (any && !ntfyc_buf_append(&out, ",", 1)) { curl_free(esc); ntfyc_buf_free(&out); return NULL; }
            if (!ntfyc_buf_append(&out, esc, strlen(esc))) { curl_free(esc); ntfyc_buf_free(&out); return NULL; }
            curl_free(esc);
            any = 1;
        }
        if (*p == ',') p++;
    }
    if (!any) { ntfyc_buf_free(&out); return NULL; }
    return out.data;
}

char *ntfyc__build_base_topic_url(CURL *curl, const char *base_url, const char *topic, const char *suffix) {
    const char *b = (base_url && *base_url) ? base_url : "https://ntfy.sh";
    size_t bl = strlen(b);
    int need_slash = (bl > 0 && b[bl - 1] != '/');
    char *path = NULL;
    ntfyc_buf out = {0};

    if (!topic || !*topic) return NULL;
    path = ntfyc__build_topics_path(curl, topic);
    if (!path) return NULL;
    if (!ntfyc_buf_append(&out, b, bl)) { free(path); return NULL; }
    if (need_slash && !ntfyc_buf_append(&out, "/", 1)) { free(path); ntfyc_buf_free(&out); return NULL; }
    if (!ntfyc_buf_append(&out, path, strlen(path))) { free(path); ntfyc_buf_free(&out); return NULL; }
    free(path);
    if (suffix && *suffix && !ntfyc_buf_append(&out, suffix, strlen(suffix))) { ntfyc_buf_free(&out); return NULL; }
    return out.data;
}

static int apply_auth(CURL *curl, struct curl_slist **headers, const char *token, const char *user, const char *pass) {
    if (token && *token) {
        char h[2048];
        int n;
        struct curl_slist *next;
        if (!ntfyc_header_safe(token)) return 0;
        n = snprintf(h, sizeof(h), "Authorization: Bearer %s", token);
        if (n < 0 || (size_t)n >= sizeof(h)) return 0;
        next = curl_slist_append(*headers, h);
        if (!next) return 0;
        *headers = next;
    } else if (user && *user) {
        curl_easy_setopt(curl, CURLOPT_USERNAME, user);
        curl_easy_setopt(curl, CURLOPT_PASSWORD, pass ? pass : "");
    }
    return 1;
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

const char *ntfyc__proxy_env_for_url(const char *url) {
    const char *p;
    if (!url) return NULL;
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

static void apply_proxy(CURL *curl, const char *url, const char *proxy) {
    const char *p;
    if (proxy && *proxy) {
        curl_easy_setopt(curl, CURLOPT_PROXY, proxy);
        return;
    }
    p = ntfyc__proxy_env_for_url(url);
    if (p) curl_easy_setopt(curl, CURLOPT_PROXY, p);
}

int ntfyc__parse_http_status(const char *line) {
    const char *p;
    int code = 0;
    int digits = 0;
    if (!line) return 0;
    if (strncmp(line, "HTTP/", 5) != 0) return 0;
    p = strchr(line, ' ');
    if (!p) return 0;
    while (*p == ' ') p++;
    while (*p >= '0' && *p <= '9' && digits < 3) {
        code = code * 10 + (*p - '0');
        p++;
        digits++;
    }
    if (digits != 3) return 0;
    return code;
}

void ntfyc_publish_resp_free(ntfyc_publish_resp *resp) {
    if (!resp) return;
    free(resp->id);
    free(resp->body);
    memset(resp, 0, sizeof(*resp));
}

ntfyc_err ntfyc_publish(const ntfyc_publish_req *req, ntfyc_publish_resp *resp) {
    CURL *curl;
    CURLcode rc;
    struct curl_slist *headers = NULL;
    ntfyc_buf body = {0};
    char *url = NULL;
    long status = 0;
    ntfyc_err out = NTFYC_OK;

    if (!req || !req->topic || !*req->topic || !resp) return NTFYC_ERR_INVALID;
    memset(resp, 0, sizeof(*resp));

    curl = curl_easy_init();
    if (!curl) return NTFYC_ERR_CURL;
    url = ntfyc__build_base_topic_url(curl, req->base_url, req->topic, "");
    if (!url) { curl_easy_cleanup(curl); return NTFYC_ERR_INVALID; }

    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, req->message ? req->message : "");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, (long)(req->message ? strlen(req->message) : 0));
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, write_buf_cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &body);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    if (req->timeout_ms > 0) curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, req->timeout_ms);
    apply_proxy(curl, url, req->proxy);

    if (!set_header(&headers, "Content-Type", "text/plain; charset=utf-8") ||
        !set_header(&headers, "Title", req->title) ||
        !set_header(&headers, "Tags", req->tags) ||
        !set_header(&headers, "Click", req->click) ||
        !set_header(&headers, "Icon", req->icon) ||
        !set_header(&headers, "Attach", req->attach) ||
        !set_header(&headers, "Filename", req->filename) ||
        !set_header(&headers, "Email", req->email) ||
        !set_header(&headers, "Delay", req->delay)) {
        out = NTFYC_ERR_INVALID;
        goto done;
    }
    if (req->priority != 0) {
        char p[16];
        if (req->priority < 1 || req->priority > 5) { out = NTFYC_ERR_INVALID; goto done; }
        snprintf(p, sizeof(p), "%d", req->priority);
        if (!set_header(&headers, "Priority", p)) { out = NTFYC_ERR_INVALID; goto done; }
    }
    if (req->markdown && !set_header(&headers, "Markdown", "yes")) { out = NTFYC_ERR_INVALID; goto done; }
    if (!apply_auth(curl, &headers, req->token, req->username, req->password)) { out = NTFYC_ERR_INVALID; goto done; }
    if (headers) curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);

    rc = curl_easy_perform(curl);
    if (rc == CURLE_OK) curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);

    if (rc != CURLE_OK) {
        out = (rc == CURLE_OPERATION_TIMEDOUT) ? NTFYC_ERR_TIMEOUT : NTFYC_ERR_CURL;
        goto done;
    }

    resp->http_status = status;
    resp->body = body.data;
    resp->body_len = body.len;
    body.data = NULL; body.len = 0; body.cap = 0;
    if (resp->body) {
        ntfyc_msg m;
        if (ntfyc_parse_msg_json(resp->body, &m) == NTFYC_OK) {
            resp->id = m.id; m.id = NULL;
            resp->time = m.time;
            ntfyc_msg_clear(&m);
        }
    }
    if (status < 200 || status >= 300) out = NTFYC_ERR_HTTP;

done:
    curl_slist_free_all(headers);
    curl_easy_cleanup(curl);
    free(url);
    if (out != NTFYC_OK && out != NTFYC_ERR_HTTP) ntfyc_buf_free(&body);
    if (out == NTFYC_ERR_HTTP) { /* keep body/id for caller */ }
    if (out != NTFYC_OK && out != NTFYC_ERR_HTTP) ntfyc_publish_resp_free(resp);
    return out;
}

typedef struct sub_stream_ctx {
    ntfyc_buf line;
    ntfyc_msg_cb cb;
    void *user;
    ntfyc_err err;
    int stop;
    long http_status;
} sub_stream_ctx;

static int emit_line(sub_stream_ctx *ctx, char *line) {
    ntfyc_msg msg;
    ntfyc_err rc;
    int stop;
    trim_crlf(line);
    if (!*line) return 0;
    rc = ntfyc_parse_msg_json(line, &msg);
    if (rc != NTFYC_OK) { ctx->err = rc; return 1; }
    stop = ctx->cb ? ctx->cb(&msg, ctx->user) : 0;
    ntfyc_msg_clear(&msg);
    if (stop) { ctx->stop = 1; return 1; }
    return 0;
}

static size_t sub_header_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
    sub_stream_ctx *ctx = (sub_stream_ctx *)userdata;
    size_t n = size * nmemb;
    char *line;
    int code;

    line = (char *)malloc(n + 1);
    if (!line) { ctx->err = NTFYC_ERR_NOMEM; return 0; }
    memcpy(line, ptr, n);
    line[n] = '\0';
    code = ntfyc__parse_http_status(line);
    if (code > 0) ctx->http_status = code;
    free(line);
    return n;
}

static size_t sub_write_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
    sub_stream_ctx *ctx = (sub_stream_ctx *)userdata;
    size_t n = size * nmemb;
    size_t i;
    if (ctx->http_status >= 300) return n;
    if (!ntfyc_buf_append(&ctx->line, ptr, n)) { ctx->err = NTFYC_ERR_NOMEM; return 0; }
    for (i = 0; i < ctx->line.len; i++) {
        if (ctx->line.data[i] == '\n') {
            size_t line_len = i;
            size_t rest = ctx->line.len - i - 1;
            char *line = (char *)malloc(line_len + 1);
            if (!line) { ctx->err = NTFYC_ERR_NOMEM; return 0; }
            memcpy(line, ctx->line.data, line_len);
            line[line_len] = '\0';
            memmove(ctx->line.data, ctx->line.data + i + 1, rest);
            ctx->line.len = rest;
            ctx->line.data[ctx->line.len] = '\0';
            if (emit_line(ctx, line)) { free(line); return 0; }
            free(line);
            i = (size_t)-1;
        }
    }
    return n;
}

char *ntfyc__build_sub_url(CURL *curl, const ntfyc_sub_req *req) {
    ntfyc_buf url = {0};
    char *base;
    int first = 1;
    if (!req || !req->topic || !*req->topic) return NULL;
    base = ntfyc__build_base_topic_url(curl, req->base_url, req->topic, "/json");
    if (!base) return NULL;
    url.data = base; url.len = strlen(base); url.cap = url.len + 1;
    if (!append_query(curl, &url, &first, "since", req->since)) { ntfyc_buf_free(&url); return NULL; }
    if (req->poll && !append_query(curl, &url, &first, "poll", "1")) { ntfyc_buf_free(&url); return NULL; }
    if (req->sched && !append_query(curl, &url, &first, "sched", "1")) { ntfyc_buf_free(&url); return NULL; }
    if (!append_query(curl, &url, &first, "id", req->id_filter)) { ntfyc_buf_free(&url); return NULL; }
    if (!append_query(curl, &url, &first, "message", req->message_filter)) { ntfyc_buf_free(&url); return NULL; }
    if (!append_query(curl, &url, &first, "title", req->title_filter)) { ntfyc_buf_free(&url); return NULL; }
    if (!append_query(curl, &url, &first, "priority", req->priority_filter)) { ntfyc_buf_free(&url); return NULL; }
    if (!append_query(curl, &url, &first, "tags", req->tags_filter)) { ntfyc_buf_free(&url); return NULL; }
    return url.data;
}

ntfyc_err ntfyc_subscribe_json(const ntfyc_sub_req *req, ntfyc_msg_cb cb, void *user) {
    CURL *curl;
    CURLcode rc;
    struct curl_slist *headers = NULL;
    sub_stream_ctx ctx;
    char *url;
    long status = 0;
    long timeout_ms;

    if (!req || !req->topic || !*req->topic || !cb) return NTFYC_ERR_INVALID;
    memset(&ctx, 0, sizeof(ctx));
    ctx.cb = cb;
    ctx.user = user;
    ctx.err = NTFYC_OK;

    curl = curl_easy_init();
    if (!curl) return NTFYC_ERR_CURL;
    url = ntfyc__build_sub_url(curl, req);
    if (!url) { curl_easy_cleanup(curl); return NTFYC_ERR_INVALID; }

    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_HTTPGET, 1L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, sub_write_cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &ctx);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, sub_header_cb);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, &ctx);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    timeout_ms = req->timeout_ms;
    if (req->poll && timeout_ms <= 0) timeout_ms = 15000;
    if (timeout_ms > 0) curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, timeout_ms);
    if (!apply_auth(curl, &headers, req->token, req->username, req->password)) {
        curl_easy_cleanup(curl);
        free(url);
        return NTFYC_ERR_INVALID;
    }
    if (headers) curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
    apply_proxy(curl, url, req->proxy);

    rc = curl_easy_perform(curl);
    if (rc == CURLE_OK) curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);

    curl_slist_free_all(headers);
    curl_easy_cleanup(curl);
    free(url);

    if (ctx.stop) { ntfyc_buf_free(&ctx.line); return NTFYC_OK; }
    if (rc != CURLE_OK) {
        ntfyc_buf_free(&ctx.line);
        if (ctx.err != NTFYC_OK) return ctx.err;
        return (rc == CURLE_OPERATION_TIMEDOUT) ? NTFYC_ERR_TIMEOUT : NTFYC_ERR_CURL;
    }
    if (ctx.http_status >= 300 || status >= 300) {
        ntfyc_buf_free(&ctx.line);
        return NTFYC_ERR_HTTP;
    }
    if (ctx.line.len > 0) emit_line(&ctx, ctx.line.data);
    ntfyc_buf_free(&ctx.line);
    if (ctx.err != NTFYC_OK) return ctx.err;
    if (status < 200 || status >= 300) return NTFYC_ERR_HTTP;
    return NTFYC_OK;
}

typedef struct poll_ctx {
    ntfyc_msg *msgs;
    size_t n;
    size_t cap;
    ntfyc_err err;
} poll_ctx;

static int poll_cb(const ntfyc_msg *msg, void *user) {
    poll_ctx *p = (poll_ctx *)user;
    ntfyc_msg *n;
    ntfyc_msg *dst;
    if (p->n == p->cap) {
        size_t cap = p->cap ? p->cap * 2 : 8;
        n = (ntfyc_msg *)realloc(p->msgs, cap * sizeof(ntfyc_msg));
        if (!n) { p->err = NTFYC_ERR_NOMEM; return 1; }
        p->msgs = n;
        p->cap = cap;
    }
    dst = &p->msgs[p->n];
    memset(dst, 0, sizeof(*dst));
    dst->id = ntfyc_strdup(msg->id);
    dst->event = ntfyc_strdup(msg->event);
    dst->topic = ntfyc_strdup(msg->topic);
    dst->message = ntfyc_strdup(msg->message);
    dst->title = ntfyc_strdup(msg->title);
    dst->tags = ntfyc_strdup(msg->tags);
    dst->click = ntfyc_strdup(msg->click);
    dst->icon = ntfyc_strdup(msg->icon);
    dst->raw_json = ntfyc_strdup(msg->raw_json);
    dst->time = msg->time;
    dst->expires = msg->expires;
    dst->priority = msg->priority;
    if ((msg->id && !dst->id) || (msg->event && !dst->event) || (msg->topic && !dst->topic) ||
        (msg->message && !dst->message) || (msg->title && !dst->title) || (msg->tags && !dst->tags) ||
        (msg->click && !dst->click) || (msg->icon && !dst->icon) || (msg->raw_json && !dst->raw_json)) {
        ntfyc_msg_clear(dst);
        p->err = NTFYC_ERR_NOMEM;
        return 1;
    }
    p->n++;
    return 0;
}

ntfyc_err ntfyc_poll(const ntfyc_sub_req *req, ntfyc_msg **msgs, size_t *nmsgs) {
    ntfyc_sub_req r;
    poll_ctx ctx;
    ntfyc_err rc;
    if (!req || !msgs || !nmsgs) return NTFYC_ERR_INVALID;
    *msgs = NULL;
    *nmsgs = 0;
    r = *req;
    r.poll = 1;
    if (r.timeout_ms <= 0) r.timeout_ms = 15000;
    memset(&ctx, 0, sizeof(ctx));
    ctx.err = NTFYC_OK;
    rc = ntfyc_subscribe_json(&r, poll_cb, &ctx);
    if (rc != NTFYC_OK) { ntfyc_msgs_free(ctx.msgs, ctx.n); return rc; }
    if (ctx.err != NTFYC_OK) { ntfyc_msgs_free(ctx.msgs, ctx.n); return ctx.err; }
    *msgs = ctx.msgs;
    *nmsgs = ctx.n;
    return NTFYC_OK;
}
