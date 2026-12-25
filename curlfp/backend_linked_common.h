/* linked backend common impl */
CURLcode rtfp_global_init(long flags) { return curl_global_init(flags); }
void rtfp_global_cleanup(void) { curl_global_cleanup(); }
const char *rtfp_version(void) { return curl_version(); }
curl_version_info_data *rtfp_version_info(CURLversion age) { return curl_version_info(age); }
const char *rtfp_easy_strerror(CURLcode code) { return curl_easy_strerror(code); }
const char *rtfp_multi_strerror(CURLMcode code) { return curl_multi_strerror(code); }
const char *rtfp_share_strerror(CURLSHcode code) { return curl_share_strerror(code); }
void rtfp_free(void *p) { curl_free(p); }

void *rtfp_easy_init(void) { return curl_easy_init(); }
void rtfp_easy_cleanup(void *h) { curl_easy_cleanup((CURL*)h); }
void rtfp_easy_reset(void *h) { curl_easy_reset((CURL*)h); }
void *rtfp_easy_duphandle(void *h) { return curl_easy_duphandle((CURL*)h); }
CURLcode rtfp_easy_perform(void *h) { return curl_easy_perform((CURL*)h); }
CURLcode rtfp_easy_pause(void *h, int bitmask) { return curl_easy_pause((CURL*)h, bitmask); }
CURLcode rtfp_easy_upkeep(void *h) { return curl_easy_upkeep((CURL*)h); }
CURLcode rtfp_easy_send(void *h, const void *buf, size_t len, size_t *sent) { return curl_easy_send((CURL*)h, buf, len, sent); }
CURLcode rtfp_easy_recv(void *h, void *buf, size_t len, size_t *n) { return curl_easy_recv((CURL*)h, buf, len, n); }
char *rtfp_easy_escape(void *h, const char *str, int len) { return curl_easy_escape((CURL*)h, str, len); }
char *rtfp_easy_unescape(void *h, const char *str, int inlen, int *outlen) { return curl_easy_unescape((CURL*)h, str, inlen, outlen); }

CURLcode rtfp_easy_setopt_long(void *h, int opt, long v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, v); }
CURLcode rtfp_easy_setopt_offt(void *h, int opt, curl_off_t v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, v); }
CURLcode rtfp_easy_setopt_string(void *h, int opt, const char *v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, v); }
CURLcode rtfp_easy_setopt_ptr(void *h, int opt, void *v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, v); }
CURLcode rtfp_easy_setopt_slist(void *h, int opt, struct curl_slist *v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, v); }
CURLcode rtfp_easy_setopt_mime(void *h, int opt, curl_mime *v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, v); }
CURLcode rtfp_easy_setopt_writefunction(void *h, int opt) { (void)opt; return curl_easy_setopt((CURL*)h, (CURLoption)opt, (curl_write_callback)goCurlWriteCallback); }
CURLcode rtfp_easy_setopt_readfunction(void *h, int opt) { (void)opt; return curl_easy_setopt((CURL*)h, (CURLoption)opt, (curl_read_callback)goCurlReadCallback); }
CURLcode rtfp_easy_setopt_headerfunction(void *h, int opt) { (void)opt; return curl_easy_setopt((CURL*)h, (CURLoption)opt, (curl_write_callback)goCurlHeaderCallback); }
CURLcode rtfp_easy_setopt_xferinfofunction(void *h, int opt) { (void)opt; return curl_easy_setopt((CURL*)h, (CURLoption)opt, (curl_xferinfo_callback)goCurlProgressCallback); }
CURLcode rtfp_easy_setopt_handle(void *h, int opt, uintptr_t v) { return curl_easy_setopt((CURL*)h, (CURLoption)opt, (void*)v); }

CURLcode rtfp_easy_getinfo_long(void *h, int info, long *out) { return curl_easy_getinfo((CURL*)h, (CURLINFO)info, out); }
CURLcode rtfp_easy_getinfo_offt(void *h, int info, curl_off_t *out) { return curl_easy_getinfo((CURL*)h, (CURLINFO)info, out); }
CURLcode rtfp_easy_getinfo_double(void *h, int info, double *out) { return curl_easy_getinfo((CURL*)h, (CURLINFO)info, out); }
CURLcode rtfp_easy_getinfo_string(void *h, int info, char **out) { return curl_easy_getinfo((CURL*)h, (CURLINFO)info, out); }
CURLcode rtfp_easy_getinfo_slist(void *h, int info, struct curl_slist **out) { return curl_easy_getinfo((CURL*)h, (CURLINFO)info, out); }
CURLcode rtfp_easy_getinfo_ptr(void *h, int info, void **out) { return curl_easy_getinfo((CURL*)h, (CURLINFO)info, out); }

struct curl_slist *rtfp_slist_append(struct curl_slist *list, const char *s) { return curl_slist_append(list, s); }
void rtfp_slist_free_all(struct curl_slist *list) { curl_slist_free_all(list); }

curl_mime *rtfp_mime_init(void *easy) { return curl_mime_init((CURL*)easy); }
void rtfp_mime_free(curl_mime *mime) { curl_mime_free(mime); }
curl_mimepart *rtfp_mime_addpart(curl_mime *mime) { return curl_mime_addpart(mime); }
CURLcode rtfp_mime_name(curl_mimepart *part, const char *name) { return curl_mime_name(part, name); }
CURLcode rtfp_mime_filename(curl_mimepart *part, const char *filename) { return curl_mime_filename(part, filename); }
CURLcode rtfp_mime_type(curl_mimepart *part, const char *mimetype) { return curl_mime_type(part, mimetype); }
CURLcode rtfp_mime_encoder(curl_mimepart *part, const char *encoding) { return curl_mime_encoder(part, encoding); }
CURLcode rtfp_mime_data(curl_mimepart *part, const char *data, size_t datasize) { return curl_mime_data(part, data, datasize); }
CURLcode rtfp_mime_filedata(curl_mimepart *part, const char *filename) { return curl_mime_filedata(part, filename); }
CURLcode rtfp_mime_headers(curl_mimepart *part, struct curl_slist *headers, int take_ownership) { return curl_mime_headers(part, headers, take_ownership); }
CURLcode rtfp_mime_subparts(curl_mimepart *part, curl_mime *subparts) { return curl_mime_subparts(part, subparts); }

void *rtfp_multi_init(void) { return curl_multi_init(); }
CURLMcode rtfp_multi_cleanup(void *m) { return curl_multi_cleanup((CURLM*)m); }
CURLMcode rtfp_multi_add_handle(void *m, void *easy) { return curl_multi_add_handle((CURLM*)m, (CURL*)easy); }
CURLMcode rtfp_multi_remove_handle(void *m, void *easy) { return curl_multi_remove_handle((CURLM*)m, (CURL*)easy); }
CURLMcode rtfp_multi_perform(void *m, int *running) { return curl_multi_perform((CURLM*)m, running); }
CURLMcode rtfp_multi_wait(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds) { return curl_multi_wait((CURLM*)m, (struct curl_waitfd*)fds, nfds, timeout_ms, numfds); }
CURLMcode rtfp_multi_poll(void *m, void *fds, unsigned int nfds, int timeout_ms, int *numfds) { return curl_multi_poll((CURLM*)m, (struct curl_waitfd*)fds, nfds, timeout_ms, numfds); }
CURLMcode rtfp_multi_timeout(void *m, long *timeout) { return curl_multi_timeout((CURLM*)m, timeout); }
CURLMcode rtfp_multi_wakeup(void *m) { return curl_multi_wakeup((CURLM*)m); }
CURLMcode rtfp_multi_setopt_long(void *m, int opt, long v) { return curl_multi_setopt((CURLM*)m, (CURLMoption)opt, v); }
CURLMcode rtfp_multi_setopt_offt(void *m, int opt, curl_off_t v) { return curl_multi_setopt((CURLM*)m, (CURLMoption)opt, v); }
CURLMcode rtfp_multi_setopt_ptr(void *m, int opt, void *v) { return curl_multi_setopt((CURLM*)m, (CURLMoption)opt, v); }

void *rtfp_share_init(void) { return curl_share_init(); }
CURLSHcode rtfp_share_cleanup(void *sh) { return curl_share_cleanup((CURLSH*)sh); }
CURLSHcode rtfp_share_setopt_long(void *sh, int opt, long v) { return curl_share_setopt((CURLSH*)sh, (CURLSHoption)opt, v); }
CURLSHcode rtfp_share_setopt_ptr(void *sh, int opt, void *v) { return curl_share_setopt((CURLSH*)sh, (CURLSHoption)opt, v); }

void *rtfp_url(void) { return curl_url(); }
void rtfp_url_cleanup(void *h) { curl_url_cleanup((CURLU*)h); }
void *rtfp_url_dup(void *h) { return curl_url_dup((CURLU*)h); }
CURLUcode rtfp_url_get(void *h, int what, char **part, unsigned int flags) { return curl_url_get((CURLU*)h, (CURLUPart)what, part, flags); }
CURLUcode rtfp_url_set(void *h, int what, const char *part, unsigned int flags) { return curl_url_set((CURLU*)h, (CURLUPart)what, part, flags); }
const char *rtfp_url_strerror(CURLUcode code) { return curl_url_strerror(code); }

int rtfp_loaded(void) { return 1; }
int rtfp_try_load(const char *path) { (void)path; return 0; }
const char *rtfp_last_error(void) { return NULL; }
