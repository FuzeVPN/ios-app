# Documentation iOS

[Accueil](../README.fr.md) · [English overview](../README.md) · [Contribution](../CONTRIBUTING.md)

## Construire et tester

| Besoin | Point d’entrée |
|---|---|
| Préparer Xcode et compiler sur Mac | [Première compilation](IOS.md#première-compilation-sur-mac) |
| Configurer l’app et son extension | [Signature et services](IOS.md#signature-et-services) |
| Exécuter les vérifications locales | [Commandes de test](../CONTRIBUTING.md#run-the-checks) |
| Retrouver les étapes de la CI et leurs plateformes | [Workflow iOS](../.github/workflows/ios.yml) |
| Comprendre les protocoles et le stockage | [Moteurs et stockage](IOS.md#moteurs-et-stockage) |
| Préparer une distribution | [Contrôles de livraison](IOS.md#contrôles-de-livraison), [licences](../LICENSING.md) et [notices](../THIRD_PARTY_NOTICES.md) |

La version de l’application se lit dans [pubspec.yaml](../pubspec.yaml).
[.flutter-version](../.flutter-version) et les fichiers de versions
[Flutter](../tools/flutter-pins.json), [Go](../tools/dependency-pins.json) et
[OpenVPN](../tools/openvpn-pins.json) décrivent les outils du client iOS.
Les dépendances Dart et Go résolues figurent dans
[pubspec.lock](../pubspec.lock) et [go.mod](../ios/engine/go.mod).

## Services et appareil

Les pages de contrat décrivent ce que le client attend de l’API. Pour vérifier
une intégration, relever aussi la version du service testé. Une réponse simulée
permet de tester la décision du client sans établir la disponibilité du service.

| Parcours | Documentation |
|---|---|
| Connexion Google et vérification interactive | [Configuration et parcours](IOS.md#google-et-turnstile) |
| Abonnements et transactions | [Catalogue et échanges App Store](APP_STORE.md) |
| Récupération d’un invité | [Restauration](APP_STORE.md#récupération-dun-invité) |
| Suppression d’un compte | [Compte inscrit ou invité](ACCOUNT_DELETION.md) |
| Accès au réseau local et changements de réseau | [Mesures sur iPhone](IOS.md#routes-et-réseau-local-à-mesurer-sur-iphone) |
| Données de diagnostic | [Comportement du client iOS](IOS.md#envoi-des-diagnostics) |

La compilation sans signature vérifie l’assemblage de Runner et PacketTunnel.
L’autorisation VPN, le routage, la reprise après veille et les achats en
environnement de test demandent une vérification distincte sur appareil signé.

## Références Android

Le code Flutter du client iOS vient de
[FuzeVPN pour Android](https://github.com/FuzeVPN/android-app), mais les deux
dépôts ont divergé. [Architecture](ARCHITECTURE.md) décrit ce code et certaines
différences entre plateformes. Pour les composants natifs de l’iPhone, suivre
[IOS.md](IOS.md).

Les [instructions Android](DEVELOPMENT.md), [dépendances Android](NATIVE_DEPENDENCIES.md),
[notes de version Android](RELEASE_NOTES.md), [preuves de livraison](RELEASE_EVIDENCE.md),
[verdicts de qualification](VALIDATION.md) et [inventaires SPDX](SBOM.release.md)
concernent les versions Android identifiées dans ces documents. Les chemins
`android/`, les commandes Gradle et les scripts de `tools/` absents de ce dépôt,
avec leurs tests, se rapportent au dépôt Android. Il contient aussi le générateur
que nomme [google_sdk_notices.dart](../lib/widgets/google_sdk_notices.dart).
La [série de correctifs OpenVPN](../patches/openvpn3/README.md) vise elle aussi
la construction Android. La construction iOS utilise sa propre révision
[OpenVPN 3 Core](../tools/openvpn-pins.json).
