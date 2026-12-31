# Compiler et valider FuzeVPN pour iOS

Le dépôt contient les sources de l’application et de son extension réseau. Le serveur
d’authentification, les passerelles VPN et les services de facturation sont externes.
Les documents Android conservés dans le dépôt concernent la version d’origine.

[Index iOS](README.md) · [Compilation](#première-compilation-sur-mac) · [Signature](#signature-et-services) ·
[Export IPA](#export-local-de-lipa) · [Moteurs](#moteurs-et-stockage) · [Contrôles de livraison](#contrôles-de-livraison) ·
[Recette sur appareil](#recette-sur-appareil-signé)

## Première compilation sur Mac

Utiliser un Mac avec Xcode complet en version 26 ou ultérieure, ses SDK iPhoneOS et
Simulator, la licence Xcode acceptée et les composants de première ouverture
installés. Prévoir Git, le Python 3 de Xcode, Bash, Perl, Make, curl et shasum.
Lancer les commandes à la racine du dépôt.

`tools/build-ios.sh` exige Xcode 26 et le SDK `iphoneos` 26.0 au minimum
pour toute compilation sur appareil, y compris la Debug signée de recette
(`--staging`). Dans Xcode, la phase native applique ce contrôle aux Release
et aux archives sur appareil. Le simulateur en est exempt.

```bash
xcode-select -p
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-path
xcrun --sdk iphonesimulator --show-sdk-path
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
de Go épinglée, et `tools/build-engine.sh` refuse tout autre compilateur.
`tools/bootstrap-ios.sh` prépare les outils dans `.toolchain/` et lance
`flutter pub get --enforce-lockfile`. Conserver dans Git la sortie exacte de
cette commande pour `analysis_options.yaml` et `lib/l10n/generated`, en LF.
La CI échoue si un fichier suivi change à cette étape ou si une traduction Dart générée manque au commit. Pour réutiliser les
caches déjà alimentés, exécuter `bash tools/bootstrap-ios.sh --offline`.
Dans un nouveau terminal, recharger
`source .toolchain/env.sh`.

Sous iOS 27 avec Flutter 3.47.8, vérifier la navigation VoiceOver sur les pages
qui défilent ([flutter/flutter#192774](https://github.com/flutter/flutter/issues/192774)).
Lors d’une mise à jour de Flutter, revoir `.flutter-version`, `tools/flutter-pins.json`,
`pubspec.yaml`, les notices et les images de référence. Refaire ensuite
l’[essai VoiceOver sur appareil](#recette-sur-appareil-signé).

| Commande | Résultat |
|---|---|
| `bash tools/build-ios.sh` | Release sans signature dans `build/ios/iphoneos/Runner.app` |
| `bash tools/build-ios.sh --simulator` | Debug dans `build/ios/iphonesimulator/Runner.app` |
| `bash tools/build-ios.sh --signed` | Release signée pour appareil de développement, API de production |
| `FUZE_STAGING_API_HOST=staging.example.test bash tools/build-ios.sh --staging` | Debug signée pour appareil, après [configuration de la recette](#api-de-recette-sur-appareil-signé) |
| `bash tools/build-native.sh` | Bibliothèques pour les deux SDK |
| `bash tools/build-native.sh iphoneos` | Bibliothèques arm64 pour appareil |

Les chemins du tableau supposent le réglage Flutter par défaut. Avec
`flutter config --build-dir=sorties`, le script vérifie par exemple
`sorties/ios/iphoneos/Runner.app`. Choisir un sous-dossier du projet sans
`..` ni lien symbolique. Les bibliothèques natives restent dans `build/ios-native`.
Le script met de côté une éventuelle app précédente pendant la compilation.
Il vérifie la présence de `PlugIns/PacketTunnel.appex` dans le nouveau produit
et compare les versions des deux cibles à celle demandée.
Seule une application signée peut être installée sur un appareil physique. Ouvrir
`ios/Runner.xcworkspace` une fois les paquets et en-têtes préparés. Le schéma
`Runner` initialise les dépendances Flutter avec Swift Package Manager.
Pour régénérer le projet après ajout ou suppression d’une source native, exécuter
`python3 tools/xcode/generate_project.py` puis `python3 tools/xcode/validate_project.py`.
Modifier le générateur et les fichiers xcconfig pour conserver les changements.

## Signature et services

Copier `ios/Configs/Signing.local.xcconfig.example` vers
`ios/Configs/Signing.local.xcconfig`, ignoré par Git. L’équipe configurée est `UUC9NTV2XQ`.
La signature automatique est prévue par défaut. Pour une signature manuelle, préciser
les deux profils dans les variables du modèle. Conserver certificats et clés dans
le trousseau du Mac ou dans le service de signature.

| Réglage | Application | Extension |
|---|---|---|
| Cible Xcode | `Runner` | `PacketTunnel` |
| Description Apple et nom affiché | FuzeVPN | FuzeVPN Tunnel |
| Bundle ID explicite | `com.fuzevpn.app` | `com.fuzevpn.app.tunnel` |
| Nom technique (`CFBundleName`) | `macos-app` | `PacketTunnel` |
| Version minimale | iOS 16 | iOS 16 |
| Network Extensions | Packet Tunnel | Packet Tunnel |
| Sign in with Apple | `Default` | Aucun |
| App Group | `group.com.fuzevpn.app` | `group.com.fuzevpn.app` |
| Groupe de trousseau partagé | `$(AppIdentifierPrefix)com.fuzevpn.app` | Aucun |

Enregistrer les deux identifiants chez Apple, activer les capacités indiquées,
associer le même App Group et vérifier les droits dans chaque profil.
L’extension n’a pas accès au groupe de trousseau de Runner. Elle ne peut lire
ni la clé du coffre ni les jetons. Ne pas lui ajouter le partage de
trousseau. `validate_project.py` refuse ce droit, la clé `FuzeKeychainAccessGroup`
et tout appel au trousseau dans ses sources. Activer les achats intégrés pour
Runner. La classe principale de l’extension est `FuzeTunnel.PacketTunnelProvider`.

Avec `--bundle <chemin.app> --require-signed`, le validateur vérifie les deux
signatures et lit les droits effectifs de chaque cible, même sans profil
embarqué. Il exige le bon identifiant, la capacité Packet Tunnel et l’App Group
commun. Runner doit avoir son groupe de trousseau et être la seule cible
avec le droit Sign in with Apple. Pour PacketTunnel, seul son
propre groupe implicite est admis si Xcode l’ajoute. Les modes `--signed` et
`--staging` du script de développement et l’export ci-dessous font ce contrôle.

### API de recette sur appareil signé

Release et Profile utilisent toujours `https://api.fuzevpn.com/`, y compris
avec `--signed` et dans TestFlight. Debug l’utilise aussi par défaut. Réserver
un appareil et des comptes de test à la recette. Avant de changer de service,
arrêter le tunnel et fermer la session. Le coffre local de Runner et les
déconnexions en attente sont séparés par serveur de recette, mais le profil
VPN système et l’App Group restent communs.

Ce réglage concerne les appels applicatifs de Dart et les sessions natives.
Les contrôles de connectivité de WireGuard et d’AmneziaWG ne le suivent pas :
ils posent une question DNS sur `fuzevpn.com` ou `api.fuzevpn.com` aux
résolveurs du tunnel. Pour vérifier la cible des opérations du compte,
commencer sans VPN.

1. Dans `ios/Configs/Signing.local.xcconfig`, ajouter
   `FUZE_STAGING_API_HOST = staging.example.test`. Remplacer cet exemple ici
   et dans la commande par le nom DNS réel du service HTTPS de recette, en
   minuscules, sans schéma, port, chemin ni barre finale.
2. À la racine du dépôt, après préparation du Mac et de la signature, exécuter
   `FUZE_STAGING_API_HOST=staging.example.test bash tools/build-ios.sh --staging`.
   Le script transmet l’URL attendue à Dart via `FUZEVPN_API_BASE_URL` et vérifie
   la valeur native `FuzeDebugAPIHost` du produit signé. En cas d’échec, ne
   rien installer, même si une compilation antérieure reste disponible.
3. Vérifier la ligne `Verified staging API host https://staging.example.test/`
   et le chemin de Runner. Lancer Runner en Debug depuis Xcode sur l’appareil
   avec la même configuration. Avant toute saisie, contrôler dans la console
   `FuzeVPN Debug API (Dart + Runner) https://staging.example.test/`.
   Dart utilise l’origine de Runner et refuse une valeur attendue différente.
   Une option `--dart-define` seule ne permet donc pas de changer de serveur.
4. Avec le compte de test, vérifier dans les traces de recette la connexion
   (`POST /v1/auth/login`), la lecture (`GET /v1/billing/subscription`), le
   renouvellement natif (`POST /v1/auth/session/refresh` ou
   `POST /v1/auth/session/upgrade` pour une session à migrer) et la déconnexion
   (`POST /v1/auth/logout`). Interrompre la recette si une opération vise un
   autre service. Vérifier séparément l’environnement Sandbox de StoreKit.

Pour revenir au Debug par défaut, enlever le réglage local et relancer une
compilation sans le paramètre Dart de recette, par exemple
`bash tools/build-ios.sh --simulator` pour le simulateur.

### Export local de l’IPA

Pour une future archive, suivre [Sources MPL](#sources-mpl). La fiche de
FuzeVPN porte le numéro `6851749040`. Exemple d’export automatique local
sur le Mac de compilation.

```bash
python3 tools/xcode/export_ipa.py --app-store-id 6851749040
```

En signature manuelle, définir `CODE_SIGN_STYLE = Manual`, l’identité
`Apple Distribution` et les deux profils de distribution dans
`ios/Configs/Signing.local.xcconfig`. Copier `ios/Configs/ExportOptions.plist.example`
vers `ios/Configs/ExportOptions.plist`, ignoré par Git. Y renseigner la même
équipe et les deux noms de profil ou UUID distincts sous `provisioningProfiles`,
un par identifiant de bundle. Indiquer ce fichier à l’export manuel.

```bash
python3 tools/xcode/export_ipa.py --app-store-id 6851749040 \
  --export-options-plist ios/Configs/ExportOptions.plist
```

Les deux commandes prennent par défaut la version et le numéro de build
du `pubspec.yaml` du commit extrait. Ajouter par exemple `--build-number 80401`
pour une nouvelle build. Une modification locale du manifeste est refusée pour
la distribution et ignorée en mode interne.
Le script vérifie la version et les révisions de Flutter et Dart avec le même
contrôle que `build-ios.sh`. Il compile une copie temporaire du commit contrôlé,
y recopie `Signing.local.xcconfig` s’il existe, prépare les dépendances avec le
verrou du projet et demande à Xcode un export local sans modification de version
ni envoi à Apple. Même en mode interne `FUZE_SKIP_SOURCE_URL_CHECK=1`, la copie
part du commit `HEAD` et exclut les modifications locales.

Flutter peut retourner zéro après un échec d’export. Le script exige une seule
IPA dans le répertoire de compilation Flutter de la copie isolée, l’extrait
puis vérifie les versions, les signatures
et les droits de l’app et de son extension. Chaque invocation réussie conserve
son IPA et l’archive Xcode disponible dans un nouveau sous-dossier de
`build/ios/ipa`. Pour la livraison, retenir uniquement le chemin indiqué par
`Verified IPA` après succès de la commande. Si l’export échoue après création
de l’archive, retrouver celle-ci et ses symboles dans le sous-dossier
indiqué de `build/ios/failed-exports`. Cette archive reste à vérifier.

### Google et Turnstile

L’API 073 est en production depuis le 29 décembre 2026. Dans
[les réglages iOS](../lib/core/ios_services.dart), les trois services
`appleSignIn`, `googleSignIn` et `appStore` restent à `false`. Ne les ouvrir
qu’après confirmation du service et validation sur appareil. La configuration
des identifiants publics ne suffit pas à afficher les boutons.

**Apple** renvoie encore `503 apple_auth_disabled`. Runner seul demande
la capacité sur `com.fuzevpn.app`. Vérifier l’App ID et renouveler le profil
de signature avec cette capacité. Aucune clé privée Apple ne va dans l’app.
Le parcours natif réserve `POST /v1/auth/browser/context` puis demande
`POST /v1/auth/apple/challenge` avec `client=native` et le but de l’action
(`authenticate`, `claim` ou `delete`). Les requêtes suivantes reprennent
`X-Fuze-Browser-Context` et `X-Fuze-Auth-Generation`.
L’app demande `fullName` et `email` et envoie le nonce inchangé à Apple.
`POST /v1/auth/apple/verify` reçoit le code, le jeton et le nom s’il est fourni.
Le nouveau ticket `act_` remplace celui du défi. `context` restitue le nom,
renvoyé lors de `register` ou `claim` avec les consentements.
En cas de compte existant, `link` ou `link/email/*` exigent une preuve.
`GET /v1/me` expose Apple dans `linked_identities`. Un compte Apple seul
peut ne pas avoir de champ `auth_methods`. La [suppression](ACCOUNT_DELETION.md)
emploie une preuve `art_` distincte, jamais conservée.

**Google** reste masqué tant que le serveur n’autorise pas le client iOS
`77017033563-hqfjm8m8hb55048fl0qv8vsag57fjjkb.apps.googleusercontent.com`.
Son schéma inversé est configuré dans `ios/Configs/Common.xcconfig`.
Confirmer sur appareil l’audience du client Web, le client iOS dans `azp`,
le nonce et le retour de la session éphémère avec PKCE. Vérifier également
l’origine `https://app.fuzevpn.com/` du widget Turnstile dans WKWebView.
Avant de passer `googleSignIn` à `true`, déclarer de nouveau dans
`pubspec.yaml` la police du bouton, famille `Google Sans`, fichier
`assets/fonts/GoogleSans-Variable.ttf`. Elle pèse 5 Mo et n’est pas embarquée
d’ici là.

Sur iOS, la connexion par adresse e-mail et la demande de réinitialisation
peuvent aussi ouvrir ce widget, même si Google est masqué. Après un refus
403 `turnstile_required` ou `turnstile_invalid`, l’action dépend du formulaire.
La connexion utilise `login`, la réinitialisation utilise `password_reset`
et la vérification Google conserve
l’action `signup`. Le widget ne reçoit ni adresse e-mail ni mot de passe.
L’utilisateur confirme le nouvel envoi après la vérification. La preuve
expire au plus tard quatre minutes après l’ouverture du widget. L’annulation
et l’expiration n’envoient rien. Un second refus interrompt la tentative.
Un 503 `turnstile_unavailable` bloque les nouveaux essais de cette action
pendant le délai indiqué par le service, avec un repli de 30 secondes.

Sur iPhone de recette, vérifier les deux actions, le refus après expiration,
l’annulation et la reprise avec une nouvelle preuve. Inclure la demande de
lien depuis la boîte de suppression. Le premier appel sans preuve compte
dans la limite par adresse IP si le service exige cette vérification.

Prévoir la connexion Apple au moment de proposer Google
([règle 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)).

### Achats, mises à jour et API

L’API App Store renvoie encore `503 app_store_unavailable`. L’application
n’écoute pas les transactions et n’ouvre ni achat ni restauration pendant
cette fermeture. La consultation de l’abonnement reste indépendante.
Avant ouverture, valider le [contrat App Store](APP_STORE.md) et les
[droits communs](APP_STORE.md#droits-communs). L’API accepte la
[suppression d’un invité](ACCOUNT_DELETION.md).

Pour la conversion d’un invité, distinguer la commande Web en cours
(`409 guest_checkout_pending`) de l’achat payé à réclamer par le lien reçu
(`409 guest_claim_pending`). Vérifier aussi l’expiration du certificat
[OpenVPN](#openvpn) et les écritures conditionnelles [SmartDNS](#smartdns).

Pour ouvrir la fiche de mise à jour, l’[export local de l’IPA](#export-local-de-lipa)
transmet `--app-store-id` à `flutter build ipa --dart-define=FUZE_APP_STORE_ID=<id>`
et ajoute le fichier d’options adapté à la signature.

Sans surcharge, le lien ouvre directement `https://apps.apple.com/app/id6851749040`.
Une valeur `FUZE_APP_STORE_ID` explicite remplace cette valeur par défaut.
La dernière définition prévaut. Si elle est vide ou invalide, le lien ouvre
une recherche FuzeVPN et Xcode émet un avertissement.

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
si le tag local ou celui du dépôt public ne désigne pas `HEAD`. Le script
refuse également les sources Go, en-têtes et correctifs du moteur, sources Dart,
ressources Flutter et variantes de résolution absents de l’index, même ignorés
par Git, et les entrées masquées par `assume-unchanged`
ou `skip-worktree` dans tout l’index, y compris les deux cibles natives, leur
configuration et le projet Xcode. Conserver hors de `ios/engine` les sources de test locales
qui ne doivent pas entrer dans la compilation. La configuration locale de
signature et les fichiers générés par Flutter restent autorisés. Quand le tag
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

Lors d’une archive sur appareil, les deux cibles vérifient que le projet
Flutter actif correspond au dossier compilé et que le fichier Dart de départ
se trouve sous `lib/`. Après déplacement ou duplication d’un projet, régénérer
`ios/Flutter/Generated.xcconfig` dans le nouveau dossier avec la commande
`flutter build ios --config-only` indiquée plus haut avant d’archiver.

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

### SmartDNS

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

Tester le changement d’adresse à travers le frontal de recette. Vérifier la
transmission du corps JSON et du paramètre `conditional=1` du DELETE. Les
adresses ci-dessous illustrent le format des requêtes.

| Requête | Corps JSON | Condition à vérifier avant toute modification |
|---|---|---|
| `PUT /v1/me/smartdns/ip` | `{"confirm":true,"expected_source_ip":"192.0.2.10","expected_ip":"192.0.2.11"}` | L’IPv4 observée et l’adresse à remplacer doivent correspondre à celles affichées. Vérifier la seconde sous le verrou de l’écriture. Seule l’adresse observée peut être enregistrée. |
| `DELETE /v1/me/smartdns/ip?conditional=1` | `{"expected_ip":"192.0.2.10"}` | Vérifier sous le verrou de l’écriture que l’adresse enregistrée est encore celle confirmée. Si elle est déjà absente, renvoyer le succès sans effet. |

Sur le PUT, la nouvelle app envoie toujours `expected_ip`. La chaîne vide exige
qu’aucune adresse ne soit enregistrée. Sinon, elle indique l’IPv4 canonique à
remplacer. Une omission du champ conserve le comportement des anciens clients.
L’app compare les deux valeurs à celles d’une seconde lecture avant le PUT.
Si elles diffèrent, elle s’arrête à cette lecture et affiche le nouvel état.

Une divergence à l’écriture renvoie `409 smartdns_ip_changed` sans modifier le compte ni
décompter un changement. L’app relit alors l’état et attend un nouveau geste.
Le paramètre `conditional=1` impose la présence du corps de retrait, y compris si
un intermédiaire le supprime. L’ancienne API refuse le paramètre du DELETE et
les champs supplémentaires du PUT. Ne jamais réessayer sans ces conditions.

Si un autre appareil modifie l’adresse entre la confirmation et l’écriture,
contrôler que la nouvelle valeur et le quota restent intacts. Se déconnecter
pendant l’ouverture HTTP doit annuler l’écriture SmartDNS ou le changement
de filtre publicitaire avant l’envoi.

### Envoi des diagnostics

L’API 073 accepte `POST /v1/diagnostics` pour les inscrits. Le rapport
v1 déclare `platform=ios` et `environment.os_family=ios`, omet `always_on`
et `lockdown` et comporte au plus 1 000 événements. L’export local reste
disponible aux invités. L’envoi manuel exige un accord explicite. L’envoi
automatique exige le consentement versionné du compte courant.
Contrôler sur iPhone la persistance du choix, la révocation après un changement
de compte, le partage du fichier et le respect de `Retry-After`.

## Moteurs et stockage

### Du démarrage à la connexion

Le [contrôleur](../lib/app_controller.dart) possède la session et les opérations
en cours. Ses extensions privées appartiennent à la même bibliothèque Dart.

| Parcours | Code et règle à préserver |
|---|---|
| Préférences | [Démarrage](../lib/app_controller_preferences.dart) et [projection iOS](../ios/Runner/Storage/StoragePolicies.swift). Un instantané contient le thème, la langue, le protocole et la destination. Un champ nul signifie qu’aucun choix n’est enregistré. Une réponse incomplète déclenche les lectures individuelles. |
| Restauration | [Compte et appareil](../lib/app_controller_restoration.dart). Le catalogue public et la session se chargent en parallèle. Le contrôleur vérifie encore le propriétaire de la session au moment des écritures. |
| Changement de serveur | [Migration](../lib/app_controller_migration.dart). La liste des appareils confirme la destination. Un choix manuel plus récent reste prioritaire. |
| Renouvellement | [Certificat OpenVPN](../lib/app_controller_openvpn.dart). Les réémissions partagent un même compteur. Un arrêt demandé en dehors du renouvellement automatique interdit le redémarrage du tunnel. |

### Persistance native

- La préparation demande le consentement à l’utilisateur puis installe la
  configuration NetworkExtension. Les préférences du système ne contiennent que
  la version du protocole et les données publiques de configuration. Les clés et
  profils sont transmis en mémoire par message au fournisseur après démarrage.
- L’application conserve sessions, file de déconnexion et identités dans
  `Library/Application Support/FuzeVPN/store.v1` du groupe partagé. Le fichier
  chiffré par AES-256-GCM est remplacé atomiquement sous verrou. La clé réside
  dans le trousseau avec accès après premier déverrouillage, limité à cet appareil.
  Seule l’application accède à ce groupe de trousseau, pas l’extension.
- Le renouvellement natif de session utilise la route réseau par défaut d’iOS.
  Une interruption conserve la demande chiffrée et son identifiant pour la
  prochaine tentative. Au lancement, l’app reprend les déconnexions en attente
  avant de restaurer un invité. Une suppression enregistrée conserve son motif
  et le compte visé jusqu’à la fin de la purge.
- Au démarrage, le coffre remplace l’ancienne preuve de connexion par le
  marqueur de la tentative en cours. Après confirmation, la nouvelle preuve
  remplace le marqueur. Chaque remplacement est atomique. Pour la famille
  WireGuard, l’extension tire la preuve et les compteurs du même relevé et
  écarte les compteurs d’un moteur arrêté.
- L’extension applique les réglages réseau un par un. Le délai de 20 s commence
  dès l’entrée dans la file. Une demande expirée avant son tour est abandonnée.
  Si iOS ne confirme pas à temps une demande déjà transmise, la préparation
  échoue ou l’extension déjà démarrée arrête le tunnel. Une réponse tardive
  ne rétablit pas les anciennes routes dans l’état publié.

### WireGuard, AmneziaWG et Furtif

- `ios/engine` est compilé avec `GOOS=ios` en archive C. L’appareil utilise arm64,
  le simulateur arm64 et x86_64. Les correctifs Xray et AmneziaWG s’appliquent
  à des copies vérifiées des sources. Les sorties de chaque SDK restent
  séparées sous `build/ios-native`. Pour le simulateur, `tools/build-native.sh`
  prépare et vérifie les deux architectures dans les six bibliothèques, même
  quand Xcode n’en demande qu’une. Deux compilations simultanées du simulateur
  peuvent ainsi partager les mêmes sorties. Un verrou commun protège la lecture et
  l’écriture du cache du moteur Go, car les deux SDK partagent son en-tête.
  Le calcul de l’empreinte et la compilation utilisent la même copie des
  scripts, des sources, du manifeste de dépendances et des correctifs.
  Le marqueur contient aussi l’empreinte de la bibliothèque produite.
  Le script retire le marqueur du SDK avant de remplacer la bibliothèque
  et l’en-tête, puis le publie en dernier. Une interruption entre ces étapes
  entraîne une recompilation à la prochaine demande.
  Si l’exécutable du SDK Go privé manque, le script préserve le dossier
  incomplet sous `.toolchain/.go-incomplete.*` avant d’installer la copie
  vérifiée.
- En cas d’échec de réouverture UDP après un changement de réseau, le moteur
  continue après dix refus. Le délai augmente jusqu’à 30 s. Un nouveau réseau
  interrompt l’attente et l’arrêt du tunnel termine les essais. Si la résolution
  NAT64 échoue, y compris au démarrage, le moteur la relance même sans nouvelle
  notification réseau. Une adresse inchangée permet de conserver les sockets
  qui fonctionnent.
- En Furtif, une réouverture du relais annule les ouvertures TCP en cours et
  libère leurs places. Une requête XHTTP de l’ancien réseau ne peut plus
  réserver une place sur le nouveau. Une socket ouverte trop tard est fermée.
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
  - En Automatique, l’extension garde en mémoire les étapes scellées reçues
    de l’app. Si le message le permet, il contient aussi le profil direct du
    même nœud qui a échoué ou a été écarté. L’extension le réintègre si le
    réseau change, y compris entre la préparation et le démarrage. Un réveil
    sur le même réseau ne suffit pas. L’extension passe seule à l’étape
    suivante, même app suspendue ou fermée. En Furtif, elle passe à l’entrée
    suivante. Quand tout est figé, elle recommence avec un délai croissant,
    de 5 à 60 s, et de 20 s au plus quand elle a quitté un protocole direct.
    L’app affiche ensuite le protocole annoncé par l’extension.
  - Après un changement de réseau, un protocole direct garde son moteur. En
    Automatique, si des paquets partent pendant 20 s sans aucune réponse,
    l’extension passe à l’étape suivante. Elle fait de même quand le serveur se
    tait sur le même réseau. Elle constate ce silence après 240 s de tentatives
    d’envoi sans réponse, y compris si le système refuse les écritures UDP.
    Si aucune écriture n’a réussi pendant les 60 dernières secondes, elle
    demande au moteur de rouvrir ses sockets une seule fois pour ce silence
    sur ce réseau. Elle vérifie ce délai à chaque nouvelle tentative, même
    si la reprise a déjà commencé. Après un changement de réseau ou un
    réveil qui a nécessité de rouvrir les sockets, ces 60 s repartent de
    zéro. Un tunnel au repos ne déclenche pas cette reprise. En Furtif, un
    tel silence mène à l’entrée suivante, un autre réseau à la première.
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
  - L’app renouvelle les accès Furtif uniquement dans un tunnel Furtif.
    Une fois les accès expirés, un tunnel direct
    ne peut plus passer en Furtif sans nouvelle connexion. Si les accès ont
    expiré entre le démarrage de Furtif et la réception de sa preuve, l’app
    garde le tunnel établi tant que l’identité et le profil correspondent.
    Chaque nouvel essai Furtif exige une entrée encore valide et compatible
    avec le réseau. Tant qu’il en reste, la reprise alterne entre ces entrées.
    Si la liste change pendant la reprise, l’extension recherche la dernière
    entrée essayée dans la nouvelle liste et prend la suivante. Si cette
    entrée a disparu, elle reprend à la première entrée utilisable.
    En leur absence, le mode Automatique essaie WireGuard puis le profil
    AmneziaWG du même nœud si disponible. Un choix manuel reste en Furtif.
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
    fois les protocoles bloqués. Au réveil sur le même Wi-Fi, rouvrir les
    sockets faute de réponse conserve les blocages et leur durée initiale.
    VPN coupé, l’app compare seulement les
    passerelles : deux box de même adresse restent alors indiscernables.
    L’extension ne les distingue pas non plus si l’iPhone a dormi pendant tout
    le trajet et ne lui a signalé aucun état intermédiaire.
  - Avant de quitter un tunnel jugé figé, l’extension relit le compteur de
    données du pair. Une seule réponse depuis le constat de gel, sur le même
    moteur et le même réseau, annule la bascule et lève le blocage. Celui-ci
    est aussi levé si l’extension revient au protocole et que le serveur
    répond pendant les premières secondes. Une connexion manuelle
    réussie au même serveur lève aussi le blocage de ce protocole. Une poignée
    de main seule ne suffit pas. La dernière option n’est jamais retirée.
  - Un protocole direct choisi à la main n’a pas de suite. L’accueil affiche
    Reconnexion. L’extension garde les routes et attend de nouvelles données.

### OpenVPN

- Une seule lecture du manifeste définit les archives OpenVPN et la clé du cache
  pour les deux SDK. Pour réutiliser le cache, le constructeur vérifie l’empreinte de tous
  les en-têtes et fichiers sources générés, des notices et des bibliothèques.
  Une sortie manquante ou altérée entraîne une reconstruction.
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
- **Reprise réseau.** Pendant la première négociation, Core peut réessayer après
  un événement non fatal `TRANSPORT_ERROR`, `CLIENT_RESTART` ou `TUN_ERROR`.
  Le délai total reste de 25 s. Une annulation ou un refus définitif met fin
  à la tentative. Après un changement de réseau ou un réveil, l’extension
  attend une seconde et vérifie si Core a déjà rouvert sa socket sur le
  réseau courant avant de lui demander de se reconnecter.
  Après 15 contrôles consécutifs sans progression de l’horloge de Core,
  l’extension retire la preuve de connexion et les compteurs de trafic,
  puis demande l’arrêt du moteur. Seule une nouvelle tentative peut rétablir
  cette preuve. La surveillance effectue un contrôle par seconde d’activité.
- **Identité.** L’app conserve la clé P-256 chiffrée et la fournit en mémoire
  à Core. La demande de signature de certificat (CSR) porte le nom `FuzeVPN iOS`.
  Une reprise réseau réutilise le profil déjà remis en mémoire.
  Avant de retirer un profil pour changer de lieu, l’app enregistre dans le
  coffre une empreinte liée au compte, à l’appareil et aux CSR active et en
  attente. Une réponse de retrait reçue après annulation ne peut arrêter le
  tunnel et supprimer les clés que si l’empreinte correspond encore. Si la
  réponse est perdue, l’app vérifie à la prochaine connexion OpenVPN que la
  liste des appareils confirme l’absence du profil. Elle peut alors remplacer
  la clé visée même si elle n’avait jamais reçu son premier certificat.
  Sans trace de retrait, une première CSR sans certificat reste réutilisable.
  Si la première réponse a été perdue et que le certificat a expiré depuis, seul
  `409 openvpn_renewal_expired` déclenche une nouvelle demande avec une nouvelle
  clé. Le client conserve la clé en cas de `409 openvpn_profile_exists`.
- **Renouvellement.** L’extension ne peut pas renouveler le certificat.
  L’app vérifie sa validité à la connexion et, pour un tunnel OpenVPN connecté,
  au lancement et à chaque retour au premier plan. Si le certificat a expiré
  ou expire dans les 7 jours, l’app vérifie l’accès, les appareils et les
  familles IP. Elle prépare une CSR sans toucher aux clés actives, puis
  l’envoie à travers le tunnel. Si l’app est masquée avant l’envoi, elle
  reprend au retour suivant. Une observation manquante ou une reprise réseau
  du même tunnel conserve la demande en cours si le protocole, le lieu et
  l’instant de début restent identiques. Un arrêt ou un remplacement
  l’invalide.
- **Perte de réponse.** L’API révoque l’ancien certificat et attend jusqu’à
  8 s que le nœud l’applique avant de répondre. Le nœud ferme alors la session de ce
  certificat. La réponse peut donc se perdre. Si le client a commencé
  l’envoi et que la réponse se perd, ou sur `409 openvpn_operation_pending`,
  l’app arrête le tunnel pour renvoyer la même CSR hors de lui. Le serveur
  la reconnaît et redonne le certificat sans compter une nouvelle émission.
  La fenêtre de réponse est de 10 s par POST initial. Un 401 reçu avant
  expiration laisse le tunnel intact pendant le renouvellement de session.
  Avant l’écriture, l’app vérifie encore sa visibilité, le tunnel visé et
  les délais reçus entre-temps pour ce compte et cet appareil.
  Après l’arrêt, le budget de trois renvois inclut les replis de famille IP.
  Dès le premier 409, le client respecte `Retry-After`. Les renvois successifs
  sont espacés d’au moins 2 s. Sur un 409 d’attente, il accepte une pause
  annulable de 30 s maximum pour laisser la file serveur reprendre le travail.
  Si une ancienne API répète trois fois le délai de 2 s, le dernier renvoi
  attend au moins 15 s depuis la première réponse. Un 409 illisible et sans
  délai peut encore être repris si la même opération a déjà été annoncée
  en attente. Un délai plus long, un délai supérieur à 10 s hors de cette
  file ou celui de la dernière tentative rend la main.
  Le client garde alors l’échéance par identité, au
  maximum 24 h en mémoire, et reprend lors d’un retour éligible. La fermeture
  du processus efface ce délai. Le VPN reste coupé jusqu’à la reconnexion.
  Pendant le traitement, l’app garde une tâche d’arrière-plan (`setAppRequest`).
  Elle peut être masquée, dans la limite du temps qu’iOS lui laisse (environ
  30 s).
- **Refus ou interruption.** Un refus explicite de renouvellement, une limite
  horaire ou une erreur avant envoi laissent le tunnel valide en place.
  Si l’app a été masquée pendant l’opération, elle affiche un message
  seulement si le renouvellement a coupé le tunnel. Une réponse est perdue
  si le réseau l’interrompt, si elle est illisible ou si une passerelle répond `502`,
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
- **Coupure en arrière-plan.** Si le réseau se coupe après l’envoi au moment
  où l’app est masquée, le VPN peut rester arrêté jusqu’au retour dans l’app.
  Aucune notification ne le signale. Le trafic peut sortir sans VPN dès le
  retour du réseau. Sur appareil, comparer cette situation à la perte de
  réponse due à la révocation de l’ancien certificat. Le chemin réseau
  signalé par iOS peut être celui du tunnel dans les deux cas.
- **Expiration sans réouverture de l’app.** Aucune tâche `BGAppRefreshTask`
  ne renouvelle le certificat. Si l’app reste fermée les 7 derniers jours
  de sa validité, le tunnel peut s’arrêter sans préavis à la renégociation
  TLS suivant l’expiration. La connexion suivante renouvelle le certificat.

## Contrôles de livraison

Le workflow [iOS](../.github/workflows/ios.yml) compile sans certificat sur l’image
`macos-26` de GitHub Actions. Les tâches de compilation et de tests Swift
sélectionnent explicitement `/Applications/Xcode_26.6.app` et échouent si
`xcodebuild` ou le SDK `iphoneos` est antérieur à 26.
Les tests Swift s’exécutent en parallèle des compilations. Les tests Flutter
marqués `golden` comparent chaque pixel sur Windows, la plateforme de référence
des images Android. Le rendu des polices varie selon l’hôte. Tous les autres
tests Flutter s’exécutent sur macOS. Après l’[amorçage sur Mac](#première-compilation-sur-mac),
exécuter les commandes suivantes dans Bash à la racine du dépôt.

```bash
source .toolchain/env.sh
for script in tools/*.sh tools/lib/*.sh tools/tests/*.sh; do bash -n "$script" || exit 1; done
python3 tools/xcode/validate_project.py
python3 -B tools/tests/test_openvpn_build.py
python3 -B tools/tests/test_ios_release_checks.py
python3 -B tools/tests/test_ipa_export.py
python3 -B tools/tests/test_check_source_url.py
plutil -lint ios/Runner.xcodeproj/project.pbxproj
plutil -lint ios/{Runner,PacketTunnel}/{Info.plist,*.entitlements,PrivacyInfo.xcprivacy}
for script in tools/tests/*.sh; do bash "$script" || exit 1; done
bash tools/build-ios.sh
bash tools/build-engine.sh --test-only
flutter analyze --no-pub lib test
flutter test --no-pub --reporter expanded --exclude-tags golden
bash tools/build-ios.sh --simulator
```

Sous Windows, utiliser la même révision de Flutter et le même `pubspec.lock`.

```powershell
flutter precache --windows
flutter pub get --enforce-lockfile
flutter test --no-pub --reporter expanded --tags golden
```

Pour une passe complète sur Windows, lancer aussi `flutter analyze --no-pub` et
`flutter test --no-pub --reporter expanded --concurrency=4`. Cette dernière
commande inclut les images de référence. Le contrôle complémentaire
`python3 -B tools/tests/test_generate_translations.py` teste le générateur
sur des traductions synthétiques. La CI vérifie aussi les 70 packs du dépôt
avec `python3 -B tools/generate_translations.py --check`. Après modification
des packs, lancer `python3 -B tools/generate_translations.py` puis
`flutter gen-l10n`. Le premier génère les catalogues ARB, les noms de pays
et les correspondances simples de `lib/l10n/app_copy.g.dart`. Les cas
particuliers de `app_copy.dart` restent manuels. `test/l10n/copy_keys_test.dart`
échoue si un texte n'a pas de lecteur ou si une clé n'existe pas. Les ressources XML Android
sont produites uniquement avec `--android`. Faire relire séparément les textes.

| Contrôle | Portée |
|---|---|
| `test_ipa_export.py`, `test_ios_release_checks.py` | L’export, la signature et les droits sont simulés. Vérifier ensuite une [IPA signée](#export-local-de-lipa). Le test du verrou POSIX nécessite un hôte Unix. |
| `tools/tests/*.sh` | Les suites natives couvrent entre autres les sessions, les achats, les preuves de connexion et la reprise réseau. Refaire les [essais sur appareil](#recette-sur-appareil-signé) avec NetworkExtension et StoreKit Sandbox. |
| `build-engine.sh --test-only` | Sur macOS, le script vérifie les copies corrigées de Xray et d’AmneziaWG, lance `go vet` et teste le moteur avec `fuzevpn_xray_patched`. Seuls les tests ajoutés aux paquets `conn` et `device` d’AmneziaWG utilisent `-race`. |

Un simple `go test ./...` depuis `ios/engine` utilise les modules d’origine.
Les tests des deux correctifs AmneziaWG sont dans
[`testdata/amneziawg`](../ios/engine/testdata/amneziawg). Le script
[`patch_engine_modules.py`](../tools/lib/patch_engine_modules.py) prépare leur
exécution sur une copie temporaire. Conserver ces fichiers dans le tag de
livraison, car le script en a besoin dès l’initialisation.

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

L’application renouvelle ses connexions HTTP réutilisables à l’entrée dans le
VPN et lors du remplacement du tunnel. Une requête déjà en cours peut encore
se terminer. En recette, lancer une lecture avant la connexion, puis une
autre après connexion et après changement de lieu. Vérifier séparément le
trajet de la requête initiale et l’adresse observée pour chaque nouvelle
lecture. Le scénario Safari seul ne couvre pas les connexions de l’app.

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
chaque soumission. Le code de sortie 3 signale une vulnérabilité accessible
dans la configuration analysée. Examiner la version de Go ou le module concerné.

Le script analyse les modules d’origine et sélectionne `xray_unpatched.go`.
La livraison sélectionne `xray_patched.go` et deux copies modifiées de Xray
et AmneziaWG. Les deux configurations exposent les mêmes 13 fonctions cgo
appelées par `EngineFFI.swift`. Cette correspondance ne garantit pas la
couverture de tous les appels du binaire livré.

### Certificats des tests TLS

Les tests TLS utilisent leur propre autorité dans le processus de test.
Avant le 1er mars 2029, renouveler ensemble l’autorité et le certificat serveur de
[`synthetic_tls_fixture.dart`](../test/fixtures/api_transport/synthetic_tls_fixture.dart).
Conserver les noms `localhost` et `127.0.0.1` et l’usage `serverAuth`. La clé de
test est publique. Ne jamais installer cette autorité dans le trousseau système.

### Recette sur appareil signé

Installer sur iPhone ou iPad la [Debug signée pour la recette](#api-de-recette-sur-appareil-signé)
et vérifier le service avant d’utiliser les comptes de test. Les contrôles
propres à TestFlight ou à l’archive se font séparément en production.
Pour chaque essai, relever la build, le modèle,
la version d’iOS, le réseau, le protocole, le résultat et le délai observés.
Les délais ci-dessous sont des critères à mesurer. Conserver les traces
sans identifiant personnel, jeton, adresse réelle ni profil VPN.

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
   VPN coupé. Elle doit afficher l’état du compte. Sans NAT64 ni route IPv4,
   contrôler le message indiquant que SmartDNS exige IPv4. Rejouer les
   [modifications concurrentes](#smartdns). En OpenVPN, la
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
   - Sans accès Furtif, se connecter en Automatique à un réseau A où seul
     AmneziaWG fonctionne. Après le premier repli, rejoindre un réseau B où
     seul WireGuard fonctionne. L’extension doit réessayer WireGuard après
     20 s d’envois sans réponse. Répéter avec des accès Furtif qui expirent
     avant le changement, puis avec AmneziaWG manuel qui doit rester en reprise.
     Déplacer aussi l’iPhone pendant la préparation d’AmneziaWG, avant sa preuve.
   - Établir Furtif en Automatique sur un réseau qui bloque les deux protocoles
     directs. Laisser expirer les accès sans les renouveler, puis rejoindre
     un réseau où seul AmneziaWG fonctionne.
     Après l’échec de WireGuard, AmneziaWG doit prendre le relais. Rejouer
     avec Furtif manuel, qui doit attendre de nouveaux accès.
   - Avec des accès de courte durée, provoquer l’expiration entre le démarrage
     de Furtif et la réception de la preuve. À identité et profil inchangés,
     la connexion établie doit rester utilisable. Vérifier qu’un nouvel essai
     ne réutilise pas les accès expirés.
   - En Furtif, passer du Wi-Fi au cellulaire pendant une ouverture TCP.
     Refaire l’essai en XHTTP avec une seule connexion autorisée. La reprise
     doit utiliser le nouveau réseau sans attendre une ancienne ouverture.
   - Sur A, rétablir WireGuard sans changer de réseau. Se connecter manuellement
     en WireGuard et charger une page. Se déconnecter et revenir en Automatique.
     Le premier essai doit utiliser WireGuard.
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
   - Avec WireGuard puis AmneziaWG, passer d’IPv4 à un réseau NAT64 dont la
     résolution devient disponible après l’ouverture UDP. Vérifier la reprise
     sans second changement de réseau, puis le retour en IPv4.
   - Lors d’une reprise, mettre l’appareil en veille pendant l’application
     des réglages réseau. En cas de `provider settings_timeout`, vérifier
     l’échec ou l’arrêt du tunnel, puis la relance de l’extension. Une réponse
     tardive ne doit pas faire réapparaître un tunnel connecté.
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
   - Remplacer un tunnel actif et quitter l’app avant la preuve du nouveau
     tunnel. Au retour, vérifier le lieu, le protocole et l’identité de la
     tentative reprise. L’ancienne preuve ne doit plus valider la connexion.
   - Pendant une confirmation de changement de lieu, retirer le serveur ou
     sa capacité P2P requise. L’app doit signaler le changement et interrompre
     la migration avant le retrait de l’ancien profil.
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
   d’identité. Contrôler le nom de la CSR auprès du signataire. Retarder la réponse
   à un retrait OpenVPN déjà appliqué, annuler le changement de lieu, puis
   reconnecter OpenVPN au lieu initial. Libérer la réponse pendant la signature,
   puis refaire l’essai après la connexion. La nouvelle clé doit toujours être
   présente et le VPN rester actif. Répéter sans créer de nouvelle clé et
   vérifier que l’ancienne disparaît. Pour le renouvellement automatique du
   certificat OpenVPN, effectuer aussi les essais suivants.
   - Provoquer un 401, puis masquer l’app pendant le renouvellement de
     session. Aucun nouvel envoi de CSR ne doit partir en arrière-plan.
     Le tunnel valide reste en place.
   - Masquer l’app après un refus IPv6, avant l’envoi du repli IPv4.
     Le tunnel reste actif jusqu’au retour. Si le repli est déjà parti,
     la réponse doit au contraire être traitée sans afficher d’avis de repli.
   - Retarder une activation déjà acceptée pendant une perte d’observation
     du tunnel ou une reprise réseau. Vérifier une seule reconnexion si le
     lieu et l’heure de démarrage sont inchangés. Refaire avec un arrêt
     volontaire du VPN et vérifier l’absence de reconnexion.
   - Retarder un 429 de 300 s, arrêter la connexion et relancer OpenVPN.
     Libérer le refus pendant l’ouverture HTTP suivante. Aucune nouvelle
     demande de profil ne doit partir pour cet appareil avant l’échéance.
   - Faire répondre `409 openvpn_operation_pending` avec `Retry-After` de 2,
     6, 15, 30 puis 60 s dans des essais distincts. Vérifier l’absence
     d’envoi anticipé et l’annulation pendant les pauses. À 60 s, vérifier
     la disponibilité des commandes pendant le report. Changer de protocole
     et revenir au choix initial doit annuler l’ancienne reprise.
   - Émettre un certificat de 2 heures, connecter OpenVPN, passer l’app en
     arrière-plan puis la rouvrir. Vérifier la reconnexion au même lieu après
     une brève coupure et la nouvelle échéance `NotAfter`. Les réouvertures
     pendant la première heure ne doivent pas relancer la connexion.
   - Activer le mode avion avant la réouverture. Le tunnel reste actif avec
     un message réseau. Vérifier l’absence de nouvel essai pendant une heure.
   - Masquer l’app pendant la vérification. Le tunnel reste actif et le
     renouvellement a lieu à la réouverture suivante, sans message.
   - Masquer l’app dès l’envoi, attendre une minute puis revenir. Contrôler
     le nouveau `NotAfter` sans devoir masquer l’app une seconde fois.
   - Activer le mode avion dès l’envoi. Vérifier l’arrêt du VPN et le message
     réseau. Quitter le mode avion, masquer l’app puis y revenir. Le VPN se
     reconnecte et le message disparaît.
   - Recommencer en masquant l’app juste après le passage en mode avion.
     Rétablir le réseau une minute plus tard. Le VPN peut rester arrêté sans
     notification jusqu’à la réouverture. Vérifier la reconnexion au retour.
6. Authentification, invité, renouvellement de session interrompu, déconnexion hors
   ligne et reprise après déverrouillage. Contrôler le navigateur OAuth et Turnstile.
   Connecter un iPhone puis un iPad au même compte : la liste des appareils montre
   « FuzeVPN — iPhone » et « FuzeVPN — iPad ». Un appareil déjà inscrit garde son
   ancien nom jusqu’à sa prochaine inscription WireGuard. Dans Compte,
   « Contacter le support » ouvre Mail avec l’adresse ; sans app d’e-mail, une
   boîte donne l’adresse à copier. Ouvrir Diagnostic depuis le bas de Compte,
   puis toucher le haut du bouton Retour : Compte garde sa place.
   - Rejouer la [vérification interactive](#google-et-turnstile) en connexion
     et en réinitialisation. Après une conversion d’invité dont la réponse
     est perdue, relancer l’app et vérifier la récupération du compte sans
     deuxième création.
   - Sur un invité puis un inscrit de test, interrompre l’app après
     l’enregistrement d’une suppression acceptée et avant la fin de la purge.
     À la relance, vérifier la purge du seul compte visé et l’absence de
     restauration de l’ancien invité.
7. Achats sandbox, essai, paiement différé, restauration explicite, renouvellement,
   changement de compte, refus serveur et gestion des abonnements. En
   allemand, ouvrir la suppression de compte d’un abonné App Store : le texte
   doit dire « Wenn Sie ein App Store-Abonnement haben … separat im App
   Store. ». En portugais, la page d’abonnement doit dire « Continuar com a App
   Store ». Contrôler aussi les formes « App Store’i tellimus » en estonien et
   « u trgovini App Store » en croate dans l’avertissement de suppression.
   Le traitement d’une transaction `familyShared` est vérifié par
   `tools/tests/storekit.sh` sur ses champs : il ne peut pas être reproduit
   sur appareil sans activer le partage familial sur un produit, ce qui est
   interdit.
   - Dans StoreKit Sandbox, retarder l’autorisation parentale pendant le
     renouvellement de session. Vérifier qu’un événement spontané ne consomme
     pas la réponse de la feuille et qu’un remboursement provoque une
     relecture des droits du bon compte.
   - Avant d’activer les achats, provoquer un conflit `app_store_account_mismatch`
     lors de la vérification d’un achat invité. Depuis les offres puis depuis
     l’accueil, vérifier que la connexion et la restauration sont accessibles
     après inventaire complet, sans passage en arrière-plan. Un inventaire
     incomplet ou un achat en attente ne doit jamais autoriser le changement
     de compte. La gestion de l’abonnement ne doit apparaître qu’après
     un [second conflit avec un secret invité neuf](APP_STORE.md#conflit-de-compte-ou-propriétaire-supprimé).
   - En l’absence de réponse de la feuille, vérifier qu’un droit confirmé
     reste utilisable. Un nouvel achat et la suppression peuvent rester
     bloqués pendant cette session. Refaire le contrôle après fermeture
     complète de l’app.
8. Affichage, masquage des réglages Android et export d’un rapport sans identifiant
   de compte, adresse, secret ou profil. Fermer aussi la feuille d’enregistrement
   en la glissant vers le bas, puis exporter de nouveau : la feuille se rouvre.
   Sur un appareil lent, exporter dès le retour au premier plan puis après
   réception d’une nouvelle mesure. Une mesure de connexion antérieure au
   retour, absente ou vieille de plus de 3 s doit donner `phase=unknown`.
   Après un arrêt en échec, vérifier que le rapport garde l’erreur et écarte
   les anciens compteurs et familles IP.
9. Sur une build TestFlight, ouvrir Compte > Licences des composants.
   Copier l’adresse puis toucher le lien. Les deux actions doivent donner
   `https://github.com/FuzeVPN/ios-app/tree/ios-v<version>-<build>`
   avec la version et le build installés. Vérifier l’accès public au tag.
   Si iOS refuse d’ouvrir le lien, vérifier que l’adresse reste copiable.
10. Après la première archive, le journal Xcode affiche l’avertissement « no
    valid ITSEncryptionExportComplianceCode » tant que le code manque. Il
    disparaît une fois le code ajouté à `Info.plist`.
11. Sous iOS 27, activer VoiceOver et parcourir à un doigt Compte, la
    conversion d’invité et la liste des lieux. Si le balayage s’arrête au
    dernier élément visible, vérifier le défilement à trois doigts. Refaire
    le parcours après mise à jour de Flutter. Avec le texte agrandi, vérifier
    que l’erreur de protocole et la confirmation de réinitialisation restent
    visibles et que VoiceOver les annonce une seule fois.

### Avant soumission

Avant soumission, exécuter `python3 tools/check_source_url.py --require-head
--build-name <version> --build-number <build>` avec les valeurs de l’IPA
livrée, sur le commit tagué `ios-v<version>-<build>`
(l’archive le refait), plus `--allow-build-name-override` si la version
diffère de `pubspec.yaml`. Sans ces options, le script lit `pubspec.yaml` et
contrôle le tag d’une autre build si le numéro de build a été passé à
`flutter build ipa --build-number` sans modifier `pubspec.yaml`. Exécuter
aussi `govulncheck` sur le moteur Go (voir « Vulnérabilités du moteur
Go »). Suivre la procédure de « Conformité d’export du chiffrement ».
Dans App Store Connect, ouvrir `com.fuzevpn.premium.month` et
`com.fuzevpn.premium.yearly` et vérifier que les achats multipostes, autorisés
par défaut, sont refusés (voir [Achats multipostes à
refuser](APP_STORE.md#achats-multipostes-à-refuser)) et que le partage familial
est désactivé. Ce dernier réglage est irréversible : ne jamais l’activer, même pour un
test. Les deux produits utilisent leur prix de base seul. Aucun essai gratuit
ni code d’offre à configurer ([Partage familial et codes d’offre](APP_STORE.md#partage-familial-et-codes-doffre)).

Vérifier ensuite les déclarations de confidentialité des deux produits avec
les traitements réels. Le manifeste de Runner indique comme données liées au
compte, sans suivi et pour le fonctionnement de l’app, l’adresse e-mail, le nom,
les identifiants de compte et d’appareil, les achats et les données de
diagnostic et de performance. L’export de fichier reste local. Un rapport
envoyé avec consentement est associé au compte. Faire correspondre l’étiquette
de confidentialité et la politique aux flux effectivement ouverts. Le nom
peut être transmis après ouverture de la connexion Apple ou Google.

L’app ne demande ni téléphone ni adresse postale. L’accès invité ne demande
rien, la conversion d’un invité demande une adresse e-mail et un mot de passe,
et la conversion ou l’inscription avec Apple ou Google ajoute le pays. Le formulaire
d’inscription complet, repris du client Android, est encore dans le code mais
aucune page iOS ne l’ouvre : toutes passent `loginOnly: true`. L’ouvrir
obligerait à déclarer `PhoneNumber` et `PhysicalAddress` dans le manifeste et
dans l’étiquette.
Les tests du manifeste contrôlent ces deux points.

La [règle 5.4 d’Apple](https://developer.apple.com/app-store/review/guidelines/#vpn-apps)
impose notamment un compte d’organisation et une information sur les données et
leur usage avant tout achat ou utilisation du service VPN. Vérifier ce parcours,
la politique de confidentialité et les exigences des territoires de diffusion.
