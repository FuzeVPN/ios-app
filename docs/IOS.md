# Compiler et valider FuzeVPN pour iOS

[Index iOS](README.md) · [Signature](#signature-et-services) · [Moteurs](#moteurs-et-stockage) · [Contrôles de livraison](#contrôles-de-livraison)

Le dépôt contient les sources de l’application et de son extension réseau. Le serveur
d’authentification, les passerelles VPN et les services de facturation sont externes.
Les documents Android conservés dans le dépôt concernent la version d’origine.

## Première compilation sur Mac

Utiliser un Mac avec Xcode complet en version 26 ou ultérieure, ses SDK iPhoneOS et
Simulator, la licence Xcode acceptée et les composants de première ouverture
installés. Prévoir Git, le Python 3 de Xcode, Bash, Perl, Make, curl et shasum.
Lancer les commandes à la racine du dépôt.

Depuis le 28 avril 2026, App Store Connect n’accepte que les builds produites avec
Xcode 26 et le SDK iOS 26 ou ultérieurs. `tools/build-ios.sh` en Release, avec ou
sans `--signed`, et la phase de build Xcode en Release ou en Archive pour
appareil refusent donc un `xcodebuild` antérieur à 26 ou un SDK `iphoneos`
antérieur à 26.0, avec un message qui indique la version trouvée. Les builds
Debug et Profile hors archive (simulateur ou appareil, depuis Xcode ou
`tools/build-native.sh`) et `tools/build-ios.sh --simulator` acceptent encore un
Xcode plus ancien.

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

Si plusieurs versions de Xcode coexistent, sélectionner une version 26 dans le
terminal, par exemple avec
`export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer`. Le premier
amorçage a besoin du réseau. Les versions et empreintes de Flutter 3.47.8,
Go 1.27.5 et des dépendances natives figurent dans `.flutter-version` et
`tools/*-pins.json`. La ligne `toolchain` de `ios/engine/go.mod` reprend la version
de Go épinglée, et `tools/build-engine.sh` refuse tout autre compilateur. Le script
installe les outils dans `.toolchain/` et utilise le verrouillage de `pubspec.lock`.
Il lance `flutter pub get`, qui réécrit `analysis_options.yaml` et
`lib/l10n/generated` : la copie versionnée doit être exactement cette sortie, en
LF. La CI échoue si un fichier suivi change à cette étape, car une archive exige
un arbre propre. Pour réutiliser les caches déjà alimentés,
exécuter `bash tools/bootstrap-ios.sh --offline`. Dans un nouveau terminal, recharger
`source .toolchain/env.sh`.

Limite connue de Flutter 3.47.8 sous iOS 27 : avec VoiceOver, le balayage à un
doigt s’arrête au dernier élément visible d’une page qui défile (inscription,
Compte, liste des lieux). Le geste à trois doigts fait défiler la page, puis le
balayage reprend. iOS 26 n’est pas touché, et le code Dart de l’app ne peut pas
corriger ce comportement
([flutter/flutter#192774](https://github.com/flutter/flutter/issues/192774)).
Le correctif est dans Flutter 3.50.3. La mise à jour prévue vers cette version
ou une plus récente change `.flutter-version`, `tools/flutter-pins.json`,
`pubspec.yaml`, les notices et les images de référence. Refaire ensuite l’essai
VoiceOver de la liste des scénarios ci-dessous.

| Commande | Résultat |
|---|---|
| `bash tools/build-ios.sh` | Release sans signature dans `build/ios/iphoneos/Runner.app` |
| `bash tools/build-ios.sh --simulator` | Debug dans `build/ios/iphonesimulator/Runner.app` |
| `bash tools/build-ios.sh --signed` | Release avec les paramètres locaux de signature, pour un appareil de développement |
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
| Groupe de trousseau | `$(AppIdentifierPrefix)com.fuzevpn.ios` | Aucun |

Enregistrer les deux identifiants chez Apple, activer les capacités indiquées,
associer le même App Group et vérifier les droits dans chaque profil.
L’extension analyse du trafic non fiable et n’a aucun groupe de trousseau : elle
ne peut lire ni la clé du coffre ni les jetons. Ne pas lui ajouter le partage de
trousseau. `validate_project.py` refuse ce droit, la clé `FuzeKeychainAccessGroup`
et tout appel au trousseau dans ses sources. Avec `--bundle`, il contrôle aussi
les droits signés de l’extension : Xcode y ajoute son groupe implicite
`TEAMID.com.fuzevpn.ios.tunnel`, qui reste admis, mais le groupe de l’app y est
refusé. Activer les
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
Apple, et ses droits d’invité ne reconnaissent que Google Play (voir [Contrôles
communs à étendre](APP_STORE.md#contrôles-communs-à-étendre)). La feuille d’achat exige un contexte serveur valide. Le client finalise les
transactions après la vérification serveur.

Pour l’ouverture de la fiche de mise à jour, compiler l’identifiant numérique de
l’app dans la build :

```bash
flutter build ipa --dart-define=FUZE_APP_STORE_ID=<id>
```

Pour une archive lancée depuis Xcode, écrire d’abord la configuration avec
`flutter build ios --config-only --release --dart-define=FUZE_APP_STORE_ID=<id>`,
sans autre commande Flutter ensuite : chacune réécrit
`ios/Flutter/Generated.xcconfig`. La variable d’environnement `FUZE_APP_STORE_ID`
n’est lue que par `tools/build-ios.sh`, qui ne produit pas d’archive. Sans cette
valeur, le lien lance une recherche FuzeVPN sur l’App Store et l’archive affiche
l’avertissement « no --dart-define=FUZE_APP_STORE_ID=<id> » dans le journal Xcode.

### Sources MPL

Chaque build distribuée a son propre tag `ios-v<version>-<build>`, par exemple
`ios-v1.4.0-80400` : `<version>` et `<build>` sont `CFBundleShortVersionString`
et `CFBundleVersion` de la build, c’est-à-dire `FLUTTER_BUILD_NAME` et
`FLUTTER_BUILD_NUMBER`. L’écran « Licences des composants » renvoie vers
`https://github.com/FuzeVPN/ios-app/tree/ios-v<version>-<build>`, construit à
partir de la version et du numéro de build installés, ou vers la racine du
dépôt si l’un des deux est inconnu. Avant toute archive destinée à la
distribution, pousser ce tag sur le commit compilé, dans le dépôt public
([LICENSING.md](../LICENSING.md)). **Un tag publié ne se déplace jamais** : les
builds déjà distribuées désignent ses sources. Une deuxième build de la même
version, après un refus de l’App Review ou pour une itération TestFlight,
reçoit un nouveau numéro de build (`version: 1.4.0+80401` dans `pubspec.yaml`,
ou `flutter build ipa --build-number 80401`) et son propre tag
(`ios-v1.4.0-80401`).

Pour une archive pour appareil (Archive de Xcode, `xcodebuild archive` ou
`flutter build ipa`, c’est-à-dire `ACTION=install`), la phase « Build native
engines » lance d’abord `python3 tools/check_source_url.py --require-head`
avec `--build-name` et `--build-number`, lus dans `FLUTTER_BUILD_NAME` et
`FLUTTER_BUILD_NUMBER` (à défaut `MARKETING_VERSION` et
`CURRENT_PROJECT_VERSION`) ; l’archive échoue si Xcode ne fournit pas la
version ou le numéro de build. Hors Xcode, le script lit `pubspec.yaml`. Il
échoue si cette adresse ne répond pas 200 à une requête sans authentification
ni redirection, si un fichier suivi par Git a une modification non commitée, ou
si le tag local ou celui du dépôt public ne désigne pas `HEAD`. Quand le tag
désigne déjà un autre commit, le message demande un nouveau numéro de build et
jamais le déplacement du tag. Une version transmise différente de celle de
`pubspec.yaml`, par exemple avec `flutter build ipa --build-name`, est
refusée, sauf si
`FUZE_ALLOW_BUILD_NAME_OVERRIDE=1` confirme ce choix : le script contrôle alors
le tag de la version transmise, celle que l’app affiche. Un numéro de build
différent de celui de `pubspec.yaml` est admis. Sans `--require-head`, le
script ne contrôle que l’adresse ; `--print-url` l’affiche sans requête. La CI
ne le lance pas à chaque poussée, car il ne concerne que les archives. Les builds de
développement, `bash tools/build-ios.sh --signed` compris, ne sont pas
concernées. Pour une archive qui ne sera jamais envoyée à App Store Connect,
par exemple une installation ad hoc interne avant publication, lancer
l’archive en ligne de commande avec `FUZE_SKIP_SOURCE_URL_CHECK=1` : la phase
affiche alors un avertissement. Cette variable est interdite pour toute
archive soumise.

### Conformité d’export du chiffrement

`ios/Runner/Info.plist` déclare `ITSAppUsesNonExemptEncryption` à `true` :
l’app embarque des algorithmes de chiffrement standard qui ne sont pas ceux
d’iOS, à savoir OpenSSL et OpenVPN 3 Core dans l’extension, TLS et REALITY
(Xray-core) ainsi que WireGuard et AmneziaWG dans le moteur Go. Tant que
`ITSEncryptionExportComplianceCode` manque, App Store Connect pose les
questions de conformité d’export pour chaque build envoyée, qui reste en
« Missing Compliance » jusqu’à la réponse. Avant la première soumission :

1. Dans App Store Connect, répondre au questionnaire de chiffrement de l’app :
   elle utilise du chiffrement, et des algorithmes standard en plus de ceux
   du système, sans algorithme propriétaire. Indiquer une diffusion en France.
   Si le questionnaire mentionne d’autres obligations, par exemple un rapport
   annuel d’auto-classification aux États-Unis, les suivre.
2. Pour diffuser en France, l’organisation qui publie l’app dépose auprès de
   l’ANSSI une déclaration de fourniture d’un moyen de cryptologie, selon les
   formulaires et modalités publiés par l’ANSSI. Le dossier décrit les
   fonctions de chiffrement ci-dessus et leurs algorithmes. L’ANSSI délivre un
   récépissé ; le délai d’instruction ne dépend pas de l’équipe et peut
   s’allonger si des compléments sont demandés. Le prévoir dans le calendrier
   sans présumer de sa durée.
3. Téléverser le récépissé de l’ANSSI dans la documentation de chiffrement de
   l’app dans App Store Connect. Une fois la documentation acceptée, App Store
   Connect attribue un code de conformité d’export.
4. Ajouter ce code à `ios/Runner/Info.plist`, sans modifier
   `ITSAppUsesNonExemptEncryption` :
   `<key>ITSEncryptionExportComplianceCode</key>` suivi de
   `<string>` et du code attribué. Envoyer ensuite une build TestFlight et
   vérifier qu’elle ne passe plus par « Missing Compliance ».

`python3 tools/xcode/validate_project.py`, avec ou sans `--bundle`, échoue si
`ITSAppUsesNonExemptEncryption` manque ou n’est pas vrai, et affiche un
avertissement tant que `ITSEncryptionExportComplianceCode` manque : la CI et
`tools/build-ios.sh` continuent. Pour une archive pour appareil, la phase
« Build native engines » lance `validate_project.py --export-compliance`, qui
avertit de la même façon. Avec `FUZE_REQUIRE_EXPORT_COMPLIANCE=1`, ce contrôle
devient bloquant et l’archive échoue sans code. Définir cette variable pour les
archives de livraison dès que le code figure dans `Info.plist`.

Les requêtes SmartDNS doivent arriver en IPv4, car le service lit l’adresse
publique d’origine. Le client résout le nom de l’API pour les deux familles. Il
garde les adresses IPv4 et les adresses IPv6 synthétisées par NAT64 : préfixe
`64:ff9b::/96` ou préfixe découvert par `ipv4only.arpa` (RFC 7050). Les adresses
sont essayées toutes les 250 ms sans abandonner l’essai précédent. La tentative
parallèle commence par une autre adresse. Sans route IPv4, le client essaie
d’abord les adresses NAT64 décrites ci-dessous, puis passe par le nom d’hôte : le
service répond alors que SmartDNS exige IPv4, et la page l’indique au lieu d’une
erreur réseau. Chaque requête ouvre sa propre connexion : une connexion gardée
resterait sur le réseau quitté, et le service lirait l’adresse de celui-ci.
Un DNS64 ne synthétise pas d’adresse
quand le nom publie déjà une adresse IPv6, ce qui est le cas de l’API. Si aucune
adresse ne convient, ou si les adresses IPv4 échouent faute de route, le client
découvre le préfixe NAT64 par `ipv4only.arpa`, demande les adresses IPv4 de l’API
et construit lui-même les adresses IPv6 (RFC 6052, préfixes /32 à /96). Si elles
échouent ou ne répondent pas en 5 s, la requête passe par le nom d’hôte.

Les diagnostics locaux et leur export passent par le schéma v1, avec `platform=ios`
et `os_family=ios`. Leur envoi est coupé sur iOS, voir
[Envoi des diagnostics](#envoi-des-diagnostics). La route native de renouvellement
de session utilise `https://api.fuzevpn.com/` et la route réseau par défaut d’iOS.
Une interruption conserve la demande chiffrée et son identifiant pour la prochaine
tentative. Les déconnexions non confirmées sont rejouées au lancement.

### Envoi des diagnostics

`POST /v1/diagnostics` refuse aujourd’hui tout rapport `platform=ios`. Sur iOS,
l’app ne propose donc ni la case d’envoi ni l’envoi automatique, et n’envoie rien,
même si un accord a été enregistré par une version antérieure. L’utilisateur prépare
le rapport et l’enregistre dans un fichier. Tout dépend d’une seule condition,
`PlatformFeatures.supportsDiagnosticUpload` (`lib/core/platform_features.dart`).

Avant de la rouvrir, le service doit :

- accepter `platform` = `ios` dans le contrôle du rapport, dans l’enregistrement et
  dans une migration qui élargit la contrainte SQL de la colonne `platform` ;
- accepter `environment.os_family` = `ios` ;
- accepter `environment.build_mode` pour `ios` ;
- fixer le nombre d’événements admis pour `ios` : l’app en envoie 1 000 au plus ;
- ajouter `ios` au contrat des diagnostics et à ses tests, qui le citent comme
  plateforme refusée.

Le rapport iOS ne contient ni `always_on` ni `lockdown`, réservés à Android. La route
refuse la session d’un invité (`account_login_required`) : l’app ne lui propose pas
l’envoi. Ne jamais annoncer `android` pour contourner le refus. Une fois le service
déployé, faire accepter un rapport iOS réel par un compte de test, puis retirer la
restriction de cette condition.

## Moteurs et stockage

- La préparation demande le consentement à l’utilisateur puis installe la
  configuration NetworkExtension. Les préférences du système ne contiennent que
  la version du protocole et les données publiques de configuration. Les clés et
  profils sont transmis en mémoire par message au fournisseur après démarrage.
- L’application conserve sessions, file de déconnexion et identités dans
  `Library/Application Support/FuzeVPN/store.v1` du groupe partagé. Le fichier
  chiffré par AES-256-GCM est remplacé atomiquement sous verrou. La clé réside
  dans le trousseau avec accès après premier déverrouillage, limité à cet appareil.
  Seule l’application accède à ce groupe de trousseau, pas l’extension.
- `ios/engine` est compilé avec `GOOS=ios` en archive C. L’appareil utilise arm64,
  le simulateur arm64 et x86_64. Le correctif Xray s’applique à une copie vérifiée
  des sources. Les sorties de chaque SDK restent séparées sous `build/ios-native`.
- En Automatique, le client essaie WireGuard puis le profil AmneziaWG 3.1 du même
  nœud si disponible, puis les entrées Furtif valides. Une preuve de connexion est
  requise avant d’afficher l’état connecté. Les routes de veille couvrent les deux
  familles IP entre essais. Le client ne configure pas le démarrage à la demande.
- Le VPN ne démarre que depuis l’app, seule à détenir les clés. Allumé depuis
  Réglages ou le Centre de contrôle, il s’arrête aussitôt : l’extension refuse
  ce départ avec le code `start_requires_app`. Si l’app était suspendue ou
  fermée quand le VPN a été coupé, l’accueil affiche ensuite « Déconnecté » et
  un avis demande de lancer la connexion depuis FuzeVPN. Si elle était active,
  elle a déjà oublié le tunnel et affiche seulement « Déconnecté ».
- Certains réseaux laissent passer la poignée de main et quelques paquets, puis
  bloquent le reste. Pendant les premières secondes d’un tunnel WireGuard,
  AmneziaWG ou Furtif, l’extension suit donc les données reçues, sans compter les
  poignées de main (`WireGuardInitialWatch`). Elle envoie une question DNS au
  début, puis après 5 et 10 s. Un serveur sain répond à toute donnée en 10 s au
  plus : des envois restés 15 s sans réponse indiquent un blocage. Un tunnel au
  repos n’est jamais jugé figé. Un changement de réseau termine ce suivi, une
  veille de l’iPhone le fait repartir de zéro. Le suivi recommence quand une
  reprise aboutit, car une poignée de main suffit à la terminer. Il recommence
  aussi quand deux poignées de main se suivent de moins de 100 s sans données
  entre elles : le moteur les refait alors faute de réponse.
  - En Automatique, l’app joint les étapes suivantes au message de connexion.
    L’extension les garde scellées en mémoire. Elle passe seule à l’étape
    suivante, même app suspendue ou fermée. En Furtif, elle passe à l’entrée
    suivante. Quand tout est figé, elle recommence avec un délai croissant,
    de 5 à 60 s, et de 20 s au plus quand elle a quitté un protocole direct.
    L’app affiche ensuite le protocole annoncé par l’extension.
  - Après un changement de réseau, un protocole direct garde son moteur. En
    Automatique, si des paquets partent pendant 20 s sans aucune réponse,
    l’extension passe à l’étape suivante. Elle fait de même quand le serveur se
    tait sur le même réseau, ce qu’elle constate après 240 s de trafic sans
    réponse. En Furtif, un tel silence mène à l’entrée suivante, un autre réseau
    à la première.
  - Une entrée Furtif en XHTTP qui se fige rouvre seule sa connexion après
    environ 60 s de silence. Si des données repassent à chaque fois, les 240 s
    ne sont jamais atteintes et l’extension reste sur cette entrée. Se
    reconnecter repart de la première entrée ; changer de lieu ou de réseau
    contourne le problème.
  - Si le réseau change alors que l’extension a déjà quitté un protocole direct
    et cherche encore une étape qui passe, elle recommence aussitôt par ce
    protocole, puis reprend l’ordre habituel. Un simple réveil sur le même
    réseau ne change pas l’ordre. Deux limites : un essai AmneziaWG ou Furtif
    déjà en cours à ce moment est gardé s’il aboutit, et si le nouveau réseau
    bloque aussi le protocole direct, le passage en Furtif prend environ 5 s
    de plus, ou environ 15 s si ce réseau laisse passer la poignée de main.
  - Les étapes gardent les accès Furtif reçus à la connexion : l’app ne les
    renouvelle que dans un tunnel Furtif. Passé leur validité, un tunnel direct
    ne peut plus passer en Furtif sans nouvelle connexion. Un tunnel passé en
    Furtif n’essaie pas de revenir à WireGuard ou AmneziaWG tant que ses accès
    sont valables, même sur un réseau qui bloque Furtif.
  - L’app retient les protocoles directs bloqués : ceux qui échouent à la
    connexion ou que ce suivi juge figés, une fois qu’une autre étape a réussi
    sur le même réseau. Si toutes échouent, le serveur ou le réseau est en
    cause et rien n’est retenu. La connexion Automatique suivante saute ces
    protocoles, sur ce réseau et pendant 24 h. Cette mémoire n’est pas
    enregistrée. Un blocage survenu pendant que l’app est suspendue ou fermée
    n’est retenu que si elle est rouverte avant la déconnexion ou le changement
    de réseau.
  - Un protocole quitté après 20 s sans aucune réponse, poignée de main
    comprise, n’est pas retenu, car une simple coupure du réseau a le même
    effet. S’il est vraiment bloqué, la connexion Automatique suivante l’essaie
    encore une fois, environ 8 s, avant de le retenir.
  - L’app suspendue ne voit pas tous les changements de réseau. Tunnel en
    place, l’extension les compte et donne ce nombre à chaque relevé
    (`networkChanges`). S’il a changé, l’app oublie les blocages, puis ajoute
    ceux du nouveau réseau. Perdre puis retrouver le même Wi-Fi compte aussi
    comme un changement : la connexion Automatique suivante réessaie alors une
    fois les protocoles bloqués. VPN coupé, l’app compare seulement les
    passerelles : deux box de même adresse restent alors indiscernables.
    L’extension ne les distingue pas non plus si l’iPhone a dormi pendant tout
    le trajet et ne lui a signalé aucun état intermédiaire.
  - Un protocole bloqué n’est plus sauté dès que ses données passent de nouveau :
    elles reprennent avant que l’extension le quitte, ou elle y revient et le
    serveur répond pendant les premières secondes. Une poignée de main seule ne
    suffit pas. La dernière option n’est jamais retirée.
  - Un protocole direct choisi à la main n’a pas de suite. L’accueil affiche
    Reconnexion. L’extension garde les routes et attend de nouvelles données.
- OpenVPN est manuel. `tools/build-openvpn.sh` prépare Core 3.12_git (`master`,
  commit `566cd3a5`, fusion de `release/3.11.8`), OpenSSL, Asio, LZ4 et fmt. Ce
  commit, qui s’annonce `3.12_git:master`, n’est pas la version publiée 3.11.8 :
  il est conservé parce qu’il contient déjà les correctifs de sécurité de
  `release/3.11.8` (CVE-2026-106017) et se compile avec Asio 1.36.0, alors que
  ce tag épingle Asio 1.24.0. Les correctifs Asio du répertoire `deps`
  d’OpenVPN 3, dont celui pour NAT64 sur Apple, ne sont pas appliqués et
  `ASIO_APPLE_NAT64` n’est pas défini. Sans le correctif Asio 0001, Core écrit
  l’adresse synthétisée par NAT64 avec le suffixe de portée `%<n>` que
  `getaddrinfo` d’iOS renvoie parfois. `TransportReachesEndpoint`
  (`ios/PacketTunnel/OpenVPN/FZActivationContract.hpp`) retire ce suffixe
  décimal avant `inet_pton`. Il refuse toujours les adresses link-local,
  multicast et `::/80`, ainsi que celles qui ne portent pas l’IPv4 du point
  d’accès dans leurs 32 derniers bits. Ce retrait ne concerne que le contrôle
  de l’adresse : la socket garde la portée. Core compare aussi l’expéditeur de
  chaque réponse à l’adresse du serveur, portée comprise, alors que le système
  annonce les réponses sans portée : il les rejetterait toutes. Le profil
  généré contient donc `float`, qui désactive cette seule comparaison. La
  socket reste connectée au point d’accès, le système écarte donc les autres
  expéditeurs, et tls-crypt-v2 authentifie le canal de contrôle.
  `tools/tests/openvpn.sh` vérifie ces deux règles.
  Suivre les avis de sécurité de `master` et de la ligne 3.11.x. Xcode compile
  l’adaptateur Objective-C++ et Core dans PacketTunnel.
  La clé P-256 est stockée chiffrée puis fournie en mémoire à Core selon le modèle
  macOS. Le CSR porte le nom `FuzeVPN iOS`. Le renouvellement du certificat passe
  par le flux applicatif existant. Une reprise réseau du fournisseur réutilise le
  profil déjà remis en mémoire.
  L’extension Packet Tunnel n’a ni la session ni l’accès à l’API : elle ne
  renouvelle pas le certificat client pendant une session, et Core garde le
  profil reçu au démarrage. L’application le renouvelle de façon transparente,
  à la connexion et, pour un tunnel OpenVPN connecté, au démarrage de l’app et
  à chaque retour au premier plan, quand le certificat expire dans 7 jours ou
  moins ou a expiré (même fenêtre que l’API et qu’Android). La demande part à
  travers le tunnel, avant de l’arrêter, pour qu’un refus ne coûte rien :
  accès, liste des appareils et familles d’adresses vérifiés, nouvelle CSR,
  puis renouvellement. Le code natif prépare cette CSR à côté de l’identité en
  service, sans toucher à ses clés. Si l’app est masquée avant la demande de
  renouvellement, rien n’est envoyé et le retour suivant recommence.
  L’API révoque l’ancien certificat, puis attend jusqu’à 8 s que le nœud
  l’applique avant de répondre. Le nœud ferme alors la session de ce
  certificat : la réponse ne peut plus passer par ce tunnel. Sans réponse au
  bout de 10 s, ou sur `409 openvpn_operation_pending`, l’app arrête donc le
  tunnel et renvoie la même CSR hors de lui. Le serveur la reconnaît, ne la
  compte pas dans sa limite horaire et redonne le certificat. Elle est
  renvoyée trois fois au plus, à 2 s d’intervalle, puis le tunnel est
  reconnecté au même lieu. Il est coupé pendant ces quelques secondes. Pendant
  tout ce travail, l’app garde une tâche d’arrière-plan (`setAppRequest`) :
  elle peut être masquée, dans la limite du temps qu’iOS lui laisse (environ
  30 s).
  Un refus de l’API ou une limite horaire laissent le tunnel actif, avec un
  message, comme une demande qui n’a pas pu partir (aucune connexion à l’API).
  Si l’app a été masquée pendant l’opération, que personne n’a demandée,
  l’échec est seulement noté dans les journaux ; un message n’est affiché que
  si le renouvellement a coupé le tunnel. Une réponse est perdue si le réseau
  l’interrompt, si elle est illisible, ou si une passerelle répond `502`,
  `503` ou `504` à la place de l’API, sans code d’erreur de celle-ci. Si aucun
  renvoi n’aboutit, le VPN reste arrêté, avec un message, et le retour suivant
  dans l’app reprend le renouvellement puis la connexion. Il ne le fait pas si
  l’utilisateur s’est connecté, a arrêté le VPN ou a choisi un autre lieu ou
  un autre protocole entre-temps, ni après la fermeture de l’app : la
  connexion suivante renouvelle alors. La même CSR est aussi redemandée si le
  certificat est reçu mais que le code natif refuse la reconnexion avant
  d’avoir arrêté le tunnel. Un retour qui a lieu pendant que la demande est
  encore en cours n’en envoie pas une seconde : il est traité dès qu’elle se
  termine. Si la connexion est coupée avant, la suivante renouvelle : une fois
  la CSR de renouvellement préparée, l’ancien certificat ne peut plus démarrer
  un tunnel. Deux autres cas arrêtent le tunnel : un profil révoqué
  (`openvpn_profile_revoked`), dont l’identité est nettoyée, et une erreur
  OpenVPN dont l’arrêt n’est pas confirmé, qui est arrêtée avant la demande.
  Un tunnel arrêté entre-temps depuis les Réglages d’iOS n’est pas relancé. Si
  seule la reconnexion échoue, le message donne l’erreur de connexion, pas un
  échec du renouvellement.
  Hors de ces cas, le même certificat est retenté au plus une fois par
  heure. Un certificat obtenu depuis la dernière tentative n’est renouvelé
  qu’une fois expiré ou passé la moitié de sa durée de vie. Un Retry-After de
  l’API est attendu sans message.
  **Limite non corrigée** : si le réseau se coupe juste après l’envoi de la
  demande et que l’app est masquée au même moment, l’app arrête le tunnel au
  bout de 10 s et le VPN reste coupé jusqu’au retour dans l’app. Rien ne le
  signale avant ce retour, car l’app n’envoie aucune notification, et le trafic
  sort sans VPN dès que le réseau revient. Garder le tunnel tant que l’iPhone
  est hors ligne demanderait de reconnaître une vraie coupure à travers le VPN.
  Ce n’est pas sûr : VPN actif, le chemin réseau donné par iOS peut être celui
  du tunnel et ne nommer aucune interface physique alors que le réseau marche.
  Lu à tort comme hors ligne, il laisserait en place un tunnel mort dans le cas
  courant, où la réponse se perd parce que le serveur a déjà révoqué l’ancien
  certificat. Ce que répond iOS dans ces deux cas est à mesurer sur iPhone avant
  tout changement.
  **Limite non corrigée** : une session OpenVPN laissée active sans ouvrir
  l’app pendant les 7 derniers jours du certificat se coupe sans prévenir. À
  l’échéance, le serveur refuse le certificat à la renégociation TLS suivante
  (au plus une heure, `reneg-sec` par défaut) et le tunnel s’arrête. La
  connexion suivante depuis l’app renouvelle le certificat. Aucune tâche
  `BGAppRefreshTask` n’est utilisée. Elle ne demande aucune autorisation à
  l’utilisateur (seulement le mode d’arrière-plan et
  `BGTaskSchedulerPermittedIdentifiers`), mais iOS décide seul de son exécution
  et la lance rarement, voire jamais, pour une app qu’on n’ouvre pas. Son
  budget est d’environ 30 s, et le Runner iOS n’a pas de renouvellement
  natif : un arrêt du tunnel en arrière-plan sans reconnexion garantie
  produirait la coupure qu’on veut éviter. Une notification locale avant
  l’échéance demanderait une nouvelle autorisation de notifications et n’est
  pas ajoutée. Le seuil de 7 jours n’est pas élargi : c’est la fenêtre de
  renouvellement de l’API, et l’acceptation d’un renouvellement anticipé n’est
  pas documentée.

## Contrôles de livraison

Le workflow [iOS](../.github/workflows/ios.yml) compile sans certificat sur l’image
`macos-26` de GitHub Actions. Les tâches de compilation et de tests Swift
sélectionnent explicitement `/Applications/Xcode_26.6.app` et échouent si
`xcodebuild` ou le SDK `iphoneos` est antérieur à 26.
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
python3 -B tools/tests/test_ios_release_checks.py
python3 -B tools/tests/test_check_source_url.py
for script in tools/tests/*.sh; do bash "$script" || exit 1; done
bash tools/build-engine.sh --test-only
flutter analyze --no-pub lib test
flutter test --no-pub --reporter expanded --exclude-tags golden
```

Sous Windows, avec la même révision de Flutter et les dépendances du fichier
`pubspec.lock`, exécuter `flutter test --no-pub --reporter expanded --tags golden`.

### Routes et réseau local à mesurer sur iPhone

L’app demande `enforceRoutes = true`, `includeAllNetworks = false` et
`excludeLocalNetworks = false` (`TunnelManager.configure`), et ses plans ne
contiennent que les routes par défaut `0.0.0.0/0` et `::/0`. Rien n’établit ici
si iOS impose ces routes par défaut comme les routes plus précises. S’il ne les
impose pas, des connexions pourraient sortir hors du VPN. S’il les impose, le
réseau local pourrait être coupé. Une seule campagne répond aux deux questions.
Ne modifier ni les routes ni ces réglages avant d’avoir ses résultats.

Matériel : un iPhone sous iOS 27 et un autre sous la plus ancienne version
disponible, une carte SIM avec données cellulaires, un routeur de test qui sait
perdre des paquets (`tc netem` sous Linux ou OpenWrt) et envoyer l’option DHCP
121 (`dnsmasq`), un serveur qui renvoie l’adresse IP vue et note l’heure de
chaque requête, un Mac pour lire les diagnostics. Pour le réseau local : une
enceinte AirPlay, une Apple TV, une imprimante AirPrint, un NAS, la page de la
box et, si possible, une voiture avec CarPlay sans fil.

Pour chaque ligne, noter le modèle, la version d’iOS, la build de FuzeVPN et le
protocole. Refaire la partie A en WireGuard, Furtif et OpenVPN, la partie B dans
les quatre protocoles.

**A. Sorties hors du VPN**

1. VPN coupé, relever l’adresse IP vue en Wi-Fi (`IP-W`), puis en cellulaire
   seul (`IP-C`). VPN connecté en Wi-Fi, relever celle du nœud (`IP-N`).
2. Activer les données cellulaires et l’Assistance à la connectivité (Réglages >
   Wi-Fi). Se connecter au VPN en Wi-Fi.
3. Lancer dans Safari une page qui interroge le serveur chaque seconde avec une
   nouvelle connexion (`Connection: close`, URL unique), en IPv4 puis en IPv6.
   La laisser au premier plan 10 minutes.
4. Au bout d’une minute, dégrader le Wi-Fi : 30 % de pertes et 800 ms de latence
   pendant 4 minutes, puis 80 % de pertes pendant 2 minutes, puis retour à la
   normale.
5. Produire un sysdiagnose juste après. Y chercher les connexions des apps
   ouvertes sur `pdp_ip0` pendant l’essai. Celles de l’extension FuzeVPN vers le
   nœud sont normales.
6. Refaire les étapes 2 à 5 avec l’Assistance à la connectivité désactivée. Cet
   essai sert de témoin.
7. Refaire l’étape 3 sur un Wi-Fi sain dont le DHCP annonce, par l’option 121,
   `0.0.0.0/1` et `128.0.0.0/1` vers le routeur de test. Capturer le trafic sur
   ce routeur.
8. Refaire l’étape 7 en coupant le nœud pendant l’essai, pour couvrir la veille
   entre deux essais de reprise.

Attendu : le serveur ne voit que `IP-N`, aucune connexion d’app ne passe par
`pdp_ip0` et le routeur de test ne voit que le trafic chiffré vers le nœud, plus
le contrôle de portail et le DHCP. Une requête perdue est acceptable, une requête
venue de `IP-W` ou de `IP-C` ne l’est pas.

**B. Réseau local**

Sur un Wi-Fi sain, VPN coupé puis connecté : lecture AirPlay audio vers
l’enceinte, AirPlay vidéo vers l’Apple TV, impression AirPrint, page de la box
(`http://192.168.x.x`), fichier du NAS par SMB, CarPlay sans fil. Lancer chaque
usage après la connexion du VPN, puis refaire en le lançant avant. Noter
« fonctionne », « coupé » ou « reprend après N secondes ».

**Décision**

| Résultat | Suite |
| --- | --- |
| A sans fuite, B sans coupure | Aucun changement. Noter les versions mesurées ici. |
| A sans fuite, B coupé | Choisir entre exclure la liste fixe `IpPrefix.localNetworkPrefixes` (sans les DNS du VPN) et garder la coupure en l’écrivant dans l’aide. Ne pas mettre `excludeLocalNetworks` à `true` : un Wi-Fi malveillant pourrait faire passer des adresses publiques pour locales. |
| A avec fuite (étape 4, 7 ou 8) | Bloquer la publication. Essayer la suite ci-dessous, puis refaire A et B en entier. |

En cas de fuite, essayer dans cet ordre, une modification à la fois :

1. Garder les routes par défaut et ajouter à côté les deux moitiés de chaque
   famille (`0.0.0.0/1`, `128.0.0.0/1`, `::/1`, `8000::/1`) dans tous les plans :
   tunnel, veille entre deux essais et IPv6 retenu en mode IPv4 seul. Fixer
   aussi `allowFailover` à `false` pour le DNS si la version d’iOS le permet. Les
   retours publiés se contredisent sur cet ajout : c’est un essai, pas une
   solution connue, et il peut couper le réseau local.
2. Sinon, `includeAllNetworks = true`, à valider avec les quatre protocoles, les
   coupures, les passages entre Wi-Fi et cellulaire et la mise à jour de l’app.
3. Si aucun des deux ne suffit, conseiller dans l’app de couper l’Assistance à
   la connectivité sur les versions d’iOS concernées.

### Vulnérabilités du moteur Go

`bash tools/govulncheck-engine.sh` analyse `ios/engine` pour la cible iOS arm64
avec le Go épinglé et la version de `govulncheck` fixée dans
`tools/dependency-pins.json`. La commande `go` contrôle chaque module téléchargé
auprès de `sum.golang.org`. Le résultat dépend de la base `vuln.go.dev` du jour :
ce contrôle ne bloque donc pas les poussées. La tâche « Go vulnerability scan »
du workflow iOS l’exécute chaque lundi et sur lancement manuel. Le relancer avant
chaque soumission ; le code de sortie 3 signale une vulnérabilité atteinte par le
moteur, à corriger en montant le Go ou le module concerné.

Les tests TLS utilisent leur propre autorité dans le processus de test.
Avant le 1er mars 2029, renouveler ensemble l’autorité et le certificat serveur de
[`synthetic_tls_fixture.dart`](../test/fixtures/api_transport/synthetic_tls_fixture.dart).
Conserver les noms `localhost` et `127.0.0.1` et l’usage `serverAuth`. La clé de
test est publique. Ne jamais installer cette autorité dans le trousseau système.

Sur iPhone ou iPad signé, contrôler notamment les scénarios suivants.

1. Refus puis acceptation du VPN, arrêt depuis Réglages, annulation pendant la
   connexion, relance de l’app avec tunnel actif et après redémarrage du téléphone.
   Après un arrêt depuis Réglages, l’accueil affiche « Déconnecté » sans avis
   d’erreur. Couper puis rallumer le VPN dans Réglages, puis dans le Centre de
   contrôle, app suspendue puis app balayée : à la réouverture, l’accueil
   affiche « Déconnecté » et l’avis « Connexion à lancer depuis
   l’application », une seule fois. Noter aussi ce qu’iOS affiche au moment du
   refus. Refaire l’arrêt pendant la connexion : pendant la poignée de main
   WireGuard, un essai Furtif puis la négociation OpenVPN. L’accueil doit aussi
   revenir à « Déconnecté », sans erreur. Activer ensuite le VPN d’une autre app
   pendant la connexion : l’accueil doit dire qu’un autre VPN a pris la place.
   Après cet usage, la connexion réactive FuzeVPN sans rouvrir la fenêtre
   d’information déjà acceptée.
2. Chaque protocole, résolution DNS, IPv4 seul, double pile et réseau IPv6 seul
   avec NAT64 (partage Internet du Mac). Sur ce dernier, ouvrir la page SmartDNS
   VPN coupé : elle doit afficher l’état du compte (adresses NAT64 construites
   à partir des adresses IPv4 de l’API), sans erreur réseau ; « IPv4 requise »
   seulement sur un réseau IPv6 seul sans NAT64 fonctionnel. En OpenVPN, la
   connexion doit aboutir en Wi-Fi sur ce partage NAT64, comme en WireGuard,
   et aussi en 4G/5G chez un opérateur qui ne donne qu’IPv6.
   Bloquer les ports directs sur un réseau de test pour contrôler l’ordre
   Automatique et le passage en Furtif. Vérifier l’absence de trafic hors
   tunnel pendant la transition. Contrôler aussi le gel juste après la
   connexion.
   - En Automatique, attendre « Connecté » en WireGuard, puis bloquer 3 s plus
     tard tout l’UDP vers le nœud. Attendu : la ligne « wireguard
     initial_freeze » au journal en 20 s environ, l’état Reconnexion, puis
     Connecté en Furtif en moins de 40 s. L’essai AmneziaWG, bloqué lui aussi,
     dure 8 s. Se déconnecter puis se reconnecter : WireGuard n’est plus essayé.
   - Refaire cet essai sans entrée Furtif utilisable : bloquer l’UDP vers le port
     51820 (WireGuard) pendant 20 s seulement, et vers le port 51821 (AmneziaWG)
     tout le temps. Le tunnel revient en WireGuard. Attendre 20 s, se
     déconnecter puis se reconnecter : WireGuard est essayé en premier.
   - Recommencer en ouvrant une autre app dès « Connecté ». La navigation doit
     reprendre sans revenir dans FuzeVPN. Au retour, l’accueil affiche Connecté
     en Furtif et le tunnel n’est pas arrêté.
   - Sans blocage, laisser l’iPhone au repos une minute après la connexion, dans
     chaque protocole : l’état Reconnexion ne doit pas apparaître.
   - En Automatique, connecté en WireGuard en 4G depuis une minute, rejoindre un
     Wi-Fi qui bloque l’UDP vers le nœud, app suspendue. Attendu : Connecté en
     Furtif sans aucun geste, en moins d’une minute. Avec WireGuard choisi à la
     main, l’accueil reste sur Reconnexion, puis revient à Connecté de retour en
     4G.
   - Même départ, vers un réseau de test qui jette les paquets de données de
     WireGuard (premier octet 4), laisse passer ses poignées de main et bloque
     AmneziaWG. Attendu : « Connecté » pendant 20 s au plus, puis Reconnexion et
     Connecté en Furtif. Avec WireGuard choisi à la main : Reconnexion, et non
     « Connecté ».
   - En Furtif avec deux entrées, attendre 20 s après « Connecté », puis bloquer
     l’adresse de la première entrée seulement et garder une page qui se
     recharge. Attendu : reprise sur la deuxième entrée en moins de 5 minutes.
   - En Furtif choisi à la main, bloquer le port 443 vers toutes les entrées
     pendant une minute : Reconnexion, sans avis « Furtif n’est pas prêt ».
   - Couper le nœud, échouer une connexion en Automatique, rallumer le nœud et
     se reconnecter sans changer de réseau : WireGuard est essayé en premier.
   - Sur un Wi-Fi qui bloque l’UDP, se connecter en Automatique, verrouiller
     deux minutes, passer sur un Wi-Fi ouvert dont la box a une autre adresse,
     rouvrir FuzeVPN, se déconnecter, puis se reconnecter : WireGuard est essayé
     en premier.
3. Veille, réveil, passage Wi-Fi vers cellulaire, perte complète du réseau,
   récupération Furtif et consommation mémoire de l’extension sous charge. En
   OpenVPN, couper le réseau pendant 60 s puis le rétablir : le tunnel doit se
   reconnecter sans action de l’utilisateur. Toujours en OpenVPN, lancer la
   connexion en 4G puis rejoindre un Wi-Fi pendant la négociation : le trafic
   doit passer dès la connexion ou après une reprise brève, sans attendre une
   minute. En WireGuard, en AmneziaWG, puis
   en Furtif, verrouiller l’iPhone 10 minutes, le déverrouiller et charger
   aussitôt une page. Elle doit s’afficher en moins de 2 s, sans ligne
   « wireguard wake_unanswered » au journal : l’horloge du moteur s’arrête
   pendant la veille, et il renouvelle donc ses clés au réveil dès que la
   dernière poignée de main date de plus de 120 s. Refaire l’essai en quittant
   le Wi-Fi pendant le verrouillage : même délai. En Furtif, verrouiller puis
   réveiller l’iPhone sur le même Wi-Fi : aucun état de reprise ni nouvelle
   connexion REALITY. En Furtif en 4G, verrouiller l’iPhone plus de 30 minutes,
   puis le déverrouiller. Si la connexion REALITY a été perdue pendant la
   veille (correspondance NAT expirée, serveur redémarré), aucun octet ni
   aucune poignée de main ne répond à la sollicitation envoyée au réveil. Au
   bout de 6 s, l’extension relie alors ses sockets comme après un changement
   de réseau (journal « wireguard wake_unanswered »). Un état de reprise bref
   peut s’afficher, et la navigation doit reprendre en moins de 10 s. Pendant
   une reprise Furtif déjà en cours, un réveil sur le même réseau ne fait pas
   repartir ses tentatives de zéro.
4. Se connecter puis passer aussitôt deux minutes dans une autre app : au
   retour, le tunnel est toujours actif et l’accueil affiche « Connecté ».
   Recommencer en balayant l’app pendant la poignée de main OpenVPN ou Furtif,
   puis en la rouvrant avant et après la fin de la connexion : le tunnel est
   repris, et arrêté seulement si la tentative a échoué. À la première
   connexion, laisser l’alerte « Ajouter des configurations VPN » ouverte plus
   de deux minutes, puis toucher Autoriser : la connexion démarre. Contrôler
   aussi les relancements suivants.
   - Adoption d’un tunnel en reprise. Se connecter en Furtif, puis en
     AmneziaWG, puis en OpenVPN. À chaque fois, balayer l’app, activer le mode
     avion trois minutes, puis rouvrir FuzeVPN. Attendu : le tunnel n’est pas
     arrêté. L’accueil affiche Reconnexion, Attente du réseau ou Vérification,
     et le trafic reprend au retour du réseau sans nouvelle connexion.
   - Relancement pendant la négociation. Appuyer sur Se connecter, balayer
     l’app aussitôt, puis la rouvrir dix secondes plus tard. Attendu :
     l’accueil affiche la vérification en cours, avec le lieu choisi et le
     bouton Annuler, jamais « Déconnecté ». Un appui sur Annuler fait
     disparaître l’icône VPN. Au relancement suivant, aucun tunnel n’est
     adopté. Variante sans appui : l’état passe de lui-même à Connecté.
   - Même scénario en OpenVPN. Pendant l’attente, l’appui sur Se connecter
     n’est pas proposé, et le message « Erreur VPN native non classée » ne
     doit pas apparaître.
   - Arrêt bloqué pendant l’attente (si reproductible, par exemple extension
     figée sous le débogueur). Après « arrêt expiré », l’erreur reste affichée
     avec le lieu. L’app ne relance pas l’arrêt toutes les secondes : l’état
     n’alterne pas entre Déconnexion et Erreur. Un nouvel appui sur Annuler
     relance l’arrêt.
   - Fin du tunnel sans l’app. Se connecter en OpenVPN avec un certificat de
     courte durée, balayer l’app, attendre que le tunnel s’arrête, puis
     rouvrir FuzeVPN. Attendu : la cause (par exemple certificat expiré) est
     affichée une seule fois ; au relancement suivant, l’accueil affiche
     « Déconnecté ».
     Même parcours avec un arrêt depuis Réglages : « Déconnecté », sans erreur.
   - Automatique passé de Furtif à WireGuard. Sur un réseau qui bloque les
     ports directs, se connecter en Automatique et balayer l’app avant la fin
     de la connexion. Rouvrir l’app après l’expiration des entrées Furtif, sur
     un réseau ouvert où le tunnel est repassé en WireGuard direct. Attendu :
     le tunnel n’est pas arrêté et l’accueil affiche WireGuard.
5. CSR, activation, renouvellement, rejet d’un certificat révoqué et suppression
   d’identité. Contrôler le nom du CSR auprès du signataire. Renouvellement
   automatique du certificat OpenVPN :
   - émettre un certificat de 2 heures (donc proche de l’échéance dès
     l’émission), connecter OpenVPN, passer l’app en arrière-plan puis la
     rouvrir. Attendu : une coupure de quelques secondes (10 s d’attente au
     plus avant elle), puis une reconnexion au même lieu, sans message, et un
     nouveau NotAfter dans les journaux. Les réouvertures suivantes, pendant
     la première heure, ne reconnectent pas ;
   - recommencer en mode avion avant la réouverture. Attendu : le tunnel reste
     actif avec un message réseau, et rien n’est retenté avant une heure ;
   - rouvrir l’app puis la quitter aussitôt, pendant la vérification.
     Attendu : le tunnel reste actif, et le renouvellement a lieu à la
     réouverture suivante, sans message ;
   - rouvrir l’app, la quitter dès que la demande est partie, attendre une
     minute puis revenir. Attendu : aucun message réseau, et un nouveau
     NotAfter, obtenu pendant que l’app était masquée ou peu après ce retour,
     sans quitter de nouveau l’app ;
   - rouvrir l’app et passer en mode avion dès que la demande est partie.
     Attendu : le VPN s’arrête avec un message réseau. Quitter le mode avion,
     masquer l’app puis y revenir : le VPN se reconnecte sans autre geste et
     le message disparaît ;
   - recommencer en masquant l’app juste après le passage en mode avion, puis
     quitter le mode avion une minute plus tard, sans rouvrir l’app. Attendu
     (limite connue) : le VPN reste arrêté et rien ne le signale. Rouvrir
     l’app : il se reconnecte sans autre geste.
6. Authentification, invité, renouvellement de session interrompu, déconnexion hors
   ligne et reprise après déverrouillage. Contrôler le navigateur OAuth et Turnstile.
   Connecter un iPhone puis un iPad au même compte : la liste des appareils montre
   « FuzeVPN — iPhone » et « FuzeVPN — iPad ». Un appareil déjà inscrit garde son
   ancien nom jusqu’à sa prochaine inscription WireGuard. Dans Compte,
   « Contacter le support » ouvre Mail avec l’adresse ; sans app d’e-mail, une
   boîte donne l’adresse à copier. Ouvrir Diagnostic depuis le bas de Compte,
   puis toucher le haut du bouton Retour : Compte garde sa place.
7. Achats sandbox, essai, paiement différé, restauration explicite, renouvellement,
   changement de compte, refus serveur et gestion des abonnements. En
   allemand, ouvrir la suppression de compte d’un abonné App Store : le texte
   doit dire « Wenn Sie ein App Store-Abonnement haben … separat im App
   Store. ». En portugais, la page d’abonnement doit dire « Continuar com a App
   Store ». Le traitement d’une transaction `familyShared` est vérifié par
   `tools/tests/storekit.sh` sur ses champs : il ne peut pas être reproduit
   sur appareil sans activer le partage familial sur un produit, ce qui est
   interdit.
8. Affichage, masquage des réglages Android et export d’un rapport sans identifiant
   de compte, adresse, secret ou profil. Fermer aussi la feuille d’enregistrement
   en la glissant vers le bas, puis exporter de nouveau : la feuille se rouvre.
9. Sur une build TestFlight, ouvrir Compte > Licences des composants. Le lien
   doit viser `https://github.com/FuzeVPN/ios-app/tree/ios-v<version>-<build>`
   avec la version et le build installés, et l’adresse doit répondre
   publiquement.
10. Après la première archive, le journal Xcode affiche l’avertissement « no
    valid ITSEncryptionExportComplianceCode » tant que le code manque. Il
    disparaît une fois le code ajouté à `Info.plist`.
11. Sous iOS 27, VoiceOver activé, balayer à un doigt du premier au dernier
    élément de Compte, de l’inscription et de la liste des lieux, puis revenir
    depuis la barre d’onglets. Avec Flutter 3.47.8, le balayage s’arrête au
    dernier élément visible : vérifier que le geste à trois doigts permet de
    continuer. Après la mise à jour de Flutter, tout doit être atteint sans ce
    geste.

Avant soumission, exécuter `python3 tools/check_source_url.py --require-head
--build-name <version> --build-number <build>` avec la version et le numéro
de build de la build livrée, sur le commit tagué `ios-v<version>-<build>`
(l’archive le refait), plus `--allow-build-name-override` si la version
diffère de `pubspec.yaml`. Sans ces options, le script lit `pubspec.yaml` et
contrôle le tag d’une autre build si le numéro de build a été passé à
`flutter build ipa --build-number` sans modifier `pubspec.yaml`. Exécuter
aussi `govulncheck` sur le moteur Go (voir « Vulnérabilités du moteur
Go »). Suivre la procédure de « Conformité d’export du chiffrement ».
Dans App Store Connect, ouvrir `com.fuzevpn.premium.monthly` et
`com.fuzevpn.premium.yearly` et vérifier que les achats multipostes, autorisés
par défaut, sont refusés (voir [Achats multipostes à
refuser](APP_STORE.md#achats-multipostes-à-refuser)) et que le partage familial
est désactivé. Ce dernier réglage est irréversible : ne jamais l’activer, même pour un
test. Vérifier aussi qu’il n’existe ni code d’offre ni aucune offre autre que
l’essai gratuit de 14 jours (voir [Partage familial et codes d’offre
interdits](APP_STORE.md#partage-familial-et-codes-doffre-interdits)).
Vérifier ensuite les déclarations de confidentialité des deux produits avec
les traitements réels. Le manifeste de Runner déclare ce que l’app envoie, lié
au compte, sans suivi, pour le fonctionnement de l’app : adresse e-mail, nom,
identifiants de compte et d’appareil, achats et diagnostics. Reporter ces types,
et eux seuls, dans l’étiquette App Store Connect et dans la politique de
confidentialité.

Le nom n’est envoyé que par la connexion Google : le jeton d’identité transmis
au service peut le contenir (portée `profile`). `Name` reste donc déclaré, car
la configuration de build peut activer Google (voir [Google et
Turnstile](#google-et-turnstile)). Dans l’étiquette d’une version sans Google,
le nom peut être omis.

L’app ne demande ni téléphone ni adresse postale. L’accès invité ne demande
rien, la conversion d’un invité demande une adresse e-mail et un mot de passe,
et la conversion ou l’inscription avec Google ajoute le pays. Le formulaire
d’inscription complet, partagé avec Android, est encore dans le code mais
aucune page iOS ne l’ouvre : toutes passent `loginOnly: true`. L’ouvrir
obligerait à déclarer `PhoneNumber` et `PhysicalAddress` dans le manifeste et
dans l’étiquette.
`audit2_compliance_privacy_manifest_test.dart` vérifie les deux points.

La [règle 5.4 d’Apple](https://developer.apple.com/app-store/review/guidelines/#vpn-apps)
impose notamment un compte d’organisation et une information sur les données et
leur usage avant tout achat ou utilisation du service VPN. Vérifier ce parcours,
la politique de confidentialité et les exigences des territoires de diffusion.
