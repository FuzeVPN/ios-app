# Compiler et valider FuzeVPN pour iOS

Le dépôt contient les sources de l’application et de son extension réseau. Le serveur
d’authentification, les passerelles VPN et les services de facturation sont externes.
Les documents Android conservés dans le dépôt concernent la version d’origine.

## Première compilation sur Mac

Utiliser un Mac avec Xcode complet, ses SDK iPhoneOS et Simulator, la licence Xcode
acceptée et les composants de première ouverture installés. Prévoir Git, le Python 3
de Xcode, Bash, Perl, Make, curl et shasum. Lancer les commandes à la racine du dépôt.

```bash
xcode-select -p
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-path
xcrun --sdk iphonesimulator --show-sdk-path
python3 tools/xcode/generate_project.py --check
python3 tools/xcode/validate_project.py
bash tools/bootstrap-ios.sh
source .toolchain/env.sh
bash tools/build-ios.sh
bash tools/build-ios.sh --simulator
```

Si plusieurs versions de Xcode coexistent, sélectionner la bonne dans le terminal
avec `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Le premier
amorçage a besoin du réseau. Les versions et empreintes de Flutter 3.47.8,
Go 1.27.4 et des dépendances natives figurent dans `.flutter-version` et
`tools/*-pins.json`. Le script installe les outils dans `.toolchain/` et utilise
le verrouillage de `pubspec.lock`. Pour réutiliser les caches déjà alimentés,
exécuter `bash tools/bootstrap-ios.sh --offline`. Dans un nouveau terminal, recharger
`source .toolchain/env.sh`.

| Commande | Résultat |
|---|---|
| `bash tools/build-ios.sh` | Release sans signature dans `build/ios/iphoneos/Runner.app` |
| `bash tools/build-ios.sh --simulator` | Debug dans `build/ios/iphonesimulator/Runner.app` |
| `bash tools/build-ios.sh --signed` | Release avec les paramètres locaux de signature |
| `bash tools/build-native.sh` | Bibliothèques pour les deux SDK |
| `bash tools/build-native.sh iphoneos` | Bibliothèques arm64 pour appareil |

Le script vérifie la présence de `PlugIns/PacketTunnel.appex` dans le produit.
Seule une application signée peut être installée sur un appareil physique. Ouvrir
`ios/Runner.xcworkspace` une fois les paquets et en-têtes préparés. Le schéma
`Runner` initialise les dépendances Flutter avec Swift Package Manager.
Pour régénérer le projet après ajout ou suppression d’une source native, exécuter
`python3 tools/xcode/generate_project.py` puis `python3 tools/xcode/validate_project.py`.
Modifier le générateur et les fichiers xcconfig pour conserver les changements.

## Signature et services

Copier `ios/Configs/Signing.local.xcconfig.example` vers
`ios/Configs/Signing.local.xcconfig`, ignoré par Git. Renseigner `DEVELOPMENT_TEAM`.
La signature automatique est prévue par défaut. Pour une signature manuelle, préciser
les deux profils dans les variables du modèle. Conserver certificats et clés dans
le trousseau du Mac ou dans le service de signature.

| Réglage | Application | Extension |
|---|---|---|
| Cible Xcode | `Runner` | `PacketTunnel` |
| Identifiant | `com.fuzevpn.ios` | `com.fuzevpn.ios.tunnel` |
| Version minimale | iOS 16 | iOS 16 |
| Network Extensions | Packet Tunnel | Packet Tunnel |
| App Group | `group.com.fuzevpn.ios` | `group.com.fuzevpn.ios` |
| Groupe de trousseau | `$(AppIdentifierPrefix)com.fuzevpn.ios` | `$(AppIdentifierPrefix)com.fuzevpn.ios` |

Enregistrer les deux identifiants chez Apple, activer les capacités indiquées,
associer le même App Group et vérifier les droits dans chaque profil. Activer les
achats intégrés pour Runner. L’extension est une app extension dont la classe
principale est `FuzeTunnel.PacketTunnelProvider`.

### Google et Turnstile

Créer le client OAuth **iOS** du bundle Runner dans le projet Google associé au
client Web du serveur. Dans le fichier local, renseigner `FUZE_GOOGLE_IOS_CLIENT_ID`
et `FUZE_GOOGLE_REVERSED_CLIENT_ID` avec l’identifiant public et son schéma inversé.
Le retour attendu est `com.googleusercontent.apps.<identifiant>:/oauth2callback`.
En l’absence de configuration valide, l’interface masque Google. Le flux utilise
une session de navigateur éphémère, PKCE S256, un état aléatoire et le nonce du serveur.
Confirmer que le jeton émis porte le client Web dans `aud` et le client iOS dans
`azp`. Le serveur doit accepter ce dernier et vérifier la signature, les claims et
le nonce. Vérifier également l’origine autorisée `https://app.fuzevpn.com/` pour
le widget Turnstile dans WKWebView.

Avant de proposer Google sur l’App Store, prévoir **Se connecter avec Apple**.
La [règle 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)
demande, sauf exception, une option de connexion équivalente respectant ses critères
de confidentialité. Ce dépôt n’implémente pas une connexion Apple. Pour une diffusion
sans Google, laisser les identifiants OAuth vides.

### Achats, mises à jour et API

Créer les produits mensuel et annuel dans un groupe d’abonnements et déployer
[le contrat App Store](APP_STORE.md) avant les essais de bout en bout. Les seules
routes Google Play du service existant ne permettent pas la validation d’un achat
Apple. La feuille d’achat exige un contexte serveur valide. Le client finalise les
transactions après la vérification serveur.

Pour l’ouverture de la fiche de mise à jour, définir la variable d’environnement
`FUZE_APP_STORE_ID` avec l’identifiant numérique de l’app avant la compilation.
Sans cette valeur, le lien lance une recherche FuzeVPN sur l’App Store. Confirmer
aussi l’adresse du dépôt dans les notices avant publication.

Les diagnostics locaux et leur export passent par le schéma v1. Le client indique
`platform=ios` et `os_family=ios` sur `POST /v1/diagnostics`. Vérifier ces deux valeurs
sur le service. Un envoi automatique exige le consentement du compte actif. La
route native de renouvellement de session utilise `https://api.fuzevpn.com/` et
la route réseau par défaut d’iOS. Une interruption conserve la demande chiffrée
et son identifiant pour la prochaine tentative. Les déconnexions non confirmées
sont rejouées au lancement.

## Moteurs et stockage

- La préparation demande le consentement à l’utilisateur puis installe la
  configuration NetworkExtension. Les préférences du système ne contiennent que
  la version du protocole et les données publiques de configuration. Les clés et
  profils sont transmis en mémoire par message au fournisseur après démarrage.
- L’application conserve sessions, file de déconnexion et identités dans
  `Library/Application Support/FuzeVPN/store.v1` du groupe partagé. Le fichier
  chiffré par AES-256-GCM est remplacé atomiquement sous verrou. La clé réside
  dans le trousseau avec accès après premier déverrouillage, limité à cet appareil.
- `ios/engine` est compilé avec `GOOS=ios` en archive C. L’appareil utilise arm64,
  le simulateur arm64 et x86_64. Le correctif Xray s’applique à une copie vérifiée
  des sources. Les sorties de chaque SDK restent séparées sous `build/ios-native`.
- En Automatique, le client essaie WireGuard puis le profil AmneziaWG 3.1 du même
  nœud si disponible, puis les entrées Furtif valides. Une preuve de connexion est
  requise avant d’afficher l’état connecté. Les routes de veille couvrent les deux
  familles IP entre essais. Le client ne configure pas le démarrage à la demande.
- OpenVPN est manuel. `tools/build-openvpn.sh` prépare Core 3.11.8, OpenSSL, Asio,
  LZ4 et fmt. Xcode compile l’adaptateur Objective-C++ et Core dans PacketTunnel.
  La clé P-256 est stockée chiffrée puis fournie en mémoire à Core selon le modèle
  macOS. Le CSR porte le nom `FuzeVPN iOS`. Le renouvellement du certificat passe
  par le flux applicatif existant. Une reprise réseau du fournisseur réutilise le
  profil déjà remis en mémoire.

## Contrôles de livraison

Le workflow [iOS](../.github/workflows/ios.yml) compile sans certificat sur macOS.
Les tests Swift s’exécutent en parallèle des compilations. Les tests Flutter
marqués `golden` comparent chaque pixel sur Windows, la plateforme de référence
des images Android. Le rendu des polices varie selon l’hôte. Tous les autres
tests Flutter s’exécutent sur macOS. Pour répéter ces contrôles après amorçage
sur Mac, exécuter les commandes suivantes.

```bash
source .toolchain/env.sh
python3 tools/xcode/generate_project.py --check
python3 tools/xcode/validate_project.py
python3 -B tools/tests/test_openvpn_build.py
for script in tools/tests/*.sh; do bash "$script" || exit 1; done
bash tools/build-engine.sh --test-only
flutter analyze --no-pub lib test
flutter test --no-pub --reporter expanded --exclude-tags golden
```

Sous Windows, avec la même révision de Flutter et les dépendances du fichier
`pubspec.lock`, exécuter `flutter test --no-pub --reporter expanded --tags golden`.

Les tests TLS utilisent leur propre autorité dans le processus de test.
Avant le 1er mars 2029, renouveler ensemble l’autorité et le certificat serveur de
[`synthetic_tls_fixture.dart`](../test/fixtures/api_transport/synthetic_tls_fixture.dart).
Conserver les noms `localhost` et `127.0.0.1` et l’usage `serverAuth`. La clé de
test est publique. Ne jamais installer cette autorité dans le trousseau système.

Sur iPhone ou iPad signé, contrôler notamment les scénarios suivants.

1. Refus puis acceptation du VPN, arrêt depuis Réglages, annulation pendant la
   connexion, relance de l’app avec tunnel actif et après redémarrage du téléphone.
2. Chaque protocole, résolution DNS, IPv4 seul et double pile. Bloquer les ports
   directs sur un réseau de test pour contrôler l’ordre Automatique et le passage
   en Furtif. Vérifier l’absence de trafic hors tunnel pendant la transition.
3. Veille, réveil, passage Wi-Fi vers cellulaire, perte complète du réseau,
   récupération Furtif et consommation mémoire de l’extension sous charge.
4. CSR, activation, renouvellement, rejet d’un certificat révoqué et suppression
   d’identité. Contrôler le nom du CSR auprès du signataire.
5. Authentification, invité, renouvellement de session interrompu, déconnexion hors
   ligne et reprise après déverrouillage. Contrôler le navigateur OAuth et Turnstile.
6. Achats sandbox, essai, paiement différé, restauration explicite, renouvellement,
   changement de compte, refus serveur et gestion des abonnements.
7. Affichage, masquage des réglages Android et export d’un rapport sans identifiant
   de compte, adresse, secret ou profil.

Avant soumission, vérifier les déclarations de confidentialité et de chiffrement
des deux produits avec les traitements réels. La [règle 5.4 d’Apple](https://developer.apple.com/app-store/review/guidelines/#vpn-apps)
impose notamment un compte d’organisation et une information sur les données et
leur usage avant tout achat ou utilisation du service VPN. Vérifier ce parcours,
la politique de confidentialité et les exigences des territoires de diffusion.
