module locsend;
import libc;

import std::core::mem;
import std::core::mem::alloc;
import std::hash::sha256;
import std::io;
import std::math::random;
import std::time;

// Minimal OpenSSL FFI declarations (pure C3, no C wrapper sources).
alias OssInt = CInt;
alias OssLong = CLong;
alias OsslEvpPkey = void;
alias OsslEvpPkeyCtx = void;
alias OsslEvpMd = void;
alias OsslX509 = void;
alias OsslX509Name = void;
alias OsslAsn1Integer = void;
alias OsslAsn1Time = void;
alias OsslBio = void;
alias OsslSslCtx = void;
alias OsslSsl = void;
alias OsslSslMethod = void;

const OssInt EVP_PKEY_RSA = 6;
const OssInt MBSTRING_ASC = 0x1000 | 1;
const OssInt SSL_FILETYPE_PEM = 1;
const OssInt SSL_VERIFY_NONE = 0;

extern fn OssInt openssl_init_ssl(ulong opts, void* settings) @cname("OPENSSL_init_ssl");
extern fn OssInt openssl_init_crypto(ulong opts, void* settings) @cname("OPENSSL_init_crypto");

extern fn OsslEvpPkeyCtx* evp_pkey_ctx_new_id(OssInt id, void* e) @cname("EVP_PKEY_CTX_new_id");
extern fn void evp_pkey_ctx_free(OsslEvpPkeyCtx* ctx) @cname("EVP_PKEY_CTX_free");
extern fn OssInt evp_pkey_keygen_init(OsslEvpPkeyCtx* ctx) @cname("EVP_PKEY_keygen_init");
extern fn OssInt evp_pkey_ctx_set_rsa_keygen_bits(OsslEvpPkeyCtx* ctx, OssInt bits) @cname("EVP_PKEY_CTX_set_rsa_keygen_bits");
extern fn OssInt evp_pkey_keygen(OsslEvpPkeyCtx* ctx, OsslEvpPkey** ppkey) @cname("EVP_PKEY_keygen");
extern fn void evp_pkey_free(OsslEvpPkey* pkey) @cname("EVP_PKEY_free");

extern fn OsslX509* x509_new() @cname("X509_new");
extern fn void x509_free(OsslX509* x) @cname("X509_free");
extern fn OssInt x509_set_version(OsslX509* x, long version) @cname("X509_set_version");
extern fn OsslAsn1Integer* x509_get_serial_number(OsslX509* x) @cname("X509_get_serialNumber");
extern fn OssInt asn1_integer_set(OsslAsn1Integer* a, long v) @cname("ASN1_INTEGER_set");
extern fn OsslAsn1Time* x509_gmtime_adj(OsslAsn1Time* s, long adj) @cname("X509_gmtime_adj");
extern fn OssInt x509_set1_not_before(OsslX509* x, OsslAsn1Time* tm) @cname("X509_set1_notBefore");
extern fn OssInt x509_set1_not_after(OsslX509* x, OsslAsn1Time* tm) @cname("X509_set1_notAfter");
extern fn OssInt x509_set_pubkey(OsslX509* x, OsslEvpPkey* pkey) @cname("X509_set_pubkey");
extern fn OsslX509Name* x509_get_subject_name(OsslX509* x) @cname("X509_get_subject_name");
extern fn OssInt x509_set_issuer_name(OsslX509* x, OsslX509Name* name) @cname("X509_set_issuer_name");
extern fn OssInt x509_name_add_entry_by_txt(OsslX509Name* name, char* field, OssInt type,
	char* bytes, OssInt len, OssInt loc, OssInt set) @cname("X509_NAME_add_entry_by_txt");
extern fn OssInt x509_sign(OsslX509* x, OsslEvpPkey* pkey, OsslEvpMd* md) @cname("X509_sign");
extern fn OsslEvpMd* evp_sha256() @cname("EVP_sha256");
extern fn OssInt i2d_x509(OsslX509* x, char** outp) @cname("i2d_X509");

extern fn OsslBio* bio_new_file(char* filename, char* mode) @cname("BIO_new_file");
extern fn OssInt bio_free(OsslBio* a) @cname("BIO_free");
extern fn OsslEvpPkey* pem_read_bio_private_key(OsslBio* bp, OsslEvpPkey** x, void* cb, void* u) @cname("PEM_read_bio_PrivateKey");
extern fn OsslX509* pem_read_bio_x509(OsslBio* bp, OsslX509** x, void* cb, void* u) @cname("PEM_read_bio_X509");
extern fn OssInt pem_write_bio_private_key(OsslBio* bp, OsslEvpPkey* x, void* enc, char* kstr,
	OssInt klen, void* cb, void* u) @cname("PEM_write_bio_PrivateKey");
extern fn OssInt pem_write_bio_x509(OsslBio* bp, OsslX509* x) @cname("PEM_write_bio_X509");

extern fn OsslSslMethod* tls_server_method() @cname("TLS_server_method");
extern fn OsslSslCtx* ssl_ctx_new(OsslSslMethod* meth) @cname("SSL_CTX_new");
extern fn void ssl_ctx_free(OsslSslCtx* ctx) @cname("SSL_CTX_free");
extern fn OssInt ssl_ctx_use_certificate_file(OsslSslCtx* ctx, char* file, OssInt type) @cname("SSL_CTX_use_certificate_file");
extern fn OssInt ssl_ctx_use_private_key_file(OsslSslCtx* ctx, char* file, OssInt type) @cname("SSL_CTX_use_PrivateKey_file");
extern fn OssInt ssl_ctx_check_private_key(OsslSslCtx* ctx) @cname("SSL_CTX_check_private_key");
extern fn void ssl_ctx_set_verify(OsslSslCtx* ctx, OssInt mode, void* callback) @cname("SSL_CTX_set_verify");

extern fn OsslSsl* ssl_new(OsslSslCtx* ctx) @cname("SSL_new");
extern fn void ssl_free(OsslSsl* ssl) @cname("SSL_free");
extern fn OssInt ssl_set_fd(OsslSsl* ssl, OssInt fd) @cname("SSL_set_fd");
extern fn OssInt ssl_accept(OsslSsl* ssl) @cname("SSL_accept");
extern fn OssInt ssl_read(OsslSsl* ssl, void* buf, OssInt num) @cname("SSL_read");
extern fn OssInt ssl_write(OsslSsl* ssl, void* buf, OssInt num) @cname("SSL_write");
extern fn OssInt ssl_shutdown(OsslSsl* ssl) @cname("SSL_shutdown");

fn void openssl_init_once()
{
	(void)openssl_init_ssl(0, null);
	(void)openssl_init_crypto(0, null);
}

fn String sha256_hex_bytes(char[] data, Allocator allocator = LOCSEND_ALLOC)
{
	char[32] hash = sha256::hash(data);
	return bytes_to_hex(hash[..], allocator);
}

fn String? sha256_hex_file(String path, Allocator allocator = LOCSEND_ALLOC)
{
	File f = file::open(path, "rb")!;
	defer (void)f.close();
	Sha256 sha;
	sha.init();
	char[4096] buf;
	while (true)
	{
		usz n = (usz)(f.read(buf[..]) ?? 0);
		if (n == 0) break;
		sha.update(buf[:n]);
	}
	char[32] out = sha.final();
	return bytes_to_hex(out[..], allocator);
}

fn String? cert_fingerprint_sha256_hex(OsslX509* cert, Allocator allocator = LOCSEND_ALLOC)
{
	// First query DER length, then allocate using our own allocator.
	OssInt der_len = i2d_x509(cert, null);
	if (der_len <= 0) return CRYPTO_ERROR~;
	char[] der = alloc::new_array(LOCSEND_ALLOC, char, (usz)der_len);
	defer libc::free(der.ptr);
	char* p = der.ptr;
	OssInt written = i2d_x509(cert, &p);
	if (written <= 0) return CRYPTO_ERROR~;
	return sha256_hex_bytes(der[:(usz)written], allocator);
}

fn OsslEvpPkey*? generate_rsa_key(int bits = 2048)
{
	OsslEvpPkeyCtx* ctx = evp_pkey_ctx_new_id(EVP_PKEY_RSA, null);
	if (ctx == null) return CRYPTO_ERROR~;
	defer evp_pkey_ctx_free(ctx);
	if (evp_pkey_keygen_init(ctx) <= 0) return CRYPTO_ERROR~;
	if (evp_pkey_ctx_set_rsa_keygen_bits(ctx, (OssInt)bits) <= 0) return CRYPTO_ERROR~;
	OsslEvpPkey* pkey = null;
	if (evp_pkey_keygen(ctx, &pkey) <= 0 || pkey == null) return CRYPTO_ERROR~;
	return pkey;
}

fn OsslX509*? generate_self_signed_cert(OsslEvpPkey* pkey, String cn)
{
	OsslX509* x = x509_new();
	if (x == null) return CRYPTO_ERROR~;
	if (x509_set_version(x, 2) != 1) { x509_free(x); return CRYPTO_ERROR~; }
	if (asn1_integer_set(x509_get_serial_number(x), (long)now_ms()) != 1)
	{
		x509_free(x);
		return CRYPTO_ERROR~;
	}
	OsslAsn1Time* not_before = x509_gmtime_adj(null, 0);
	OsslAsn1Time* not_after = x509_gmtime_adj(null, 60L * 60L * 24L * 3650L);
	if (not_before == null || not_after == null) { x509_free(x); return CRYPTO_ERROR~; }
	if (x509_set1_not_before(x, not_before) != 1 || x509_set1_not_after(x, not_after) != 1)
	{
		x509_free(x);
		return CRYPTO_ERROR~;
	}
	OsslX509Name* name = x509_get_subject_name(x);
	ZString zcn = cn.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zcn);
	if (x509_name_add_entry_by_txt(name, "CN", MBSTRING_ASC, zcn, -1, -1, 0) != 1)
	{
		x509_free(x);
		return CRYPTO_ERROR~;
	}
	if (x509_set_issuer_name(x, name) != 1 || x509_set_pubkey(x, pkey) != 1)
	{
		x509_free(x);
		return CRYPTO_ERROR~;
	}
	if (x509_sign(x, pkey, evp_sha256()) <= 0) { x509_free(x); return CRYPTO_ERROR~; }
	return x;
}

fn void? write_pem_key_cert(String key_path, String cert_path, OsslEvpPkey* pkey, OsslX509* cert)
{
	ZString zk = key_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zk);
	OsslBio* kb = bio_new_file(zk, "wb");
	if (kb == null) return IO_ERROR~;
	defer (void)bio_free(kb);
	if (pem_write_bio_private_key(kb, pkey, null, null, 0, null, null) != 1) return CRYPTO_ERROR~;

	ZString zc = cert_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zc);
	OsslBio* cb = bio_new_file(zc, "wb");
	if (cb == null) return IO_ERROR~;
	defer (void)bio_free(cb);
	if (pem_write_bio_x509(cb, cert) != 1) return CRYPTO_ERROR~;
}

fn OsslEvpPkey*? read_pem_key(String key_path)
{
	ZString zk = key_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zk);
	OsslBio* b = bio_new_file(zk, "rb");
	if (b == null) return IO_ERROR~;
	defer (void)bio_free(b);
	OsslEvpPkey* pkey = pem_read_bio_private_key(b, null, null, null);
	if (pkey == null) return CRYPTO_ERROR~;
	return pkey;
}

fn OsslX509*? read_pem_cert(String cert_path)
{
	ZString zc = cert_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zc);
	OsslBio* b = bio_new_file(zc, "rb");
	if (b == null) return IO_ERROR~;
	defer (void)bio_free(b);
	OsslX509* cert = pem_read_bio_x509(b, null, null, null);
	if (cert == null) return CRYPTO_ERROR~;
	return cert;
}

struct CertMaterial
{
	String cert_path;
	String key_path;
	String fingerprint;
}

fn CertMaterial? ensure_self_signed_cert(String cert_path, String key_path, String cn, Allocator allocator = LOCSEND_ALLOC)
{
	openssl_init_once();
	if (file_exists(cert_path) && file_exists(key_path))
	{
		OsslX509* cert = read_pem_cert(cert_path)!;
		defer x509_free(cert);
		String fp = cert_fingerprint_sha256_hex(cert, allocator)!;
		return {
			.cert_path = cert_path.copy(allocator),
			.key_path = key_path.copy(allocator),
			.fingerprint = fp,
		};
	}

	OsslEvpPkey* pkey = generate_rsa_key(2048)!;
	defer evp_pkey_free(pkey);
	OsslX509* cert = generate_self_signed_cert(pkey, cn)!;
	defer x509_free(cert);
	if (try pos = cert_path.rindex_of_char('/')) mkdir_p(cert_path[:(usz)pos]);
	if (try pos = key_path.rindex_of_char('/')) mkdir_p(key_path[:(usz)pos]);
	write_pem_key_cert(key_path, cert_path, pkey, cert)!;
	String fp = cert_fingerprint_sha256_hex(cert, allocator)!;
	return {
		.cert_path = cert_path.copy(allocator),
		.key_path = key_path.copy(allocator),
		.fingerprint = fp,
	};
}

fn OsslSslCtx*? make_server_ssl_ctx(String cert_path, String key_path)
{
	openssl_init_once();
	OsslSslCtx* ctx = ssl_ctx_new(tls_server_method());
	if (ctx == null) return CRYPTO_ERROR~;
	ssl_ctx_set_verify(ctx, SSL_VERIFY_NONE, null);
	ZString zc = cert_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zc);
	if (ssl_ctx_use_certificate_file(ctx, zc, SSL_FILETYPE_PEM) != 1)
	{
		ssl_ctx_free(ctx);
		return CRYPTO_ERROR~;
	}
	ZString zk = key_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)zk);
	if (ssl_ctx_use_private_key_file(ctx, zk, SSL_FILETYPE_PEM) != 1)
	{
		ssl_ctx_free(ctx);
		return CRYPTO_ERROR~;
	}
	if (ssl_ctx_check_private_key(ctx) != 1)
	{
		ssl_ctx_free(ctx);
		return CRYPTO_ERROR~;
	}
	return ctx;
}
