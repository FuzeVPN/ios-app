# Publication et paquet de sources Android

Audit de qualification du 14 octobre 2026 : [Q002](VALIDATION.md#q002), [Q004](VALIDATION.md#q004), [Q006](VALIDATION.md#q006), [Q007](VALIDATION.md#q007), [Q030](VALIDATION.md#q030), [Q032](VALIDATION.md#q032), [Q033](VALIDATION.md#q033).


Le dépôt public **FuzeVPN/android-app** contient les sources de la version
**1.4.0+80400** et ses dépendances natives. L’intégration
des sources ne publie aucun binaire. Lors d’une distribution sur GitHub,
joindre les APK signés et leur archive de sources (option `--apk`).
L’AAB reste hors des fichiers publiés.

`tools/package_android_sources.py` prépare une archive `.tar.gz` des sources
de l’application et des entrées natives revues. Python **3.10 ou supérieur**
suffit ; le script utilise uniquement la bibliothèque standard. Il ne
télécharge rien et ne recherche pas les caches du poste.

Pour une distribution binaire séparée, préparer les sources correspondantes
et les notices applicables. Une association d’empreintes indique les fichiers
désignés lors de l’export ; elle ne démontre pas à elle seule qu’un APK a été
compilé avec ces sources. Cette publication de sources n’atteste aucun binaire.

## Vérifier sans produire d’archive

À la racine du projet :

```powershell
python tools/package_android_sources.py --check
python -m unittest discover -s tools/tests -p 'test_package_android_sources.py'
```

Le premier contrôle parcourt les seuls chemins autorisés, vérifie le bundle
natif contre `android/native-provenance/bundle.sha256`, les patches de la
série OpenVPN 3 (`patches/openvpn3`) et leur ordre contre les empreintes des
métadonnées d’import du bundle, l’archive officielle
OpenSSL 3.5.9, l’AAR WireGuard et les archives sources complémentaires. Les
modules Go sont comparés aux empreintes `h1:` du `go.sum` importé, en
recalculant l’empreinte de leur contenu. Chaque `go.mod` que ce `go.sum`
authentifie, y compris les cinq que le graphe de modules élagué lit sans leurs
sources, doit être livré et redonner son `h1:`.

Pour AmneziaWG, l’exporteur compare les révisions Go et Android des
métadonnées d’import avec celles de l’AAR et de sa compilation native.
Il contrôle la place du patch 0005 dans la série, ses deux copies, les
empreintes des sources Java, JNI et Go utilisées pour l’intégration et les
fichiers `go.mod` et `go.sum`. L’inventaire du ZIP doit donner le même
`h1:` que le module. La révision du fichier `.info` doit correspondre au
commit du manifeste et la notice `assets/licenses/AMNEZIAWG-GO.txt` au
fichier `LICENSE` du ZIP.

Chaque fichier d’Xray-core que modifie le correctif compilé dans l’AAR
approuvé doit être publié sous
`android/source-distribution/modified/` et égal au fichier de l’archive du
module, corrigé par les substitutions du manifeste du correctif. L’exporteur
ne lance aucune compilation.

Il vérifie aussi, de façon statique, les entrées qu’exigent la compilation et
le runner de validation :

- scripts et fichiers lus par `tools/validate_project.ps1` et par chaque script
  du dépôt qu’il lance, PowerShell comme Python : chemins `Join-Path` et
  `"$base/..."`, fichiers inclus par `.`, jointures littérales des scripts
  Python (`Path(__file__)`, `/ 'littéral'`, boucles sur des listes littérales,
  comme les 70 packs de `lib/l10n/translations` lus par l’étape
  `translations`) et des modules de test que `unittest discover -s tools/tests`
  charge ;
- tout fichier des répertoires utilisés en bloc : sources Dart de `lib` et
  `test`, jeux de sources Gradle, ressources Android, `buildSrc`, répertoires
  d’assets déclarés, répertoire exporté qu’un script du runner nomme (racine
  d’inclusion ou de sources ; un répertoire qui contient des racines exportées,
  comme le projet Gradle `android`, compte seulement par ses entrées
  explicites), fichiers listés par `Get-ChildItem` avec leur filtre et modules
  de test Python découverts ;
- fichiers lus par les tests Flutter au moyen de `File('…')` ou
  `Directory('…')` littéraux ;
- fermeture Kotlin des jeux `main`, `test` et `androidTest`, et celle du runner
  Turnstile hôte (noms référencés sans import dans le même paquet, imports
  `com.fuzevpn.*`, doublures Android/Flutter de `testHost/turnstile/stubs`) ;
- sources et scripts nommés par les `CMakeLists.txt`/`.cmake` de l’application,
  puis leurs `#include "..."` locaux ;
- tout fichier source qu’une règle d’exclusion (`build`, `cache`, `tmp`…)
  écarterait d’un répertoire compilé.

Ce sont des contrôles statiques, pas une compilation de l’archive. Les chemins
calculés à partir de données, de paramètres ou de l’environnement ne sont pas
suivis, ni ceux qui ne sont lus qu’après un test d’existence. Dans le corps
d’une classe qui hérite d’un type externe, un nom nu peut désigner un type
imbriqué hérité (`Builder` d’un `VpnService`) : il n’y est pas vérifié, mais
le fichier qui le déclarerait reste exigé comme tout fichier du jeu de sources.

Une entrée manquante, une révision incompatible, une empreinte différente ou
un lien dans les sources arrête l’export normal. `--allow-incomplete` permet
un diagnostic explicitement marqué `partial`, avec les lacunes dans le
manifeste et le README. Une telle archive ne doit pas être présentée comme
un paquet complet. Les archives sources imbriquées sont inspectées sans
extraction et les chemins sortants, doublons et liens sont refusés.

## Produire une archive de sources locale

À la racine d’un checkout propre du commit à publier :

```powershell
python tools/package_android_sources.py --commit (git rev-parse HEAD) --output build/FuzeVPN-Android-sources-v74016.tar.gz
```

`--commit` est obligatoire pour écrire une archive. La racine doit être celle
du checkout de ce commit complet, et l’archive contient exactement ses
fichiers : un fichier non suivi ou ignoré dans un répertoire exporté, ou un
octet différent du commit, y compris derrière un drapeau `skip-worktree` ou
`assume-unchanged`, arrête l’export ; un fichier du commit écarté par les
règles d’exclusion rend l’export incomplet. Le commit figure dans
`SOURCE_MANIFEST.json` (`source_commit`). `--check --commit <commit>` applique
le même contrôle sans archive ; `--check` seul inventorie l’arbre de travail.

Sans `--apk`, le README généré indique que l’archive n’est rattachée à aucun
APK. Le nom par défaut reprend la version de `pubspec.yaml`. L’outil refuse
d’écraser une archive et une sortie dans les répertoires sources autorisés ;
il affiche le SHA-256 final. Garder cette sortie locale hors du dépôt Git.

Pour une distribution binaire distincte, l’option `--apk <chemin>` peut être
répétée pour chaque APK effectivement remis. Les noms, tailles et empreintes
sont inscrits au manifeste ; leurs octets ne sont jamais inclus dans l’archive
de sources. Conserver aussi les preuves de construction et les licences du
livrable distribué. Les guides de ce dépôt ne remplacent pas cette qualification.

Le script ne modifie ni sources, préfixes, verrous ni AAR. Une mutation entre
inventaire et empaquetage fait échouer l’export ; ses temporaires sont retirés.

## Contenu et format

L’allowlist comprend les sources Dart et leurs tests, les ressources et
licences, les documents, outils et patches, les sources Android/Kotlin/C++,
`buildSrc`, le wrapper et la configuration Gradle, les verrous et métadonnées
de vérification, les bundles natifs et `android/source-distribution/`.
L’AAR local et les archives statiques approuvées restent inclus : les contrôles
de provenance exigent leurs octets exacts lors de la compilation.

L’archive contient, dans une racine nommée selon la version :

- Les fichiers source dans leurs chemins relatifs d’origine.
- `SOURCE_MANIFEST.json` : version de l’application, outils et composants
  exacts, empreintes et tailles des entrées, APK associés, politique d’export
  et liste explicite des entrées sources manquantes.
- `README-SOURCE.md` : matrice de versions, ABI, ordre des patches et étapes
  pour retrouver l’environnement de construction.
- `SHA256SUMS` : empreintes de tous les fichiers exportés et des deux documents
  générés, vérifiables après extraction avec `sha256sum -c SHA256SUMS`.

Les fichiers sont ordonnés par chemin ; les dates TAR et GZIP, propriétaires
et groupes sont normalisés. Les scripts shell et `gradlew` reçoivent le mode
755, les autres fichiers le mode 644. À entrées identiques, avec la même
version de Python/zlib, deux exports donnent les mêmes octets, quel que soit
leur nom de sortie. Le manifeste ne contient ni chemin absolu du poste ni
horodatage de la commande. Les anciennes métadonnées de provenance importées
restent toutefois conservées à l’identique et peuvent indiquer l’environnement
historique de leur reconstruction.

Des chemins de l'ancien poste de compilation sont aussi intégrés à certaines
archives statiques `.a` et aux métadonnées de l'AAR approuvé. Ils sont conservés
avec les octets et empreintes d'origine ; les retirer modifierait les entrées
natives verrouillées. Ces traces de provenance ne sont pas des credentials.
Le fichier `.gitattributes` conserve les octets des fichiers lors d'un clone,
y compris sous Windows ; Git ne normalise pas leurs fins de ligne.
Les sources officielles Go et OpenSSL contiennent des clés publiques de test
et des identités PKI de test publiées en amont. Certaines archives imbriquées
dans les `testdata` de Go sont volontairement malformées ou contiennent des
liens, chemins de test et fichiers sparse : ce sont des fixtures de parseurs,
identifiées par leurs empreintes, à examiner sans extraction ni exécution.
L'exporteur contrôle les archives de distribution externes ; il n'exécute
pas les archives de test qu'elles contiennent.

Sont exclus les rapports et livrables, sorties `build`, caches `.gradle` et
`.cxx`, données `.git`, dossiers de l’éditeur, temporaires, secrets identifiés,
`local.properties`, `key.properties`, certificats personnels et magasins de
clés. Les clés des tests amont OpenVPN sont des fixtures publiques ; elles
restent incluses uniquement dans les chemins de tests du Core et leurs octets
doivent correspondre au verrou natif indépendant. Aucun secret de diffusion
ne doit être placé dans les fichiers sources autorisés. L’outil applique des
exclusions de chemins et formats ; il ne certifie pas une détection universelle
de secrets arbitrairement cachés dans du code.

## Sources et outils exacts

La matrice actuelle utilise Flutter **3.47.8**, Java **17**, Gradle **9.8.2**,
Android Gradle Plugin **9.3.0**, Kotlin **2.3.20**, Android Platform **36**,
NDK **28.2.13676358**, CMake **3.22.1** et Go **1.27.4**. Les versions sont
relues depuis les fichiers de configuration ou les métadonnées de l’AAR,
puis inscrites dans chaque archive ; `README-SOURCE.md` reprend la série de
patches WireGuard depuis `android/third_party/wireguard-android/patches/fuzevpn/series`
et la série amont du Core OpenVPN 3 depuis les métadonnées d’import du bundle
(`patches/openvpn3/series`).

Les entrées natives actuellement revues sont :

| Composant | Entrée de reconstruction |
| --- | --- |
| OpenVPN 3 Core | Arbre complet `28469efe3ae770268b2b5c6aa607ed1489e101f0` et la série amont ordonnée de `patches/openvpn3/series` (rétroportage de CVE-2026-106017 depuis `release/3.11.8` : `0001-test-Add-key-usage-certificate-fixtures.patch`, `0002-ssl-Apply-the-OpenVPN-2.x-key-usage-rules.patch`, `0003-ssl-Stop-load-discarding-remote-cert-tls.patch` ; arbre obtenu `ad06ceab5d00ad3abafec223d53c66fb371d4cc7`), option MPL-2.0, XKey amont |
| OpenSSL | Archive officielle signée 3.5.9, commit `45e844fa2a14ec92d146bd8f5778ac130b6625fb`, SHA-256 `603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a` |
| Asio / fmt / lz4 | Sources complètes aux commits des métadonnées du préfixe, patches Asio amont, en-têtes et archives importés |
| WireGuard Android | Tag `1.0.20260102`, commit `09b75c2bd37f749e2a8c85876394854113c74be7`, cinq patches FuzeVPN dans l’ordre de `series` (`0001-go-backend-real-foreground-service.patch`, `0002-go-backend-protected-start.patch`, `0003-go-runtime-and-handshake-update.patch`, `0004-stealth-engine-xray-core.patch`, `0005-amneziawg.patch`) |
| wireguard-tools / elf-cleaner | Sous-modules exportés aux commits revus, licences et fichiers de construction |
| wireguard-go | Module `v0.0.0-20261024220952-b3bc704ef0ee` (commit `b3bc704ef0ee21a36298601a9e1e5ff90377ac52`), ZIP canonique vérifié contre `go.sum` |
| AmneziaWG 3.1 | Module `github.com/amnezia-vpn/amneziawg-go/v3@v3.1.20260814` (commit `1b86b2ae0e493e7ea93f8c1a0f0cb6735b1551f1`, MIT) conservé dans son ZIP amont. Le patch 0005 adapte le backend de `amneziawg-android` (commit `5c16489e2cd9ed3a0a7a27c7445bba5238132f86`, Apache-2.0) pour lier le moteur à `libwg-go.so` |
| Xray-core (mode furtif) | Module `v1.260327.1-0.20261109052709-676eaf66f8f0` (commit `676eaf66f8f05d4d558ee7a74b4736623d3feeb9`, 26.11.9), MPL-2.0, ZIP canonique vérifié contre `go.sum`. Les fichiers `app/proxyman/inbound/worker.go` et `transport/internet/splithttp/dialer.go` compilés avec le correctif `xray-udp-queue.patch` (`tunnel/tools/libwg-go`) sont publiés sous `android/source-distribution/modified/` |
| Modules Go | ZIP exact de chaque module qui a une empreinte de ZIP dans `go.sum` (29, dont les 28 liés dans `libwg-go.so`), avec ses `.mod` et `.info`. Cinq modules fournissent leur `.mod` seul pour le graphe élagué. btree, time et gVisor accompagnent le module WireGuard complet |
| Runtime Go | Source officielle 1.27.4 (`go1.27.4.src.tar.gz`) de l’AAR approuvé et son patch `goruntime-go1.27.4-boottime.diff` avec son manifeste `goruntime-go1.27.4-boottime.json`, conservés dans `tunnel/tools/libwg-go` et épinglés par le patch 0003 (recette dans `android/source-distribution/README.md`) ; sans binaire de compilateur |
| AAR WireGuard approuvé | `tunnel-1.0.20260102-fuzevpn-fgs.aar`, SHA-256 `494eba785cc44b74e4195bbc087145eaf8a5d1bf67a1d0e1b9b0d4ef98631f60` (`WireGuardAarPolicy.APPROVED_SHA256`), avec AmneziaWG et Xray-core, assemblé à partir de l’AAR officiel (voir NATIVE_DEPENDENCIES.md) |

`tools/import_wireguard_android.ps1` exporte l’étiquette amont avec
`core.autocrlf=false` puis applique la série par
`tools/wireguard_patch_series.ps1`, indépendamment des fins de ligne : les
patches revus mélangent des préimages CRLF (0001, 0003, une partie de 0004) et
LF (0002, le reste de 0004 et 0005). Les octets et empreintes des patches
ne changent pas. Une réimportation n’est pas
identique à l’octet : elle écrit les octets commités et des fichiers en LF là
où l’arbre versionné, exporté en `core.autocrlf=true`, est en CRLF ; les
sous-modules `wireguard-tools` et `elf-cleaner` sont copiés depuis la copie de
travail et suivent son `core.autocrlf`. `jni.c` ne correspond alors plus à
`nativeBuild.sourceHashes` de l’AAR approuvé et
`tools/generate_release_sbom.py` refuse l’AAR tant que
`build_wireguard_native.ps1` puis `build_wireguard_patched_aar.ps1` n’ont pas
régénéré l’AAR et ses métadonnées (empreinte à réapprouver dans
`WireGuardAarPolicy`). Sans cette reconstruction, l’arbre versionné reste la
référence de l’archive de sources ; voir docs/NATIVE_DEPENDENCIES.md.

`android/source-distribution/completeness.manifest.json` associe chaque
archive complémentaire à son origine, sa version, sa révision et ses
empreintes. Les licences et inventaires du contenu sont conservés avec ces
archives. L’export exige la présence de chaque composant attendu et une
liste `missing_sources` vide avant d’indiquer qu’aucune entrée manquante n’a
été détectée par ses contrôles.

La signature détachée OpenSSL et les certificats de publication officiels
accompagnent l’archive. Leur vérification d’origine est décrite dans
[NATIVE_DEPENDENCIES.md](NATIVE_DEPENDENCIES.md). L’export vérifie leurs octets
contre le verrou revu ; il n’exécute pas lui-même GPG ni une nouvelle décision
de confiance sur une clé.

## Reconstruction et portée

Suivre [DEVELOPMENT.md](DEVELOPMENT.md) pour les SDK, dépendances Pub/Gradle et
commandes de l’application, puis [NATIVE_DEPENDENCIES.md](NATIVE_DEPENDENCIES.md)
pour la reconstruction des préfixes et de l’AAR. Le README des sources
complémentaires donne leurs méthodes de récupération et d’authentification.
Le dépôt fournit les entrées OpenSSL et leurs options exactes, mais conserve
la préparation du compilateur, MSYS2/Perl/make et du préfixe à l’environnement
de reconstruction. Les SDK et caches du poste ne sont jamais empaquetés.

La présence des sources, licences et notices facilite la remise des composants
concernés. Elle ne constitue pas une certification juridique, une vérification
de toutes les obligations de redistribution ni une preuve de reproductibilité
bit à bit de l’APK. Rapprocher le paquet, les notices consultables, le SBOM,
les preuves de compilation et les fichiers réellement diffusés avant toute
publication. Les fichiers publics de fixture amont ne doivent jamais servir
de clés de production.

## Taille et hébergement

Les sources et entrées natives représentent plus de **400 Mio non compressés**
(`uncompressed_bytes` de `--check`), surtout des archives déjà compressées.
Une archive complète de sources dépasse largement **100 Mio**. L’archive
OpenSSL conservée représente environ **51 Mio**, l’AAR WireGuard avec
AmneziaWG et Xray-core plus de **50 Mio** et l’archive du module
`klauspost/compress` **40 Mio**. Les ZIP des modules ajoutés avec Xray-core
totalisent 64 Mio. GitHub avertit pour les fichiers Git supérieurs à 50 Mio
(l’AAR dépasse ce seuil) et refuse les fichiers supérieurs à 100 Mio. Ne pas ajouter
l’archive générée, les APK/AAB ou les caches à l’historique Git. Git LFS peut
servir à un futur besoin de gros fichiers, avec sa configuration et sa méthode
de récupération documentées ; il ne remplace pas la mise à disposition des
sources et licences requises.
[Limites GitHub](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github).
