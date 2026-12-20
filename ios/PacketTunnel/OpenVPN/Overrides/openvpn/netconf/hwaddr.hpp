// SPDX-License-Identifier: MPL-2.0
#pragma once

#include <openvpn/addr/ip.hpp>
#include <string>

namespace openvpn {
// The upstream iOS implementation imports UIKit and sends identifierForVendor
// as IV_HWADDR. Keep the Core translation unit pure C++ and omit that field.
inline std::string get_hwaddr(const IP::Addr &) {
    return {};
}
}  // namespace openvpn
