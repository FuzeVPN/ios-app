# FuzeVPN pour iOS

[English](README.md) · [Documentation](docs/README.md) · [Compiler sur Mac](docs/IOS.md#première-compilation-sur-mac) · [Contribuer](CONTRIBUTING.md)

Client VPN Flutter pour **iPhone et iPad sous iOS 16 ou ultérieur**.
En mode Automatique, l’app essaie WireGuard, AmneziaWG 3.1 puis Furtif avec
Xray sur le même serveur. Chaque mode et OpenVPN 3 Core sont aussi disponibles
en sélection manuelle.

> **Version en préparation.** L’app n’est pas disponible sur l’App Store.
> Ce dépôt contient le client et son extension réseau. L’API et les serveurs VPN
> sont distincts. Voir les [contrats de service et contrôles sur appareil](docs/README.md#services-et-appareil).

L’interface propose 70 langues. Le client gère les comptes invités, les profils
VPN enregistrés, SmartDNS et les diagnostics locaux. Les inscrits peuvent
aussi [envoyer des diagnostics avec leur accord](docs/IOS.md#envoi-des-diagnostics). Le
[manifeste Flutter](pubspec.yaml) indique la version et le numéro de build.

## Compiler sans signature

Depuis la racine du dépôt, sur un Mac avec Xcode 26 ou ultérieur, lancer les
commandes suivantes. Le premier lancement télécharge les outils et dépendances
aux versions prévues par le projet.

```bash
bash tools/bootstrap-ios.sh
source .toolchain/env.sh
bash tools/build-ios.sh
```

Pour le simulateur, lancer `bash tools/build-ios.sh --simulator`.
Dans un nouveau terminal, recharger `source .toolchain/env.sh`.
Le [guide iOS](docs/IOS.md) décrit la signature et la configuration locale.
Avant de distribuer une version avec connexion Google, vérifier les
[options de connexion pour iOS](docs/IOS.md#google-et-turnstile).

## Par où commencer

| Tâche | Référence |
|---|---|
| Lancer les contrôles Flutter, Swift et Go | [Commandes de test](CONTRIBUTING.md#run-the-checks) et [GitHub Actions](.github/workflows/ios.yml) |
| Suivre une connexion de Flutter à l’extension | [Organisation](#organisation) et [moteurs iOS](docs/IOS.md#moteurs-et-stockage) |
| Intégrer un achat ou restaurer un abonnement invité | [Contrat App Store](docs/APP_STORE.md) |
| Comprendre la suppression de compte et la purge locale | [Suppression de compte](docs/ACCOUNT_DELETION.md) |
| Signaler une faille en privé | [Politique de sécurité](SECURITY.md) |

L’[index documentaire](docs/README.md) distingue les guides iOS des documents
conservés du [projet Android](https://github.com/FuzeVPN/android-app).

## Organisation

| Dossier | Contenu |
|---|---|
| `lib/` | Interface Flutter, contrats de canaux et API |
| `ios/Runner/` | Ponts Swift, sessions, stockage chiffré, StoreKit 2 et autorisation VPN |
| `ios/PacketTunnel/` | Extension NetworkExtension, routage et adaptateur OpenVPN |
| `ios/Shared/` | Protocole partagé entre l’app et l’extension |
| `ios/engine/` | Moteur Go WireGuard, AmneziaWG et Furtif |
| `tools/` | Construction native, génération et validation du projet |

## Licence

Le code original est sous [MPL-2.0](LICENSE), sous réserve des exceptions
signalées dans les fichiers. Les composants tiers, polices, illustrations et
marques conservent leurs conditions. Voir [LICENSING.md](LICENSING.md) et
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
