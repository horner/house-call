#include "CaptureBridge.h"

#include <arpa/inet.h>
#include <pcap/pcap.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct HCScanner {
    pcap_t *handle;
    int link_type;
};

HCScanner *hc_scanner_open(const char *interface_name, const char *host, int promiscuous, char *error, size_t error_size) {
    char pcap_error[PCAP_ERRBUF_SIZE] = {0};
    char expression[128] = "udp port 5353";
    if (host && host[0] != '\0') {
        struct in_addr ipv4;
        struct in6_addr ipv6;
        if (inet_pton(AF_INET, host, &ipv4) != 1 && inet_pton(AF_INET6, host, &ipv6) != 1) {
            snprintf(error, error_size, "Enter a numeric IPv4 or IPv6 address.");
            return NULL;
        }
        snprintf(expression, sizeof(expression), "(ip or ip6) and host %s", host);
    }
    pcap_t *handle = pcap_open_live(interface_name, 96, promiscuous, 100, pcap_error);
    if (!handle) {
        snprintf(error, error_size, "%s", pcap_error);
        return NULL;
    }

    struct bpf_program filter;
    if (pcap_compile(handle, &filter, expression, 1, PCAP_NETMASK_UNKNOWN) < 0) {
        snprintf(error, error_size, "%s", pcap_geterr(handle));
        pcap_close(handle);
        return NULL;
    }
    int installed = pcap_setfilter(handle, &filter);
    pcap_freecode(&filter);
    if (installed < 0 || pcap_setnonblock(handle, 1, pcap_error) < 0) {
        snprintf(error, error_size, "%s", installed < 0 ? pcap_geterr(handle) : pcap_error);
        pcap_close(handle);
        return NULL;
    }

    HCScanner *scanner = calloc(1, sizeof(*scanner));
    if (!scanner) {
        snprintf(error, error_size, "Unable to allocate capture state");
        pcap_close(handle);
        return NULL;
    }
    scanner->handle = handle;
    scanner->link_type = pcap_datalink(handle);
    return scanner;
}

static void parse_headers(int link_type, const unsigned char *bytes, size_t size, HCPacketInfo *info) {
    size_t ip = 0;
    if (link_type == DLT_EN10MB) {
        if (size < 14) return;
        unsigned int type = ((unsigned int)bytes[12] << 8) | bytes[13];
        ip = 14;
        while (type == 0x8100 || type == 0x88a8) {
            if (size < ip + 4) return;
            type = ((unsigned int)bytes[ip + 2] << 8) | bytes[ip + 3];
            ip += 4;
        }
        if (type != 0x0800 && type != 0x86dd) return;
    } else if (link_type == DLT_NULL || link_type == DLT_LOOP) {
        ip = 4;
    } else if (link_type != DLT_RAW) {
        return;
    }

    if (size <= ip) return;
    if ((bytes[ip] >> 4) == 4 && size >= ip + 20) {
        inet_ntop(AF_INET, bytes + ip + 12, info->source, sizeof(info->source));
        inet_ntop(AF_INET, bytes + ip + 16, info->destination, sizeof(info->destination));
        info->protocol_number = bytes[ip + 9];
    } else if ((bytes[ip] >> 4) == 6 && size >= ip + 40) {
        inet_ntop(AF_INET6, bytes + ip + 8, info->source, sizeof(info->source));
        inet_ntop(AF_INET6, bytes + ip + 24, info->destination, sizeof(info->destination));
        unsigned int next = bytes[ip + 6];
        size_t offset = ip + 40;
        while ((next == 0 || next == 43 || next == 60 || next == 44 || next == 51) && offset + 2 <= size) {
            size_t length = next == 44 ? 8 : next == 51 ? ((size_t)bytes[offset + 1] + 2) * 4
                                                       : ((size_t)bytes[offset + 1] + 1) * 8;
            if (length > size - offset) break;
            next = bytes[offset];
            offset += length;
        }
        info->protocol_number = (int)next;
    }
}

int hc_scanner_read(HCScanner *scanner, HCPacketInfo *info, char *error, size_t error_size) {
    struct pcap_pkthdr *header = NULL;
    const unsigned char *bytes = NULL;
    int result = pcap_next_ex(scanner->handle, &header, &bytes);
    if (result < 0) snprintf(error, error_size, "%s", pcap_geterr(scanner->handle));
    if (result != 1) return result;

    info->wire_size = header->len;
    info->timestamp = (double)header->ts.tv_sec + (double)header->ts.tv_usec / 1000000.0;
    info->protocol_number = -1;
    info->source[0] = info->destination[0] = '\0';
    parse_headers(scanner->link_type, bytes, header->caplen, info);
    return 1;
}

int64_t hc_scanner_dropped(HCScanner *scanner) {
    struct pcap_stat stats;
    return pcap_stats(scanner->handle, &stats) == 0 ? (int64_t)stats.ps_drop : -1;
}

void hc_scanner_close(HCScanner *scanner) {
    if (scanner) {
        pcap_close(scanner->handle);
        free(scanner);
    }
}
