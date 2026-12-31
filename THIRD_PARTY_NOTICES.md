# Notices des composants tiers de FuzeVPN pour iOS

L’écran « Licences des composants » réunit les notices fournies par Flutter
et les textes des répertoires [assets/licenses](assets/licenses/),
[assets/fonts](assets/fonts/) et [licenses](licenses/). Les versions ci-dessous
correspondent aux sources épinglées. Vérifier également l’archive de
distribution pour chaque version publiée. Voir [LICENSING.md](LICENSING.md)
pour les conditions du code original et la disponibilité des sources.

## Application et extension

| Composant | Version | Licence ou provenance |
| --- | --- | --- |
| Flutter, Dart, flutter_localizations | 3.47.8, Dart 3.13.7 | Notices du SDK et des paquets dans `NOTICES.Z` |
| Modèles iOS issus de Flutter | 3.47.8 | [BSD-3-Clause](licenses/Flutter-BSD-3-Clause.txt), Copyright 2014 The Flutter Authors |
| intl, crypto, qr | 0.20.3, 3.0.7, 4.0.1 | BSD-3-Clause |
| url_launcher, url_launcher_ios, url_launcher_platform_interface | 6.3.2, 6.4.1, 2.3.2 | BSD-3-Clause |
| Go, bibliothèque standard et runtime | 1.27.5 | [BSD-3-Clause](assets/licenses/GO.txt) et [notices complémentaires](licenses/fuzeengine-NOTICES.txt) |
| amneziawg-go | [v3.1.20260814](https://github.com/amnezia-vpn/amneziawg-go/tree/1b86b2ae0e493e7ea93f8c1a0f0cb6735b1551f1) | [MIT](assets/licenses/AMNEZIAWG-GO.txt), WireGuard et AmneziaWG 3.1 |
| Éléments adaptés d’amneziawg-windows | `ios/engine/tunnel.go` et `stats.go` | MIT, Copyright (C) 2019-2021 WireGuard LLC. All Rights Reserved. |
| Xray-core | [26.11.9](https://github.com/XTLS/Xray-core/tree/676eaf66f8f05d4d558ee7a74b4736623d3feeb9) | MPL-2.0, [correctif iOS](ios/engine/xray-ios.patch) pour le mode Furtif |
| OpenVPN 3 Core | [3.12_git (`master`, commit 566cd3a5, fusion de `release/3.11.8`)](https://github.com/OpenVPN/openvpn3/tree/566cd3a5e9edaa835911468dc1e6c4cae2af143e) | [Option MPL-2.0](licenses/OpenVPN3-NOTICES.txt) |
| OpenSSL | 3.5.10 | Apache-2.0 |
| Asio | 1.36.0 | BSL-1.0, Copyright (c) 2003-2025 Christopher M. Kohlhoff |
| fmt | 12.2.0 | MIT, Copyright (c) 2012 - present, Victor Zverovich and {fmt} contributors |
| LZ4 | 1.10.0 | BSD-2-Clause, Copyright (c) 2011-2020, Yann Collet |

Les dépendances Dart sont verrouillées dans [pubspec.lock](pubspec.lock).
L’application utilise les frameworks système d’iOS, notamment NetworkExtension,
Security, CryptoKit, StoreKit, AuthenticationServices et WebKit. La connexion
Google passe par le navigateur d’authentification du système. La vérification
Turnstile s’exécute dans une vue web.

### OpenVPN 3 Core

Le fichier [OpenVPN3-NOTICES.txt](licenses/OpenVPN3-NOTICES.txt) regroupe
`LICENSE.md` et `LICENSES/MPL-2.0.txt` d’OpenVPN 3 Core, `LICENSE.txt`
d’OpenSSL, `asio/COPYING` et `asio/LICENSE_1_0.txt` d’Asio, `LICENSE` de fmt
et `lib/LICENSE` de LZ4. Les archives de référence, leurs versions et leurs
empreintes SHA-512 figurent dans [tools/openvpn-pins.json](tools/openvpn-pins.json).
Les sources du pont natif sont dans [ios/PacketTunnel/OpenVPN](ios/PacketTunnel/OpenVPN/).

Le Core compilé n’est pas la version publiée 3.11.8 : c’est le commit
`566cd3a5e9edaa835911468dc1e6c4cae2af143e` de la branche `master`, « Merge
release/3.11.8 into master », qui s’annonce `3.12_git:master`. Il est conservé
parce qu’il contient déjà les correctifs de sécurité de `release/3.11.8`, dont
celui de CVE-2026-106017, et qu’il se compile avec Asio 1.36.0, la version
revue, alors que le tag `release/3.11.8` épingle Asio 1.24.0. Seuls `client`,
`openvpn` et les fichiers de licence de l’archive sont extraits : les correctifs
Asio du répertoire `deps` d’OpenVPN 3, dont celui pour NAT64 sur Apple, ne sont
pas appliqués et `ASIO_APPLE_NAT64` n’est pas défini. Pour le suivi des
vulnérabilités, considérer les avis de sécurité de `master` **et** ceux de la
ligne 3.11.x : un correctif publié sur l’une n’est pas forcément présent dans
ce commit.

### Modules de libfuzeengine.a

Les versions et empreintes des modules sont conservées dans
[ios/engine/go.mod](ios/engine/go.mod) et [ios/engine/go.sum](ios/engine/go.sum).
Le tableau reprend les modules supplémentaires recensés par `go list -deps`
avec `GOOS=ios`, `CGO_ENABLED=1`, le tag `fuzevpn_xray_patched` et les
architectures Go `arm64` et `amd64`.

| Module | Version | Licence déclarée / retenue |
| --- | --- | --- |
| `github.com/xtls/xray-core` | v1.260327.1-0.20261109052709-676eaf66f8f0 | MPL-2.0 |
| `github.com/xtls/reality` | v0.0.0-20261108101329-4bb46b2afd8b | MPL-2.0, code dérivé de Go sous BSD-3-Clause (`LICENSE-Go`) |
| `layeh.com/gopher-luar` | v1.0.11 | MPL-2.0 |
| `github.com/juju/ratelimit` | v1.0.2 | LGPL-3.0, avec l’exception de liaison statique ou dynamique de Canonical |
| `github.com/refraction-networking/utls` | v1.8.3-0.20261108164504-a13c59ffe98b | BSD-3-Clause (et `dicttls/LICENSE`, BSD-3-Clause) |
| `github.com/apernet/quic-go` / `github.com/quic-go/qpack` | v0.61.1-0.20260806010916-184d081eef3e / v0.6.0 | MIT / MIT |
| `google.golang.org/grpc` | v1.85.0 | Apache-2.0, avec `NOTICE.txt` |
| `google.golang.org/protobuf` | v1.36.12 | BSD-3-Clause |
| `github.com/klauspost/compress` | v1.20.2 | BSD-3-Clause, Apache-2.0 et MIT pour certains paquets (texte unique `LICENSE`) |
| `github.com/klauspost/cpuid/v2` | v2.4.2 | MIT |
| `github.com/miekg/dns` | v1.1.73 | BSD-3-Clause |
| `github.com/google/uuid` / `github.com/gorilla/websocket` | v1.6.0 / v1.5.3 | BSD-3-Clause / BSD-2-Clause |
| `github.com/pires/go-proxyproto` | v0.16.0 | Apache-2.0 |
| `github.com/yuin/gopher-lua` / `github.com/molecule-man/go-brrr` / `lukechampine.com/blake3` | v1.1.2 / v1.2.0 / v1.4.1 | MIT |
| `go4.org/netipx` | v0.0.0-20231129151722-fdeea329fbba | BSD-3-Clause |
| `golang.org/x/crypto` / `net` / `sys` / `text` / `sync` | v0.60.0 / v0.64.0 / v0.50.0 / v0.44.0 / v0.25.0 | BSD-3-Clause |
| `golang.org/x/exp` / `golang.org/x/crypto/x509roots/fallback` | v0.0.0-20240506185415-9bf2ced13842 / v0.0.0-20261020153306-9f2b28d4331a | BSD-3-Clause |

Le [correctif AmneziaWG](ios/engine/amneziawg-ios.patch) s’applique à deux
fichiers du module MIT. `conn/bind_std.go` rétablit la longueur de l’adresse
avant de copier une destination IPv6. `device/timers.go` synchronise la prise
en compte de l’échéance lors du réarmement.

Le [correctif Xray-core](ios/engine/xray-ios.patch) s’applique à six fichiers
sous MPL-2.0. Les empreintes des fichiers obtenus figurent dans
[tools/dependency-pins.json](tools/dependency-pins.json).

- `app/proxyman/inbound/worker.go` ajuste les files UDP et sépare les flux
  quand le système réattribue le même port à une nouvelle socket.
- `transport/pipe/pipe.go` et `transport/pipe/impl.go` ajoutent une limite en
  nombre de tampons à ces files.
- `transport/internet/reality/reality.go` ferme la connexion après un échec
  de négociation REALITY.
- `common/platform/platform.go` neutralise les paramètres d’environnement Xray.
- `transport/internet/splithttp/dialer.go` sépare les caches XHTTP par relais.

L’extension utilise [github.com/juju/ratelimit v1.0.2](https://github.com/juju/ratelimit/tree/v1.0.2)
de Canonical Ltd., Copyright (C) 2015, sous LGPL-3.0 avec son exception de
liaison. Le [texte fourni dans l’application](assets/licenses/JUJU-RATELIMIT.txt)
reproduit l’exception de Canonical, la LGPL version 3 et la GPL version 3.

Les [notices complémentaires du moteur](licenses/fuzeengine-NOTICES.txt)
reproduisent les mentions des fichiers sources, les textes `PATENTS` et
les licences du code et des données adaptés par Go et ses dépendances.
Elles couvrent notamment les emprunts à V2Ray, Hysteria, quic-go, QUICHE,
Brotli, Zstandard, aux données Unicode et aux certificats racines de Mozilla.
Les notices des modules, dont le `NOTICE.txt` de gRPC, figurent dans
[assets/licenses](assets/licenses/).

## Ressources visuelles et noms de pays

| Ressource | Version locale | Licence et fichier conservé |
| --- | --- | --- |
| Archivo, police variable | 2.001, table de noms du TTF | OFL-1.1, `assets/fonts/Archivo-OFL.txt` |
| IBM Plex Mono, Regular et SemiBold | 2.3, tables de noms des TTF | OFL-1.1, `assets/fonts/IBMPlexMono-OFL.txt` |
| Noto Sans Arabic, police variable de repli | 2.012, table de noms du TTF | OFL-1.1, `assets/fonts/NotoSansArabic-OFL.txt` |
| Google Sans, police variable du bouton Google | 14.000, révision `08f2ac800`, table de noms du TTF | OFL-1.1, `assets/fonts/GoogleSans-OFL.txt`, notice de marques `assets/fonts/GoogleSans-TRADEMARKS.md` |
| Logo Google « G » officiel | PNG public téléchargé le 5 octobre 2026 | Ressource de marque Google, [règles Sign in with Google](https://developers.google.com/identity/branding-guidelines), sans licence open source attribuée au logo dans cet inventaire |
| Drapeaux Twemoji | v14.0.2 | CC-BY-4.0, `assets/licenses/TWEMOJI.txt` |
| Noms de pays Unicode CLDR | 47.0.0 | Unicode-3.0, `assets/licenses/UNICODE.txt` |
| Décomposition canonique et classes combinatoires Unicode | 16.0.0 | Unicode-3.0, `assets/licenses/UNICODE.txt` |

Archivo — Copyright 2020 The Archivo Project Authors
([projet amont](https://github.com/Omnibus-Type/Archivo)). IBM Plex Mono —
Copyright 2017 IBM Corp., nom réservé « Plex ». La révision de téléchargement
amont des trois TTF n’est pas consignée localement.

Noto Sans Arabic — Copyright 2022 The Noto Project Authors. Police variable
inchangée du [dépôt officiel Google Fonts](https://github.com/google/fonts/tree/8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5/ofl/notosansarabic),
révision `8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5`. Elle complète Archivo
et IBM Plex Mono pour les caractères arabes, persans et ourdous. Les sources
du [projet Noto Arabic](https://github.com/notofonts/arabic) sont référencées
par les métadonnées Google Fonts au commit
`6c8320740db19efbb3127c3697b0ee5d0fa62319`. Les URL de téléchargement et
empreintes du TTF et de sa licence sont conservées dans
`licenses/NotoSansArabic-source.json`.

Google Sans — Copyright 2025 The Google Sans Project Authors
([projet amont](https://github.com/googlefonts/googlesans)). Le TTF est copié
sans modification depuis le [dépôt officiel Google Fonts](https://github.com/google/fonts/tree/main/ofl/googlesans).
Sa licence OFL et sa notice de marques sont conservées avec la police dans
`assets/fonts/`. La police reste dans les sources, mais l’application ne
l’embarque pas tant que la connexion Google est désactivée sur iOS.
« Google » et « Google Sans » sont des marques de Google LLC.
La licence de la police ne confère pas de droit général sur ces marques.
SHA-256 du TTF —
`d0a87d835a944b8b40d0e82a5651bb59ab97b936a2aeed5946eb57e7b2a3a90a`.

Le logo `assets/images/google-g.png` provient de la
[ressource officielle Google Identity](https://developers.google.com/static/identity/images/g-logo.png),
sans recoloration ni retouche. Il est utilisé uniquement pour le bouton de
connexion Google, selon les [règles de présentation Google](https://developers.google.com/identity/branding-guidelines).
Ces règles couvrent le logo en couleur, les proportions, le texte et les thèmes
du bouton. SHA-256 du PNG —
`d1ce9c2af0b10a7333abc99bc706f9a6a199e5b65bf3e3009624f076b8638e6a`.

Les illustrations de drapeaux proviennent de
[Twemoji](https://github.com/twitter/twemoji), arbre
`7a3dad4a4da30497093dab22eafba135f02308e1` du tag v14.0.2. Les PNG sont
copiés par `tools/prepare_country_assets.py`, sans retouche prévue par ce
script. Le fichier `assets/licenses/country-assets.json` en conserve les SHA-256.
Les noms CLDR proviennent de
[unicode-org/cldr-json](https://github.com/unicode-org/cldr-json) et alimentent
`lib/core/country_data.dart`. Les traductions additionnelles de l’application
ne sont pas présentées comme des copies intégrales de CLDR.

Les tables de recherche dans `lib/core/unicode_nfd_data.dart` proviennent de
la base Unicode 16.0.0 fournie par `unicodedata` de Python 3.14.
Pour les vérifier hors ligne, utiliser `python3.14 tools/generate_unicode_nfd.py --check`.
La même commande sans `--check` les régénère. Le client et ses tests Dart
utilisent directement les tables livrées.

Le nom et l’emblème FuzeVPN relèvent des marques du projet. Ils ne sont pas
soumis au même droit de réutilisation que le code propre MPL. Les marques et
le logo Google restent distincts. Voir [LICENSING.md](LICENSING.md).
