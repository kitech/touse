#ifndef CURLFP_BACKEND_API_H
#define CURLFP_BACKEND_API_H

#include <curl/curl.h>
#include <stdlib.h>
#include <stdint.h>

// hotfix old libcurl
#ifndef CURLU_ALLOW_SPACE
#define CURLU_ALLOW_SPACE (1<<11)
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* 由 Go 导出的回调 */
extern size_t goCurlWriteCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlReadCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlHeaderCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern int goCurlProgressCallback(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
    curl_off_t ultotal, curl_off_t ulnow);

/* 公共后端接口（linked / curlrt 两种实现） */
CURLcode rtfp_global_init(long flags);
void rtfp_global_cleanup(void);
const char *rtfp_version(void);
curl_version_info_data *rtfp_version_info(CURLversion age);
const char *rtfp_easy_strerror(CURLcode code);
const char *rtfp_multi_strerror(CURLMcode code);
const char *rtfp_share_strerror(CURLSHcode code);
void rtfp_free(void *p);

void *rtfp_easy_init(void);
void rtfp_easy_cleanup(void *h);
void rtfp_easy_reset(void *h);
void *rtfp_easy_duphandle(void *h);
CURLcode rtfp_easy_perform(void *h);
CURLcode rtfp_easy_pause(void *h, int bitmask);
CURLcode rtfp_easy_upkeep(void *h);
CURLcode rtfp_easy_send(void *h, const void *buf, size_t len, size_t *sent);
CURLcode rtfp_easy_recv(void *h, void *buf, size_t len, size_t *n);
char *rtfp_easy_escape(void *h, const char *str, int len);
char *rtfp_easy_unescape(void *h, const char *str, int inlen, int *outlen);

CURLcode rtfp_easy_setopt_long(void *h, int opt, long v);
CURLcode rtfp_easy_setopt_offt(void *h, int opt, curl_off_t v);
CURLcode rtfp_easy_setopt_string(void *h, int opt, const char *v);
CURLcode rtfp_easy_setopt_ptr(void *h, int opt, void *v);
CURLcode rtfp_easy_setopt_slist(void *h, int opt, struct curl_slist *v);
CURLcode rtfp_easy_setopt_mime(void *h, int opt, curl_mime *v);
CURLcode rtfp_easy_setopt_writefunction(void *h, int opt);
CURLcode rtfp_easy_setopt_readfunction(void *h, int opt);
CURLcode rtfp_easy_setopt_headerfunction(void *h, int opt);
CURLcode rtfp_easy_setopt_xferinfofunction(void *h, int opt);
CURLcode rtfp_easy_setopt_handle(void *h, int opt, uintptr_t v);

CURLcode rtfp_easy_getinfo_long(void *h, int info, long *out);
CURLcode rtfp_easy_getinfo_offt(void *h, int info, curl_off_t *out);
CURLcode rtfp_easy_getinfo_double(void *h, int info, double *out);
CURLcode rtfp_easy_getinfo_string(void *h, int info, char **out);
CURLcode rtfp_easy_getinfo_slist(void *h, int info, struct curl_slist **out);
CURLcode rtfp_easy_getinfo_ptr(void *h, int info, void **out);

struct curl_slist *rtfp_slist_append(struct curl_slist *list, const char *s);
void rtfp_slist_free_all(struct curl_slist *list);

curl_mime *rtfp_mime_init(void *easy);
void rtfp_mime_free(curl_mime *mime);
curl_mimepart *rtfp_mime_addpart(curl_mime *mime);
CURLcode rtfp_mime_name(curl_mimepart *part, const char *name);
CURLcode rtfp_mime_filename(curl_mimepart *part, const char *filename);
CURLcode rtfp_mime_type(curl_mimepart *part, const char *mimetype);
CURLcode rtfp_mime_encoder(curl_mimepart *part, const char *encoding);
CURLcode rtfp_mime_data(curl_mimepart *part, const char *data, size_t datasize);
CURLcode rtfp_mime_filedata(curl_mimepart *part, const char *filename);
CURLcode rtfp_mime_headers(curl_mimepart *part, struct curl_slist *headers, int take_ownership);
CURLcode rtfp_mime_subparts(curl_mimepart *part, curl_mime *subparts);

void *rtfp_multi_init(void);
CURLMcode rtfp_multi_cleanup(void *m);
CURLMcode rtfp_multi_add_handle(void *m, void *easy);
CURLMcode rtfp_multi_remove_handle(void *m, void *easy);
CURLMcode rtfp_multi_perform(void *m, int *running);
CURLMcode rtfp_multi_wait(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds);
CURLMcode rtfp_multi_poll(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds);
CURLMcode rtfp_multi_timeout(void *m, long *timeout);
CURLMcode rtfp_multi_wakeup(void *m);
CURLMcode rtfp_multi_setopt_long(void *m, int opt, long v);
CURLMcode rtfp_multi_setopt_offt(void *m, int opt, curl_off_t v);
CURLMcode rtfp_multi_setopt_ptr(void *m, int opt, void *v);

void *rtfp_share_init(void);
CURLSHcode rtfp_share_cleanup(void *sh);
CURLSHcode rtfp_share_setopt_long(void *sh, int opt, long v);
CURLSHcode rtfp_share_setopt_ptr(void *sh, int opt, void *v);

void *rtfp_url(void);
void rtfp_url_cleanup(void *h);
void *rtfp_url_dup(void *h);
CURLUcode rtfp_url_get(void *h, int what, char **part, unsigned int flags);
CURLUcode rtfp_url_set(void *h, int what, const char *part, unsigned int flags);
const char *rtfp_url_strerror(CURLUcode code);

/* loader control (curlrt backend uses; linked backend no-op) */
int rtfp_loaded(void);
int rtfp_try_load(const char *path);
const char *rtfp_last_error(void);

/* 可选 */
CURLcode rtfp_easy_impersonate(void *h, const char *target, int default_headers);

#ifdef __cplusplus
}
#endif

#endif
