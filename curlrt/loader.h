#ifndef CURLRT_LOADER_H
#define CURLRT_LOADER_H

#include <curl/curl.h>
#include <stdint.h>
#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

int curlrt_set_lib(const char *path);
int curlrt_try_load(const char *path);
int curlrt_loaded(void);
const char *curlrt_last_error(void);

/* global */
CURLcode curlrt_global_init(long flags);
void curlrt_global_cleanup(void);
const char *curlrt_version(void);
void *curlrt_version_info(int age);
const char *curlrt_easy_strerror(CURLcode code);
const char *curlrt_multi_strerror(CURLMcode code);
const char *curlrt_share_strerror(CURLSHcode code);
void curlrt_free(void *p);

/* easy */
void *curlrt_easy_init(void);
void curlrt_easy_cleanup(void *h);
void curlrt_easy_reset(void *h);
void *curlrt_easy_duphandle(void *h);
CURLcode curlrt_easy_perform(void *h);
CURLcode curlrt_easy_pause(void *h, int bitmask);
CURLcode curlrt_easy_upkeep(void *h);
CURLcode curlrt_easy_send(void *h, const void *buf, size_t len, size_t *sent);
CURLcode curlrt_easy_recv(void *h, void *buf, size_t len, size_t *n);
char *curlrt_easy_escape(void *h, const char *str, int len);
char *curlrt_easy_unescape(void *h, const char *str, int inlen, int *outlen);

/* easy setopt typed trampolines */
CURLcode curlrt_easy_setopt_long(void *h, int opt, long v);
CURLcode curlrt_easy_setopt_offt(void *h, int opt, curl_off_t v);
CURLcode curlrt_easy_setopt_string(void *h, int opt, const char *v);
CURLcode curlrt_easy_setopt_ptr(void *h, int opt, void *v);
CURLcode curlrt_easy_setopt_slist(void *h, int opt, struct curl_slist *v);
CURLcode curlrt_easy_setopt_mime(void *h, int opt, curl_mime *v);
CURLcode curlrt_easy_setopt_writefunction(void *h, int opt);
CURLcode curlrt_easy_setopt_readfunction(void *h, int opt);
CURLcode curlrt_easy_setopt_headerfunction(void *h, int opt);
CURLcode curlrt_easy_setopt_xferinfofunction(void *h, int opt);
CURLcode curlrt_easy_setopt_handle(void *h, int opt, uintptr_t v);

/* easy getinfo typed trampolines */
CURLcode curlrt_easy_getinfo_long(void *h, int info, long *out);
CURLcode curlrt_easy_getinfo_offt(void *h, int info, curl_off_t *out);
CURLcode curlrt_easy_getinfo_double(void *h, int info, double *out);
CURLcode curlrt_easy_getinfo_string(void *h, int info, char **out);
CURLcode curlrt_easy_getinfo_slist(void *h, int info, struct curl_slist **out);
CURLcode curlrt_easy_getinfo_ptr(void *h, int info, void **out);

/* slist */
struct curl_slist *curlrt_slist_append(struct curl_slist *list, const char *s);
void curlrt_slist_free_all(struct curl_slist *list);

/* mime */
curl_mime *curlrt_mime_init(void *easy);
void curlrt_mime_free(curl_mime *mime);
curl_mimepart *curlrt_mime_addpart(curl_mime *mime);
CURLcode curlrt_mime_name(curl_mimepart *part, const char *name);
CURLcode curlrt_mime_filename(curl_mimepart *part, const char *filename);
CURLcode curlrt_mime_type(curl_mimepart *part, const char *mimetype);
CURLcode curlrt_mime_encoder(curl_mimepart *part, const char *encoding);
CURLcode curlrt_mime_data(curl_mimepart *part, const char *data, size_t datasize);
CURLcode curlrt_mime_filedata(curl_mimepart *part, const char *filename);
CURLcode curlrt_mime_headers(curl_mimepart *part, struct curl_slist *headers, int take_ownership);
CURLcode curlrt_mime_subparts(curl_mimepart *part, curl_mime *subparts);

/* multi */
void *curlrt_multi_init(void);
CURLMcode curlrt_multi_cleanup(void *m);
CURLMcode curlrt_multi_add_handle(void *m, void *easy);
CURLMcode curlrt_multi_remove_handle(void *m, void *easy);
CURLMcode curlrt_multi_perform(void *m, int *running);
CURLMcode curlrt_multi_wait(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds);
CURLMcode curlrt_multi_poll(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds);
CURLMcode curlrt_multi_timeout(void *m, long *timeout);
CURLMcode curlrt_multi_wakeup(void *m);
CURLMcode curlrt_multi_setopt_long(void *m, int opt, long v);
CURLMcode curlrt_multi_setopt_offt(void *m, int opt, curl_off_t v);
CURLMcode curlrt_multi_setopt_ptr(void *m, int opt, void *v);

/* share */
void *curlrt_share_init(void);
CURLSHcode curlrt_share_cleanup(void *sh);
CURLSHcode curlrt_share_setopt_long(void *sh, int opt, long v);
CURLSHcode curlrt_share_setopt_ptr(void *sh, int opt, void *v);

/* url */
void *curlrt_url(void);
void curlrt_url_cleanup(void *h);
void *curlrt_url_dup(void *h);
CURLUcode curlrt_url_get(void *h, int what, char **part, unsigned int flags);
CURLUcode curlrt_url_set(void *h, int what, const char *part, unsigned int flags);
const char *curlrt_url_strerror(CURLUcode code);

/* easy impersonate (optional symbol) */
int curlrt_easy_impersonate_available(void);
CURLcode curlrt_easy_impersonate(void *h, const char *target, int default_headers);

#ifdef __cplusplus
}
#endif

#endif
