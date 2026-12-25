// Minimal replacement for the bcrypt.h the Blowfish code was written against.
#include <sys/types.h>
#include <stdint.h>
#include <string.h>

#define explicit_bzero(s,n) memset_s(s, n, 0, n)
