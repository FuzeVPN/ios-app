# Security policy

## Reporting a vulnerability

Report vulnerabilities through
[GitHub's private vulnerability report](https://github.com/FuzeVPN/ios-app/security/advisories/new)
(the **Security** tab, then **Report a vulnerability**). The report is visible
only to the maintainers and to you. Do not disclose credentials, a working
exploit or vulnerability details in a public issue, discussion or pull request.

If that page is unavailable or you cannot use GitHub, use the
[official FuzeVPN website](https://fuzevpn.com) to find the current support
contact and ask for a secure reporting channel before sending sensitive
material.

Include the app version and build number (or the commit SHA), the iOS or
iPadOS version, the device model, the VPN protocol in use, a concise
description, reproducible steps using a test account, and the expected
security impact. Redact tokens, keys, account identifiers, purchase receipts,
IP addresses and any personal data. Maintainers may ask for a minimal
synthetic reproduction.

## Supported versions

No iOS version has been released yet. Until then, report problems found in
the current `main` branch and give the commit SHA. Once the app is on the App
Store, security fixes are released only as a new version; earlier versions are
not patched separately. Development builds, unsigned builds and forks are not
supported.

## Scope

This repository contains the iOS client: the Flutter interface shared with the
Android client, the native Swift application, the packet tunnel network
extension and its engines, and the build tooling. The hosted FuzeVPN backend,
the VPN servers and third-party VPN implementations (amneziawg-go, Xray-core,
OpenVPN 3 Core, OpenSSL) are maintained separately. If a finding concerns an
upstream component, identify that component and its version. Findings in the
shared Flutter interface may also affect the
[Android client](https://github.com/FuzeVPN/android-app); one report is enough.

Do not test other users' accounts or infrastructure without authorization.
This policy does not promise a fixed response time.
