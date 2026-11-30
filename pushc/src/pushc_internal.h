#ifndef PUSHC_INTERNAL_H
#define PUSHC_INTERNAL_H

#include "pushc.h"

#include <curl/curl.h>
#include <openssl/evp.h>

#include <stddef.h>
#include <stdint.h>

struct pushc_ws {
    CURL *easy;
    char *uaid;
    int connected;
};

char *pushc__strdup(const char *s);

pushc_err pushc__rand(uint8_t *buf, size_t len);
pushc_err pushc__sha256(const uint8_t *in, size_t in_len, uint8_t out[32]);
pushc_err pushc__hkdf_sha256(const uint8_t *salt, size_t salt_len,
                             const uint8_t *ikm, size_t ikm_len,
                             const uint8_t *info, size_t info_len,
                             uint8_t *okm, size_t okm_len);
pushc_err pushc__p256_generate(uint8_t priv[32], uint8_t pub[65]);
pushc_err pushc__p256_public_from_private(const uint8_t priv[32], uint8_t pub[65]);
pushc_err pushc__ecdh_p256(const uint8_t priv[32], const uint8_t pub[65], uint8_t shared[32]);
pushc_err pushc__aes128gcm_encrypt(const uint8_t key[16], const uint8_t nonce[12],
                                   const uint8_t *pt, size_t pt_len,
                                   uint8_t *ct, size_t ct_cap, size_t *ct_len);
pushc_err pushc__aes128gcm_decrypt(const uint8_t key[16], const uint8_t nonce[12],
                                   const uint8_t *ct, size_t ct_len,
                                   uint8_t *pt, size_t pt_cap, size_t *pt_len);
pushc_err pushc__ecdsa_p256_sha256_sign(const uint8_t priv[32],
                                        const uint8_t *msg, size_t msg_len,
                                        uint8_t sig[64]);

pushc_err pushc__ece_aes128gcm_encrypt(const uint8_t recipient_pub[65],
                                       const uint8_t auth[16],
                                       const uint8_t *plaintext, size_t plaintext_len,
                                       uint8_t **out, size_t *out_len);
pushc_err pushc__ece_aes128gcm_decrypt(const uint8_t recipient_priv[32],
                                       const uint8_t recipient_pub[65],
                                       const uint8_t auth[16],
                                       const uint8_t *ciphertext, size_t ciphertext_len,
                                       uint8_t **out, size_t *out_len);

pushc_err pushc__proto_build_hello(const char *uaid, char **json_out);
pushc_err pushc__proto_build_register(const char *chid, char **json_out);
pushc_err pushc__proto_build_unregister(const char *chid, char **json_out);
pushc_err pushc__proto_build_ack(const char *chid, const char *version, char **json_out);
pushc_err pushc__proto_parse(const char *json, pushc_msg *out);

#endif /* PUSHC_INTERNAL_H */
