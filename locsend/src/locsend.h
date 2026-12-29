#ifndef LOCSEND_CAPI_H
#define LOCSEND_CAPI_H
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
const char* locsend_last_error(void);
void locsend_string_free(void* p);
const char* locsend_version(void);
const char* locsend_protocol_version(void);
int locsend_default_port(void);
const char* locsend_multicast_group(void);
int64_t locsend_now_ms(void);
const char* locsend_random_hex(size_t nbytes);
const char* locsend_sha256_hex_bytes(const char* data, size_t len);
const char* locsend_sha256_hex_file(const char* path);
const char* locsend_sanitize_filename(const char* name);
const char* locsend_unique_path(const char* path);
bool locsend_file_exists(const char* path);
void locsend_mkdir_p(const char* path);
bool locsend_rename_path(const char* old_path, const char* new_path);
void locsend_remove_path(const char* path);
const char* locsend_encode_query_value(const char* s);
const char* locsend_decode_query_value(const char* s);
const char* locsend_cert_fingerprint_sha256(const char* cert_path);
const char* locsend_ensure_self_signed_cert(const char* cert_path, const char* key_path, const char* cn);
const char* locsend_make_device_info_json(const char* alias_name, const char* device_model, const char* device_type, const char* fingerprint, int port, const char* protocol, bool download);
const char* locsend_parse_device_info_field(const char* json, const char* field);
const char* locsend_make_base_url(const char* protocol, const char* host, int port);
const char* locsend_client_info_json(const char* base_url);
int locsend_client_register(const char* base_url, const char* alias_name, const char* device_model, const char* device_type, const char* fingerprint, int port, const char* protocol, bool download);
const char* locsend_client_prepare_upload_json(const char* base_url, const char* alias_name, const char* fingerprint, const char* file_path, const char* pin);
int locsend_client_upload_file(const char* base_url, const char* session_id, const char* file_id, const char* token, const char* file_path);
int locsend_client_cancel(const char* base_url, const char* session_id);
int locsend_send_file(const char* host, int port, const char* file_path, const char* alias_name, const char* pin, bool https);
int locsend_client_send_text(const char* base_url, const char* alias_name, const char* fingerprint, const char* text, const char* pin);
const char* locsend_client_probe_protocol(const char* host, int port);
const char* locsend_client_prepare_download_json(const char* base_url, const char* session_id);
char* locsend_client_download_file(const char* base_url, const char* session_id, const char* file_id, size_t* out_len);
void* locsend_server_new(const char* alias_name, const char* device_model, const char* save_dir, int port, bool https, bool auto_accept, const char* pin, const char* cert_file, const char* key_file);
int locsend_server_prepare(void* handle);
int locsend_server_listen(void* handle);
int locsend_server_accept_once(void* handle);
void locsend_server_close(void* handle);
void locsend_server_free(void* handle);
const char* locsend_server_fingerprint(void* handle);
int locsend_server_port(void* handle);
const char* locsend_server_alias(void* handle);
const char* locsend_server_protocol(void* handle);
const char* locsend_server_save_dir(void* handle);
const char* locsend_server_info_json(void* handle);
void* locsend_discovery_new(void* server_handle);
int locsend_discovery_start(void* handle);
int locsend_discovery_announce(void* handle, bool announce);
void locsend_discovery_poll_once(void* handle, int64_t timeout_ms);
int locsend_discovery_respond(void* handle, const char* ip, uint16_t port);
int locsend_discovery_peer_count(void* handle);
const char* locsend_discovery_peers_json(void* handle);
void locsend_discovery_close(void* handle);
void locsend_discovery_free(void* handle);
const char* locsend_lib_version(void);
const char* locsend_default_config_json(void);
const char* locsend_device_type_name(int type_code);
int locsend_device_type_parse(const char* name);
const char* locsend_protocol_name(bool https);
const char* locsend_bytes_to_hex(const char* data, size_t len);
const char* locsend_read_file_bytes(const char* path, size_t* out_len);
int locsend_write_file_bytes(const char* path, const char* data, size_t len);
void* locsend_json_parse(const char* body);
void locsend_json_free(void* handle);
const char* locsend_obj_get_string(void* obj, const char* key);
int64_t locsend_obj_get_long(void* obj, const char* key, int64_t def);
bool locsend_obj_get_bool(void* obj, const char* key, bool def);
void* locsend_obj_get_object(void* obj, const char* key);
const char* locsend_json_stringify(void* obj);
const char* locsend_generate_self_signed_cert(const char* cert_path, const char* key_path, const char* cn);
void* locsend_ssl_ctx_new(const char* cert_path, const char* key_path);
void locsend_ssl_ctx_free(void* handle);
const char* locsend_json_escape(const char* s);
const char* locsend_make_error_body(const char* message);
const char* locsend_make_multicast_body(const char* alias_name, const char* device_model, const char* device_type, const char* fingerprint, int port, const char* protocol, bool announce);
const char* locsend_parse_multicast_message(const char* body);
const char* locsend_make_prepare_upload_body(const char* alias_name, const char* fingerprint, const char* file_id, const char* file_name, uint64_t file_size, const char* file_type, const char* sha256);
const char* locsend_make_prepare_upload_response(const char* session_id, const char* tokens_json);
const char* locsend_make_device_info_json_from_object(const char* body);
int locsend_http_request(const char* method, const char* url, const char* content_type, const char* body, size_t body_len, const char* pin_code, bool has_pin, int64_t timeout_ms, char** out_body, size_t* out_len);
int locsend_server_set_accept_callback(void* handle, void* cb, void* user_data);
void locsend_discovery_run_loop(void* handle);
const char* locsend_parse_http_request_json(const char* data, size_t len);
const char* locsend_parse_query_json(const char* target);
const char* locsend_status_reason(uint16_t status);
const char* locsend_build_http_response(uint16_t status, const char* content_type, const char* body, size_t body_len, size_t* out_len);
int64_t locsend_parse_content_length(const char* headers);
int64_t locsend_find_header_end(const char* data, size_t len);
uint32_t locsend_ipv4_u32_be(const char* ip);
uint32_t locsend_htonl_u32(uint32_t x);
uint16_t locsend_htons_u16(uint16_t x);
void* locsend_udp_bind(const char* host, uint16_t port);
void locsend_udp_free(void* handle);
int locsend_udp_join_multicast(void* handle, const char* group_ip, const char* iface_ip);
int locsend_udp_set_multicast_ttl(void* handle, int ttl);
int locsend_udp_set_multicast_loop(void* handle, bool enabled);
int locsend_udp_send_to(void* handle, const char* ip, uint16_t port, const char* data, size_t len);
int64_t locsend_udp_recv_from(void* handle, char* buf, size_t cap, char* out_ip, size_t ip_cap, uint16_t* out_port);
#ifdef __cplusplus
}
#endif
#endif
