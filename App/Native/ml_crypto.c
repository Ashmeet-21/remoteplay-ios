// Crypto for pairing with a Sunshine / GameStream host, using the OpenSSL inside CChiaki.
// Protocol steps follow Moonlight's open-source clients (GPL-3.0); see SunshineClient.swift.
#include "ml_crypto.h"

#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/pkcs12.h>
#include <openssl/rand.h>
#include <openssl/x509.h>

#include <stdlib.h>
#include <string.h>

static char *bio_to_string(BIO *bio) {
    char *data = NULL;
    long len = BIO_get_mem_data(bio, &data);
    char *out = malloc((size_t)len + 1);
    if (out) { memcpy(out, data, (size_t)len); out[len] = 0; }
    return out;
}

int ml_make_identity(char **cert_pem, char **key_pem, uint8_t **p12, size_t *p12_len) {
    *cert_pem = *key_pem = NULL; *p12 = NULL; *p12_len = 0;
    int ok = -1;
    EVP_PKEY *key = EVP_PKEY_Q_keygen(NULL, NULL, "RSA", (size_t)2048);
    X509 *cert = X509_new();
    BIO *cb = BIO_new(BIO_s_mem()), *kb = BIO_new(BIO_s_mem());
    PKCS12 *pk = NULL;
    if (!key || !cert || !cb || !kb) goto done;

    X509_set_version(cert, 2);
    ASN1_INTEGER_set(X509_get_serialNumber(cert), 0);
    X509_gmtime_adj(X509_getm_notBefore(cert), 0);
    X509_gmtime_adj(X509_getm_notAfter(cert), 60L * 60 * 24 * 365 * 20);
    X509_set_pubkey(cert, key);
    X509_NAME *name = X509_get_subject_name(cert);
    X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC, (const unsigned char *)"NVIDIA GameStream Client", -1, -1, 0);
    X509_set_issuer_name(cert, name);
    if (!X509_sign(cert, key, EVP_sha256())) goto done;

    if (!PEM_write_bio_X509(cb, cert) || !PEM_write_bio_PrivateKey(kb, key, NULL, NULL, 0, NULL, NULL)) goto done;
    *cert_pem = bio_to_string(cb);
    *key_pem = bio_to_string(kb);

    // PKCS#12 so iOS can use the pair as a TLS client identity. The password only wraps the container.
    pk = PKCS12_create(ML_P12_PASSWORD, "RemotePlay", key, cert, NULL, 0, 0, 0, 0, 0);
    if (!pk) goto done;
    int len = i2d_PKCS12(pk, NULL);
    if (len <= 0) goto done;
    *p12 = malloc((size_t)len);
    unsigned char *p = *p12;
    i2d_PKCS12(pk, &p);
    *p12_len = (size_t)len;
    ok = (*cert_pem && *key_pem) ? 0 : -1;
done:
    PKCS12_free(pk); BIO_free(cb); BIO_free(kb); X509_free(cert); EVP_PKEY_free(key);
    return ok;
}

int ml_random(uint8_t *out, size_t len) { return RAND_bytes(out, (int)len) == 1 ? 0 : -1; }

void ml_sha256(const uint8_t *data, size_t len, uint8_t out[32]) {
    unsigned int n = 32;
    EVP_Digest(data, len, out, &n, EVP_sha256(), NULL);
}

int ml_aes128_ecb(const uint8_t key[16], const uint8_t *in, size_t len, uint8_t *out, bool encrypt) {
    if (len % 16) return -1;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int n = 0, ok = ctx
        && EVP_CipherInit_ex(ctx, EVP_aes_128_ecb(), NULL, key, NULL, encrypt ? 1 : 0)
        && EVP_CIPHER_CTX_set_padding(ctx, 0)
        && EVP_CipherUpdate(ctx, out, &n, in, (int)len);
    EVP_CIPHER_CTX_free(ctx);
    return ok ? 0 : -1;
}

int ml_sign_sha256(const char *key_pem, const uint8_t *data, size_t len, uint8_t *sig, size_t *sig_len) {
    BIO *b = BIO_new_mem_buf(key_pem, -1);
    EVP_PKEY *key = PEM_read_bio_PrivateKey(b, NULL, NULL, NULL);
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int ok = key && ctx
        && EVP_DigestSignInit(ctx, NULL, EVP_sha256(), NULL, key)
        && EVP_DigestSign(ctx, sig, sig_len, data, len);
    EVP_MD_CTX_free(ctx); EVP_PKEY_free(key); BIO_free(b);
    return ok ? 0 : -1;
}

static X509 *read_cert(const char *pem) {
    BIO *b = BIO_new_mem_buf(pem, -1);
    X509 *c = PEM_read_bio_X509(b, NULL, NULL, NULL);
    BIO_free(b);
    return c;
}

int ml_verify_sha256(const char *cert_pem, const uint8_t *data, size_t len, const uint8_t *sig, size_t sig_len) {
    X509 *cert = read_cert(cert_pem);
    EVP_PKEY *key = cert ? X509_get_pubkey(cert) : NULL;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int ok = key && ctx
        && EVP_DigestVerifyInit(ctx, NULL, EVP_sha256(), NULL, key)
        && EVP_DigestVerify(ctx, sig, sig_len, data, len) == 1;
    EVP_MD_CTX_free(ctx); EVP_PKEY_free(key); X509_free(cert);
    return ok ? 0 : -1;
}

int ml_cert_signature(const char *cert_pem, uint8_t *out, size_t *out_len) {
    X509 *cert = read_cert(cert_pem);
    if (!cert) return -1;
    const ASN1_BIT_STRING *sig = NULL;
    X509_get0_signature(&sig, NULL, cert);
    int ok = sig && (size_t)sig->length <= *out_len;
    if (ok) { memcpy(out, sig->data, (size_t)sig->length); *out_len = (size_t)sig->length; }
    X509_free(cert);
    return ok ? 0 : -1;
}

int ml_cert_der(const char *cert_pem, uint8_t **der, size_t *der_len) {
    X509 *cert = read_cert(cert_pem);
    *der = NULL; *der_len = 0;
    if (!cert) return -1;
    int len = i2d_X509(cert, NULL);
    if (len > 0 && (*der = malloc((size_t)len))) {
        unsigned char *p = *der;
        i2d_X509(cert, &p);
        *der_len = (size_t)len;
    }
    X509_free(cert);
    return *der ? 0 : -1;
}
