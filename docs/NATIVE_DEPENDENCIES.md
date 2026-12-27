# Dépendances natives Android

Audit de qualification du 14 octobre 2026 : [Q001](VALIDATION.md#q001), [Q004](VALIDATION.md#q004), [Q005](VALIDATION.md#q005), [Q006](VALIDATION.md#q006), [Q007](VALIDATION.md#q007), [Q010](VALIDATION.md#q010), [Q011](VALIDATION.md#q011), [Q012](VALIDATION.md#q012), [Q013](VALIDATION.md#q013), [Q014](VALIDATION.md#q014), [Q015](VALIDATION.md#q015), [Q016](VALIDATION.md#q016), [Q031](VALIDATION.md#q031).


Version source **1.4.0+80400**. Les commandes partent de la racine du dépôt. Les prérequis généraux
et les commandes de l’application sont dans [DEVELOPMENT.md](DEVELOPMENT.md).
Pour iOS, les [versions des composants](README.md#construire-et-tester)
sont indiquées séparément. Les références Android figurent dans les
[notices du projet Android](https://github.com/FuzeVPN/android-app/blob/main/THIRD_PARTY_NOTICES.md)
et dans le SBOM release
décrit par [SBOM.release.md](SBOM.release.md) ; [SBOM.spdx.json](SBOM.spdx.json)
est l’inventaire historique du 14 octobre (ancien moteur WireGuard).

## Entrées à conserver

| Ensemble | Rôle |
| --- | --- |
| `android/third_party/wireguard-android/` | Sources, sous-modules exportés, patches et AAR local approuvé |
| `patches/wireguard-android/` | Patches de référence, comparés aux copies de l’arbre importé |
| `patches/openvpn3/` | Série amont ordonnée appliquée au Core OpenVPN 3 à l’import (rétroportage de CVE-2026-106017) |
| `android/app/src/main/cpp/third_party/` | Core OpenVPN, en-têtes, archives statiques, source OpenSSL et notices |
| `android/native-provenance/` | Inventaire indépendant et modèles d’import |
| `android/buildSrc/src/` | Politiques de provenance, permissions et sélection de l’AAR |

`dist/` dans WireGuard contient une dépendance directe du build release.
Le bundle OpenVPN doit rester complet : les contrôles refusent les fichiers
absents, modifiés ou supplémentaires. Les sorties sous `build/` se régénèrent.

## WireGuard

Le tag Android est `1.0.20260102`, au commit
`09b75c2bd37f749e2a8c85876394854113c74be7`, avec l’objet de tag annoté
`3831cab2da844319291459308a6e535d36dde4b3`. L’importateur vérifie aussi
`wireguard-tools` (`e2ecaaa739144997ccff89d6ad6ec81698ea6ced`) et
`elf-cleaner` (`7efc05090675ec6161b7def862728086a26c3b1f`). Vérifier la
signature OpenPGP du tag dans l’environnement de préparation des sources :
l’importateur contrôle son identité, sans vérifier cette signature.

Les patches s’appliquent dans cet ordre :

1. `0001-go-backend-real-foreground-service.patch` expose le service partagé.
2. `0002-go-backend-protected-start.patch` protège les sockets avant les pairs
   et limite les journaux du moteur WireGuard à des codes d’erreur fixes.
   Chaque catégorie apparaît au plus une fois par instance du moteur. Le
   pont écarte les traces de débogage, les arguments des erreurs et les
   formats libres, qui peuvent inclure des adresses ou identifier un pair.
3. `0003-go-runtime-and-handshake-update.patch` épingle Go 1.27.4 et
   wireguard-go b3bc704, qui ajoute au correctif amont de concurrence du
   handshake du 6 octobre 2026 celui de la longueur des paquets IPv6.
4. `0004-stealth-engine-xray-core.patch` lie Xray-core (moteur du mode furtif)
   à `libwg-go`, avec sa glue JNI pour `com.fuzevpn.android.stealth.XrayNative`,
   et ajoute `GoBackend.updatePeerEndpoint` (avec et sans keepalive persistant).
5. `0005-amneziawg.patch` ajoute le moteur AmneziaWG 3.1, son entrée
   `GoBackend.setAmneziaState` et le pont JNI `awgTurnOn`.

`GoBackend$VpnService` héberge successivement WireGuard, AmneziaWG et OpenVPN. Le contrôleur
Android décide de sa libération après l’arrêt confirmé du moteur. Les événements
système lui sont transmis ; le service ne crée pas de tunnel de lui-même.
Le support Always-On du manifeste est activé lorsque l’AAR patché est sélectionné.

Le démarrage sépare trois étapes : `wgTurnOn` ouvre les sockets avec la seule
configuration d’interface ; Android protège IPv4 puis IPv6 lorsqu’il existe ;
`wgSetConfig` installe les pairs avec `replace_peers=true`. Cette dernière
étape exclut `private_key`, `listen_port` et `fwmark`, qui pourraient recréer
un socket non protégé. Un échec de protection ferme le handle ; si sa fermeture
reste incertaine, un `DOWN` explicite peut la reprendre.

Le socket UAPI local de `libwg-go.so` utilise
`/data/data/com.fuzevpn/cache/wireguard`, correspondant à l'identifiant Android
installé. Le namespace Kotlin/JNI de l'application reste `com.fuzevpn.android`. Le build natif
fixe ce chemin à l'édition des liens et la politique de l'AAR en vérifie la
présence dans les quatre ABI, en plus du contrat JNI et de l'empreinte approuvée.

### AmneziaWG direct

Le client reprend le backend utilisateur du module Android
[`tunnel`](https://github.com/amnezia-vpn/amneziawg-android/tree/5c16489e2cd9ed3a0a7a27c7445bba5238132f86/tunnel)
(`v3.1.20260814`, Apache-2.0) dans le service existant. L’adaptation de
`GoBackend` et du JNI conserve un seul `libwg-go.so` par ABI. Aucun outil
noyau AmneziaWG n’est inclus. La dépendance
`github.com/amnezia-vpn/amneziawg-go/v3 v3.1.20260814` (MIT, commit
`1b86b2ae0e493e7ea93f8c1a0f0cb6735b1551f1`) est fournie dans le dépôt
Go hors ligne. Les métadonnées d’import et de compilation indiquent les deux
révisions et le contrat réseau 3.1.

`awgTurnOn` valide les paramètres, ouvre les sockets sans pair et interdit
l’envoi tant que le service n’a pas protégé les sockets. `wgSetConfig`
applique le pair et libère la lecture du TUN après configuration de S4.
Un changement de réseau qui exige de nouveaux sockets impose de redémarrer
et de refaire la protection. Le moteur AmneziaWG n’ouvre aucun socket de
configuration UAPI sur disque. Le secret d’en-tête et la clé privée distincte
restent hors des journaux.

Le test Go relie deux moteurs locaux par des interfaces TUN simulées.
Dans `tunnel/tools/libwg-go`, avec Go 1.27.4 et le proxy de sources local,
lancer `go test -mod=readonly -count=100 -timeout=90s amnezia-android.go amnezia_test.go`.
Le 12 décembre 2026, un essai d’interopérabilité entre le client et
`amneziawg-go/v3 v3.1.20261116` du nœud (commit
`08fe3d33bbb116be09a6183d02609311b8b0c9e8`) a réussi 20 fois en IPv4 et
20 fois en double pile sur la boucle locale de Windows, avec deux processus
et des TUN simulés. Le test vérifie l’échange authentifié, les paquets et
les compteurs sur les deux moteurs Go.

Le pont Android valide la connexion à la poignée de main du pair attendu.
La sonde HTTPS en arrière-plan aide à détecter une interruption du trafic
juste après cet échange. La qualification sur appareil doit encore comparer
l’adresse de sortie à celle attestée pour le nœud en IPv4 et en IPv6,
vérifier le DNS AAAA, la reprise et la révocation, puis calibrer les
[délais de connexion](ARCHITECTURE.md#mode-furtif-et-protocole-automatique).

### Moteur furtif (Xray-core)

`libwg-go.so` contient aussi Xray-core `github.com/xtls/xray-core
v1.260327.1-0.20261109052709-676eaf66f8f0` (commit
`676eaf66f8f05d4d558ee7a74b4736623d3feeb9`, `core.Version()` = `26.11.9`,
MPL-2.0) : un seul runtime Go pour WireGuard et Xray. WireGuard reste le moteur ;
en mode furtif, son pair parle à une entrée UDP d’Xray sur `127.0.0.1`, qu’Xray
emballe en VLESS + REALITY (TCP brut ou XHTTP) jusqu’à l’endpoint réel du nœud.

- `tunnel/tools/libwg-go/stealth/` (paquet Go sans cgo, testable sur l’hôte)
  porte la logique : décodage JSON strict (`encoding/json/v2`, membres inconnus,
  doublons et casse différente refusés), configuration protobuf, instance unique,
  filtre de source, contrôleur de numérotation et journal.
  `xray-android.go` exporte `xrayVersion`, `xrayStart`, `xrayLocalPort`,
  `xrayDownlinkPackets`, `xraySwitch`, `xrayStop` et `xrayStopAll` ; `jni.c`
  les expose en `Java_com_fuzevpn_android_stealth_XrayNative_*` (méthodes statiques) et
  rappelle `XrayNative.protectSocket(int)` pour chaque socket d’Xray.
- Imports minimaux : dispatcher, proxyman entrée et sortie, `dokodemo`
  (`tunnel`), sortie VLESS, TCP brut, XHTTP (`splithttp`) et REALITY ; ni
  `main/distro/all`, ni `infra/conf` (importé par le seul test).
- La configuration est celle qu’`infra/conf` construit pour le client du LAB
  (forme 1) : `reality.Config` complet (`SpiderX "/"`, dix `SpiderY`, `ShortId`
  sur 8 octets ; sans `SpiderY`, un refus REALITY ferait paniquer le processus),
  `splithttp.Config` avec le XMUX par défaut, limité à `max_parallel_connections`
  de la politique remise par l’API (1 à 3, 3 en l’absence de la clé), sans `flow`
  ni Mux, l’UDP passant en XUDP. `stealth/infraconf_test.go` le vérifie par
  `proto.Equal` sur toute la configuration, hors application de journal.
- Une seule instance par processus, créée par `core.NewWithContext` sur un
  contexte annulable. Son entrée locale (UDP, `127.0.0.1`, port choisi par Go,
  jamais égal à `wireguard_port`, que WireGuard ne lie qu’après le démarrage
  d’Xray ; trois essais si le port est pris, sinon `-2`) reste ouverte pendant toute la
  vie du tunnel. Changer de candidat remplace la seule sortie
  (`RemoveHandler`/`AddHandler`) et coupe ses sessions. Seuls les datagrammes
  de `127.0.0.1:<wireguard_port>` sont transportés, par une seule session
  sortante. `wireguard_port` est le `ListenPort` de WireGuard, que l’app tire
  dans la plage dynamique (49152-65535, seize tirages au plus) dès qu’un essai
  furtif est possible. Sans port libre (une autre app peut tenir toute la
  plage), Furtif échoue avec `stealth_engine_unavailable`. Les étapes directes
  du mode Automatique restent indépendantes de la disponibilité de ce port.
- Le contrôleur de numérotation, enregistré une fois, refuse tout socket sans
  instance active ou vers une autre adresse que `address:port` du candidat
  courant, puis exige `protectSocket(fd) == true`. L’arrêt annule le contexte
  puis ferme l’instance, en 2 s au plus.
- Chaque connexion ouverte par le numéroteur système d’Xray est suivie (le
  numéroteur par défaut, enveloppé par `UseAlternativeSystemDialer` après
  l’enregistrement du contrôleur). Un changement de candidat ou l’arrêt ouvre
  une nouvelle génération et ferme, une fois les sessions annulées, toutes les
  connexions de la précédente ; une connexion encore en cours de numérotation
  pour l’ancienne génération est fermée à son retour. Cela couvre aussi les
  connexions HTTP/2 persistantes. Chaque sortie fournit son propre cache XHTTP
  par le contexte de numérotation. `xraySwitch` et `xrayStop` libèrent les
  références à ses clients et à sa configuration. Une numérotation tardive ne
  peut ni remplir le cache fermé ni basculer vers la table globale d’Xray.
- `xrayDownlinkPackets(handle)` (`long`, `-6` pour un handle inconnu) compte
  les datagrammes remis à `127.0.0.1:<wireguard_port>` depuis `xrayStart` ou
  le dernier `xraySwitch` : chaque sortie a son propre compteur, parti de 0, et
  chaque datagramme est compté avant d’être écrit vers WireGuard. Une poignée
  de main vue par WireGuard alors que le compte vaut 0 n’est donc pas passée
  par le candidat courant (réponse tardive à une initiation directe, par
  exemple) : l’application ne l’attribue pas au mode furtif.
- Le journal d’Xray (adresses comprises) n’atteint jamais logcat : un
  gestionnaire au niveau Warning jette les messages d’accès et n’écrit que des
  codes fixes (`xray_error`, `xray_dial_refused`, etc.).

Le correctif `xray-udp-queue.patch` est décrit par `xray-udp-queue.json`.
Dans `app/proxyman/inbound/worker.go`, deux substitutions portent la file du
pipe UDP de 16 Kio à 1 Mio et la capacité du hub de 256 à 2048
(`670e88f1…` → `111c19df…`). Dans `transport/internet/splithttp/dialer.go`,
trois substitutions limitent la durée de vie du cache XHTTP à celle de la
sortie (`ed4ec0d0…` → `3a7e02b5…`). Go refuse un overlay
sous `GOMODCACHE`, et un `replace` sortirait le module de `go.sum` : le build
natif copie les entrées non-test de `libwg-go` dans `build/wireguard-native/source`
(il refuse tout fichier `.go`, `.c` ou `.h` que ne nomme pas la liste qu’il
hache dans `nativeBuild.sourceHashes` : un fichier de travail oublié ou une
source ajoutée sans mise à jour de cette liste ne peut être lié sans provenance),
y fait `go mod vendor`, compare chaque fichier vendu au cache de modules vérifié,
puis compile avec `-mod=vendor` et un overlay des deux fichiers, recalculé et
vérifié à chaque build. En mode vendor, les informations de build de
`libwg-go.so` ne gardent ni les `h1:` ni la trace de l’overlay : le correctif
est donc déclaré dans `metadata.json` (`xrayCore.patch.files`) et dans les
métadonnées de l’AAR.

`go.sum` est minimal, et non « tidy » : il ne contient que les lignes
nécessaires pour charger les paquets non-test du module principal sur toutes
les plateformes, c’est-à-dire ce que lisent les quatre builds Android et
`go mod vendor`. Ce sont 63 lignes, avec les `h1:` des 28 modules liés dans
`libwg-go.so` et de `golang.zx2c4.com/wintun` (importé par `wireguard/tun` sous
Windows seulement, exigé par `go mod vendor`, jamais compilé pour Android), et
les `/go.mod` que la sélection de versions élaguée exige. Les dépendances des
tests (`infra/conf`) n’y sont pas. Pour le reproduire : partir d’un `go.sum`
vide, faire `go list -deps -tags linux` en `-mod=mod` pour `GOOS=android` et
chacun des `GOARCH` arm64, arm, amd64, 386, ajouter les lignes que
`go mod vendor` réclame, puis tout revérifier en `-mod=readonly`. La montée
d’Xray fait passer `golang.org/x/crypto`, `x/net` et `x/sys` de wireguard-go à
v0.58.0, v0.62.0 et v0.49.0 ; le module `golang.zx2c4.com/wireguard` reste
`b3bc704ef0ee`.

Les tests de la glue s’exécutent sur l’hôte. Ils vérifient le décodage strict,
le refus de la deuxième instance, le filtre de source, le contrôle des
connexions, le changement de sortie, l’absence de socket ou de connexion en
cours après arrêt, les ports distincts du tunnel et de WireGuard, la fermeture
des connexions XHTTP et la libération de leur cache.
`tools/tests/test_stealth_engine_go.py` utilise le proxy hors ligne de
`android/source-distribution` (`prepare_go_proxy.py`) et `GOTOOLCHAIN=local`.
Dans une copie temporaire de `stealth/` avec `go.mod` et `go.sum`, le test
lance `go mod vendor` puis vérifie, pour chaque fichier du manifeste
`xray-udp-queue.json`, les empreintes de la source amont et de la copie
modifiée distribuée. Les commandes `go vet` et `go test` utilisent toutes
les substitutions via `-mod=vendor -overlay=…`, comme le build Android.
Les fichiers `go.mod` et `go.sum` doivent rester inchangés.

La comparaison avec `infra/conf` (`stealth/infraconf_test.go`) exige des
modules absents de `go.sum`. Elle reste derrière l’étiquette de build
`stealth_infraconf` et hors de la copie utilisée en CI, car `go mod vendor`
considère aussi les tests sous étiquette. Pour la lancer manuellement, préparer
une copie incluant ce test, compléter les dépendances depuis un cache qui les
contient et refaire le vendoring et l’overlay dans cette copie avant
`go test -mod=vendor -overlay=overlay.json -tags stealth_infraconf ./stealth`.

Le `Makefile` amont de `libwg-go` (chemin CMake/Gradle de wireguard-android)
compilerait en mode module, sans vendoring ni overlay, donc Xray-core sans
`xray-udp-queue.patch`. Sa cible `libwg-go.so` échoue donc d’emblée, avant tout
téléchargement de Go, avec un message qui renvoie à
`tools/build_wireguard_native.ps1`, seul build qui fait foi. Ni Gradle (qui
consomme l’AAR de `dist/`) ni la CI ne construisent avec ce `Makefile` ;
`tools/tests/test_stealth_engine_go.py` vérifie son refus.

Distribution des sources et licences : chaque module qui a une empreinte de ZIP
dans ce `go.sum` (28) a dans `android/source-distribution/` son archive
canonique, son `.mod`, son `.info`, l’inventaire de son contenu et la liste de
ses textes de licence ; les cinq `go.mod` lus seuls par le graphe élagué y sont
aussi (`go_mod_only`), car `go mod download` et `go mod verify` les exigent.
`prepare_go_proxy.py` en fait un proxy hors ligne suffisant pour le build natif.
Les deux fichiers modifiés par `xray-udp-queue.patch` y sont publiés tels
qu’ils sont compilés (`modified/`). `tools/package_android_sources.py` vérifie
que chacun correspond au fichier amont après application du correctif désigné
par les métadonnées de l’AAR. Le SBOM release les attribue au module (MPL-2.0), au correctif et aux
quatre `libwg-go.so`. Les licences des 28 modules liés sont affichées dans
l’application (`assets/licenses/`) ; `github.com/juju/ratelimit` (LGPL-3.0 avec
exception de liaison) y est accompagné des textes LGPL-3.0 et GPL-3.0. Toute
montée d’un module de `go.sum` doit mettre à jour, dans le même changement, son
archive, ses métadonnées, le manifeste, `SHA256SUMS` et ces textes.

### Import et reconstruction

Préparer un checkout propre au tag exact avec ses sous-modules initialisés.
L’import refuse de remplacer l’arbre déjà présent : le rejouer dans une copie
de travail destinée à la revue où cette destination n’existe pas.

```powershell
.\tools\import_wireguard_android.ps1 -WireGuardAndroidSource 'C:\src\wireguard-android'
.\tools\build_wireguard_native.ps1 -AndroidSdk $env:ANDROID_SDK_ROOT
.\tools\build_wireguard_patched_aar.ps1 -JavaHome $env:JAVA_HOME -AndroidSdk $env:ANDROID_SDK_ROOT
```

Le build natif utilise Go **1.27.4** Windows avec
`goruntime-go1.27.4-boottime.diff`, NDK **28.2.13676358**, API **21** et
le module `golang.zx2c4.com/wireguard v0.0.0-20261024220952-b3bc704ef0ee`.
Il produit `libwg-go.so` et ses preuves sous `build/wireguard-native/` pour
`arm64-v8a`, `armeabi-v7a`, `x86_64` et `x86`, vérifie les symboles JNI et
l’alignement ELF de 16 Ko. Le script prépare le Go Windows épinglé et patché sous
`build/toolchains/go1.27.4-wireguard` s’il manque ; `-GoToolchain` permet de
préciser ce répertoire. L’archive officielle reste sous
`build/toolchains/downloads/` ; son SHA-256 est recontrôlé à chaque exécution
(archive absente ou différente : nouveau téléchargement), puis chaque fichier de
la chaîne conservée est comparé à cette archive, hors cibles revues du patch
runtime et son marqueur : un fichier ajouté, retiré ou modifié, ou un lien,
arrête le build avant tout appel à `go`. Le SDK est fourni via `ANDROID_SDK_ROOT`
ou `-AndroidSdk` ; la révision de son NDK (`source.properties`) doit être
28.2.13676358 et figure dans `metadata.json` avec la version et l’empreinte
de `source.properties`. L’assembleur et l’export des sources refusent les
métadonnées qui conserveraient le chemin local du NDK. Les modules Go viennent du cache
de modules du poste : `go mod download` puis `go mod verify`, avec
`GOFLAGS=-mod=readonly` et `GOWORK=off`, les comparent au `go.sum` avant de
compiler (`logs/go-mod-verify.log`). La compilation part ensuite de la copie
vendue décrite plus haut (`logs/go-mod-vendor.log`), et les exports contrôlés
comprennent les sept `Java_com_fuzevpn_android_stealth_XrayNative_*` et l’export
Go `xrayDownlinkPackets`. `tools/tests/test_wireguard_ipv6_length.py` fait
passer dans deux équipements de ce module, hors ligne et avec les seules
sources de `android/source-distribution/`, des paquets IPv6 dont la longueur
déborde sur 16 bits : ils doivent être rejetés (A17-supply-chain-02). Ce test
demande une chaîne Go, désignée par `FUZEVPN_GO` ou présente dans le `PATH`.

L’adaptation du patch CLOCK_BOOTTIME reprend les huit fichiers et douze sites
du patch amont historique, et ajoute les deux sites de `time_linux_amd64.s` :
sur linux/amd64, `time.now` est écrit en assembleur et lisait encore
CLOCK_MONOTONIC, alors que les autres ABI le dérivent du `nanotime1` corrigé
(neuf fichiers, quatorze substitutions). L’adaptation à Go 1.27.4 reprend
exactement les substitutions de celle à Go 1.26.9 : seuls `sys_linux_amd64.s`
et `sys_linux_ppc64x.s` changent entre ces versions, hors des lignes substituées.
L’AAR approuvé est compilé avec Go 1.27.4 et cette adaptation. Celle à Go 1.26.9
(`goruntime-go1.26.9-boottime.diff` et son manifeste), qui a servi à l’AAR de la
1.1.0, reste dans `tunnel/tools/libwg-go`, hors de la série, comme trace
historique : `nativeBuild.sourceHashes` ne la nomme plus.
`tools/tests/test_wireguard_native_clock.py`
vérifie dans les quatre `libwg-go.so` de l’AAR approuvé que `nanotime1` et
`time.now` lisent CLOCK_BOOTTIME (A10-wireguard-04). Le manifeste de
l’adaptation épingle chaque empreinte originale et après patch ; les sources sont revérifiées lors de chaque invocation, même si
le marqueur existe. `-PrepareOnly` prépare et contrôle ces sources sans compiler.
L’import exporte l’étiquette avec `core.autocrlf=false`, puis applique la série
`patches/fuzevpn/series` par `tools/wireguard_patch_series.ps1` : chaque patch
revu est appliqué depuis une copie LF aux copies LF des fichiers qu’il nomme,
car les préimages des patches mélangent CRLF (0001, 0003, une partie de 0004) et LF (0002). Les
octets et empreintes des patches ne changent pas ; les fichiers du runtime Go
ajoutés par 0003 gardent leurs fins de ligne LF et leurs empreintes épinglées.
`tools/tests/test_wireguard_patch_series.py` vérifie l’application sur un amont
reconstruit, exporté en LF et en CRLF.

Une réimportation n’est pas identique à l’octet à l’arbre versionné. Celui-ci
vient d’un export en `core.autocrlf=true` : la plupart de ses fichiers texte
sont en CRLF. L’import actuel écrit les octets commités, et les fichiers
touchés par la série finissent en LF : le contenu est le même à CR près.
Conséquence : `jni.c` (CRLF dans l’arbre versionné) n’a plus l’empreinte
inscrite dans `nativeBuild.sourceHashes` des métadonnées de l’AAR approuvé
(`dist/tunnel-1.0.20260102-fuzevpn-fgs.metadata.json`), de même que tout autre
fichier de ces empreintes exporté en LF. `tools/generate_release_sbom.py`
refuse alors l’AAR (« Current Go source input differs from AAR provenance »)
tant que `build_wireguard_native.ps1` puis `build_wireguard_patched_aar.ps1`
n’ont pas régénéré l’AAR et ses métadonnées ; la nouvelle empreinte doit
ensuite être revue et approuvée dans `WireGuardAarPolicy`. Il en va de même de
`GoBackend.java` et du manifeste du tunnel (CRLF eux aussi), dont les
métadonnées de l’AAR approuvé portent les empreintes (`tunnelSourceHashes`,
voir plus bas) : `tools/tests/test_wireguard_aar_provenance.py` échoue alors
jusqu’à cette reconstruction. Sans cette
reconstruction, l’arbre versionné reste la référence : une réimportation sert
à contrôler son contenu, pas à le remplacer. Les sous-modules
`wireguard-tools` et `elf-cleaner` ne passent pas par `git archive` : ils sont
copiés depuis la copie de travail du checkout et leurs fins de ligne suivent
son `core.autocrlf` (CRLF dans l’arbre versionné). Ils n’entrent pas dans
`libwg-go.so` ; `libwg.so` et `libwg-quick.so` restent ceux de l’AAR officiel ;
ils sont exclus de l’APK et de l’AAB (`packaging.jniLibs.excludes`).
Les sources officielles, métadonnées du proxy, preuves de correspondance et
recette de proxy hors ligne sont conservées dans `android/source-distribution/`.

L’assembleur nécessite Java 17, Android Platform 36, l’AAR officiel
`1.0.20260102` et les JAR AndroidX annotation `1.9.1` / collection `1.5.0`
déjà présents dans le cache Gradle ; chaque JAR n’est accepté qu’avec un
SHA-256 que `android/gradle/verification-metadata.xml` approuve pour cet
artefact exact, et `javac` s’exécute avec `-proc:none` (aucun processeur
d’annotations du classpath). `-JavaHome`, `-AndroidSdk`, `-OfficialAar`
et `-NativeDirectory` permettent de préciser ces entrées. Il recompile le Java,
reconstruit le manifeste et remplace **libwg-go** par le natif reconstruit ; les
autres bibliothèques restent celles de l’AAR officiel vérifié. Il retire
uniquement `R.txt` vide, incompatible avec la transformation d’AAR locale d’AGP 9.3.

Le résultat est
`android/third_party/wireguard-android/dist/tunnel-1.0.20260102-fuzevpn-fgs.aar`,
accompagné de `.metadata.json`. Ce JSON donne les empreintes des patches,
sources et bibliothèques ; `WireGuardAarPolicy.java` fixe indépendamment
l’empreinte de l’AAR approuvé. Produire un nouvel AAR ne l’approuve pas.
L’assembleur vérifie le contenu de l’archive temporaire avant de préparer la
paire AAR et JSON sous `build/wireguard-aar-publish/` à la racine du dépôt,
hors des sources publiées et sur le même volume que le répertoire cible.
Il vérifie à nouveau l’empreinte après copie et remplace `dist/` par renommage
de répertoires sous verrou. Le répertoire peut être momentanément absent.
L’ancien contenu est restauré si le second renommage échoue. En cas d’arrêt
brutal entre les deux renommages, la publication suivante récupère
`build/wireguard-aar-publish/aar-previous/` avant de continuer. Les fichiers étrangers à la paire
dans `dist/` bloquent le remplacement.

Depuis l’audit du 9/12/2026 (B3), le script y inscrit aussi
`tunnelSourceHashes` : les SHA-256 de `GoBackend.java` (compilé) et de
`tunnel/src/main/AndroidManifest.xml` (fusionné dans le manifeste de l’AAR),
pris hors de `libwg-go` et donc absents de `nativeBuild.sourceHashes` ; il les
relit après l’assemblage et refuse une source modifiée pendant le build.
Les métadonnées de l’AAR approuvé la portent depuis sa reconstruction du
10/12/2026 (voir plus bas) : plus aucun AAR approuvé ne la précède, et le test
l’exige sans exception (des métadonnées écrites par une version antérieure du
script échouent). En CI, `tools/tests/test_wireguard_aar_provenance.py` compare
l’empreinte de chacun des cinq patches de la série
(`patches/wireguard-android`) à celles des métadonnées d’import et de l’AAR
approuvé (un patch régénéré sans reconstruire l’AAR échoue), puis ces deux
sources à l’arbre ; il vérifie aussi que la liste hachée
par `build_wireguard_native.ps1` nomme chaque source non-test de `libwg-go` et
reste celle de `nativeBuild.sourceHashes`, dont les treize empreintes sont
comparées à l’arbre par `tools/tests/test_generate_release_sbom.py`.

L'AAR actuellement approuvé porte le SHA-256
`494eba785cc44b74e4195bbc087145eaf8a5d1bf67a1d0e1b9b0d4ef98631f60`
(Go 1.27.4, Xray-core 26.11.9, AmneziaWG 3.1). Son manifeste conserve le minimum SDK 24 de
l'artefact officiel ; le minimum de l'application reste Android 26. Il a été
assemblé le 12 décembre 2026 par `build_wireguard_patched_aar.ps1` à partir de
l’AAR officiel `com.wireguard.android:tunnel:1.0.20260102` (Maven Central,
SHA-256 `2b9c16db026496123e4db695d26d03d1958a201096c7c4c89b21077dc70f3119`,
`upstreamAarSha256`). La version 1.3.1 modifie les classes de `GoBackend` et les
quatre bibliothèques `libwg-go.so` pour intégrer AmneziaWG. Le manifeste,
`libwg.so` et `libwg-quick.so` sont conservés. Le champ `nativeBuild.ndk` décrit la version du NDK et
l’empreinte de ses propriétés sans inscrire le chemin local du compilateur.
`tools/release_aab_safe.py` refuse tout build de publication (`build`,
`apk-build`) dont l’AAR porterait une clé `provisional…` dans ses métadonnées
(AAR qui ne viendrait pas de ce script).

Avec Xray-core et AmneziaWG, `libwg-go.so` pèse 26,5 Mo (arm64-v8a),
26,0 Mo (armeabi-v7a), 28,4 Mo (x86_64) et 26,5 Mo (x86), soit 12,8 à 14,1 Mo
compressés dans l’AAR (54,3 Mo au total). Les symboles ne
sont pas retirés (`-s -w`) : `tools/tests/test_wireguard_native_clock.py` lit
`runtime.nanotime1`.

Les quatre ABI ont été reconstruites et contrôlées (ELF, JNI, alignement 16 Kio),
et deux assemblages de l’AAR ont produit les mêmes octets. Cela ne remplace pas
les essais réseau et de reprise sur Android ARM physique. Les essais 74014/74015
ci-dessous concernent les moteurs historiques, pas cette nouvelle construction.

### Sélection et contrôles

Release et profile exigent `-Pfuzevpn.usePatchedWireGuardAar=true`.
Debug autorise l’AAR Maven officiel lorsque cet indicateur est absent ou faux.
La politique refuse une AAR locale absente, différente de l’empreinte approuvée
ou dépourvue des API Java/JNI attendues sur une ABI, dont
`GoBackend.updatePeerEndpoint` et les sept symboles
`Java_com_fuzevpn_android_stealth_XrayNative_*`. Elle est rejouée même
lorsque les sorties de compilation sont à jour.

```powershell
.\tools\test_wireguard_protected_start.ps1
.\tools\test_wireguard_release_gate.ps1
```

Le premier teste le contrat de démarrage ; le second exécute les cas Gradle
debug/profile/release avec `--offline`. Ils utilisent les outils et caches déjà
préparés, écrivent sous `build/` et ne remplacent pas les essais sur appareil.

## OpenVPN, OpenSSL et dépendances

L’application active le Core dans `android/app/build.gradle.kts`. Elle utilise
le backend OpenSSL et le fournisseur XKey amont ; aucun patch écrit par FuzeVPN
n’est appliqué au Core ni à OpenSSL. Le Core reçoit seulement le rétroportage
amont de CVE-2026-106017 décrit ci-dessous.

| Composant | Révision | Licence retenue |
| --- | --- | --- |
| OpenVPN 3 Core | `28469efe3ae770268b2b5c6aa607ed1489e101f0` et la série amont `patches/openvpn3` (arbre `ad06ceab5d00ad3abafec223d53c66fb371d4cc7`) | MPL-2.0 |
| OpenSSL 3.5.9 | `45e844fa2a14ec92d146bd8f5778ac130b6625fb` | Apache-2.0 |
| Asio 1.36.0 | `231cb29bab30f82712fcd54faaea42424cc6e710` | BSL-1.0 |
| fmt 12.1.0 | `407c905e45ad75fc29bf0f9bb7c5c2fd3475976f` | MIT |
| lz4 1.10.0 | `ebb370ca83af193212df4dcbadcc5d87bc0de2f0` | BSD-2-Clause |

Ces dépendances suivent le snapshot vcpkg
`d7b75fa8a30478ae5b5eb86ac730f851ef036875`. Les six patches Asio maintenus
par OpenVPN sont répertoriés dans `third_party/deps/DEPENDENCIES-METADATA.json`.
L’archive officielle `openssl-3.5.9.tar.gz` est conservée sous
`android/app/src/main/cpp/third_party/openssl/source/` ; son SHA-256 est
`603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a`.
Le tag signé `openssl-3.5.9` est l’objet Git
`d0ca66a1abe52545f14eca635c648932fcde5615`. La signature de ce tag et celle
de l’archive ont été vérifiées avec le certificat de publication officiel,
empreinte primaire `B146647E45A7B33947AB226B2A2C87D161692D40`, publié sur
[la page officielle des téléchargements OpenSSL](https://openssl-library.org/source/).
La signature détachée et le fichier officiel `pubkeys.asc` sont conservés
avec l’archive source et couverts par le verrou indépendant.
La mise à jour corrige les avis de la
[livraison du 29 septembre 2026](https://openssl-library.org/news/secadv/20260929.txt).

### Rétroportage amont du Core (CVE-2026-106017)

Dans le Core `28469efe`, `SSLConfigAPI::load()` lit `remote-cert-tls`, puis
les lecteurs de `remote-cert-ku` et `remote-cert-eku` effacent ses valeurs :
`remote-cert-tls server` ne contrôlait ni l’usage de clé ni l’usage étendu du
certificat du serveur (constat F3 de l’audit du 26 novembre 2026). OpenVPN a
corrigé ce défaut sur `release/3.11.8` (96feb82c et 32f53472), pas encore sur
`master`. Passer à cette ligne 3.11 imposerait Asio 1.24.0 au lieu de 1.36.0 :
le Core reste épinglé à `28469efe` et reçoit ces deux commits, avec les
certificats de test d1afbf3f, comme série ordonnée de trois patches produits
par `git format-patch`. Ils vont ensemble : sans 96feb82c, le backend OpenSSL
exigerait un usage de clé égal à `a0` ou `88` et refuserait les certificats
des nœuds (digitalSignature seul, serverAuth). Ordre, auteurs, résolution des
conflits, commits amont non repris et conditions de retrait sont décrits dans
[patches/openvpn3/README.md](../patches/openvpn3/README.md).

Les métadonnées d’import d’OpenSSL (`third_party/openssl/IMPORT-METADATA.json`,
couvertes par `openssl/MANIFEST.sha256`) restent l’enregistrement de l’import
d’OpenSSL 3.5.9 et ne changent pas avec cette série. Leur phrase « no local
cryptographic patch is applied » porte sur OpenSSL et sur le chemin XKey, que
la série ne touche pas. La série modifie dans le Core la vérification des
certificats du backend OpenSSL (`openvpn/openssl/ssl/sslctx.hpp`) ; elle est
inscrite, patch par patch, dans les métadonnées d’import du Core
(`localPatches` de `third_party/IMPORT-METADATA.json`).

Le profil validé conserve `remote-cert-tls server`, désormais appliqué : le
certificat du serveur doit porter une extension keyUsage et l’usage étendu
serverAuth. L’adaptateur n’ajoute ni `remote-cert-ku` ni `remote-cert-eku` :
chacun remplacerait une moitié de ce contrôle. `openvpn3_core.cmake` refuse un
Core dont `load()` n’utilise pas `KUParse::remote_cert()`. Les programmes hôtes de
`tools/test_openvpn_native_boundaries.ps1` vérifient l’analyse des directives
et, avec OpenSSL, les contrôles sur les certificats de la série et des
négociations TLS configurées par `load()`, dont une avec un serveur de la forme
des nœuds (voir [DEVELOPMENT.md](DEVELOPMENT.md)).

### Préparation des préfixes

Ce script utilise exclusivement des checkouts propres déjà disponibles. Asio,
fmt, lz4 et la série de patches Asio d’OpenVPN 3 sont compilés depuis des
exports `git archive` de leurs commits épinglés, sans objets de remplacement :
un fichier modifié, ignoré ou masqué dans un arbre de travail n’y entre pas.
La révision du NDK (`source.properties`) doit être 28.2.13676358 ; elle est
inscrite dans `DEPENDENCIES-METADATA.json` avec l’empreinte de ce fichier.

```powershell
.\android\app\src\main\cpp\tools\prepare_openvpn3_deps.ps1 `
  -OpenVpn3Source 'C:\sources\openvpn3' `
  -AsioSource 'C:\sources\asio' `
  -FmtSource 'C:\sources\fmt' `
  -Lz4Source 'C:\sources\lz4' `
  -NdkPath 'C:\toolchains\android-sdk\ndk\28.2.13676358' `
  -OutputDirectory 'C:\build\openvpn-deps'
```

OpenSSL se construit séparément avec NDK **28.2.13676358**, API **26**,
`Configure`, `make` et `make install_sw`, avec les outils NDK dans `PATH` :

| ABI | Cible Configure | Usage prévu |
| --- | --- | --- |
| `arm64-v8a` | `android-arm64` | release et debug |
| `armeabi-v7a` | `android-arm`, avec `-D__ARM_MAX_ARCH__=8` | release et debug |
| `x86_64` | `android-x86_64` | release et debug |

Options communes : `no-shared no-tests no-apps no-docs no-legacy no-module
no-engine no-dso no-zlib no-quic`. Le préfixe fournit `include/<ABI>/openssl/`
et `lib/<ABI>/{libcrypto.a,libssl.a}`, avec `IMPORT-METADATA.json`,
`MANIFEST.sha256`, licence et source. Les empreintes par ABI et options
exactes figurent dans les métadonnées importées. Le dépôt ne fournit pas
de script complet de reconstruction du préfixe OpenSSL.
Les métadonnées conservées décrivent une reconstruction avec MSYS2/Perl et
les outils Windows du NDK. Les rapports historiques de poste ne sont pas
inclus. Pour reproduire cette préparation, installer ces outils, relever
les options/versions des métadonnées, puis vérifier version OpenSSL, format
ELF, ABI et empreintes de chaque archive produite. Une intégrité conforme
au verrou ne prouve pas une reconstruction aux mêmes octets.

### Import vérifié hors ligne

```powershell
.\tools\import_openvpn3_openssl.ps1 `
  -OpenVpn3Source 'C:\sources\openvpn3' `
  -DependenciesSource 'C:\build\openvpn-deps' `
  -OpenSslPrefixSource 'C:\build\openssl-android' `
  -OpenSslSourceArchive 'C:\sources\openssl-3.5.9.tar.gz' `
  -DependenciesManifestSha256 '<empreinte du manifeste deps revu>' `
  -DestinationRoot 'C:\review\native-import\third_party'
```

La destination doit être inexistante. Sans `-DestinationRoot`, l’import vise
`android/app/src/main/cpp/third_party`. Java 17 est nécessaire ; `-JavaHome`
permet de préciser son installation. `-OpenVpn3Source` est un checkout propre
de `28469efe`. L’import vérifie l’empreinte de chaque patch de
`patches/openvpn3/series` contre `android/native-provenance/import-metadata.json`,
les applique dans l’ordre à un index et un répertoire d’objets temporaires
(le checkout et sa base d’objets ne changent pas), exige l’arbre revu
`ad06ceab5d00ad3abafec223d53c66fb371d4cc7`, puis l’exporte par `git archive`
avec `core.autocrlf=true`, quel que soit le réglage du poste : le Core
verrouillé vient d’un tel export, où les `*.hpp` et `*.cpp` restent en LF
(`.gitattributes` amont) et les autres fichiers texte, y compris ceux de la
série, sont en CRLF. Un poste en `core.autocrlf=false` ou `input` reproduit
donc les mêmes octets. Il vérifie ensuite Core, archive source, ABI,
manifestes et chaque fichier contre le verrou indépendant avant de publier le
répertoire temporaire complet. Il refuse les liens et chemins sortants. Un
échec laisse le staging isolé pour inspection.

Gradle et CMake contrôlent le même bundle sans télécharger les dépendances
natives ; les préfixes CMake non revus sont refusés. La résolution générale
Gradle nécessite toutefois `--offline` pour interdire les téléchargements.
Les tests isolés se lancent avec `tools/test_build_provenance.ps1` et sont
également raccordés au `check` de `android/buildSrc`.

Le verrou garantit l’intégrité du bundle approuvé, pas à lui seul l’origine
d’un binaire. Une reconstruction aux octets différents exige une revue et
une mise à jour coordonnée décrite dans
[le guide du verrou natif](https://github.com/FuzeVPN/android-app/blob/main/android/native-provenance/README.md).

### XKey et livraison

XKey délègue ECDSA à une clé P-256 non exportable d’Android Keystore.
`Sign` transmet un digest avec nom de hash vide (`NONEwithECDSA`) ;
`DigestSign` transmet le message et SHA256/SHA384/SHA512
(`SHAxxxwithECDSA`). `OpenSslXKeyExternalPkiInstrumentedTest` couvre les
deux formes, vérifie la signature et rejette une signature altérée.

Avant diffusion, vérifier provenance et permissions, builds ARM64/ARMv7,
essais WireGuard/OpenVPN sur téléphone et contrat Keystore. Consigner les
résultats et empreintes des livrables de cette diffusion.

Préparer le paquet de sources correspondant : Core exact et sa série amont, fichiers FuzeVPN
marqués MPL-2.0, sources/patches WireGuard, archive OpenSSL, dépendances,
métadonnées, manifestes, notices et textes de licence. Un `README-SOURCE.md`
décrit outils, ABI et commandes ; un `SHA256SUMS` couvre sources et archives
statiques. Fournir tout nouveau correctif comme diff ordonné et haché.
Le SBOM et les notices doivent décrire le livrable distribué ; faire vérifier
le paquet et la mise à disposition des sources avant publication.

## Limites des ponts ARM x86_64 Android 12/13 (retests 74014)

Le retest utilisateur confirme les tunnels réels WireGuard/OpenVPN et la reprise
réseau de 74014 sur Android 14/17. Les quatre VM Android 12/13 conservées
exécutent les bibliothèques ARM64 via ndk_translation, sans CPU ARM natif.
Android 12 échoue dans HeavyOptimizerFrontend::StoreRegMappings ; Android 13
rejette MRS MIDR_EL1 (0xd5380000), présent dans libwg-go à l’adresse ELF 0xa0e50.
Go 1.24.3 exécute cette lecture sous HWCAP_CPUID lors de l’initialisation CPU.
Le runtime possède ce contrôle ; supprimer des capacités CPU ou modifier le
moteur sans preuve sur ARM physique ne constitue pas une correction établie.

74015 reporte uniquement le chargement WireGuard au premier démarrage du tunnel.
Les empreintes de l’AAR approuvé, du bundle natif et des dépendances restent
identiques. Un test ARM traduit prouve seulement les parcours qu’il exécute.
La qualification exige un appareil ARM64 Android 12 et un Android 13 (ou un
émulateur ARM64 natif sur hôte ARM), avec l’APK universel signé, les deux
protocoles, trafic, coupures/reprise, arrière-plan et arrêt. Un APK x86_64
contourne ce pont et ne qualifie pas les bibliothèques ARM.

Go 1.26.9 ajoute une seconde limite (campagne VM du 31/10/2026) : le
`runtime.procyieldAsm` ARM64 lit `CNTFRQ_EL0` dès que le runtime attend un
verrou. ndk_translation 0.2.3 (Android 12 à 14) rejette cette instruction :
la release ARM64 plante dans WireGuard à chaque connexion, alors que Berberis
16.0.0 (Android 16 à 17.2) l'exécute. Sur un CPU ARM, cette lecture est
autorisée en espace utilisateur. Go 1.27.4 garde cette lecture
(`runtime/asm_arm64.s`). Depuis 0.2.11, la release livre aussi
`x86_64` : un appareil x86 charge alors la bibliothèque native et n'exécute
plus jamais `libwg-go` ARM sous traduction. Le runtime ARM n'est pas modifié.
