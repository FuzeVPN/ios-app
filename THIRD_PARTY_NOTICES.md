# Notices des composants tiers — FuzeVPN Android

Audit de qualification du 14 octobre 2026 : [Q030](docs/VALIDATION.md#q030), [Q031](docs/VALIDATION.md#q031), [Q032](docs/VALIDATION.md#q032), [Q033](docs/VALIDATION.md#q033).


Inventaire de sources **0.2.10+74016**, audité le **14 octobre 2026** à
partir des fichiers conservés et des sources primaires indiquées, puis mis à
jour le **29 octobre 2026** pour l’état épinglé du moteur WireGuard (AAR,
wireguard-go, Go) relu dans le dépôt, puis le **5 décembre 2026** pour le moteur
du mode furtif (Xray-core et les modules Go qu’il lie à `libwg-go.so`).
La mise à jour du **12 décembre 2026** ajoute AmneziaWG 3.1 pour la version 1.3.1.
[LICENSING.md](LICENSING.md) distingue le code propre MPL-2.0, ses exceptions,
les composants tiers et les marques. Les versions actuelles sont celles de ce
document et du SBOM release régénéré par `tools/generate_release_sbom.py`
(voir [docs/SBOM.release.md](docs/SBOM.release.md)). [docs/SBOM.spdx.json](docs/SBOM.spdx.json)
reste l’inventaire **historique** de l’audit du 14 octobre : il décrit l’ancien
moteur WireGuard et n’est pas mis à jour. Ces inventaires distinguent les
dépendances déclarées, les outils de développement, les ressources et les
paquets multiplateformes résolus par Pub ; aucun ne constitue à lui seul un
relevé des composants d’un APK donné.

## Composants de l’application

| Composant | Version ou révision | Licence déclarée / retenue | Usage |
| --- | --- | --- | --- |
| Flutter SDK | 3.47.8 (Dart 3.13.7) | BSD-3-Clause, avec notices de ses composants | Interface et runtime |
| flutter_localizations | SDK Flutter 3.47.8 | Voir les notices du SDK | Localisation Flutter |
| intl | 0.20.3 | BSD-3-Clause | Formats et localisation |
| crypto | 3.0.7 | BSD-3-Clause | Empreintes Dart |
| url_launcher | 6.3.2 | BSD-3-Clause | Liens publics |
| url_launcher_android | 6.3.32 | BSD-3-Clause | Implémentation Android |
| url_launcher_platform_interface | 2.3.2 | BSD-3-Clause | Interface du plugin |
| qr | 4.0.1 | BSD-3-Clause | QR code des liens publics (TV sans navigateur) |
| WireGuard Android Tunnel local | 1.0.20260102-fuzevpn-fgs | Apache-2.0 pour le tunnel Java ; notices natives distinctes | Service VPN partagé et démarrage protégé |
| wireguard-go | v0.0.0-20261024220952-b3bc704ef0ee (commit `b3bc704ef0ee21a36298601a9e1e5ff90377ac52`) | MIT | Moteur Go, via le pont natif modifié |
| AmneziaWG Android | v3.1.20260814 (commit [`5c16489e2cd9ed3a0a7a27c7445bba5238132f86`](https://github.com/amnezia-vpn/amneziawg-android/tree/5c16489e2cd9ed3a0a7a27c7445bba5238132f86)) | Apache-2.0 | Adaptation du tunnel Java et du pont JNI/Go au service VPN partagé |
| `github.com/amnezia-vpn/amneziawg-go/v3` | v3.1.20260814 (commit [`1b86b2ae0e493e7ea93f8c1a0f0cb6735b1551f1`](https://github.com/amnezia-vpn/amneziawg-go/tree/1b86b2ae0e493e7ea93f8c1a0f0cb6735b1551f1)) | MIT | Moteur AmneziaWG 3.1 en espace utilisateur, lié à `libwg-go.so` |
| Xray-core | v1.260327.1-0.20261109052709-676eaf66f8f0 (commit `676eaf66f8f05d4d558ee7a74b4736623d3feeb9`, 26.11.9) | MPL-2.0, deux fichiers modifiés et publiés avec leur correctif | Mode furtif (VLESS + REALITY), lié à `libwg-go.so`. Voir « Moteur furtif » ci-dessous |
| wireguard-tools | e2ecaaa739144997ccff89d6ad6ec81698ea6ced | GPL-2.0-only ; nombreux fichiers GPL-2.0-only OR MIT, netlink LGPL-2.1-or-later | Outils `libwg.so` / `libwg-quick.so` conservés dans l’AAR, exclus de l’APK et de l’AAB (`packaging.jniLibs.excludes`) : non livrés |
| OpenVPN 3 Core | 28469efe3ae770268b2b5c6aa607ed1489e101f0, avec le rétroportage amont de CVE-2026-106017 (`patches/openvpn3`) | MPL-2.0, option retenue | Moteur JNI et XKey amont |
| OpenSSL | 3.5.9 | Apache-2.0 | TLS et cryptographie OpenVPN |
| Asio | 1.36.0 | BSL-1.0 | E/S, avec les six patches maintenus par OpenVPN |
| fmt | 12.1.0 | MIT | Formatage du Core |
| lz4 | 1.10.0 | BSD-2-Clause | Dépendance du Core |
| AndroidX Core KTX | 1.16.0 à la compilation, 1.17.0 au runtime release (`app-patched.lockfile`) | Apache-2.0 | API Android |
| AndroidX annotation / collection | 1.9.1 à la compilation, 1.10.0 au runtime release / 1.5.0 | Apache-2.0, déclaration des POM officiels | Dépendances explicites de l’AAR |
| Kotlin / Coroutines Android | 2.3.20 / 1.10.2 | Apache-2.0 | Code et exécution asynchrone |
| Google Play Billing Library | 9.1.0 | Android Software Development Kit License, déclaration du POM ; [conditions officielles](https://developer.android.com/studio/terms.html) | Prérequis de facturation Google Play |
| AndroidX Credential Manager / Credential Manager Play Services Auth | 1.6.0 / 1.6.0 | Apache-2.0, déclaration des POM et textes inclus dans les AAR | Sélection native du compte Google et pont Google Play services |
| Google ID Library (`com.google.android.libraries.identity.googleid:googleid`) | 1.2.1 | Android Software Development Kit License, déclaration du POM ; [conditions officielles](https://developer.android.com/studio/terms.html) | Requêtes de connexion Google et lecture de leur résultat |
| Google Play services base / basement / location / tasks / places-placereport | 18.5.0 / 18.9.0 / 19.0.0 / 18.2.0 / 17.0.0 | Android Software Development Kit License, déclaration des POM ; [conditions officielles](https://developer.android.com/studio/terms.html) | Dépendances transitives de Billing |
| Google Play services auth / auth-api-phone / auth-base / auth-blockstore / fido / identity-credentials | 21.1.1 / 18.0.2 / 18.0.10 / 16.4.0 / 21.0.0 / 16.0.0-alpha08 | Android Software Development Kit License, déclaration des six POM ; [conditions officielles](https://developer.android.com/studio/terms.html) | Dépendances transitives de la connexion Google |
| Google DataTransport API / CCT / Runtime | 3.0.0 / 3.1.8 / 3.1.8 | Apache-2.0, déclaration des POM | Dépendances transitives de Billing |
| Firebase encoders / JSON / Proto | 17.0.0 / 18.0.0 / 16.0.0 | Apache-2.0, déclaration des POM | Dépendances transitives de DataTransport |
| javax.inject | 1 | Apache-2.0, déclaration du POM officiel | Dépendance transitive de DataTransport |

Les licences Dart ajoutées ont été relevées dans les notices Flutter générées
présentes lors de cet inventaire. Les autres entrées proviennent des notices,
en-têtes et métadonnées conservés dans le projet. `NOASSERTION` dans le SBOM
signifie qu’aucune conclusion n’a été établie à partir des éléments inspectés.
Les dépendances Gradle transitives et tous les composants internes du moteur
Flutter doivent encore être rapprochés du livrable exact lors d’une diffusion.

Le graphe Billing et Google Auth est verrouillé dans
`android/gradle/dependency-locks/`. Les POM/AAR publics Billing ont été inspectés
le 3 octobre 2026 et ceux du parcours Google Auth le 5 octobre. Le SBOM conserve
les empreintes disponibles et leur contexte d’inspection. Une résolution
Gradle ne prouve pas la présence d’un composant dans l’application optimisée.

Les [POM Credential Manager](https://dl.google.com/dl/android/maven2/androidx/credentials/credentials/1.6.0/credentials-1.6.0.pom),
[Credential Manager Play Services Auth](https://dl.google.com/dl/android/maven2/androidx/credentials/credentials-play-services-auth/1.6.0/credentials-play-services-auth-1.6.0.pom)
et [Google ID](https://dl.google.com/dl/android/maven2/com/google/android/libraries/identity/googleid/googleid/1.2.1/googleid-1.2.1.pom)
du cache Gradle public ont été inspectés le 5 octobre 2026. Les deux AAR
AndroidX conservent leurs licences dans
`META-INF/androidx/credentials/credentials/LICENSE.txt` et
`META-INF/androidx/credentials/credentials-play-services-auth/LICENSE.txt`.
L’AAR Google ID contient `third_party_licenses.json` et
`third_party_licenses.txt` pour ses composants tiers ; ces textes ne changent
pas la licence SDK déclarée pour Google ID lui-même.

Le tableau recense également les six modules `com.google.android.gms`
supplémentaires de ce parcours, avec les versions résolues dans
`android/gradle/dependency-locks/app-patched.lockfile`. Les POM et AAR publics
de ces six versions ont été inspectés dans le cache Gradle le 5 octobre 2026.
Chaque POM déclare la licence SDK Android, et chaque AAR contient
`third_party_licenses.json` et `third_party_licenses.txt` pour ses composants
tiers. Les versions de base, basement, location, tasks et places-placereport
du tableau sont conservées. Cet inventaire des dépendances résolues doit
encore être rapproché du contenu du livrable optimisé, selon la portée du
SBOM décrite ci-dessous.

La licence déclarée par les POM Billing et Google Play services est une
licence SDK personnalisée. Les textes de licence et notices inclus dans
l’AAR Billing sont `third_party_licenses.json` et
`third_party_licenses.txt` ; ce dernier comprend notamment les conditions
« Android SDK Platforms » datées du 10 avril 2009 et des licences distinctes
pour les autres composants. Les [conditions SDK officielles](https://developer.android.com/studio/terms.html)
sont référencées par les POM. Les mentions Apache de composants tiers
conservent leur portée propre ; le SBOM laisse `licenseConcluded` à
`NOASSERTION` pour ces nouveaux paquets.

Les POM officiels [annotation 1.9.1](https://dl.google.com/dl/android/maven2/androidx/annotation/annotation/1.9.1/annotation-1.9.1.pom),
[collection 1.5.0](https://dl.google.com/dl/android/maven2/androidx/collection/collection/1.5.0/collection-1.5.0.pom)
et [javax.inject 1](https://repo.maven.apache.org/maven2/javax/inject/javax.inject/1/javax.inject-1.pom)
déclarent Apache-2.0 ; ils ont été contrôlés le 7 octobre 2026. Le SBOM corrige
l’ancienne absence déclarée de licence pour javax.inject. Les dépendances de
tests AndroidX et Coroutines Test déclarent Apache-2.0 ; JUnit 4.13.2 déclare
EPL-1.0. Le POM JSON-java 20240303 indique « Public Domain » : la conclusion
SPDX reste `NOASSERTION`, avec cette déclaration et son URL dans le SBOM.

## AmneziaWG 3.1

FuzeVPN adapte le backend Java d’AmneziaWG Android et son pont JNI/Go
pour utiliser le service VPN existant. Les sources amont sous Apache-2.0
portent les mentions suivantes.

- `GoBackend.java` — Copyright © 2017-2023 WireGuard LLC. All Rights Reserved.
- `jni.c` — Copyright © 2017-2021 Jason A. Donenfeld <Jason@zx2c4.com>. All Rights Reserved.
- `api-android.go` — Copyright © 2017-2022 Jason A. Donenfeld <Jason@zx2c4.com>. All Rights Reserved.

Le tunnel utilise le module Go en espace utilisateur, sans module noyau
ni outils système AmneziaWG. Le texte [Apache-2.0](assets/licenses/WIREGUARD.txt)
correspond au fichier `COPYING` d’AmneziaWG Android. Le [texte MIT du module
Go](assets/licenses/AMNEZIAWG-GO.txt) conserve la mention « Copyright (C)
2017-2025 WireGuard LLC. All Rights Reserved. » du fichier `LICENSE` amont.

## Moteur furtif : Xray-core et modules Go liés à `libwg-go.so`

Les informations de build Go de chacun des quatre `libwg-go.so` de l’AAR
enregistrent ces modules, en plus de wireguard-go et d’amneziawg-go/v3.
Les versions figurent dans `tunnel/tools/libwg-go/go.sum`. Chaque archive,
ses textes de licence et leurs empreintes sont conservés dans
`android/source-distribution/` et son manifeste.

| Module | Version | Licence déclarée / retenue |
| --- | --- | --- |
| `github.com/xtls/xray-core` | v1.260327.1-0.20261109052709-676eaf66f8f0 | MPL-2.0 |
| `github.com/xtls/reality` | v0.0.0-20261108101329-4bb46b2afd8b | MPL-2.0 ; code dérivé de Go sous BSD-3-Clause (`LICENSE-Go`) |
| `layeh.com/gopher-luar` | v1.0.11 | MPL-2.0 |
| `github.com/juju/ratelimit` | v1.0.2 | LGPL-3.0, avec l’exception de liaison statique ou dynamique de Canonical |
| `github.com/refraction-networking/utls` | v1.8.3-0.20261108164504-a13c59ffe98b | BSD-3-Clause (et `dicttls/LICENSE`, BSD-3-Clause) |
| `github.com/apernet/quic-go` / `github.com/quic-go/qpack` | v0.61.1-0.20260806010916-184d081eef3e / v0.6.0 | MIT / MIT |
| `google.golang.org/grpc` | v1.85.0 | Apache-2.0, avec `NOTICE.txt` |
| `google.golang.org/protobuf` | v1.36.12 | BSD-3-Clause |
| `github.com/klauspost/compress` | v1.20.1 | BSD-3-Clause ; Apache-2.0 et MIT pour certains paquets (texte unique `LICENSE`) |
| `github.com/klauspost/cpuid/v2` | v2.4.2 | MIT |
| `github.com/miekg/dns` | v1.1.73 | BSD-3-Clause |
| `github.com/google/uuid` / `github.com/gorilla/websocket` | v1.6.0 / v1.5.3 | BSD-3-Clause / BSD-2-Clause |
| `github.com/pires/go-proxyproto` | v0.16.0 | Apache-2.0 |
| `github.com/yuin/gopher-lua` / `github.com/molecule-man/go-brrr` / `lukechampine.com/blake3` | v1.1.2 / v1.2.0 / v1.4.1 | MIT |
| `go4.org/netipx` | v0.0.0-20231129151722-fdeea329fbba | BSD-3-Clause |
| `golang.org/x/crypto` / `net` / `sys` / `text` / `sync` | v0.58.0 / v0.62.0 / v0.49.0 / v0.43.0 / v0.24.0 | BSD-3-Clause |
| `golang.org/x/exp` / `golang.org/x/crypto/x509roots/fallback` | v0.0.0-20240506185415-9bf2ced13842 / v0.0.0-20261020153306-9f2b28d4331a | BSD-3-Clause |

Le correctif `xray-udp-queue.patch`, décrit par `xray-udp-queue.json`, agrandit
les files UDP dans `app/proxyman/inbound/worker.go` et rattache le cache XHTTP
à chaque sortie dans `transport/internet/splithttp/dialer.go`. Ces deux fichiers
restent sous MPL-2.0 et sont publiés tels qu’ils sont compilés dans
`android/source-distribution/modified/`, à côté de l’archive inchangée du
module. Le SBOM release les attribue au module, au correctif et aux
bibliothèques qui les incorporent. Les autres fichiers MPL-2.0 (Xray-core,
REALITY, gopher-luar) ne sont pas modifiés ; leurs archives complètes sont
publiées dans la même distribution de sources.

`github.com/juju/ratelimit` est sous LGPL-3.0 ; l’exception de Canonical
dispense, pour une œuvre combinée qui le lie statiquement, de fournir la
« Minimal Corresponding Source » et les informations d’installation (sections
4d et 4e), les autres conditions restant applicables : notice de son usage et
de sa licence, textes de la LGPL-3.0 et de la GPL-3.0 joints. L’écran
« Licences des composants » les affiche ; le texte de la GPL-3.0 y est le texte
officiel de la FSF, SHA-256
`8ceb4b9ee5adedde47b31e975c1d90c73ad27b6b165a1dcd80c7c545eb65b903`, copié sans
modification de la distribution MinGit du SDK Flutter 3.47.8
(`mingw64/share/doc/mpfr/COPYING`). Les sources complètes du module sont dans
la distribution de sources.

## Ressources visuelles et noms de pays

| Ressource | Version locale | Licence et fichier conservé |
| --- | --- | --- |
| Archivo, police variable | 2.001, table de noms du TTF | OFL-1.1 ; `assets/fonts/Archivo-OFL.txt` |
| IBM Plex Mono, Regular et SemiBold | 2.3, tables de noms des TTF | OFL-1.1 ; `assets/fonts/IBMPlexMono-OFL.txt` |
| Noto Sans Arabic, police variable de repli | 2.012, table de noms du TTF | OFL-1.1 ; `assets/fonts/NotoSansArabic-OFL.txt` |
| Google Sans, police variable du bouton Google | 14.000, révision `08f2ac800`, table de noms du TTF | OFL-1.1 ; `assets/fonts/GoogleSans-OFL.txt` ; notice de marques `assets/fonts/GoogleSans-TRADEMARKS.md` |
| Logo Google « G » officiel | PNG public téléchargé le 5 octobre 2026 | Ressource de marque Google ; [règles Sign in with Google](https://developers.google.com/identity/branding-guidelines), sans licence open source attribuée au logo dans cet inventaire |
| Drapeaux Twemoji | v14.0.2 | CC-BY-4.0 ; `assets/licenses/TWEMOJI.txt` |
| Noms de pays Unicode CLDR | 47.0.0 | Unicode-3.0 ; `assets/licenses/UNICODE.txt` |

Archivo : Copyright 2020 The Archivo Project Authors
([projet amont](https://github.com/Omnibus-Type/Archivo)). IBM Plex Mono :
Copyright 2017 IBM Corp., nom réservé « Plex ». Les empreintes des trois TTF
figurent dans le SBOM ; leur révision de téléchargement amont n’est pas
consignée localement.

Noto Sans Arabic : Copyright 2022 The Noto Project Authors. Police variable
inchangée du [dépôt officiel Google Fonts](https://github.com/google/fonts/tree/8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5/ofl/notosansarabic),
révision `8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5`. Elle complète Archivo
et IBM Plex Mono pour les caractères arabes, persans et ourdous. Les sources
du [projet Noto Arabic](https://github.com/notofonts/arabic) sont référencées
par les métadonnées Google Fonts au commit
`6c8320740db19efbb3127c3697b0ee5d0fa62319`. Les URL de téléchargement et
empreintes du TTF et de sa licence sont conservées dans
`licenses/NotoSansArabic-source.json` et le SBOM.

Google Sans : Copyright 2025 The Google Sans Project Authors
([projet amont](https://github.com/googlefonts/googlesans)). Le TTF est copié
sans modification depuis le [dépôt officiel Google Fonts](https://github.com/google/fonts/tree/main/ofl/googlesans).
Sa licence OFL et sa notice de marques sont conservées avec la police dans
`assets/fonts/`. « Google » et « Google Sans » sont des marques de Google LLC ;
la licence de la police ne confère pas de droit général sur ces marques.
SHA-256 du TTF :
`d0a87d835a944b8b40d0e82a5651bb59ab97b936a2aeed5946eb57e7b2a3a90a`.

Le logo `assets/images/google-g.png` provient de la
[ressource officielle Google Identity](https://developers.google.com/static/identity/images/g-logo.png),
sans recoloration ni retouche. Il est utilisé uniquement pour le bouton de
connexion Google, selon les [règles de présentation Google](https://developers.google.com/identity/branding-guidelines).
Ces règles définissent notamment le logo en couleur, les proportions, le
texte et les thèmes du bouton ; elles ne sont pas assimilées à une licence
de logiciel libre. SHA-256 du PNG :
`d1ce9c2af0b10a7333abc99bc706f9a6a199e5b65bf3e3009624f076b8638e6a`.

Les illustrations de drapeaux proviennent de
[Twemoji](https://github.com/twitter/twemoji), arbre
`7a3dad4a4da30497093dab22eafba135f02308e1` du tag v14.0.2. Les PNG sont
copiés par `tools/prepare_country_assets.py`, sans retouche prévue par ce
script ; `assets/licenses/country-assets.json` en conserve les SHA-256.
Les noms CLDR proviennent de
[unicode-org/cldr-json](https://github.com/unicode-org/cldr-json) et alimentent
`lib/core/country_data.dart`. Les traductions additionnelles de l’application
ne sont pas présentées comme des copies intégrales de CLDR.

Le nom et l’emblème FuzeVPN relèvent des marques du projet ; ils ne sont pas
soumis au même droit de réutilisation que le code propre MPL. Les marques et
le logo Google restent distincts. Voir [LICENSING.md](LICENSING.md).

## Provenance native

L’AAR local WireGuard part du commit Android
`09b75c2bd37f749e2a8c85876394854113c74be7`. Il applique cinq correctifs dans
l’ordre du fichier `android/third_party/wireguard-android/patches/fuzevpn/series`.
Les deux premiers ajoutent le service au premier plan (0001) et le démarrage
protégé (0002). Le troisième (0003) adapte le runtime Go à CLOCK_BOOTTIME
et utilise wireguard-go `b3bc704ef0ee`, qui ajoute au correctif amont de
concurrence du handshake celui de la longueur IPv6. Les deux derniers ajoutent
Xray-core et son pont JNI pour le mode furtif (0004), puis AmneziaWG au
service VPN partagé (0005).
L’AAR approuvé a été compilé avec Go 1.27.4 et l’adaptation revue pour cette
version. **libwg-go est reconstruit** avec le pont JNI, Xray-core et AmneziaWG.
Les autres bibliothèques restent celles de l’AAR officiel vérifié. Les sources,
les correctifs et les fichiers `.metadata.json` associés doivent rester avec
l’artefact. Le sous-module `wireguard-tools` possède ses propres notices ; la
licence Apache du tunnel Java ne décrit pas à elle seule tous les fichiers natifs.

L'AAR approuvé a pour SHA-256
`494eba785cc44b74e4195bbc087145eaf8a5d1bf67a1d0e1b9b0d4ef98631f60`
(`WireGuardAarPolicy.APPROVED_SHA256` et `tunnel-1.0.20260102-fuzevpn-fgs.metadata.json`).
Pour WireGuard, les quatre versions de `libwg-go.so` fixent le socket UAPI local à
`/data/data/com.fuzevpn/cache/wireguard`. Les autres bibliothèques natives
sont identiques à celles de l'AAR local précédemment approuvé ; seules les
classes `GoBackend` changent dans `classes.jar`. Cet AAR est assemblé à partir
de l'AAR officiel par `tools/build_wireguard_patched_aar.ps1`
([docs/NATIVE_DEPENDENCIES.md](docs/NATIVE_DEPENDENCIES.md)).

OpenVPN utilise l’option MPL-2.0 et le fournisseur XKey amont pour déléguer
ECDSA à Android Keystore. Les sources importées, archives et métadonnées sont
sous `android/app/src/main/cpp/third_party/`. Aucun patch écrit par FuzeVPN
n’est appliqué au Core ou à OpenSSL. Le Core reçoit seulement trois patches
amont, dans l’ordre de `patches/openvpn3/series` : les commits 96feb82c et
32f53472 de `release/3.11.8`, qui corrigent CVE-2026-106017, et leurs
certificats de test (d1afbf3f), sous la licence du Core. La licence OpenSSL
complète est également conservée dans `licenses/OPENSSL-APACHE-2.0.txt`.

Les commandes, contrôles de provenance, choix de licences et contenu du paquet
de sources sont décrits dans
[docs/NATIVE_DEPENDENCIES.md](docs/NATIVE_DEPENDENCIES.md).

## Développement et portée du SBOM

Les outils épinglés comprennent Android Gradle Plugin 9.3.0, Gradle 9.8.2,
Java 17, Android Platform 36, NDK 28.2.13676358, CMake 3.22.1 et Go 1.27.4.
`termux-elf-cleaner`, au commit
`7efc05090675ec6161b7def862728086a26c3b1f`, est un outil du build WireGuard
sous GPL-3.0-or-later ; il n’est pas une bibliothèque du runtime Android.
Les notices des outils restent avec l’environnement de construction.

Le SBOM reprend toutes les entrées de `pubspec.lock`, y compris
`flutter_test`, `flutter_lints`, leurs dépendances et les variantes iOS,
macOS, Linux, Windows et Web de `url_launcher`. Leur présence dans le lockfile
ne signifie pas qu’elles sont embarquées dans l’APK. Il recense aussi les
dépendances de tests Gradle explicites (JUnit, JSON, Coroutines Test,
AndroidX Test et UI Automator) et les modules du `go.mod` importé ; Wintun
est un support Windows, sans inclusion Android affirmée ici.

## Textes de licence des sources supplémentaires

Le contrôle du **7 octobre 2026** a ouvert les archives conservées, lu leurs
textes et comparé leurs empreintes au manifeste
`android/source-distribution/completeness.manifest.json`. Il a été refait le
**29 octobre 2026** pour wireguard-go `b3bc704ef0ee`, puis le **5 décembre
2026** pour l’archive actuelle `go1.27.4.src.tar.gz` (mêmes 21 fichiers
`LICENSE` aux mêmes chemins) et les modules liés par Xray-core, dont le
manifeste liste chaque fichier `LICENSE`, `COPYING`, `COPYRIGHT` et `NOTICE`
avec son empreinte. Le **12 décembre 2026**, les deux licences embarquées
pour AmneziaWG ont été comparées à `COPYING` du dépôt Android et à `LICENSE`
du ZIP du module Go. Ce contrôle n’a modifié aucune archive.

| Source redistribuée | Licence principale et texte effectivement présent |
| --- | --- |
| Go 1.27.4, runtime et bibliothèque standard | BSD-3-Clause : `go/LICENSE` dans `go1.27.4.src.tar.gz` ; 20 autres fichiers de licence (composants vendored et données de test) conservés dans l’archive |
| `golang.org/x/crypto` v0.58.0, `net` v0.62.0, `sys` v0.49.0, `text` v0.43.0, `sync` v0.24.0 | BSD-3-Clause : `LICENSE` à la racine de chaque ZIP |
| `golang.org/x/time` v0.7.0 | BSD-3-Clause : `golang.org/x/time@v0.7.0/LICENSE` dans son ZIP |
| Xray-core, REALITY, gopher-luar | MPL-2.0 : `LICENSE` de chaque ZIP ; REALITY ajoute `LICENSE-Go` (BSD-3-Clause) ; Xray-core contient aussi `transport/internet/masque/connectip/LICENSE` (MIT), paquet non lié à `libwg-go.so` |
| `github.com/juju/ratelimit` v1.0.2 | LGPL-3.0 et son exception : `github.com/juju/ratelimit@v1.0.2/LICENSE` dans son ZIP |
| Autres modules liés par Xray-core | Licences du tableau « Moteur furtif » : `LICENSE`, `LICENSE.md`, `LICENSE.txt`, `COPYRIGHT` (miekg/dns) et `NOTICE.txt` (gRPC) dans chaque ZIP, listés avec leurs empreintes par le manifeste |
| WireGuard Go v0.0.0-20261024220952-b3bc704ef0ee | MIT : `golang.zx2c4.com/wireguard@v0.0.0-20261024220952-b3bc704ef0ee/LICENSE` dans son ZIP |
| amneziawg-go/v3 v3.1.20260814 | MIT, texte `github.com/amnezia-vpn/amneziawg-go/v3@v3.1.20260814/LICENSE` dans son ZIP |
| Wintun v0.0.0-20230126152724-0fa3db229ce2 | MIT : `golang.zx2c4.com/wintun@v0.0.0-20230126152724-0fa3db229ce2/LICENSE` dans son ZIP ; source Windows, inclusion Android non affirmée |
| `github.com/google/btree` v1.1.2 | Apache-2.0 : `github.com/google/btree@v1.1.2/LICENSE` dans son ZIP |
| gVisor | Apache-2.0 : `LICENSE` de son ZIP, à la version que retient le module WireGuard (manifeste) |
| `wireguard-tools` | GPL-2.0 : `android/third_party/wireguard-android/tunnel/tools/wireguard-tools/COPYING` ; alternatives MIT et netlink LGPL-2.1-or-later conservées dans les en-têtes |
| `termux-elf-cleaner` | GPL-3.0 : `android/third_party/wireguard-android/tunnel/tools/elf-cleaner/COPYING` ; option or-later conservée dans `elf-cleaner.cpp` |

Go et crypto/net/sys/text/sync/time partagent le texte BSD-3-Clause SHA-256
`911f8f5782931320f5b8d1160a76365b83aea6447ee6c04fa6d5591467db9dad`.
WireGuard Go et Wintun ont le texte MIT SHA-256
`91276db973f25602d1aa43491f59cbc84cb88e6f151e1d0cc82a755563ce0195`.
Les chemins, origines et autres empreintes figurent dans le SBOM et le
manifeste conservé. btree, time, Wintun et gVisor accompagnent les sources
complètes de WireGuard ; leur présence ne constitue pas une inclusion Android.
Le manifeste marque `android_runtime_dependency` les 28 modules que les
informations de build de `libwg-go.so` enregistrent.

**Complément extérieur au bundle natif** : `wireguard-tools/src/netlink.h`
déclare `LGPL-2.1+`, mais le dépôt amont importé ne fournit que le texte GPL-2.0.
Le texte LGPL 2.1 complet est donc joint dans
[licenses/WIREGUARD-NETLINK-LGPL-2.1.txt](licenses/WIREGUARD-NETLINK-LGPL-2.1.txt).
Il provient de la [distribution officielle SPDX v3.26.0 du texte FSF](https://raw.githubusercontent.com/spdx/license-list-data/v3.26.0/text/LGPL-2.1-or-later.txt),
consultée le 7 octobre 2026, sans modification ; SHA-256 :
`5749785c8bdefafcb5d798270ed0a967036fe2ca63dcedade1627565dfef81d2`.
L’URL GNU canonique était inaccessible lors du contrôle. Ce complément
s’applique au code netlink conservé et à son droit or-later ; il n’impose pas
une nouvelle licence au code propre de l’application et ne conclut pas le
régime d’un APK entier.

**Exécutables wireguard-tools non livrés** : l’application n’utilise que
`GoBackend`, qui charge seulement `libwg-go.so` (wireguard-go, amneziawg-go/v3,
Xray-core et leur pont JNI).
`libwg.so` et `libwg-quick.so`, seules cibles de l’AAR qui compilent
wireguard-tools et son code netlink, servent uniquement `WgQuickBackend` et son
shell root. `android/app/build.gradle.kts` les exclut de toutes les variantes
d’APK et d’AAB (`packaging.jniLibs.excludes`) ; le cas
`native-libraries-approved` de `tools/test_wireguard_release_gate.ps1`, exigé
par la validation, refuse une fusion qui les contient encore. Aucun code
GPL-2.0 ou LGPL-2.1 de wireguard-tools n’est donc livré dans l’application ;
les sources, notices et le texte LGPL ci-dessus accompagnent l’AAR et sa
distribution de sources.

Les SDK Flutter/Android, NDK, JDK et CMake sont des prérequis externes à obtenir
séparément ; leurs distributions ne sont pas copiées dans ce dépôt. Le
`NOASSERTION` de leurs entrées décrit la limite de cet inventaire et la
provenance du poste, pas un texte manquant dans les sources redistribuées.

## Résultats de l’audit du 14 octobre

Les 106 composants ont un verdict et des preuves dans
[l’audit SPDX](docs/validation-evidence/licenses.json) et [Q030](docs/VALIDATION.md#q030).
Il reste une déclaration et 21 conclusions `NOASSERTION`, avec une raison
explicite par champ ; les copyright agrégés restent distincts des notices
fichier par fichier. Les accords SDK personnalisés sont identifiés par LicenseRef.

Archivo et les deux IBM Plex Mono sont byte-identiques aux fichiers du commit
Google Fonts `e9678a5385322c63730122ba464765baad83cfd8`. Le JDK installé est
Eclipse Adoptium **Temurin 17.0.20.1+1** : [Q031](docs/VALIDATION.md#q031).
Cette comparaison n’invente pas la provenance du téléchargement historique.
L’inventaire exhaustif des internes Flutter/transitifs réellement conservés
dans l’APK optimisé est **bloqué, Q033**, avec ses entrées requises
([détail](docs/VALIDATION.md#q033)).

## Notices tierces des SDK Google et indication des sources

Les AAR Google du classpath release (Billing 9.1.0, Play services auth 21.1.1
et leurs dépendances Play services, DataTransport, Firebase encoders et
Google ID 1.2.1) déclarent dans `third_party_licenses.json`/`.txt` des
composants incorporés sous licences BSD, MIT, Apache et autres (notamment
Protocol Buffers, JSR 305, Animal Sniffer, Checker Framework, ICU4C, zlib).
Le packaging Android ne conserve pas ces fichiers. L’application les reproduit
donc à l’octet près dans l’écran « Licences des composants »
(`lib/widgets/google_sdk_notices.dart`, enregistré par
`lib/widgets/third_party_notices.dart`), chaque texte portant l’empreinte
SHA-256 relue dans l’AAR vérifié par `android/gradle/verification-metadata.xml`.
Ces notices doivent être régénérées à chaque changement de version d’un SDK
Google ; la rétention de chaque composant après R8 n’est pas établie, elles
sont affichées par prudence.

Il affiche aussi, depuis `assets/licenses/`, les deux notices d’AmneziaWG
(Android et module Go), ainsi que les licences de Xray-core et des
modules Go qu’il lie à `libwg-go.so` (tableau « Moteur furtif ») ; l’entrée
Xray-core nomme les deux fichiers modifiés et l’emplacement de leurs sources.

Le même écran indique où obtenir le code source de l’application et de ses
composants MPL-2.0 : https://github.com/FuzeVPN/android-app
(`applicationLegalese`, texte localisé `settings.licensesLegalese`). Voir
[LICENSING.md](LICENSING.md) pour la portée de cette indication.
`libwg.so`/`libwg-quick.so` (GPL-2.0) étant exclus de l’APK et de l’AAB,
l’écran n’affiche ni notice wireguard-tools ni mention « GPL-2.0 » ; les
textes de wireguard-tools restent avec l’AAR et sa distribution de sources.

## Diffusion

Conserver les textes de licence applicables, notices et attributions avec la
distribution, ainsi que les sources et modifications correspondantes pour
les composants concernés. Préparer les sources MPL exactes et les patches
avec leur ordre et leurs empreintes. La liaison statique ou l’inclusion dans
une AAR ne remplace pas ce travail de remise.

Pour chaque livraison, rapprocher cet inventaire des dépendances effectivement
résolues, du contenu de l’APK, de ses notices et de ses sources correspondantes.
Compléter les entrées `NOASSERTION` à partir des artefacts et licences effectifs,
puis enregistrer le SBOM et les empreintes propres à cette livraison.
