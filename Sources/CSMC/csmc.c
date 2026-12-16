// Minimal AppleSMC user client. The struct layout and selector numbers follow the
// long-standing public convention used by open-source SMC tools; Apple does not
// document them. Reading needs no privileges, writing needs root.
#include "csmc.h"

#if defined(__APPLE__)
#include <IOKit/IOKitLib.h>
#include <string.h>

enum {
    kSMCUserClientOpen = 0,
    kSMCUserClientClose = 1,
    kSMCHandleYPCEvent = 2,
    kSMCReadKey = 5,
    kSMCWriteKey = 6,
    kSMCGetKeyFromIndex = 8,
    kSMCGetKeyInfo = 9,
};

typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCParamStruct;

_Static_assert(sizeof(SMCParamStruct) == 80, "SMCParamStruct must be 80 bytes");

static int call(io_connect_t conn, SMCParamStruct *in, SMCParamStruct *out) {
    size_t outSize = sizeof(SMCParamStruct);
    kern_return_t kr = IOConnectCallStructMethod(conn, kSMCHandleYPCEvent, in, sizeof(SMCParamStruct), out, &outSize);
    if (kr != KERN_SUCCESS) return (int)kr;
    if (out->result != 0) return 0x1000 + out->result;
    return 0;
}

uint32_t csmc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return 0;
    io_connect_t conn = 0;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) return 0;
    return (uint32_t)conn;
}

void csmc_close(uint32_t connection) {
    if (connection) IOServiceClose((io_connect_t)connection);
}

int csmc_key_info(uint32_t connection, uint32_t key, uint32_t *type, uint32_t *size) {
    SMCParamStruct in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = key;
    in.data8 = kSMCGetKeyInfo;
    int r = call((io_connect_t)connection, &in, &out);
    if (r) return r;
    if (type) *type = out.keyInfo.dataType;
    if (size) *size = out.keyInfo.dataSize;
    return 0;
}

int csmc_read(uint32_t connection, uint32_t key, uint32_t *type, uint32_t *size, uint8_t bytes[32]) {
    uint32_t t = 0, s = 0;
    int r = csmc_key_info(connection, key, &t, &s);
    if (r) return r;
    if (s > 32) s = 32;
    SMCParamStruct in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = key;
    in.keyInfo.dataSize = s;
    in.data8 = kSMCReadKey;
    r = call((io_connect_t)connection, &in, &out);
    if (r) return r;
    if (type) *type = t;
    if (size) *size = s;
    memcpy(bytes, out.bytes, 32);
    return 0;
}

int csmc_write(uint32_t connection, uint32_t key, const uint8_t *bytes, uint32_t size) {
    uint32_t t = 0, s = 0;
    int r = csmc_key_info(connection, key, &t, &s);
    if (r) return r;
    if (size != s || size > 32) return -2;
    SMCParamStruct in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = key;
    in.keyInfo.dataSize = s;
    in.data8 = kSMCWriteKey;
    memcpy(in.bytes, bytes, size);
    return call((io_connect_t)connection, &in, &out);
}

uint32_t csmc_key_count(uint32_t connection) {
    uint32_t type = 0, size = 0;
    uint8_t bytes[32] = {0};
    // '#KEY'
    if (csmc_read(connection, 0x234B4559, &type, &size, bytes)) return 0;
    return ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | bytes[3];
}

int csmc_key_at_index(uint32_t connection, uint32_t index, uint32_t *key) {
    SMCParamStruct in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.data8 = kSMCGetKeyFromIndex;
    in.data32 = index;
    int r = call((io_connect_t)connection, &in, &out);
    if (r) return r;
    *key = out.key;
    return 0;
}

#else
// Non-Apple builds (Linux CI linting): stubs that always fail.
uint32_t csmc_open(void) { return 0; }
void csmc_close(uint32_t c) { (void)c; }
int csmc_read(uint32_t c, uint32_t k, uint32_t *t, uint32_t *s, uint8_t b[32]) { (void)c; (void)k; (void)t; (void)s; (void)b; return -1; }
int csmc_write(uint32_t c, uint32_t k, const uint8_t *b, uint32_t s) { (void)c; (void)k; (void)b; (void)s; return -1; }
uint32_t csmc_key_count(uint32_t c) { (void)c; return 0; }
int csmc_key_at_index(uint32_t c, uint32_t i, uint32_t *k) { (void)c; (void)i; (void)k; return -1; }
int csmc_key_info(uint32_t c, uint32_t k, uint32_t *t, uint32_t *s) { (void)c; (void)k; (void)t; (void)s; return -1; }
#endif
