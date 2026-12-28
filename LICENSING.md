# Licences de FuzeVPN pour iOS

## Code d’origine

Le code original de FuzeVPN, sa documentation, ses tests et ses scripts
de compilation relèvent de la **Mozilla Public License 2.0** reproduite
dans [LICENSE](LICENSE), sauf mention différente dans le fichier ou son
répertoire. Cette déclaration s’applique aussi aux fichiers originaux sans
en-tête individuel.

Les notices existantes demeurent applicables, notamment celles des outils
sous Apache-2.0 et des sources tierces. Les éléments issus des modèles iOS
de Flutter, dont les parties correspondantes du projet Xcode, de la
configuration Flutter et de l’enregistrement des plugins, conservent
[la notice BSD-3-Clause de Flutter](licenses/Flutter-BSD-3-Clause.txt).

## Moteurs et dépendances

| Composant | Licence retenue et emplacement des notices |
| --- | --- |
| OpenVPN 3 Core | Option MPL-2.0. Le fichier [OpenVPN3-NOTICES.txt](licenses/OpenVPN3-NOTICES.txt) contient la déclaration amont et le texte de la MPL. |
| OpenSSL, Asio, fmt, LZ4 | Respectivement Apache-2.0, BSL-1.0, MIT et BSD-2-Clause, dans [OpenVPN3-NOTICES.txt](licenses/OpenVPN3-NOTICES.txt). |
| Go et amneziawg-go/v3 | BSD-3-Clause et MIT, dans [assets/licenses](assets/licenses/). Le [correctif iOS](ios/engine/amneziawg-ios.patch) conserve la licence MIT du module. |
| Parties de `ios/engine/tunnel.go` et `stats.go` adaptées d’amneziawg-windows | MIT, Copyright (C) 2019-2021 WireGuard LLC. Les deux fichiers portent la mention `MPL-2.0 AND MIT`. |
| Xray-core, REALITY et gopher-luar | MPL-2.0. Le [correctif Xray-core](ios/engine/xray-ios.patch) conserve cette licence. |
| `github.com/juju/ratelimit` | LGPL-3.0 avec l’exception de liaison de Canonical. Les [textes complets](assets/licenses/JUJU-RATELIMIT.txt) comprennent l’exception, la LGPL version 3 et la GPL version 3. |
| Autres modules Go, code adapté et données | Licences propres à chaque composant dans [assets/licenses](assets/licenses/) et [fuzeengine-NOTICES.txt](licenses/fuzeengine-NOTICES.txt). |
| Flutter, Dart et paquets résolus par Pub | Notices des composants regroupées par Flutter dans `NOTICES.Z`. |
| Archivo, IBM Plex Mono, Noto Sans Arabic, Google Sans | OFL-1.1. Conserver les notices, les noms réservés et les mentions de marques fournis avec les [polices](assets/fonts/). |
| Drapeaux Twemoji | [CC-BY-4.0](assets/licenses/TWEMOJI.txt). |
| Noms de pays CLDR et tables de décomposition Unicode | [Unicode-3.0](assets/licenses/UNICODE.txt). |

Les [notices des composants tiers](THIRD_PARTY_NOTICES.md) donnent les versions,
les sources de référence et les attributions. Les SDK externes gardent leurs
propres conditions de distribution.

## Accès aux sources et diffusion

L’écran « Licences des composants » présente les notices des bibliothèques et
l’adresse retenue pour le code source iOS, <https://github.com/FuzeVPN/ios-app>.
Avant de distribuer une version, vérifier que ce dépôt est accessible au public
et que son adresse correspond bien à celle du binaire.

Chaque build distribuée, y compris une nouvelle build de la même version
(itération TestFlight, nouvelle soumission après un refus), a son propre tag
`ios-v<version>-<build>`, par exemple `ios-v1.4.0-80400`, placé sur le commit
exact de la compilation. `<version>` et `<build>` sont la version et le numéro
de build que la build embarque (`CFBundleShortVersionString` et
`CFBundleVersion`, issus de `FLUTTER_BUILD_NAME` et `FLUTTER_BUILD_NUMBER`).
L’écran Licences renvoie vers
`https://github.com/FuzeVPN/ios-app/tree/ios-v<version>-<build>`, construit à
partir de la version et du numéro de build installés, ou vers la racine du
dépôt si l’un des deux est inconnu. **Un tag publié ne se déplace jamais** :
les binaires déjà distribués désignent ses sources. Pour une nouvelle build,
augmenter le numéro de build (`version: x.y.z+<build>` dans `pubspec.yaml`, ou
`flutter build ipa --build-number`) et poser un nouveau tag.

Toute archive pour appareil (Archive de Xcode, `xcodebuild archive` ou
`flutter build ipa`) lance d’abord
`python3 tools/check_source_url.py --require-head`
([tools/check_source_url.py](tools/check_source_url.py)) avec la version et le
numéro de build fournis par Xcode. L’archive est refusée si cette adresse ne
répond pas 200 sans authentification ni redirection, si un fichier suivi par
Git a une modification non commitée, si des entrées du moteur Go sont
absentes du tag ou masquées dans l’index, ou si le tag local ou celui du
dépôt public ne désigne pas le commit compilé. Si le tag désigne déjà un autre
commit, le message demande un nouveau numéro de build, jamais le déplacement du
tag. Une version transmise différente de celle de `pubspec.yaml` est refusée,
sauf si `FUZE_ALLOW_BUILD_NAME_OVERRIDE=1` confirme ce choix : le tag est alors
celui de la version transmise. Pousser le tag sur le dépôt public avant
l’archive. Un contrôle manuel passe la version et le numéro de build de la
build livrée (`--build-name <version> --build-number <build>`) : sans eux, le
script lit `pubspec.yaml` et peut contrôler le tag d’une autre build.
`FUZE_SKIP_SOURCE_URL_CHECK=1` désactive ce contrôle pour une archive qui ne
sera jamais envoyée à App Store Connect ni diffusée hors de l’équipe ; il est
interdit pour toute autre archive. Ce contrôle ne concerne que les archives :
la CI ne le lance pas à chaque poussée. Un éventuel
tag `v<version>` déjà publié selon l’ancien schéma reste lui aussi en place.
Conserver les fichiers couverts par la MPL sous MPL-2.0, avec leurs
modifications, notices, instructions et versions de compilation. Prévoir dans
la distribution de sources les éléments suivants.

- Le code de l’application et de son extension.
- Le code d’OpenVPN 3 Core effectivement compilé, avec son fichier `LICENSE.md`
  et son répertoire `LICENSES` : 3.12_git, commit `566cd3a5` de `master` (fusion
  de `release/3.11.8`), et non la version publiée 3.11.8. La révision amont et
  les dépendances sont identifiées par [tools/openvpn-pins.json](tools/openvpn-pins.json).
- Les versions épinglées des composants MPL du moteur Go, y compris tous les
  fichiers modifiés de Xray-core tels qu’ils ont été compilés. Leur liste
  figure dans `xray.patched_files_sha256` et dans les
  [notices](THIRD_PARTY_NOTICES.md#modules-de-libfuzeenginea). Conserver le
  [correctif](ios/engine/xray-ios.patch), les [empreintes attendues](tools/dependency-pins.json),
  [go.mod](ios/engine/go.mod) et [go.sum](ios/engine/go.sum).
- La provenance et le code des certificats racines Mozilla embarqués par
  `golang.org/x/crypto/x509roots/fallback`, indiqués dans les
  [notices du moteur](licenses/fuzeengine-NOTICES.txt).

Les versions épinglées et les inventaires décrivent les entrées de compilation.
Contrôler les notices et les sources de chaque archive effectivement diffusée.
Les anciens documents de qualification Android s’appliquent aux versions
Android correspondantes.

## Noms, logos et marques

Le nom, les logos et l’emblème de FuzeVPN sont réservés au service officiel
et exclus de la licence générale du code. Celle-ci ne confère aucun droit
de marque, d’affiliation ou d’approbation. Une distribution dérivée doit
employer ses propres signes distinctifs.

Le nom Google et le logo « G » sont des éléments de marque de Google.
Les [règles de présentation de la connexion Google](https://developers.google.com/identity/branding-guidelines)
s’appliquent au bouton. Google Sans conserve sa licence OFL-1.1 et sa
[notice de marques](assets/fonts/GoogleSans-TRADEMARKS.md).
