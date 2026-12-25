#include "loader.h"

#include <dlfcn.h>
#include <string.h>
#include <stdio.h>

/* Go 导出的回调（见 callbacks_export.go） */
extern size_t goCurlrtWriteCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlrtReadCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlrtHeaderCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern int goCurlrtProgressCallback(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
    curl_off_t ultotal, curl_off_t ulnow);

static void *g_lib = NULL;
static _Thread_local char g_last_dl_error[512];

static void set_err(const char *msg) {
    if (!msg) msg = "unknown error";
    strncpy(g_last_dl_error, msg, sizeof(g_last_dl_error) - 1);
    g_last_dl_error[sizeof(g_last_dl_error) - 1] = '\0';
}

static void set_dlerr(const char *prefix) {
    const char *e = dlerror();
    if (!e) e = "unknown dl error";
    snprintf(g_last_dl_error, sizeof(g_last_dl_error), "%s: %s", prefix, e);
}

const char *curlrt_last_error(void) {
    return g_last_dl_error[0] ? g_last_dl_error : NULL;
}

int curlrt_loaded(void) {
    return __atomic_load_n(&g_lib, __ATOMIC_ACQUIRE) != NULL;
}

int curlrt_try_load(const char *path) {
    if (__atomic_load_n(&g_lib, __ATOMIC_ACQUIRE)) return 0;
    dlerror();
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        if (!__atomic_load_n(&g_lib, __ATOMIC_ACQUIRE)) set_dlerr(path);
        return __atomic_load_n(&g_lib, __ATOMIC_ACQUIRE) ? 0 : -1;
    }
    if (!__atomic_compare_exchange_n(&g_lib, &(void *){NULL}, h, 0, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
        dlclose(h);
    } else {
        g_last_dl_error[0] = '\0';
    }
    return 0;
}

int curlrt_set_lib(const char *path) {
    if (__atomic_load_n(&g_lib, __ATOMIC_ACQUIRE)) return 0;
    dlerror();
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        if (!__atomic_load_n(&g_lib, __ATOMIC_ACQUIRE)) set_dlerr(path);
        return -1;
    }
    if (!__atomic_compare_exchange_n(&g_lib, &(void *){NULL}, h, 0, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
        dlclose(h);
    } else {
        g_last_dl_error[0] = '\0';
    }
    return 0;
}

/* 按需解析符号：slot 已缓存则直接返回；否则 dlsym 一次并缓存（dlsym 不持锁）。 */
static void *curlrt_sym(void **slot, const char *name) {
    void *p = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    if (p) return p;

    void *lib = __atomic_load_n(&g_lib, __ATOMIC_ACQUIRE);
    if (!lib) {
        set_err("libcurl not loaded (call curlrt.Load or set CURLRT_LIB)");
        return NULL;
    }

    dlerror();
    p = dlsym(lib, name);
    if (!p) {
        if (!__atomic_load_n(slot, __ATOMIC_ACQUIRE)) set_dlerr(name);
        return __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    }

    void *expected = NULL;
    if (!__atomic_compare_exchange_n(slot, &expected, p, 0, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
        p = expected;
    }
    return p;
}

/* 可选符号：不存在不报致命错误，只返回 NULL（dlsym 不持锁）。 */
static void *curlrt_sym_opt(void **slot, const char *name, int *looked_up) {
    void *p = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    if (p) return p;
    if (__atomic_load_n(looked_up, __ATOMIC_ACQUIRE)) return NULL;

    void *lib = __atomic_load_n(&g_lib, __ATOMIC_ACQUIRE);
    if (!lib) return NULL;

    dlerror();
    p = dlsym(lib, name);

    if (p) {
        void *expected = NULL;
        if (!__atomic_compare_exchange_n(slot, &expected, p, 0, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
            p = expected;
        }
    }
    __atomic_store_n(looked_up, 1, __ATOMIC_RELEASE);
    return p;
}
static void *p_curl_global_init;
static void *p_curl_global_cleanup;
static void *p_curl_version;
static void *p_curl_version_info;
static void *p_curl_easy_strerror;
static void *p_curl_multi_strerror;
static void *p_curl_share_strerror;
static void *p_curl_free;

static void *p_curl_easy_init;
static void *p_curl_easy_cleanup;
static void *p_curl_easy_reset;
static void *p_curl_easy_duphandle;
static void *p_curl_easy_perform;
static void *p_curl_easy_pause;
static void *p_curl_easy_upkeep;
static void *p_curl_easy_send;
static void *p_curl_easy_recv;
static void *p_curl_easy_escape;
static void *p_curl_easy_unescape;
static void *p_curl_easy_setopt;
static void *p_curl_easy_getinfo;

static void *p_curl_slist_append;
static void *p_curl_slist_free_all;

static void *p_curl_mime_init;
static void *p_curl_mime_free;
static void *p_curl_mime_addpart;
static void *p_curl_mime_name;
static void *p_curl_mime_filename;
static void *p_curl_mime_type;
static void *p_curl_mime_encoder;
static void *p_curl_mime_data;
static void *p_curl_mime_filedata;
static void *p_curl_mime_headers;
static void *p_curl_mime_subparts;

static void *p_curl_multi_init;
static void *p_curl_multi_cleanup;
static void *p_curl_multi_add_handle;
static void *p_curl_multi_remove_handle;
static void *p_curl_multi_perform;
static void *p_curl_multi_wait;
static void *p_curl_multi_poll;
static void *p_curl_multi_timeout;
static void *p_curl_multi_wakeup;
static void *p_curl_multi_setopt;

static void *p_curl_share_init;
static void *p_curl_share_cleanup;
static void *p_curl_share_setopt;

static void *p_curl_url;
static void *p_curl_url_cleanup;
static void *p_curl_url_dup;
static void *p_curl_url_get;
static void *p_curl_url_set;
static void *p_curl_url_strerror;

static void *p_curl_easy_impersonate;
static int p_curl_easy_impersonate_looked_up;

#define SYM(slot, name) curlrt_sym((void**)&(slot), (name))
#define OPTSYM(slot, name, looked) curlrt_sym_opt((void**)&(slot), (name), (looked))

/* ---- global ---- */
CURLcode curlrt_global_init(long flags) {
    typedef CURLcode (*fn_t)(long);
    fn_t fn = (fn_t)SYM(p_curl_global_init, "curl_global_init");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(flags);
}

void curlrt_global_cleanup(void) {
    typedef void (*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_global_cleanup, "curl_global_cleanup");
    if (fn) fn();
}

void *curlrt_version_info(int age) {
    typedef void *(*fn_t)(int);
    fn_t fn = (fn_t)SYM(p_curl_version_info, "curl_version_info");
    if (!fn) return NULL;
    return fn(age);
}

const char *curlrt_version(void) {
    typedef char *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_version, "curl_version");
    if (!fn) return NULL;
    return fn();
}

const char *curlrt_easy_strerror(CURLcode code) {
    typedef const char *(*fn_t)(CURLcode);
    fn_t fn = (fn_t)SYM(p_curl_easy_strerror, "curl_easy_strerror");
    if (!fn) return NULL;
    return fn(code);
}

const char *curlrt_multi_strerror(CURLMcode code) {
    typedef const char *(*fn_t)(CURLMcode);
    fn_t fn = (fn_t)SYM(p_curl_multi_strerror, "curl_multi_strerror");
    if (!fn) return NULL;
    return fn(code);
}

const char *curlrt_share_strerror(CURLSHcode code) {
    typedef const char *(*fn_t)(CURLSHcode);
    fn_t fn = (fn_t)SYM(p_curl_share_strerror, "curl_share_strerror");
    if (!fn) return NULL;
    return fn(code);
}

void curlrt_free(void *p) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_free, "curl_free");
    if (fn) fn(p);
}

/* ---- easy ---- */
void *curlrt_easy_init(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_easy_init, "curl_easy_init");
    if (!fn) return NULL;
    return fn();
}

void curlrt_easy_cleanup(void *h) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_cleanup, "curl_easy_cleanup");
    if (fn) fn(h);
}

void curlrt_easy_reset(void *h) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_reset, "curl_easy_reset");
    if (fn) fn(h);
}

void *curlrt_easy_duphandle(void *h) {
    typedef void *(*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_duphandle, "curl_easy_duphandle");
    if (!fn) return NULL;
    return fn(h);
}

CURLcode curlrt_easy_perform(void *h) {
    typedef CURLcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_perform, "curl_easy_perform");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h);
}

CURLcode curlrt_easy_pause(void *h, int bitmask) {
    typedef CURLcode (*fn_t)(void *, int);
    fn_t fn = (fn_t)SYM(p_curl_easy_pause, "curl_easy_pause");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, bitmask);
}

CURLcode curlrt_easy_upkeep(void *h) {
    typedef CURLcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_upkeep, "curl_easy_upkeep");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h);
}

CURLcode curlrt_easy_send(void *h, const void *buf, size_t len, size_t *sent) {
    typedef CURLcode (*fn_t)(void *, const void *, size_t, size_t *);
    fn_t fn = (fn_t)SYM(p_curl_easy_send, "curl_easy_send");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, buf, len, sent);
}

CURLcode curlrt_easy_recv(void *h, void *buf, size_t len, size_t *n) {
    typedef CURLcode (*fn_t)(void *, void *, size_t, size_t *);
    fn_t fn = (fn_t)SYM(p_curl_easy_recv, "curl_easy_recv");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, buf, len, n);
}

char *curlrt_easy_escape(void *h, const char *str, int len) {
    typedef char *(*fn_t)(void *, const char *, int);
    fn_t fn = (fn_t)SYM(p_curl_easy_escape, "curl_easy_escape");
    if (!fn) return NULL;
    return fn(h, str, len);
}

char *curlrt_easy_unescape(void *h, const char *str, int inlen, int *outlen) {
    typedef char *(*fn_t)(void *, const char *, int, int *);
    fn_t fn = (fn_t)SYM(p_curl_easy_unescape, "curl_easy_unescape");
    if (!fn) return NULL;
    return fn(h, str, inlen, outlen);
}

/* ---- setopt/getinfo: varargs 通过固定类型 trampoline 调用 ---- */
CURLcode curlrt_easy_setopt_long(void *h, int opt, long v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode curlrt_easy_setopt_offt(void *h, int opt, curl_off_t v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode curlrt_easy_setopt_string(void *h, int opt, const char *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode curlrt_easy_setopt_ptr(void *h, int opt, void *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode curlrt_easy_setopt_slist(void *h, int opt, struct curl_slist *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode curlrt_easy_setopt_mime(void *h, int opt, curl_mime *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode curlrt_easy_setopt_writefunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_write_callback)goCurlrtWriteCallback);
}

CURLcode curlrt_easy_setopt_readfunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_read_callback)goCurlrtReadCallback);
}

CURLcode curlrt_easy_setopt_headerfunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_write_callback)goCurlrtHeaderCallback);
}

CURLcode curlrt_easy_setopt_xferinfofunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_xferinfo_callback)goCurlrtProgressCallback);
}

CURLcode curlrt_easy_setopt_handle(void *h, int opt, uintptr_t v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (void *)v);
}

CURLcode curlrt_easy_getinfo_long(void *h, int info, long *out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode curlrt_easy_getinfo_offt(void *h, int info, curl_off_t *out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode curlrt_easy_getinfo_double(void *h, int info, double *out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode curlrt_easy_getinfo_string(void *h, int info, char **out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode curlrt_easy_getinfo_slist(void *h, int info, struct curl_slist **out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode curlrt_easy_getinfo_ptr(void *h, int info, void **out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

/* ---- slist ---- */
struct curl_slist *curlrt_slist_append(struct curl_slist *list, const char *s) {
    typedef struct curl_slist *(*fn_t)(struct curl_slist *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_slist_append, "curl_slist_append");
    if (!fn) return NULL;
    return fn(list, s);
}

void curlrt_slist_free_all(struct curl_slist *list) {
    typedef void (*fn_t)(struct curl_slist *);
    fn_t fn = (fn_t)SYM(p_curl_slist_free_all, "curl_slist_free_all");
    if (fn) fn(list);
}

/* ---- mime ---- */
curl_mime *curlrt_mime_init(void *easy) {
    typedef curl_mime *(*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_mime_init, "curl_mime_init");
    if (!fn) return NULL;
    return fn(easy);
}

void curlrt_mime_free(curl_mime *mime) {
    typedef void (*fn_t)(curl_mime *);
    fn_t fn = (fn_t)SYM(p_curl_mime_free, "curl_mime_free");
    if (fn) fn(mime);
}

curl_mimepart *curlrt_mime_addpart(curl_mime *mime) {
    typedef curl_mimepart *(*fn_t)(curl_mime *);
    fn_t fn = (fn_t)SYM(p_curl_mime_addpart, "curl_mime_addpart");
    if (!fn) return NULL;
    return fn(mime);
}

CURLcode curlrt_mime_name(curl_mimepart *part, const char *name) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_name, "curl_mime_name");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, name);
}

CURLcode curlrt_mime_filename(curl_mimepart *part, const char *filename) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_filename, "curl_mime_filename");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, filename);
}

CURLcode curlrt_mime_type(curl_mimepart *part, const char *mimetype) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_type, "curl_mime_type");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, mimetype);
}

CURLcode curlrt_mime_encoder(curl_mimepart *part, const char *encoding) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_encoder, "curl_mime_encoder");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, encoding);
}

CURLcode curlrt_mime_data(curl_mimepart *part, const char *data, size_t datasize) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *, size_t);
    fn_t fn = (fn_t)SYM(p_curl_mime_data, "curl_mime_data");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, data, datasize);
}

CURLcode curlrt_mime_filedata(curl_mimepart *part, const char *filename) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_filedata, "curl_mime_filedata");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, filename);
}

CURLcode curlrt_mime_headers(curl_mimepart *part, struct curl_slist *headers, int take_ownership) {
    typedef CURLcode (*fn_t)(curl_mimepart *, struct curl_slist *, int);
    fn_t fn = (fn_t)SYM(p_curl_mime_headers, "curl_mime_headers");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, headers, take_ownership);
}

CURLcode curlrt_mime_subparts(curl_mimepart *part, curl_mime *subparts) {
    typedef CURLcode (*fn_t)(curl_mimepart *, curl_mime *);
    fn_t fn = (fn_t)SYM(p_curl_mime_subparts, "curl_mime_subparts");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, subparts);
}

/* ---- multi ---- */
void *curlrt_multi_init(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_multi_init, "curl_multi_init");
    if (!fn) return NULL;
    return fn();
}

CURLMcode curlrt_multi_cleanup(void *m) {
    typedef CURLMcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_cleanup, "curl_multi_cleanup");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m);
}

CURLMcode curlrt_multi_add_handle(void *m, void *easy) {
    typedef CURLMcode (*fn_t)(void *, void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_add_handle, "curl_multi_add_handle");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, easy);
}

CURLMcode curlrt_multi_remove_handle(void *m, void *easy) {
    typedef CURLMcode (*fn_t)(void *, void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_remove_handle, "curl_multi_remove_handle");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, easy);
}

CURLMcode curlrt_multi_perform(void *m, int *running) {
    typedef CURLMcode (*fn_t)(void *, int *);
    fn_t fn = (fn_t)SYM(p_curl_multi_perform, "curl_multi_perform");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, running);
}

CURLMcode curlrt_multi_wait(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds) {
    typedef CURLMcode (*fn_t)(void *, void *, unsigned int, int, int *);
    fn_t fn = (fn_t)SYM(p_curl_multi_wait, "curl_multi_wait");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, fds, nfds, timeout_ms, numfds);
}

CURLMcode curlrt_multi_poll(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds) {
    typedef CURLMcode (*fn_t)(void *, void *, unsigned int, int, int *);
    fn_t fn = (fn_t)SYM(p_curl_multi_poll, "curl_multi_poll");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, fds, nfds, timeout_ms, numfds);
}

CURLMcode curlrt_multi_timeout(void *m, long *timeout) {
    typedef CURLMcode (*fn_t)(void *, long *);
    fn_t fn = (fn_t)SYM(p_curl_multi_timeout, "curl_multi_timeout");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, timeout);
}

CURLMcode curlrt_multi_wakeup(void *m) {
    typedef CURLMcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_wakeup, "curl_multi_wakeup");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m);
}

CURLMcode curlrt_multi_setopt_long(void *m, int opt, long v) {
    typedef CURLMcode (*fn_t)(void *, CURLMoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_multi_setopt, "curl_multi_setopt");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, (CURLMoption)opt, v);
}

CURLMcode curlrt_multi_setopt_offt(void *m, int opt, curl_off_t v) {
    typedef CURLMcode (*fn_t)(void *, CURLMoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_multi_setopt, "curl_multi_setopt");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, (CURLMoption)opt, v);
}

CURLMcode curlrt_multi_setopt_ptr(void *m, int opt, void *v) {
    typedef CURLMcode (*fn_t)(void *, CURLMoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_multi_setopt, "curl_multi_setopt");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, (CURLMoption)opt, v);
}

/* ---- share ---- */
void *curlrt_share_init(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_share_init, "curl_share_init");
    if (!fn) return NULL;
    return fn();
}

CURLSHcode curlrt_share_cleanup(void *sh) {
    typedef CURLSHcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_share_cleanup, "curl_share_cleanup");
    if (!fn) return CURLSHE_INVALID;
    return fn(sh);
}

CURLSHcode curlrt_share_setopt_long(void *sh, int opt, long v) {
    typedef CURLSHcode (*fn_t)(void *, CURLSHoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_share_setopt, "curl_share_setopt");
    if (!fn) return CURLSHE_INVALID;
    return fn(sh, (CURLSHoption)opt, v);
}

CURLSHcode curlrt_share_setopt_ptr(void *sh, int opt, void *v) {
    typedef CURLSHcode (*fn_t)(void *, CURLSHoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_share_setopt, "curl_share_setopt");
    if (!fn) return CURLSHE_INVALID;
    return fn(sh, (CURLSHoption)opt, v);
}

/* ---- impersonate (optional) ---- */
int curlrt_easy_impersonate_available(void) {
    void *fn = OPTSYM(p_curl_easy_impersonate, "curl_easy_impersonate", &p_curl_easy_impersonate_looked_up);
    return fn != NULL;
}

CURLcode curlrt_easy_impersonate(void *h, const char *target, int default_headers) {
    typedef CURLcode (*fn_t)(void *, const char *, int);
    fn_t fn = (fn_t)OPTSYM(p_curl_easy_impersonate, "curl_easy_impersonate", &p_curl_easy_impersonate_looked_up);
    if (!fn) {
        set_err("symbol not found: curl_easy_impersonate (libcurl-impersonate required)");
        return CURLE_FAILED_INIT;
    }
    return fn(h, target, default_headers);
}

/* ---- url ---- */
void *curlrt_url(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_url, "curl_url");
    if (!fn) return NULL;
    return fn();
}

void curlrt_url_cleanup(void *h) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_url_cleanup, "curl_url_cleanup");
    if (fn) fn(h);
}

void *curlrt_url_dup(void *h) {
    typedef void *(*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_url_dup, "curl_url_dup");
    if (!fn) return NULL;
    return fn(h);
}

CURLUcode curlrt_url_get(void *h, int what, char **part, unsigned int flags) {
    typedef CURLUcode (*fn_t)(void *, CURLUPart, char **, unsigned int);
    fn_t fn = (fn_t)SYM(p_curl_url_get, "curl_url_get");
    if (!fn) return CURLUE_BAD_HANDLE;
    return fn(h, (CURLUPart)what, part, flags);
}

CURLUcode curlrt_url_set(void *h, int what, const char *part, unsigned int flags) {
    typedef CURLUcode (*fn_t)(void *, CURLUPart, const char *, unsigned int);
    fn_t fn = (fn_t)SYM(p_curl_url_set, "curl_url_set");
    if (!fn) return CURLUE_BAD_HANDLE;
    return fn(h, (CURLUPart)what, part, flags);
}

const char *curlrt_url_strerror(CURLUcode code) {
    typedef const char *(*fn_t)(CURLUcode);
    fn_t fn = (fn_t)SYM(p_curl_url_strerror, "curl_url_strerror");
    if (!fn) return NULL;
    return fn(code);
}
