// Pairing crypto for Sunshine / GameStream hosts (OpenSSL). All buffers returned by ml_* are freed with free().
#ifndef ML_CRYPTO_H
#define ML_CRYPTO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define ML_P12_PASSWORD "remoteplay" // wraps the PKCS#12 container only; the container itself sits in the Keychain

// New RSA-2048 key + self-signed client certificate (PEM), and the same pair as PKCS#12 for iOS TLS.
int ml_make_identity(char **cert_pem, char **key_pem, uint8_t **p12, size_t *p12_len);
int ml_random(uint8_t *out, size_t len);
void ml_sha256(const uint8_t *data, size_t len, uint8_t out[32]);
int ml_aes128_ecb(const uint8_t key[16], const uint8_t *in, size_t len, uint8_t *out, bool encrypt); // len % 16 == 0
int ml_sign_sha256(const char *key_pem, const uint8_t *data, size_t len, uint8_t *sig, size_t *sig_len);
int ml_verify_sha256(const char *cert_pem, const uint8_t *data, size_t len, const uint8_t *sig, size_t sig_len);
int ml_cert_signature(const char *cert_pem, uint8_t *out, size_t *out_len); // the certificate's own signature bytes
int ml_cert_der(const char *cert_pem, uint8_t **der, size_t *der_len);      // for pinning the host's TLS certificate

#endif
