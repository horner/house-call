#ifndef HOUSE_CALL_CAPTURE_BRIDGE_H
#define HOUSE_CALL_CAPTURE_BRIDGE_H

#include <stdint.h>
#include <stddef.h>

typedef struct HCScanner HCScanner;
typedef struct {
    uint32_t wire_size;
    double timestamp;
    int protocol_number;
    char source[64];
    char destination[64];
} HCPacketInfo;

// The caller owns the returned scanner. Only the capture worker accesses it.
HCScanner *hc_scanner_open(const char *interface_name, const char *host, int promiscuous, char *error, size_t error_size);
int hc_scanner_read(HCScanner *scanner, HCPacketInfo *info, char *error, size_t error_size);
int64_t hc_scanner_dropped(HCScanner *scanner);
void hc_scanner_close(HCScanner *scanner);

#endif
