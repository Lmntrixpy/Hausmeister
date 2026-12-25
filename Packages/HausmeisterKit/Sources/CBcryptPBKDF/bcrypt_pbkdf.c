/*
 * bcrypt_pbkdf from OpenBSD/OpenSSH (as bundled with Citadel), with SHA-512 from CommonCrypto.
 *
 * Copyright (c) 2013 Ted Unangst <tedu@openbsd.org>
 *
 * Permission to use, copy, modify, and distribute this software for any
 * purpose with or without fee is hereby granted, provided that the above
 * copyright notice and this permission notice appear in all copies.
 *
 * THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 * WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 * MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 * ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 * WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 * ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 * OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 */

#define __STDC_WANT_LIB_EXT1__ 1
#include <stdlib.h>
#include <string.h>
#include <CommonCrypto/CommonDigest.h>

#include "hm_bcrypt_pbkdf.h"
#include "blf.h"

#define SHA512_DIGEST_LENGTH 64
#define MINIMUM(a,b) (((a) < (b)) ? (a) : (b))

static void
sha512(uint8_t *out, const uint8_t *in, size_t len)
{
    CC_SHA512(in, (CC_LONG)len, out);
}

#define BCRYPT_WORDS 8
#define BCRYPT_HASHSIZE (BCRYPT_WORDS * 4)

static void
bcrypt_hash(uint8_t *sha2pass, uint8_t *sha2salt, uint8_t *out)
{
    blf_ctx state;
    uint8_t ciphertext[BCRYPT_HASHSIZE] =
    "OxychromaticBlowfishSwatDynamite";
    uint32_t cdata[BCRYPT_WORDS];
    int i;
    uint16_t j;
    size_t shalen = SHA512_DIGEST_LENGTH;
    
    /* key expansion */
    hm_Blowfish_initstate(&state);
    hm_Blowfish_expandstate(&state, sha2salt, shalen, sha2pass, shalen);
    for (i = 0; i < 64; i++) {
        hm_Blowfish_expand0state(&state, sha2salt, shalen);
        hm_Blowfish_expand0state(&state, sha2pass, shalen);
    }
    
    /* encryption */
    j = 0;
    for (i = 0; i < BCRYPT_WORDS; i++)
            cdata[i] = hm_Blowfish_stream2word(ciphertext, sizeof(ciphertext), &j);
    for (i = 0; i < 64; i++)
            hm_blf_enc(&state, cdata, BCRYPT_WORDS / 2);
    
    /* copy out */
    for (i = 0; i < BCRYPT_WORDS; i++) {
        out[4 * i + 3] = (cdata[i] >> 24) & 0xff;
        out[4 * i + 2] = (cdata[i] >> 16) & 0xff;
        out[4 * i + 1] = (cdata[i] >> 8) & 0xff;
        out[4 * i + 0] = cdata[i] & 0xff;
    }
    
    /* zap */
    explicit_bzero(ciphertext, sizeof(ciphertext));
    explicit_bzero(cdata, sizeof(cdata));
    explicit_bzero(&state, sizeof(state));
}

int
hm_bcrypt_pbkdf(const unsigned char *pass, size_t passlen, const uint8_t *salt, size_t saltlen,
                     uint8_t *key, size_t keylen, unsigned int rounds)
{
    uint8_t sha2pass[SHA512_DIGEST_LENGTH];
    uint8_t sha2salt[SHA512_DIGEST_LENGTH];
    uint8_t out[BCRYPT_HASHSIZE];
    uint8_t tmpout[BCRYPT_HASHSIZE];
    uint8_t *countsalt;
    size_t i, j, amt, stride;
    uint32_t count;
    size_t origkeylen = keylen;
    
    /* nothing crazy */
    if (rounds < 1)
        goto bad;
    if (passlen == 0 || saltlen == 0 || keylen == 0 ||
        keylen > sizeof(out) * sizeof(out) || saltlen > 1<<20)
        goto bad;
    if ((countsalt = calloc(1, saltlen + 4)) == NULL)
        goto bad;
    stride = (keylen + sizeof(out) - 1) / sizeof(out);
    amt = (keylen + stride - 1) / stride;
    
    memcpy(countsalt, salt, saltlen);
    
    /* collapse password */
    sha512(sha2pass, pass, passlen);
    
    /* generate key, sizeof(out) at a time */
    for (count = 1; keylen > 0; count++) {
        countsalt[saltlen + 0] = (count >> 24) & 0xff;
        countsalt[saltlen + 1] = (count >> 16) & 0xff;
        countsalt[saltlen + 2] = (count >> 8) & 0xff;
        countsalt[saltlen + 3] = count & 0xff;
        
        /* first round, salt is salt */
        sha512(sha2salt, countsalt, saltlen + 4);
        
        bcrypt_hash(sha2pass, sha2salt, tmpout);
        memcpy(out, tmpout, sizeof(out));
        
        for (i = 1; i < rounds; i++) {
            /* subsequent rounds, salt is previous output */
            sha512(sha2salt, tmpout, sizeof(tmpout));
            bcrypt_hash(sha2pass, sha2salt, tmpout);
            for (j = 0; j < sizeof(out); j++)
                    out[j] ^= tmpout[j];
        }
        
        /*
         * pbkdf2 deviation: output the key material non-linearly.
         */
        amt = MINIMUM(amt, keylen);
        for (i = 0; i < amt; i++) {
            size_t dest = i * stride + (count - 1);
            if (dest >= origkeylen)
                break;
            key[dest] = out[i];
        }
        keylen -= i;
    }
    
    /* zap */
//    freezero(countsalt, saltlen + 4);
    free(countsalt);
    explicit_bzero(out, sizeof(out));
    explicit_bzero(tmpout, sizeof(tmpout));
    
    return 0;
    
bad:
    /* overwrite with random in case caller doesn't check return code */
#ifdef __APPLE__
    arc4random_buf(key, keylen);
#else
    getentropy(key, keylen);
#endif
    return -1;
}

