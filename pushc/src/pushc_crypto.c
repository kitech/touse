#include "pushc_internal.h"

#include <openssl/bn.h>
#include <openssl/core_names.h>
#include <openssl/ec.h>
#include <openssl/ecdsa.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/kdf.h>
#include <openssl/param_build.h>
#include <openssl/rand.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const char PUSHC_B64URL[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

PUSHC_API const char *pushc_errstr(pushc_err err) {
    switch (err) {
    case PUSHC_OK: return "ok";
    case PUSHC_ERR_INVALID: return "invalid argument";
    case PUSHC_ERR_NOMEM: return "out of memory";
    case PUSHC_ERR_CRYPTO: return "crypto error";
    case PUSHC_ERR_CURL: return "curl error";
    case PUSHC_ERR_PROTO: return "protocol error";
    case PUSHC_ERR_STATE: return "invalid state";
    case PUSHC_ERR_UNSUPPORTED: return "unsupported";
    case PUSHC_ERR_TIMEOUT: return "timeout";
    case PUSHC_ERR_CLOSED: return "closed";
    case PUSHC_ERR_IO: return "io error";
    case PUSHC_ERR_LIMIT: return "queue limit";
    default: return "unknown error";
    }
}

PUSHC_API const char *pushc_version(void) { return PUSHC_VERSION; }
PUSHC_API void pushc_free(void *p) { free(p); }

char *pushc__strdup(const char *s) {
    size_t n;
    char *p;
    if (!s) return NULL;
    n = strlen(s) + 1;
    p = (char *)malloc(n);
    if (p) memcpy(p, s, n);
    return p;
}

static int b64url_val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '-') return 62;
    if (c == '_') return 63;
    return -1;
}

PUSHC_API pushc_err pushc_b64url_encode(const uint8_t *in, size_t in_len,
                                        char *out, size_t out_cap, size_t *out_len) {
    size_t i, o = 0;
    if (!out || out_cap == 0) return PUSHC_ERR_INVALID;
    if (in_len > 0 && !in) return PUSHC_ERR_INVALID;
    for (i = 0; i + 3 <= in_len; i += 3) {
        uint32_t n = ((uint32_t)in[i] << 16) | ((uint32_t)in[i + 1] << 8) | in[i + 2];
        if (o + 4 >= out_cap) return PUSHC_ERR_INVALID;
        out[o++] = PUSHC_B64URL[(n >> 18) & 63];
        out[o++] = PUSHC_B64URL[(n >> 12) & 63];
        out[o++] = PUSHC_B64URL[(n >> 6) & 63];
        out[o++] = PUSHC_B64URL[n & 63];
    }
    if (i < in_len) {
        uint32_t n = (uint32_t)in[i] << 16;
        if (i + 1 < in_len) n |= (uint32_t)in[i + 1] << 8;
        if (o + 2 >= out_cap) return PUSHC_ERR_INVALID;
        out[o++] = PUSHC_B64URL[(n >> 18) & 63];
        out[o++] = PUSHC_B64URL[(n >> 12) & 63];
        if (i + 1 < in_len) {
            if (o + 1 >= out_cap) return PUSHC_ERR_INVALID;
            out[o++] = PUSHC_B64URL[(n >> 6) & 63];
        }
    }
    out[o] = '\0';
    if (out_len) *out_len = o;
    return PUSHC_OK;
}

PUSHC_API pushc_err pushc_b64url_decode(const char *in, uint8_t *out,
                                        size_t out_cap, size_t *out_len) {
    size_t in_len, i, o = 0;
    if (!in) return PUSHC_ERR_INVALID;
    in_len = strlen(in);
    while (in_len > 0 && in[in_len - 1] == '=') in_len--;
    for (i = 0; i < in_len; i += 4) {
        int v0, v1, v2 = 0, v3 = 0;
        uint32_t n;
        size_t rem = in_len - i;
        if (rem < 2) return PUSHC_ERR_INVALID;
        v0 = b64url_val(in[i]); v1 = b64url_val(in[i + 1]);
        if (rem > 2) v2 = b64url_val(in[i + 2]);
        if (rem > 3) v3 = b64url_val(in[i + 3]);
        if (v0 < 0 || v1 < 0 || (rem > 2 && v2 < 0) || (rem > 3 && v3 < 0)) return PUSHC_ERR_INVALID;
        n = ((uint32_t)v0 << 18) | ((uint32_t)v1 << 12) | ((uint32_t)v2 << 6) | (uint32_t)v3;
        if (out && o >= out_cap) return PUSHC_ERR_INVALID;
        if (out) out[o] = (uint8_t)((n >> 16) & 0xff);
        o++;
        if (rem > 2) {
            if (out && o >= out_cap) return PUSHC_ERR_INVALID;
            if (out) out[o] = (uint8_t)((n >> 8) & 0xff);
            o++;
        }
        if (rem > 3) {
            if (out && o >= out_cap) return PUSHC_ERR_INVALID;
            if (out) out[o] = (uint8_t)(n & 0xff);
            o++;
        }
    }
    if (out_len) *out_len = o;
    return PUSHC_OK;
}

pushc_err pushc__rand(uint8_t *buf, size_t len) {
    if (!buf || len == 0) return PUSHC_ERR_INVALID;
    return RAND_bytes(buf, (int)len) == 1 ? PUSHC_OK : PUSHC_ERR_CRYPTO;
}

pushc_err pushc__sha256(const uint8_t *in, size_t in_len, uint8_t out[32]) {
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    unsigned int n = 0;
    int ok;
    if (!ctx) return PUSHC_ERR_NOMEM;
    ok = EVP_DigestInit_ex(ctx, EVP_sha256(), NULL) == 1 &&
         EVP_DigestUpdate(ctx, in, in_len) == 1 &&
         EVP_DigestFinal_ex(ctx, out, &n) == 1 && n == 32;
    EVP_MD_CTX_free(ctx);
    return ok ? PUSHC_OK : PUSHC_ERR_CRYPTO;
}

pushc_err pushc__hkdf_sha256(const uint8_t *salt, size_t salt_len,
                             const uint8_t *ikm, size_t ikm_len,
                             const uint8_t *info, size_t info_len,
                             uint8_t *okm, size_t okm_len) {
    EVP_PKEY_CTX *pctx = EVP_PKEY_CTX_new_id(EVP_PKEY_HKDF, NULL);
    size_t outlen = okm_len;
    static const uint8_t empty = 0;
    const uint8_t *saltp = salt ? salt : &empty;
    int ok;
    if (!pctx) return PUSHC_ERR_NOMEM;
    ok = EVP_PKEY_derive_init(pctx) == 1 &&
         EVP_PKEY_CTX_set_hkdf_md(pctx, EVP_sha256()) == 1 &&
         EVP_PKEY_CTX_set1_hkdf_salt(pctx, saltp, (int)salt_len) == 1 &&
         EVP_PKEY_CTX_set1_hkdf_key(pctx, ikm, (int)ikm_len) == 1 &&
         EVP_PKEY_CTX_add1_hkdf_info(pctx, info, (int)info_len) == 1 &&
         EVP_PKEY_derive(pctx, okm, &outlen) == 1 && outlen == okm_len;
    EVP_PKEY_CTX_free(pctx);
    return ok ? PUSHC_OK : PUSHC_ERR_CRYPTO;
}

pushc_err pushc__p256_generate(uint8_t priv[32], uint8_t pub[65]) {
    EVP_PKEY_CTX *pctx = EVP_PKEY_CTX_new_from_name(NULL, "EC", NULL);
    EVP_PKEY *pkey = NULL;
    BIGNUM *bn_priv = NULL;
    size_t pub_len = 65;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (!pctx) return PUSHC_ERR_NOMEM;
    if (EVP_PKEY_keygen_init(pctx) != 1) goto done;
    if (EVP_PKEY_CTX_set_ec_paramgen_curve_nid(pctx, NID_X9_62_prime256v1) != 1) goto done;
    if (EVP_PKEY_keygen(pctx, &pkey) != 1) goto done;
    if (EVP_PKEY_get_octet_string_param(pkey, OSSL_PKEY_PARAM_PUB_KEY, pub, 65, &pub_len) != 1) goto done;
    if (pub_len != 65) goto done;
    if (EVP_PKEY_get_bn_param(pkey, OSSL_PKEY_PARAM_PRIV_KEY, &bn_priv) != 1) goto done;
    if (BN_bn2binpad(bn_priv, priv, 32) != 32) goto done;
    err = PUSHC_OK;
done:
    BN_free(bn_priv);
    EVP_PKEY_free(pkey);
    EVP_PKEY_CTX_free(pctx);
    return err;
}

pushc_err pushc__p256_public_from_private(const uint8_t priv[32], uint8_t pub[65]) {
    EC_GROUP *group = EC_GROUP_new_by_curve_name(NID_X9_62_prime256v1);
    EC_POINT *pt = NULL;
    BIGNUM *bn = NULL;
    size_t n;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (!group) return PUSHC_ERR_NOMEM;
    bn = BN_bin2bn(priv, 32, NULL);
    pt = EC_POINT_new(group);
    if (!bn || !pt) { err = PUSHC_ERR_NOMEM; goto done; }
    if (EC_POINT_mul(group, pt, bn, NULL, NULL, NULL) != 1) goto done;
    n = EC_POINT_point2oct(group, pt, POINT_CONVERSION_UNCOMPRESSED, pub, 65, NULL);
    if (n != 65) goto done;
    err = PUSHC_OK;
done:
    EC_POINT_free(pt);
    BN_free(bn);
    EC_GROUP_free(group);
    return err;
}

static pushc_err p256_keypair_from_raw(const uint8_t priv[32], const uint8_t pub[65], EVP_PKEY **out) {
    OSSL_PARAM_BLD *bld = OSSL_PARAM_BLD_new();
    OSSL_PARAM *params = NULL;
    EVP_PKEY_CTX *kctx = NULL;
    EVP_PKEY *key = NULL;
    BIGNUM *bn_priv = NULL;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (!bld) return PUSHC_ERR_NOMEM;
    bn_priv = BN_bin2bn(priv, 32, NULL);
    if (!bn_priv) goto done;
    if (OSSL_PARAM_BLD_push_utf8_string(bld, OSSL_PKEY_PARAM_GROUP_NAME, "prime256v1", 0) != 1) goto done;
    if (OSSL_PARAM_BLD_push_octet_string(bld, OSSL_PKEY_PARAM_PUB_KEY, pub, 65) != 1) goto done;
    if (OSSL_PARAM_BLD_push_BN(bld, OSSL_PKEY_PARAM_PRIV_KEY, bn_priv) != 1) goto done;
    params = OSSL_PARAM_BLD_to_param(bld);
    if (!params) goto done;
    kctx = EVP_PKEY_CTX_new_from_name(NULL, "EC", NULL);
    if (!kctx) { err = PUSHC_ERR_NOMEM; goto done; }
    if (EVP_PKEY_fromdata_init(kctx) != 1) goto done;
    if (EVP_PKEY_fromdata(kctx, &key, EVP_PKEY_KEYPAIR, params) != 1) goto done;
    *out = key; key = NULL; err = PUSHC_OK;
done:
    EVP_PKEY_free(key);
    EVP_PKEY_CTX_free(kctx);
    OSSL_PARAM_free(params);
    OSSL_PARAM_BLD_free(bld);
    BN_free(bn_priv);
    return err;
}

static pushc_err p256_pub_from_raw(const uint8_t pub[65], EVP_PKEY **out) {
    OSSL_PARAM_BLD *bld = OSSL_PARAM_BLD_new();
    OSSL_PARAM *params = NULL;
    EVP_PKEY_CTX *kctx = NULL;
    EVP_PKEY *key = NULL;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (!bld) return PUSHC_ERR_NOMEM;
    if (OSSL_PARAM_BLD_push_utf8_string(bld, OSSL_PKEY_PARAM_GROUP_NAME, "prime256v1", 0) != 1) goto done;
    if (OSSL_PARAM_BLD_push_octet_string(bld, OSSL_PKEY_PARAM_PUB_KEY, pub, 65) != 1) goto done;
    params = OSSL_PARAM_BLD_to_param(bld);
    if (!params) goto done;
    kctx = EVP_PKEY_CTX_new_from_name(NULL, "EC", NULL);
    if (!kctx) { err = PUSHC_ERR_NOMEM; goto done; }
    if (EVP_PKEY_fromdata_init(kctx) != 1) goto done;
    if (EVP_PKEY_fromdata(kctx, &key, EVP_PKEY_PUBLIC_KEY, params) != 1) goto done;
    *out = key; key = NULL; err = PUSHC_OK;
done:
    EVP_PKEY_free(key);
    EVP_PKEY_CTX_free(kctx);
    OSSL_PARAM_free(params);
    OSSL_PARAM_BLD_free(bld);
    return err;
}

pushc_err pushc__ecdh_p256(const uint8_t priv[32], const uint8_t pub[65], uint8_t shared[32]) {
    EVP_PKEY *pkey = NULL, *peer = NULL;
    EVP_PKEY_CTX *ctx = NULL;
    size_t secret_len = 32;
    pushc_err err = PUSHC_ERR_CRYPTO;
    uint8_t self_pub[65];
    if (pushc__p256_public_from_private(priv, self_pub) != PUSHC_OK) return PUSHC_ERR_CRYPTO;
    if (p256_keypair_from_raw(priv, self_pub, &pkey) != PUSHC_OK) goto done;
    if (p256_pub_from_raw(pub, &peer) != PUSHC_OK) goto done;
    ctx = EVP_PKEY_CTX_new(pkey, NULL);
    if (!ctx) { err = PUSHC_ERR_NOMEM; goto done; }
    if (EVP_PKEY_derive_init(ctx) != 1) goto done;
    if (EVP_PKEY_derive_set_peer(ctx, peer) != 1) goto done;
    if (EVP_PKEY_derive(ctx, shared, &secret_len) != 1 || secret_len != 32) goto done;
    err = PUSHC_OK;
done:
    EVP_PKEY_CTX_free(ctx);
    EVP_PKEY_free(peer);
    EVP_PKEY_free(pkey);
    return err;
}

pushc_err pushc__aes128gcm_encrypt(const uint8_t key[16], const uint8_t nonce[12],
                                   const uint8_t *pt, size_t pt_len,
                                   uint8_t *ct, size_t ct_cap, size_t *ct_len) {
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0, outl = 0;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (!ctx) return PUSHC_ERR_NOMEM;
    if (ct_cap < pt_len + 16) { err = PUSHC_ERR_INVALID; goto done; }
    if (EVP_EncryptInit_ex(ctx, EVP_aes_128_gcm(), NULL, NULL, NULL) != 1) goto done;
    if (EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) != 1) goto done;
    if (EVP_EncryptInit_ex(ctx, NULL, NULL, key, nonce) != 1) goto done;
    if (pt_len > 0 && EVP_EncryptUpdate(ctx, ct, &len, pt, (int)pt_len) != 1) goto done;
    outl = len;
    if (EVP_EncryptFinal_ex(ctx, ct + outl, &len) != 1) goto done;
    outl += len;
    if (EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, 16, ct + outl) != 1) goto done;
    outl += 16;
    *ct_len = (size_t)outl;
    err = PUSHC_OK;
done:
    EVP_CIPHER_CTX_free(ctx);
    return err;
}

pushc_err pushc__aes128gcm_decrypt(const uint8_t key[16], const uint8_t nonce[12],
                                   const uint8_t *ct, size_t ct_len,
                                   uint8_t *pt, size_t pt_cap, size_t *pt_len) {
    EVP_CIPHER_CTX *ctx;
    int len = 0, outl = 0;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (ct_len < 16) return PUSHC_ERR_INVALID;
    if (pt_cap < ct_len - 16) return PUSHC_ERR_INVALID;
    ctx = EVP_CIPHER_CTX_new();
    if (!ctx) return PUSHC_ERR_NOMEM;
    if (EVP_DecryptInit_ex(ctx, EVP_aes_128_gcm(), NULL, NULL, NULL) != 1) goto done;
    if (EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) != 1) goto done;
    if (EVP_DecryptInit_ex(ctx, NULL, NULL, key, nonce) != 1) goto done;
    if (ct_len > 16 && EVP_DecryptUpdate(ctx, pt, &len, ct, (int)(ct_len - 16)) != 1) goto done;
    outl = len;
    if (EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, 16, (void *)(ct + ct_len - 16)) != 1) goto done;
    if (EVP_DecryptFinal_ex(ctx, pt + outl, &len) != 1) { err = PUSHC_ERR_CRYPTO; goto done; }
    outl += len;
    *pt_len = (size_t)outl;
    err = PUSHC_OK;
done:
    EVP_CIPHER_CTX_free(ctx);
    return err;
}

PUSHC_API pushc_err pushc_sub_keys_generate(pushc_sub_keys *out) {
    pushc_err err;
    if (!out) return PUSHC_ERR_INVALID;
    memset(out, 0, sizeof(*out));
    err = pushc__p256_generate(out->p256dh_private, out->p256dh_public);
    if (err != PUSHC_OK) return err;
    return pushc__rand(out->auth, sizeof(out->auth));
}

PUSHC_API pushc_err pushc_vapid_keys_generate(pushc_vapid_keys *out) {
    if (!out) return PUSHC_ERR_INVALID;
    memset(out, 0, sizeof(*out));
    return pushc__p256_generate(out->private_key, out->public_key);
}

PUSHC_API pushc_err pushc_vapid_public_b64url(const pushc_vapid_keys *keys,
                                              char *out, size_t out_cap) {
    size_t n;
    if (!keys || !out) return PUSHC_ERR_INVALID;
    return pushc_b64url_encode(keys->public_key, 65, out, out_cap, &n);
}

static void be32(uint8_t out[4], uint32_t v) {
    out[0] = (uint8_t)(v >> 24); out[1] = (uint8_t)(v >> 16);
    out[2] = (uint8_t)(v >> 8);  out[3] = (uint8_t)v;
}

static pushc_err webpush_ikm(const uint8_t auth[16],
                             const uint8_t ua_pub[65], const uint8_t as_pub[65],
                             const uint8_t ecdh[32], uint8_t ikm[32]) {
    /* RFC 8291 3.4: PRK = HMAC-SHA256(auth, ecdh), IKM = HKDF-Expand(PRK, info, 32) */
    uint8_t prk[32];
    uint8_t info[13 + 1 + 65 + 65];
    uint8_t t[32 + sizeof(info) + 1];
    unsigned int prk_len = 0;
    unsigned int t_len = 0;
    size_t ilen = 0;
    static const char pfx[] = "WebPush: info";

    memcpy(info + ilen, pfx, 13); ilen += 13;
    info[ilen++] = 0;
    memcpy(info + ilen, ua_pub, 65); ilen += 65;
    memcpy(info + ilen, as_pub, 65); ilen += 65;

    if (!HMAC(EVP_sha256(), auth, 16, ecdh, 32, prk, &prk_len) || prk_len != 32)
        return PUSHC_ERR_CRYPTO;

    /* HKDF-Expand(PRK, info, 32), RFC 5869: T(1)=HMAC(PRK, info||0x01), N=1 */
    memcpy(t, info, ilen);
    t[ilen] = 1;
    if (!HMAC(EVP_sha256(), prk, 32, t, (int)(ilen + 1), ikm, &t_len) || t_len != 32)
        return PUSHC_ERR_CRYPTO;
    return PUSHC_OK;
}

static pushc_err ece_derive(const uint8_t salt[16], const uint8_t ikm[32],
                            uint8_t key[16], uint8_t nonce[12]) {
    static const char cek_info[] = "Content-Encoding: aes128gcm\0";
    static const char nonce_info[] = "Content-Encoding: nonce\0";
    pushc_err err = pushc__hkdf_sha256(salt, 16, ikm, 32, (const uint8_t *)cek_info, sizeof(cek_info) - 1, key, 16);
    if (err != PUSHC_OK) return err;
    return pushc__hkdf_sha256(salt, 16, ikm, 32, (const uint8_t *)nonce_info, sizeof(nonce_info) - 1, nonce, 12);
}

pushc_err pushc__ece_aes128gcm_encrypt(const uint8_t recipient_pub[65],
                                       const uint8_t auth[16],
                                       const uint8_t *plaintext, size_t plaintext_len,
                                       uint8_t **out, size_t *out_len) {
    uint8_t sender_priv[32], sender_pub[65], salt[16], ecdh[32], ikm[32], key[16], nonce[12];
    uint8_t *buf = NULL, *pt = NULL;
    size_t rs = 4096, hdr = 21 + 65, ct_len = 0;
    pushc_err err;
    if (!recipient_pub || !auth || !out || !out_len) return PUSHC_ERR_INVALID;
    err = pushc__p256_generate(sender_priv, sender_pub);
    if (err != PUSHC_OK) return err;
    err = pushc__rand(salt, 16);
    if (err != PUSHC_OK) return err;
    err = pushc__ecdh_p256(sender_priv, recipient_pub, ecdh);
    if (err != PUSHC_OK) return err;
    err = webpush_ikm(auth, recipient_pub, sender_pub, ecdh, ikm);
    if (err != PUSHC_OK) return err;
    err = ece_derive(salt, ikm, key, nonce);
    if (err != PUSHC_OK) return err;

    pt = (uint8_t *)malloc(plaintext_len + 1);
    if (!pt) return PUSHC_ERR_NOMEM;
    if (plaintext_len && plaintext) memcpy(pt, plaintext, plaintext_len);
    pt[plaintext_len] = 2; /* last record delimiter */

    buf = (uint8_t *)malloc(hdr + plaintext_len + 1 + 16);
    if (!buf) { free(pt); return PUSHC_ERR_NOMEM; }
    memcpy(buf, salt, 16);
    be32(buf + 16, (uint32_t)rs);
    buf[20] = 65;
    memcpy(buf + 21, sender_pub, 65);
    err = pushc__aes128gcm_encrypt(key, nonce, pt, plaintext_len + 1, buf + hdr, plaintext_len + 1 + 16, &ct_len);
    free(pt);
    if (err != PUSHC_OK) { free(buf); return err; }
    *out = buf;
    *out_len = hdr + ct_len;
    return PUSHC_OK;
}

pushc_err pushc__ece_aes128gcm_decrypt(const uint8_t recipient_priv[32],
                                       const uint8_t recipient_pub[65],
                                       const uint8_t auth[16],
                                       const uint8_t *ciphertext, size_t ciphertext_len,
                                       uint8_t **out, size_t *out_len) {
    uint8_t salt[16], sender_pub[65], ecdh[32], ikm[32], key[16], nonce[12];
    uint8_t *plain = NULL;
    size_t hdr, ct_len, pt_len, i;
    uint8_t idlen;
    pushc_err err;
    if (!recipient_priv || !recipient_pub || !auth || !ciphertext || !out || !out_len) return PUSHC_ERR_INVALID;
    if (ciphertext_len < 21 + 1 + 16) return PUSHC_ERR_INVALID;
    memcpy(salt, ciphertext, 16);
    idlen = ciphertext[20];
    if (idlen != 65) return PUSHC_ERR_PROTO;
    hdr = 21 + idlen;
    if (ciphertext_len < hdr + 16) return PUSHC_ERR_INVALID;
    memcpy(sender_pub, ciphertext + 21, 65);
    err = pushc__ecdh_p256(recipient_priv, sender_pub, ecdh);
    if (err != PUSHC_OK) return err;
    err = webpush_ikm(auth, recipient_pub, sender_pub, ecdh, ikm);
    if (err != PUSHC_OK) return err;
    err = ece_derive(salt, ikm, key, nonce);
    if (err != PUSHC_OK) return err;
    ct_len = ciphertext_len - hdr;
    plain = (uint8_t *)malloc(ct_len);
    if (!plain) return PUSHC_ERR_NOMEM;
    err = pushc__aes128gcm_decrypt(key, nonce, ciphertext + hdr, ct_len, plain, ct_len, &pt_len);
    if (err != PUSHC_OK) { free(plain); return err; }
    for (i = pt_len; i > 0; i--) {
        uint8_t b = plain[i - 1];
        if (b == 2) { pt_len = i - 1; break; }
        if (b != 0) { free(plain); return PUSHC_ERR_CRYPTO; }
    }
    *out = plain;
    *out_len = pt_len;
    return PUSHC_OK;
}

PUSHC_API pushc_err pushc_webpush_encrypt(const char *p256dh_b64url,
                                          const char *auth_b64url,
                                          const uint8_t *plaintext, size_t plaintext_len,
                                          uint8_t **ciphertext, size_t *ciphertext_len) {
    uint8_t pub[65], auth[16];
    size_t n;
    pushc_err err;
    if (!p256dh_b64url || !auth_b64url || !ciphertext || !ciphertext_len) return PUSHC_ERR_INVALID;
    err = pushc_b64url_decode(p256dh_b64url, pub, sizeof(pub), &n);
    if (err != PUSHC_OK || n != 65) return PUSHC_ERR_INVALID;
    err = pushc_b64url_decode(auth_b64url, auth, sizeof(auth), &n);
    if (err != PUSHC_OK || n != 16) return PUSHC_ERR_INVALID;
    return pushc__ece_aes128gcm_encrypt(pub, auth, plaintext, plaintext_len, ciphertext, ciphertext_len);
}

PUSHC_API pushc_err pushc_webpush_decrypt(const pushc_sub_keys *sub,
                                          const uint8_t *ciphertext, size_t ciphertext_len,
                                          uint8_t **plaintext, size_t *plaintext_len) {
    if (!sub) return PUSHC_ERR_INVALID;
    return pushc__ece_aes128gcm_decrypt(sub->p256dh_private, sub->p256dh_public, sub->auth,
                                        ciphertext, ciphertext_len, plaintext, plaintext_len);
}

static pushc_err ecdsa_sign_p256(const uint8_t priv[32], const uint8_t *msg, size_t msg_len, uint8_t sig64[64]) {
    uint8_t pub[65];
    EVP_PKEY *pkey = NULL;
    EVP_MD_CTX *mctx = NULL;
    unsigned char *der = NULL;
    size_t der_len = 0;
    ECDSA_SIG *esig = NULL;
    const BIGNUM *r = NULL, *s = NULL;
    const unsigned char *pder;
    pushc_err err = PUSHC_ERR_CRYPTO;
    if (pushc__p256_public_from_private(priv, pub) != PUSHC_OK) return PUSHC_ERR_CRYPTO;
    if (p256_keypair_from_raw(priv, pub, &pkey) != PUSHC_OK) return PUSHC_ERR_CRYPTO;
    mctx = EVP_MD_CTX_new();
    if (!mctx) { err = PUSHC_ERR_NOMEM; goto done; }
    if (EVP_DigestSignInit(mctx, NULL, EVP_sha256(), NULL, pkey) != 1) goto done;
    if (EVP_DigestSign(mctx, NULL, &der_len, msg, msg_len) != 1) goto done;
    der = (unsigned char *)malloc(der_len);
    if (!der) { err = PUSHC_ERR_NOMEM; goto done; }
    if (EVP_DigestSign(mctx, der, &der_len, msg, msg_len) != 1) goto done;
    pder = der;
    esig = d2i_ECDSA_SIG(NULL, &pder, (long)der_len);
    if (!esig) goto done;
    ECDSA_SIG_get0(esig, &r, &s);
    if (!r || !s) goto done;
    if (BN_bn2binpad(r, sig64, 32) != 32) goto done;
    if (BN_bn2binpad(s, sig64 + 32, 32) != 32) goto done;
    err = PUSHC_OK;
done:
    ECDSA_SIG_free(esig);
    free(der);
    EVP_MD_CTX_free(mctx);
    EVP_PKEY_free(pkey);
    return err;
}

static pushc_err vapid_aud(const char *endpoint, char *aud, size_t aud_cap) {
    const char *p = strstr(endpoint, "://");
    const char *host, *slash;
    size_t n;
    if (!p) return PUSHC_ERR_INVALID;
    host = p + 3;
    slash = host;
    while (*slash && *slash != '/') slash++;
    n = (size_t)(slash - endpoint);
    if (n + 1 > aud_cap) return PUSHC_ERR_INVALID;
    memcpy(aud, endpoint, n);
    aud[n] = '\0';
    return PUSHC_OK;
}

PUSHC_API pushc_err pushc_vapid_build_auth(const pushc_vapid_keys *keys,
                                           const char *endpoint,
                                           const char *sub,
                                           uint64_t exp_unix,
                                           char *auth_header, size_t auth_cap,
                                           char *crypto_key_header, size_t ck_cap) {
    char aud[512], hdr_json[128], body_json[1024];
    char hdr_b64[256], body_b64[1400], sig_b64[256], signing[2048], pub_b64[128];
    uint8_t sig[64];
    size_t n;
    int bn;
    pushc_err err;
    if (!keys || !endpoint || !sub || !auth_header || !crypto_key_header) return PUSHC_ERR_INVALID;
    err = vapid_aud(endpoint, aud, sizeof(aud));
    if (err != PUSHC_OK) return err;
    snprintf(hdr_json, sizeof(hdr_json), "{\"typ\":\"JWT\",\"alg\":\"ES256\"}");
    bn = snprintf(body_json, sizeof(body_json), "{\"aud\":\"%s\",\"exp\":%llu,\"sub\":\"%s\"}",
                  aud, (unsigned long long)exp_unix, sub);
    if (bn < 0 || (size_t)bn >= sizeof(body_json)) return PUSHC_ERR_INVALID;
    err = pushc_b64url_encode((const uint8_t *)hdr_json, strlen(hdr_json), hdr_b64, sizeof(hdr_b64), &n);
    if (err != PUSHC_OK) return err;
    err = pushc_b64url_encode((const uint8_t *)body_json, strlen(body_json), body_b64, sizeof(body_b64), &n);
    if (err != PUSHC_OK) return err;
    snprintf(signing, sizeof(signing), "%s.%s", hdr_b64, body_b64);
    err = ecdsa_sign_p256(keys->private_key, (const uint8_t *)signing, strlen(signing), sig);
    if (err != PUSHC_OK) return err;
    err = pushc_b64url_encode(sig, 64, sig_b64, sizeof(sig_b64), &n);
    if (err != PUSHC_OK) return err;
    err = pushc_b64url_encode(keys->public_key, 65, pub_b64, sizeof(pub_b64), &n);
    if (err != PUSHC_OK) return err;
    snprintf(auth_header, auth_cap, "vapid t=%s.%s.%s, k=%s", hdr_b64, body_b64, sig_b64, pub_b64);
    snprintf(crypto_key_header, ck_cap, "p256ecdsa=%s", pub_b64);
    return PUSHC_OK;
}
