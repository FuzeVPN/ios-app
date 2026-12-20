// SPDX-License-Identifier: MPL-2.0

//go:build cgo

package main

/*
#include <netdb.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>

// Copies at most `capacity` addresses getaddrinfo gives for the literal
// `host` (AF_UNSPEC, no flags) into `out`, 16 bytes each, and their length
// (4 or 16) into `lengths`. Returns the number copied.
static int fuze_lookup_literal(const char *host, unsigned char *out, int *lengths, int capacity) {
	struct addrinfo hints;
	struct addrinfo *result = NULL;
	memset(&hints, 0, sizeof(hints));
	hints.ai_family = AF_UNSPEC;
	hints.ai_socktype = SOCK_DGRAM;
	hints.ai_protocol = IPPROTO_UDP;
	if (getaddrinfo(host, NULL, &hints, &result) != 0 || result == NULL) return 0;
	int count = 0;
	for (struct addrinfo *entry = result; entry != NULL && count < capacity; entry = entry->ai_next) {
		if (entry->ai_addr == NULL) continue;
		if (entry->ai_family == AF_INET && entry->ai_addrlen >= (socklen_t)sizeof(struct sockaddr_in)) {
			memcpy(out + 16 * count, &((const struct sockaddr_in *)entry->ai_addr)->sin_addr, 4);
			lengths[count++] = 4;
		} else if (entry->ai_family == AF_INET6 && entry->ai_addrlen >= (socklen_t)sizeof(struct sockaddr_in6)) {
			memcpy(out + 16 * count, &((const struct sockaddr_in6 *)entry->ai_addr)->sin6_addr, 16);
			lengths[count++] = 16;
		}
	}
	freeaddrinfo(result);
	return count;
}
*/
import "C"

import (
	"net/netip"
	"unsafe"
)

const maxLiteralAnswers = 8

// systemIPv4Literal asks the system resolver for the IPv4 literal: on a
// NAT64 network it answers with the synthesized IPv6 address, elsewhere
// with the literal itself. AI_ADDRCONFIG is not set: the provider's own
// tunnel addresses would decide the families.
func systemIPv4Literal(origin netip.Addr) []netip.Addr {
	host := C.CString(origin.String())
	defer C.free(unsafe.Pointer(host))
	var raw [maxLiteralAnswers * 16]C.uchar
	var lengths [maxLiteralAnswers]C.int
	count := int(C.fuze_lookup_literal(host, &raw[0], &lengths[0], maxLiteralAnswers))
	addresses := make([]netip.Addr, 0, max(count, 0))
	for index := 0; index < count && index < maxLiteralAnswers; index++ {
		var value [16]byte
		for offset := range value {
			value[offset] = byte(raw[index*16+offset])
		}
		switch lengths[index] {
		case 4:
			addresses = append(addresses, netip.AddrFrom4([4]byte(value[:4])))
		case 16:
			addresses = append(addresses, netip.AddrFrom16(value))
		}
	}
	return addresses
}
