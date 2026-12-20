#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    echo "error: building OpenVPN for iOS requires macOS and Xcode" >&2
    exit 1
fi

tools="$(cd "$(dirname "$0")" && pwd -P)"
exec /usr/bin/python3 -I "$tools/lib/openvpn.py" "$@"
