#ifndef HM_BCRYPT_PBKDF_H
#define HM_BCRYPT_PBKDF_H

#include <stddef.h>
#include <stdint.h>

/// OpenSSH's bcrypt_pbkdf (used for passphrase-protected private keys). Returns 0 on success.
int hm_bcrypt_pbkdf(const unsigned char *pass, size_t passlen, const uint8_t *salt, size_t saltlen,
                    uint8_t *key, size_t keylen, unsigned int rounds);

#endif
