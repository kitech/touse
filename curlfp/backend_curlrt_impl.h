#ifndef CURLFP_BACKEND_CURLRT_IMPL_H
#define CURLFP_BACKEND_CURLRT_IMPL_H


#include <dlfcn.h>
#include <string.h>
#include <stdio.h>

/* Go 导出的回调（见 callbacks_export.go） */
extern size_t goCurlWriteCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlReadCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlHeaderCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern int goCurlProgressCallback(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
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

const char *rtfp_last_error(void) {
    return g_last_dl_error[0] ? g_last_dl_error : NULL;
}

int rtfp_loaded(void) {
    return g_lib != NULL;
}

/* dlopen/dlsym/dlerror 由动态链接器保证 MT-Safe，这里不加锁、不用原子扩展。 */
int rtfp_try_load(const char *path) {
    if (g_lib) return 0;
    dlerror();
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        set_dlerr(path);
        return -1;
    }
    g_lib = h;
    g_last_dl_error[0] = '\0';
    return 0;
}

/* 按需解析并缓存符号：命中直接返回；未命中只 dlsym 一次（不持锁）。
   可选符号未找到时缓存 RTFP_SYM_MISSING，避免重复 dlsym。 */
#define RTFP_SYM_MISSING ((void *)1)
static void *rtfp_sym(void **slot, const char *name, int optional) {
    void *p = *slot;
    if (p) return p == RTFP_SYM_MISSING ? NULL : p;
    if (!g_lib) {
        if (!optional) set_err("libcurl not loaded (call Load() or set CURLFP_LIB)");
        return NULL;
    }
    dlerror();
    p = dlsym(g_lib, name);
    if (!p && !optional) set_dlerr(name);
    *slot = p ? p : RTFP_SYM_MISSING;
    return p;
}
static void *p_curl_global_init = NULL;
static void *p_curl_global_cleanup = NULL;
static void *p_curl_version = NULL;
static void *p_curl_version_info = NULL;
static void *p_curl_easy_strerror = NULL;
static void *p_curl_multi_strerror = NULL;
static void *p_curl_share_strerror = NULL;
static void *p_curl_free = NULL;

static void *p_curl_easy_init = NULL;
static void *p_curl_easy_cleanup = NULL;
static void *p_curl_easy_reset = NULL;
static void *p_curl_easy_duphandle = NULL;
static void *p_curl_easy_perform = NULL;
static void *p_curl_easy_pause = NULL;
static void *p_curl_easy_upkeep = NULL;
static void *p_curl_easy_send = NULL;
static void *p_curl_easy_recv = NULL;
static void *p_curl_easy_escape = NULL;
static void *p_curl_easy_unescape = NULL;
static void *p_curl_easy_setopt = NULL;
static void *p_curl_easy_getinfo = NULL;

static void *p_curl_slist_append = NULL;
static void *p_curl_slist_free_all = NULL;

static void *p_curl_mime_init = NULL;
static void *p_curl_mime_free = NULL;
static void *p_curl_mime_addpart = NULL;
static void *p_curl_mime_name = NULL;
static void *p_curl_mime_filename = NULL;
static void *p_curl_mime_type = NULL;
static void *p_curl_mime_encoder = NULL;
static void *p_curl_mime_data = NULL;
static void *p_curl_mime_filedata = NULL;
static void *p_curl_mime_headers = NULL;
static void *p_curl_mime_subparts = NULL;

static void *p_curl_multi_init = NULL;
static void *p_curl_multi_cleanup = NULL;
static void *p_curl_multi_add_handle = NULL;
static void *p_curl_multi_remove_handle = NULL;
static void *p_curl_multi_perform = NULL;
static void *p_curl_multi_wait = NULL;
static void *p_curl_multi_poll = NULL;
static void *p_curl_multi_timeout = NULL;
static void *p_curl_multi_wakeup = NULL;
static void *p_curl_multi_setopt = NULL;

static void *p_curl_share_init = NULL;
static void *p_curl_share_cleanup = NULL;
static void *p_curl_share_setopt = NULL;

static void *p_curl_url = NULL;
static void *p_curl_url_cleanup = NULL;
static void *p_curl_url_dup = NULL;
static void *p_curl_url_get = NULL;
static void *p_curl_url_set = NULL;
static void *p_curl_url_strerror = NULL;

static void *p_curl_easy_impersonate = NULL;

#define SYM(slot, name) rtfp_sym((void**)&(slot), (name), 0)
#define OPTSYM(slot, name) rtfp_sym((void**)&(slot), (name), 1)

/* ---- global ---- */
CURLcode rtfp_global_init(long flags) {
    typedef CURLcode (*fn_t)(long);
    fn_t fn = (fn_t)SYM(p_curl_global_init, "curl_global_init");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(flags);
}

void rtfp_global_cleanup(void) {
    typedef void (*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_global_cleanup, "curl_global_cleanup");
    if (fn) fn();
}

curl_version_info_data *rtfp_version_info(CURLversion age) {
    typedef curl_version_info_data *(*fn_t)(CURLversion);
    fn_t fn = (fn_t)SYM(p_curl_version_info, "curl_version_info");
    if (!fn) return NULL;
    return fn(age);
}

const char *rtfp_version(void) {
    typedef char *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_version, "curl_version");
    if (!fn) return NULL;
    return fn();
}

const char *rtfp_easy_strerror(CURLcode code) {
    typedef const char *(*fn_t)(CURLcode);
    fn_t fn = (fn_t)SYM(p_curl_easy_strerror, "curl_easy_strerror");
    if (!fn) return NULL;
    return fn(code);
}

const char *rtfp_multi_strerror(CURLMcode code) {
    typedef const char *(*fn_t)(CURLMcode);
    fn_t fn = (fn_t)SYM(p_curl_multi_strerror, "curl_multi_strerror");
    if (!fn) return NULL;
    return fn(code);
}

const char *rtfp_share_strerror(CURLSHcode code) {
    typedef const char *(*fn_t)(CURLSHcode);
    fn_t fn = (fn_t)SYM(p_curl_share_strerror, "curl_share_strerror");
    if (!fn) return NULL;
    return fn(code);
}

void rtfp_free(void *p) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_free, "curl_free");
    if (fn) fn(p);
}

/* ---- easy ---- */
void *rtfp_easy_init(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_easy_init, "curl_easy_init");
    if (!fn) return NULL;
    return fn();
}

void rtfp_easy_cleanup(void *h) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_cleanup, "curl_easy_cleanup");
    if (fn) fn(h);
}

void rtfp_easy_reset(void *h) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_reset, "curl_easy_reset");
    if (fn) fn(h);
}

void *rtfp_easy_duphandle(void *h) {
    typedef void *(*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_duphandle, "curl_easy_duphandle");
    if (!fn) return NULL;
    return fn(h);
}

CURLcode rtfp_easy_perform(void *h) {
    typedef CURLcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_perform, "curl_easy_perform");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h);
}

CURLcode rtfp_easy_pause(void *h, int bitmask) {
    typedef CURLcode (*fn_t)(void *, int);
    fn_t fn = (fn_t)SYM(p_curl_easy_pause, "curl_easy_pause");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, bitmask);
}

CURLcode rtfp_easy_upkeep(void *h) {
    typedef CURLcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_easy_upkeep, "curl_easy_upkeep");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h);
}

CURLcode rtfp_easy_send(void *h, const void *buf, size_t len, size_t *sent) {
    typedef CURLcode (*fn_t)(void *, const void *, size_t, size_t *);
    fn_t fn = (fn_t)SYM(p_curl_easy_send, "curl_easy_send");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, buf, len, sent);
}

CURLcode rtfp_easy_recv(void *h, void *buf, size_t len, size_t *n) {
    typedef CURLcode (*fn_t)(void *, void *, size_t, size_t *);
    fn_t fn = (fn_t)SYM(p_curl_easy_recv, "curl_easy_recv");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, buf, len, n);
}

char *rtfp_easy_escape(void *h, const char *str, int len) {
    typedef char *(*fn_t)(void *, const char *, int);
    fn_t fn = (fn_t)SYM(p_curl_easy_escape, "curl_easy_escape");
    if (!fn) return NULL;
    return fn(h, str, len);
}

char *rtfp_easy_unescape(void *h, const char *str, int inlen, int *outlen) {
    typedef char *(*fn_t)(void *, const char *, int, int *);
    fn_t fn = (fn_t)SYM(p_curl_easy_unescape, "curl_easy_unescape");
    if (!fn) return NULL;
    return fn(h, str, inlen, outlen);
}

/* ---- setopt/getinfo: varargs 通过固定类型 trampoline 调用 ---- */
CURLcode rtfp_easy_setopt_long(void *h, int opt, long v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode rtfp_easy_setopt_offt(void *h, int opt, curl_off_t v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode rtfp_easy_setopt_string(void *h, int opt, const char *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode rtfp_easy_setopt_ptr(void *h, int opt, void *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode rtfp_easy_setopt_slist(void *h, int opt, struct curl_slist *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode rtfp_easy_setopt_mime(void *h, int opt, curl_mime *v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, v);
}

CURLcode rtfp_easy_setopt_writefunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_write_callback)goCurlWriteCallback);
}

CURLcode rtfp_easy_setopt_readfunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_read_callback)goCurlReadCallback);
}

CURLcode rtfp_easy_setopt_headerfunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_write_callback)goCurlHeaderCallback);
}

CURLcode rtfp_easy_setopt_xferinfofunction(void *h, int opt) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (curl_xferinfo_callback)goCurlProgressCallback);
}

CURLcode rtfp_easy_setopt_handle(void *h, int opt, uintptr_t v) {
    typedef CURLcode (*fn_t)(void *, CURLoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_setopt, "curl_easy_setopt");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLoption)opt, (void *)v);
}

CURLcode rtfp_easy_getinfo_long(void *h, int info, long *out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode rtfp_easy_getinfo_offt(void *h, int info, curl_off_t *out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode rtfp_easy_getinfo_double(void *h, int info, double *out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode rtfp_easy_getinfo_string(void *h, int info, char **out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode rtfp_easy_getinfo_slist(void *h, int info, struct curl_slist **out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

CURLcode rtfp_easy_getinfo_ptr(void *h, int info, void **out) {
    typedef CURLcode (*fn_t)(void *, CURLINFO, ...);
    fn_t fn = (fn_t)SYM(p_curl_easy_getinfo, "curl_easy_getinfo");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(h, (CURLINFO)info, out);
}

/* ---- slist ---- */
struct curl_slist *rtfp_slist_append(struct curl_slist *list, const char *s) {
    typedef struct curl_slist *(*fn_t)(struct curl_slist *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_slist_append, "curl_slist_append");
    if (!fn) return NULL;
    return fn(list, s);
}

void rtfp_slist_free_all(struct curl_slist *list) {
    typedef void (*fn_t)(struct curl_slist *);
    fn_t fn = (fn_t)SYM(p_curl_slist_free_all, "curl_slist_free_all");
    if (fn) fn(list);
}

/* ---- mime ---- */
curl_mime *rtfp_mime_init(void *easy) {
    typedef curl_mime *(*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_mime_init, "curl_mime_init");
    if (!fn) return NULL;
    return fn(easy);
}

void rtfp_mime_free(curl_mime *mime) {
    typedef void (*fn_t)(curl_mime *);
    fn_t fn = (fn_t)SYM(p_curl_mime_free, "curl_mime_free");
    if (fn) fn(mime);
}

curl_mimepart *rtfp_mime_addpart(curl_mime *mime) {
    typedef curl_mimepart *(*fn_t)(curl_mime *);
    fn_t fn = (fn_t)SYM(p_curl_mime_addpart, "curl_mime_addpart");
    if (!fn) return NULL;
    return fn(mime);
}

CURLcode rtfp_mime_name(curl_mimepart *part, const char *name) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_name, "curl_mime_name");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, name);
}

CURLcode rtfp_mime_filename(curl_mimepart *part, const char *filename) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_filename, "curl_mime_filename");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, filename);
}

CURLcode rtfp_mime_type(curl_mimepart *part, const char *mimetype) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_type, "curl_mime_type");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, mimetype);
}

CURLcode rtfp_mime_encoder(curl_mimepart *part, const char *encoding) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_encoder, "curl_mime_encoder");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, encoding);
}

CURLcode rtfp_mime_data(curl_mimepart *part, const char *data, size_t datasize) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *, size_t);
    fn_t fn = (fn_t)SYM(p_curl_mime_data, "curl_mime_data");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, data, datasize);
}

CURLcode rtfp_mime_filedata(curl_mimepart *part, const char *filename) {
    typedef CURLcode (*fn_t)(curl_mimepart *, const char *);
    fn_t fn = (fn_t)SYM(p_curl_mime_filedata, "curl_mime_filedata");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, filename);
}

CURLcode rtfp_mime_headers(curl_mimepart *part, struct curl_slist *headers, int take_ownership) {
    typedef CURLcode (*fn_t)(curl_mimepart *, struct curl_slist *, int);
    fn_t fn = (fn_t)SYM(p_curl_mime_headers, "curl_mime_headers");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, headers, take_ownership);
}

CURLcode rtfp_mime_subparts(curl_mimepart *part, curl_mime *subparts) {
    typedef CURLcode (*fn_t)(curl_mimepart *, curl_mime *);
    fn_t fn = (fn_t)SYM(p_curl_mime_subparts, "curl_mime_subparts");
    if (!fn) return CURLE_FAILED_INIT;
    return fn(part, subparts);
}

/* ---- multi ---- */
void *rtfp_multi_init(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_multi_init, "curl_multi_init");
    if (!fn) return NULL;
    return fn();
}

CURLMcode rtfp_multi_cleanup(void *m) {
    typedef CURLMcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_cleanup, "curl_multi_cleanup");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m);
}

CURLMcode rtfp_multi_add_handle(void *m, void *easy) {
    typedef CURLMcode (*fn_t)(void *, void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_add_handle, "curl_multi_add_handle");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, easy);
}

CURLMcode rtfp_multi_remove_handle(void *m, void *easy) {
    typedef CURLMcode (*fn_t)(void *, void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_remove_handle, "curl_multi_remove_handle");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, easy);
}

CURLMcode rtfp_multi_perform(void *m, int *running) {
    typedef CURLMcode (*fn_t)(void *, int *);
    fn_t fn = (fn_t)SYM(p_curl_multi_perform, "curl_multi_perform");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, running);
}

CURLMcode rtfp_multi_wait(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds) {
    typedef CURLMcode (*fn_t)(void *, void *, unsigned int, int, int *);
    fn_t fn = (fn_t)SYM(p_curl_multi_wait, "curl_multi_wait");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, fds, nfds, timeout_ms, numfds);
}

CURLMcode rtfp_multi_poll(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds) {
    typedef CURLMcode (*fn_t)(void *, void *, unsigned int, int, int *);
    fn_t fn = (fn_t)SYM(p_curl_multi_poll, "curl_multi_poll");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, fds, nfds, timeout_ms, numfds);
}

CURLMcode rtfp_multi_timeout(void *m, long *timeout) {
    typedef CURLMcode (*fn_t)(void *, long *);
    fn_t fn = (fn_t)SYM(p_curl_multi_timeout, "curl_multi_timeout");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, timeout);
}

CURLMcode rtfp_multi_wakeup(void *m) {
    typedef CURLMcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_multi_wakeup, "curl_multi_wakeup");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m);
}

CURLMcode rtfp_multi_setopt_long(void *m, int opt, long v) {
    typedef CURLMcode (*fn_t)(void *, CURLMoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_multi_setopt, "curl_multi_setopt");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, (CURLMoption)opt, v);
}

CURLMcode rtfp_multi_setopt_offt(void *m, int opt, curl_off_t v) {
    typedef CURLMcode (*fn_t)(void *, CURLMoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_multi_setopt, "curl_multi_setopt");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, (CURLMoption)opt, v);
}

CURLMcode rtfp_multi_setopt_ptr(void *m, int opt, void *v) {
    typedef CURLMcode (*fn_t)(void *, CURLMoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_multi_setopt, "curl_multi_setopt");
    if (!fn) return CURLM_BAD_HANDLE;
    return fn(m, (CURLMoption)opt, v);
}

/* ---- share ---- */
void *rtfp_share_init(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_share_init, "curl_share_init");
    if (!fn) return NULL;
    return fn();
}

CURLSHcode rtfp_share_cleanup(void *sh) {
    typedef CURLSHcode (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_share_cleanup, "curl_share_cleanup");
    if (!fn) return CURLSHE_INVALID;
    return fn(sh);
}

CURLSHcode rtfp_share_setopt_long(void *sh, int opt, long v) {
    typedef CURLSHcode (*fn_t)(void *, CURLSHoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_share_setopt, "curl_share_setopt");
    if (!fn) return CURLSHE_INVALID;
    return fn(sh, (CURLSHoption)opt, v);
}

CURLSHcode rtfp_share_setopt_ptr(void *sh, int opt, void *v) {
    typedef CURLSHcode (*fn_t)(void *, CURLSHoption, ...);
    fn_t fn = (fn_t)SYM(p_curl_share_setopt, "curl_share_setopt");
    if (!fn) return CURLSHE_INVALID;
    return fn(sh, (CURLSHoption)opt, v);
}

/* ---- impersonate (optional) ---- */
int rtfp_easy_impersonate_available(void) {
    void *fn = OPTSYM(p_curl_easy_impersonate, "curl_easy_impersonate");
    return fn != NULL;
}

CURLcode rtfp_easy_impersonate(void *h, const char *target, int default_headers) {
    typedef CURLcode (*fn_t)(void *, const char *, int);
    fn_t fn = (fn_t)OPTSYM(p_curl_easy_impersonate, "curl_easy_impersonate");
    if (!fn) {
        set_err("symbol not found: curl_easy_impersonate (libcurl-impersonate required)");
        return CURLE_FAILED_INIT;
    }
    return fn(h, target, default_headers);
}

/* ---- url ---- */
void *rtfp_url(void) {
    typedef void *(*fn_t)(void);
    fn_t fn = (fn_t)SYM(p_curl_url, "curl_url");
    if (!fn) return NULL;
    return fn();
}

void rtfp_url_cleanup(void *h) {
    typedef void (*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_url_cleanup, "curl_url_cleanup");
    if (fn) fn(h);
}

void *rtfp_url_dup(void *h) {
    typedef void *(*fn_t)(void *);
    fn_t fn = (fn_t)SYM(p_curl_url_dup, "curl_url_dup");
    if (!fn) return NULL;
    return fn(h);
}

CURLUcode rtfp_url_get(void *h, int what, char **part, unsigned int flags) {
    typedef CURLUcode (*fn_t)(void *, CURLUPart, char **, unsigned int);
    fn_t fn = (fn_t)SYM(p_curl_url_get, "curl_url_get");
    if (!fn) return CURLUE_BAD_HANDLE;
    return fn(h, (CURLUPart)what, part, flags);
}

CURLUcode rtfp_url_set(void *h, int what, const char *part, unsigned int flags) {
    typedef CURLUcode (*fn_t)(void *, CURLUPart, const char *, unsigned int);
    fn_t fn = (fn_t)SYM(p_curl_url_set, "curl_url_set");
    if (!fn) return CURLUE_BAD_HANDLE;
    return fn(h, (CURLUPart)what, part, flags);
}

const char *rtfp_url_strerror(CURLUcode code) {
    typedef const char *(*fn_t)(CURLUcode);
    fn_t fn = (fn_t)SYM(p_curl_url_strerror, "curl_url_strerror");
    if (!fn) return NULL;
    return fn(code);
}

#endif
