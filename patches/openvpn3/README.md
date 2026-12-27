# Série OpenVPN 3 Core : rétroportage amont de CVE-2026-106017

> Cette série est destinée au client Android. Le client iOS utilise la
> [révision indiquée dans ses paramètres de compilation](../../tools/openvpn-pins.json).
> Le [script iOS](../../tools/build-openvpn.sh) construit cette révision sans
> appliquer la série ci-dessous.

Cette série applique au Core épinglé une correction publiée par OpenVPN. Elle
ne contient aucun code écrit par FuzeVPN : auteurs, dates, messages et
mentions `(cherry picked from commit …)` sont ceux des commits amont. Les
patches 2 et 3 ont toutefois été adaptés à `master` (conflits dans
`openvpn/ssl/kuparse.hpp`, voir plus bas) : leurs hunks diffèrent de ceux de
l’amont, et une note `[FuzeVPN backport onto 28469efe: …]`, placée après la
mention `(cherry picked from commit …)`, le signale dans leur message.

## Base et problème corrigé

Le Core importé est le commit `28469efe3ae770268b2b5c6aa607ed1489e101f0` de la
branche `master` amont (« 3.12_git:master », 5 août 2026). Dans cette version,
`SSLConfigAPI::load()` lit `remote-cert-tls`, puis les lecteurs de
`remote-cert-ku` et `remote-cert-eku` effacent ce qu’il a fixé, même en
l’absence de leur directive : `remote-cert-tls server` ne contrôle ni l’usage
de clé ni l’usage étendu du certificat du serveur (CVE-2026-106017, constat F3
de l’audit du 26 novembre 2026).

OpenVPN a corrigé ce défaut sur la branche de maintenance 3.11
(`release/3.11.8`). Le 26 novembre 2026, `master` amont ne contient pas encore
ces commits. Passer à `release/3.11.8` a été écarté : cette ligne plus ancienne
épingle Asio 1.24.0, alors que les dépendances revues utilisent Asio 1.36.0 ;
il faudrait rétrograder et reconstruire ces préfixes.

## Ordre d’application

Le fichier [`series`](series) fixe l’ordre. Chaque patch s’applique au
résultat du précédent, à partir de `28469efe`.

| Ordre | Patch | Commit amont | Objet |
| --- | --- | --- | --- |
| 1 | `0001-test-Add-key-usage-certificate-fixtures.patch` | `d1afbf3f1ce711a74b092b1e20de2beb6cce96b1` | Certificats de test des usages de clé (`test/ssl`) et leur script de génération |
| 2 | `0002-ssl-Apply-the-OpenVPN-2.x-key-usage-rules.patch` | `96feb82ce40f6bf17a4beec79aa92fedf73873c5` | Règles d’OpenVPN 2.x : `remote-cert-tls` exige seulement la présence de l’extension keyUsage (`KUParse::KU_REQUIRED`) ; une valeur `remote-cert-ku` doit avoir tous ses bits dans le certificat ; contrôles OpenSSL devenus statiques |
| 3 | `0003-ssl-Stop-load-discarding-remote-cert-tls.patch` | `32f53472bfd2750922b4707a69b7c5b353f10044` | `KUParse::remote_cert()` : `remote-cert-tls` fixe l’usage de clé et l’usage étendu ; un `remote-cert-ku` ou `remote-cert-eku` explicite ne remplace que sa moitié ; une valeur `remote-cert-ku` nulle ou un `remote-cert-eku` vide est refusé |

Les patches 2 et 3 vont ensemble. Avant 96feb82c, le backend OpenSSL exigeait
un usage de clé égal à `a0` ou `88` pour `remote-cert-tls server`. Les
certificats des nœuds FuzeVPN portent seulement digitalSignature (`80`) et
l’usage étendu serverAuth : une fois `remote-cert-tls` de nouveau appliqué par
32f53472, l’ancienne règle les aurait tous refusés. Le patch 1 fournit les
certificats qu’utilisent les tests amont et
`android/app/src/test/cpp/openvpn_remote_cert_host_test.cpp`.

## Production et résolution des conflits

Les commits amont ont été repris par `git cherry-pick -x` sur `28469efe`. La
note de rétroportage a ensuite été ajoutée à la fin du message de 96feb82c et
de 32f53472 (`git commit --amend`, qui conserve auteur et date), puis la série
a été exportée par
`git format-patch --zero-commit --no-signature --full-index 28469efe..<rétroportage>`.
Deux conflits, tous deux dans `openvpn/ssl/kuparse.hpp`, ont été résolus :

- 96feb82c : `master` avait retiré un `else` et fusionné un bloc `try` dans
  `remote_cert_ku()` ; le corps de boucle retenu est celui de l’amont, à
  l’indentation de `master` ;
- 32f53472 : le bloc amont a été retenu. Le `kuparse.hpp` obtenu est celui de
  32f53472, à la mise en forme de `remote_cert_type()` près, qui reste celle de
  `master`.

Le patch 1 a le même `git patch-id --stable` que d1afbf3f. Celui des patches
2 et 3 diffère de celui de leur commit amont : leurs hunks de `kuparse.hpp`
sont adaptés comme ci-dessus et, dans 96feb82c, `openvpn/openssl/ssl/sslctx.hpp`
a fusionné sans conflit avec le contexte de `master` ; ses lignes ajoutées et
retirées sont celles de l’amont.

Dans les contextes TLS OpenSSL et mbed TLS, `mbedtls_compat.hpp` et
`test/unittests/CMakeLists.txt`, les lignes ajoutées et retirées sont
exactement celles de 96feb82c et 32f53472 ; les tests et certificats ajoutés
sont identiques à ceux de 32f53472. L’arbre Git obtenu après les trois patches
est `ad06ceab5d00ad3abafec223d53c66fb371d4cc7`.

## Commits non repris

- `3891a951614608a752e3f6908a2c47ebfd4392e3` (« test: Create the test_ssl RNGs
  out of line ») contourne un avertissement de gcc dans `test_ssl.cpp`, sans
  effet sur la bibliothèque ; il entre en conflit avec le `test_ssl.cpp` de
  `master`.
- `9519d01ecf34611e81b1c29052d263414ff602c8` (« mbedtls: Reject ns-cert-type at
  config load with mbed TLS 3 ») ne concerne que le backend mbed TLS ;
  l’application utilise OpenSSL.
- `83ad3b95d5285c61fb195bfcc2068b1ee4547942` (« openssl: Recover the specific
  reason for a cert verify failure ») précise les messages d’erreur ; ce n’est
  pas une correction de sécurité.

`test/unittests/test_remote_cert.cpp`, repris tel quel de la branche 3.11,
construit `Frame::Context(…, 0)` : sur `master`, ce dernier paramètre est le
type explicite `BufferFlags`, et ce test amont ne compile pas en l’état.
L’application ne compile pas les tests unitaires du Core ; le fichier n’est pas
modifié, pour n’ajouter à la série aucun code écrit par FuzeVPN. Les mêmes contrôles sont exécutés
contre le Core importé par les tests hôtes FuzeVPN
([DEVELOPMENT.md](../../docs/DEVELOPMENT.md)).

## Import et verrou

`tools/import_openvpn3_openssl.ps1` vérifie le SHA-256 de chaque patch contre
`android/native-provenance/import-metadata.json`, les applique dans l’ordre à
un index temporaire de `28469efe` (le checkout amont n’est pas modifié),
compare l’arbre obtenu à `ad06ceab5d00ad3abafec223d53c66fb371d4cc7`, puis
l’exporte par `git archive` comme le reste du Core, avec `core.autocrlf=true`
quel que soit le réglage du poste : comme dans le bundle verrouillé, les
`*.hpp` et `*.cpp` restent en LF (`.gitattributes` amont) et les autres
fichiers texte, dont les certificats ajoutés par la série, sont en CRLF. Le
bundle importé est ensuite contrôlé par le verrou natif ; voir
[NATIVE_DEPENDENCIES.md](../../docs/NATIVE_DEPENDENCIES.md).

## Retrait

Retirer cette série lorsque l’épinglage passe à une version amont qui contient
96feb82c et 32f53472 (ou leurs équivalents sur `master`) : supprimer ce
répertoire, vider `localPatches` dans les métadonnées d’import et y inscrire
comme `patchedTree` l’arbre du nouveau commit, réimporter le Core, puis
remplacer ensemble l’inventaire, ses modèles et `APPROVED_MANIFEST_SHA256`.
