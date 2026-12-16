#ifndef CSMC_H
#define CSMC_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opens a connection to the AppleSMC service. Returns 0 on failure.
uint32_t csmc_open(void);
void csmc_close(uint32_t connection);

/// Reads a key. On success returns 0 and fills type (four-char code), size and up to 32 bytes.
int csmc_read(uint32_t connection, uint32_t key, uint32_t *type, uint32_t *size, uint8_t bytes[32]);

/// Writes a key. Requires root. Returns 0 on success.
int csmc_write(uint32_t connection, uint32_t key, const uint8_t *bytes, uint32_t size);

/// Number of keys the SMC exposes (key "#KEY").
uint32_t csmc_key_count(uint32_t connection);

/// Key name at an index, for enumerating sensors. Returns 0 on success.
int csmc_key_at_index(uint32_t connection, uint32_t index, uint32_t *key);

/// Only type and size, without reading the value.
int csmc_key_info(uint32_t connection, uint32_t key, uint32_t *type, uint32_t *size);

#ifdef __cplusplus
}
#endif

#endif
