# FuzeVPN pour Android

[English](README.md)

L’application FuzeVPN pour Android propose WireGuard, AmneziaWG et OpenVPN
en soixante-dix langues, avec abonnements Google Play et accès invité. Elle fonctionne sur
téléphone, tablette et téléviseur (Android TV, Google TV, Fire TV), avec
**Android 8.0 (API 26) ou ultérieur** ; son package est `com.fuzevpn`.

Ce dépôt contient le code source de l'application et ses entrées natives de
compilation revues. Le backend et l'infrastructure VPN FuzeVPN sont des
services distincts, absents de ce dépôt.

## Version 1.4.0 (build 80400)

La 1.4.0 ajoute **SmartDNS** dans Compte > Protection. Les appareils du
domicile qui ne peuvent pas utiliser de VPN (TV, console, routeur)
utilisent les adresses DNS de FuzeVPN une fois l’adresse du domicile
autorisée depuis l’app, sur le Wi-Fi du domicile, VPN déconnecté. Sur
Android TV, la page se pilote à la télécommande. Après une session Furtif,
la tuile des réglages rapides nomme désormais Furtif, le mode que son
appui relance.

Dans **Connexion > Options avancées > Protocole**, le choix par défaut est
**Automatique**. L’application essaie WireGuard direct, puis AmneziaWG 3.1
si disponible, puis Furtif. Elle s’arrête au premier succès et conserve le
même serveur. Sur le même réseau, elle saute les étapes directes bloquées
pendant au plus 24 h. Elle recommence par WireGuard si le réseau change.

Vous pouvez aussi choisir **WireGuard**, **AmneziaWG**, **OpenVPN** ou
**Furtif**. Le choix manuel limite les essais à ce mode. OpenVPN est
exclusivement manuel. Furtif utilise WireGuard et commence toujours par
l’entrée du nœud avant d’essayer le relais.

Dès que le service est joignable, l’application prépare les profils
WireGuard et AmneziaWG disponibles, ainsi que les accès furtifs. Elle les
conserve chiffrés sur l’appareil. Les deux profils utilisent des clés
distinctes et occupent une seule place dans le quota d’appareils.
Si le service est injoignable au démarrage, une session enregistrée
encore valide peut se connecter au serveur préparé depuis l’écran de
restauration du compte.

Un profil AmneziaWG est lié à son emplacement. Quand vous choisissez un
autre emplacement, l’app retire elle-même ce profil et en prépare un
nouveau à l’arrivée : il n’y a rien à faire. Les autres profils sont
conservés.

Consultez les [notes de version](docs/RELEASE_NOTES.md) pour l’historique
et le [guide d’architecture](docs/ARCHITECTURE.md#mode-furtif-et-protocole-automatique) pour
les contrôles de connexion et les essais à effectuer sur les nœuds.

## Télécharger

Version actuelle : **1.4.0** (build 80400). Les APK signés figurent dans
les fichiers joints aux [versions GitHub](https://github.com/FuzeVPN/android-app/releases).
Le [guide des APK](docs/APK.fr.md) explique quel fichier choisir et comment
le vérifier avant installation.

Si vous avez installé FuzeVPN depuis Google Play, continuez à le mettre à jour
via Google Play. Les signatures de Google Play et de GitHub sont différentes
et empêchent la mise à jour d’une version par l’autre.

## Fonctionnalités

- Tunnels WireGuard, AmneziaWG et OpenVPN intégrés aux services VPN Android,
  avec les modes Automatique et Furtif.
- Mention VPN dédiée avec accord explicite avant la permission Android et
  possibilité de refuser. Voir le [parcours à filmer](docs/VPN_DISCLOSURE.md).
- Emplacements par pays/ville, recherche, favoris et changement confirmé.
- Avec **Apps hors VPN**, les applications choisies utilisent le réseau
  habituel quel que soit le protocole. FuzeVPN reste toujours dans le VPN.
- Bloqueur de publicité assuré par les serveurs FuzeVPN, à activer dans
  Compte > Protection.
- SmartDNS pour les appareils du domicile qui ne peuvent pas utiliser de VPN
  (TV, console, routeur), à régler dans Compte > Protection.
- Android TV, Google TV et Fire TV, pilotés à la télécommande.
- Soixante-dix langues, thèmes clair/sombre et interfaces de droite à gauche.
- Diagnostics soumis au consentement et stockage local chiffré.
- Abonnements Google Play, prix localisés et restauration des achats.
- Compte invité, création facultative d'un compte et connexion Google.
- Depuis les réglages invités, une fenêtre permet de se connecter à un autre
  compte après vérification. Elle ne convertit pas l'invité et ne transfère
  aucun abonnement ; la création de compte reste une action distincte.

Release/profile utilisent l'origine API de production ; le remplacement
d'origine est réservé au debug. Lire les guides avant tout essai réseau.

## Compiler depuis les sources

Matrice revue : Flutter **3.47.8** (Dart **3.13.7**), JDK **17**, Android Platform **36**,
NDK **28.2.13676358** et CMake **3.22.1**. Le projet épingle Gradle **9.8.2**,
Android Gradle Plugin **9.3.0** et Kotlin **2.3.20**.

Installer les outils, définir `JAVA_HOME` et `ANDROID_HOME`, puis créer son
propre `android/local.properties` ignoré avec les chemins SDK/Flutter.
Depuis la racine :

```powershell
flutter pub get
python tools/generate_translations.py --check --require-all
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub --split-per-abi --target-platform android-arm64,android-arm,android-x64 --android-project-arg=fuzevpn.usePatchedWireGuardAar=true
```

Release et profile exigent l'AAR WireGuard local approuvé avec
`fuzevpn.usePatchedWireGuardAar=true`. Conserver cet AAR, les bibliothèques
statiques, archives sources, patches et manifestes : le build les contrôle.
Aucune clé de signature n'est incluse ou nécessaire pour consulter les sources.

Les contrôles natifs attestent l'intégrité face aux manifestes revus. Ils
n'établissent pas seuls une reconstruction APK bit à bit. SDK et dépendances
Maven/Pub se préparent séparément.

## Documentation

| Guide | Contenu |
| --- | --- |
| [Guide des APK](docs/APK.fr.md) | Quel APK pour quel téléphone, installation, vérifications |
| [Notes de version](docs/RELEASE_NOTES.md) | Changements par version et limites de validation |
| [Dernier SPDX release (28/10)](docs/SBOM.release.corrections-20261028.spdx.json) | Résolution des dépendances et AAB exact non signé de l’arbre de travail, produit avant l’inventaire des composants natifs ([guide des SBOM release](docs/SBOM.release.md)) |
| [Développement](docs/DEVELOPMENT.md) | Outils, compilation, tests et qualification sur appareil |
| [Architecture](docs/ARCHITECTURE.md) | Comportement, stockage, tunnels et API attendue |
| [Dépendances natives](docs/NATIVE_DEPENDENCIES.md) | Révisions, patches, intégrité et reconstruction |
| [Sources](docs/SOURCE_DISTRIBUTION.md) | Export complet et limites de correspondance binaire |
| [Google Play](docs/PLAY_BILLING.md) | Achat, restauration, propriétaire et exigences serveur |
| [Invités](docs/GUEST_ACCOUNTS.md) | Sessions invitées, création de compte et connexion distincte |
| [Connexion Google](docs/GOOGLE_AUTH.md) | Credential Manager et contrat OAuth serveur |
| [Licences](LICENSING.md) | Périmètre MPL, exceptions et marques |
| [Notices tierces](THIRD_PARTY_NOTICES.md) | Licences et provenance des composants |
| [Inventaire SPDX historique (14/10)](docs/SBOM.spdx.json) | Inventaire de sources du 14/10, avec l’ancien moteur WireGuard ; versions actuelles dans le [guide des SBOM release](docs/SBOM.release.md) et les [notices tierces](THIRD_PARTY_NOTICES.md) |

## Qualité et audits

Le [registre de qualification](docs/VALIDATION.md) indique ce qui a été testé,
sur quelle version et dans quel environnement, avec ses limites. Les preuves
d’une version ou d’un service ne sont pas attribuées à un autre environnement.

- Audit de qualification du 14 octobre 2026 : [Q001](docs/VALIDATION.md#q001), [Q002](docs/VALIDATION.md#q002), [Q003](docs/VALIDATION.md#q003), [Q004](docs/VALIDATION.md#q004), [Q006](docs/VALIDATION.md#q006), [Q009](docs/VALIDATION.md#q009), [Q018](docs/VALIDATION.md#q018), [Q019](docs/VALIDATION.md#q019), [Q020](docs/VALIDATION.md#q020), [Q021](docs/VALIDATION.md#q021), [Q023](docs/VALIDATION.md#q023), [Q030](docs/VALIDATION.md#q030), [Q031](docs/VALIDATION.md#q031), [Q032](docs/VALIDATION.md#q032), [Q033](docs/VALIDATION.md#q033).
  Il documente les résultats par version : tunnels et reprise 74016 sur les VM
  Android 14–17, achats/RTDN historiques 74008/API035, et blocages Google
  natif, freetest réel et ARM natif.
- Voir les [outils de livraison maintenus](docs/RELEASE_EVIDENCE.md).

## Licence et contributions

Le code original de l'application est publié sous **MPL-2.0**, sauf notice
existante différente dans un fichier. Les tiers, polices, illustrations, SDK
et outils gardent leurs propres conditions. Les SDK Google empêchent de
présenter l'APK complet comme un ensemble entièrement libre.

Les noms/logos FuzeVPN et Google ont des règles de marque distinctes. La
licence du logiciel ne permet pas de présenter un fork comme une application
officielle FuzeVPN. Voir [LICENSE](LICENSE), [LICENSING.md](LICENSING.md),
[CONTRIBUTING.md](CONTRIBUTING.md) et [SECURITY.md](SECURITY.md).
