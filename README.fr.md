# FuzeVPN pour iOS

[English](README.md) · [Compilation sur Mac](docs/IOS.md) · [Contrat App Store](docs/APP_STORE.md)

> **Pas encore publiée.** Aucune version iOS n’est disponible sur l’App Store.
> L’app et son extension réseau se compilent en CI. Les tunnels et les achats
> restent à tester sur un appareil signé ([liste de contrôle](docs/IOS.md#contrôles-de-livraison)).

Client Flutter pour iPhone et iPad sous **iOS 16 ou ultérieur**, version 1.4.0
(build 80400). Le mode Automatique essaie WireGuard, AmneziaWG 3.1 puis
Furtif avec Xray sur le même nœud. Ces modes et OpenVPN 3 Core sont aussi
sélectionnables manuellement.

L’interface en 70 langues, les comptes invités, les profils préparés, SmartDNS
et les diagnostics proviennent du client Android. Les fonctions propres à
Android, dont la tuile de réglages rapides et la sélection des applications
hors VPN, sont masquées sur iOS.

## Compiler sans signature

Sur un Mac doté de Xcode 26 ou ultérieur, depuis la racine du dépôt, exécuter
les commandes suivantes.

```bash
bash tools/bootstrap-ios.sh
source .toolchain/env.sh
bash tools/build-ios.sh
```

Le [guide iOS](docs/IOS.md) décrit le simulateur, les deux profils de
signature, la configuration Google, les tests et les vérifications sur
appareil. Le [workflow macOS](.github/workflows/ios.yml) compile sans
certificat.

## Documentation

| Guide | Contenu |
|---|---|
| [Guide iOS](docs/IOS.md) | Compilation, signature, moteurs, tests et contrôles sur appareil |
| [Contrat App Store](docs/APP_STORE.md) | Abonnements et routes serveur nécessaires |
| [Suppression de compte](docs/ACCOUNT_DELETION.md) | Demande de suppression et purge locale |
| [Contribuer](CONTRIBUTING.md) | Contrôles avant une pull request (en anglais) |
| [Sécurité](SECURITY.md) | Signalement privé d’une faille (en anglais) |

Ce dépôt part des sources de
[FuzeVPN pour Android](https://github.com/FuzeVPN/android-app). Les autres
fichiers de `docs/`, le dossier `patches/` et les scripts PowerShell et de
paquetage de `tools/` viennent de ce client et sont conservés pour référence.
Ils citent un dossier `android/` absent de ce dépôt, et certains de leurs tests
en ont besoin. La compilation iOS ne les utilise pas.

## Organisation

| Dossier | Contenu |
|---|---|
| `lib/` | Interface Flutter, contrats de canaux et API |
| `ios/Runner/` | Ponts Swift, sessions, stockage chiffré, StoreKit 2 et autorisation VPN |
| `ios/PacketTunnel/` | Extension NetworkExtension, routage et adaptateur OpenVPN |
| `ios/Shared/` | Protocole partagé entre l’app et l’extension |
| `ios/engine/` | Moteur Go WireGuard, AmneziaWG et Furtif |
| `tools/` | Construction native, génération et validation du projet |

L’API et l’infrastructure VPN sont externes au dépôt. L’activation des achats
requiert les [routes serveur App Store](docs/APP_STORE.md). Pour publier avec
Google, prévoir aussi Se connecter avec Apple ou une option équivalente
conforme à la [règle 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services).

## Licence

Le code original est sous [MPL-2.0](LICENSE), sous réserve des exceptions
signalées dans les fichiers. Les composants tiers, polices, illustrations et
marques conservent leurs conditions. Voir [LICENSING.md](LICENSING.md) et
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
