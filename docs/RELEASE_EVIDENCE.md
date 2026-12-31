# Preuves de livraison et outils maintenus — 19 octobre 2026

> Ces preuves concernent les livraisons Android indiquées dans le document.
> Pour une version iOS, suivre les [contrôles de livraison](IOS.md#contrôles-de-livraison).

Ce document décrit les corrections des sources et procédures après l’audit du
19 octobre. Il ne modifie pas les résultats historiques de
[VALIDATION.md](VALIDATION.md), ne qualifie pas un nouveau binaire et ne vaut
pas décision de construction, signature ou publication.

## Archivage des preuves

Pour une collecte future, l’ordre est : choisir une pièce approuvée, calculer
son empreinte, en conserver une copie datée vérifiée dans les preuves privées,
puis produire l’extrait public expurgé et son empreinte distincte. Conserver le
lien entre ces deux couches sans publier de secrets ni chemins du poste.

[archive_evidence.py](https://github.com/FuzeVPN/android-app/blob/main/tools/archive_evidence.py) crée un nouveau dossier
daté, copie un document seulement si ses octets correspondent au SHA-256
attendu et vérifie que la source n’a pas changé pendant la copie. Il refuse
les chemins de credentials/signature et formats privés identifiés, les liens
et reparse points Windows (y compris les jonctions dans les parents),
les empreintes différentes et les écrasements. Son reçu contient le nom,
la taille, le SHA-256 et la date de collecte, sans chemin absolu de la source.

Cette conservation est additive par l’outil : elle ne rend pas les fichiers
invulnérables à une modification externe. L’opérateur doit protéger le dossier
de preuves et vérifier ses empreintes lors d’une relecture. Les exclusions ne
sont pas un détecteur universel de secrets ; n’y soumettre que des documents
approuvés. Aucun original privé réel n’a été copié par la campagne de correction.

## Remplacement du script AAB archivé — A20-D2

Le script ponctuel `release_aab.py` conservé dans le rapport privé
`74016-aab-20261015` est une **preuve historique à conserver, à ne pas
réutiliser comme outil de livraison**. Il n’a pas été modifié : ses assertions
peuvent disparaître avec Python optimisé. Les reçus et livrables historiques
gardent leurs octets et leurs empreintes.

La version maintenue est
[tools/release_aab_safe.py](https://github.com/FuzeVPN/android-app/blob/main/tools/release_aab_safe.py). Les préconditions
de source, reçus, empreintes, qualification et comptes de tests utilisent des
contrôles explicites qui lèvent une exception ; leur comportement reste actif
avec `python -O`. Importer le module ne lit aucune configuration et ne lance
aucun processus.

Pour une future livraison locale décidée séparément, l’outil exige :

- Un kit privé explicitement fourni et son commit sélectionné, égal au commit
  complet attendu en argument ; le dépôt doit être propre et son origine
  conforme. Il ne met pas la configuration à jour tout seul.
- Une source propre au sens strict, recontrôlée à chaque étape et après chaque
  compilation : aucun fichier modifié ni non suivi, quelle que soit la
  configuration `status` de l’opérateur ; aucune entrée d’index
  `skip-worktree`, `assume-unchanged` ou non fusionnée (`git ls-files -v`) ;
  aucun fichier ignoré hors des sorties de compilation, caches et dossiers
  locaux listés (`BUILD_OUTPUTS` : `build/`, `.dart_tool/`, caches Gradle et
  Kotlin, `android/local.properties`, `__pycache__` sous `tools/`…). Un fichier ignoré
  dans `lib/`, `assets/` ou `android/` est donc refusé. `git` est lancé sans
  les variables `GIT_*` de l’opérateur, sans objets de remplacement ni
  moniteur de fichiers. L’export et le contrôle de sources reçoivent
  `--commit` : l’archive contient exactement les fichiers du commit.
- Un nom de campagne neuf ; le début de campagne refuse tout dossier de
  rapport ou livraison déjà existant. Les écritures de reçus/journaux sont
  exclusives et ne remplacent pas les preuves précédentes.
- Une compilation sans intermédiaires antérieurs : `build` et `apk-build`
  refusent de commencer tant qu’existe l’une des sorties
  `STALE_BUILD_OUTPUTS` (`build/`, `android/build/`, `android/app/build/`,
  `android/app/.cxx/`, `android/buildSrc/build/`, `.dart_tool/flutter_build/`).
  La campagne réutilise en revanche des entrées de compilation de confiance,
  que le contrôle de source ne compare pas au commit (`git status` montre
  chacune comme un seul dossier ignoré) : son `GRADLE_USER_HOME` `.gradle/`,
  avec le cache de dépendances, le cache de construction
  (`org.gradle.caching=true`) et la distribution Gradle, exécutée sans
  nouveau contrôle d’empreinte une fois extraite, et son `PUB_CACHE`
  `.dart_tool/isolated-pub-cache`, dont les paquets sont compilés tels que
  ce cache les contient. `pub get` s’exécute hors ligne avec
  `--enforce-lockfile` : un `pubspec.lock` qui ne correspond plus à
  `pubspec.yaml` est refusé au lieu d’être résolu à nouveau. `build`,
  `apk-build` et `validate` refusent de commencer si `.gradle/` contient
  `gradle.properties`, `init.gradle`, `init.gradle.kts` ou, dans `init.d/`,
  un fichier qui n’est pas la copie octet pour octet d’un script Gradle
  (`.gradle`, `.gradle.kts`) du commit épinglé : cette configuration
  s’appliquerait à chaque compilation avant celle du projet (vérification des
  dépendances, cache…). Les variables `GRADLE_OPTS`, `JAVA_TOOL_OPTIONS`,
  `JAVA_OPTS`, `JDK_JAVA_OPTIONS`, `_JAVA_OPTIONS` et `ORG_GRADLE_PROJECT_*`
  de l’opérateur ne sont pas transmises aux commandes de la campagne. Ce
  filtre ne couvre pas les JVM déjà lancées : `flutter build` garde le démon
  Gradle et reprend un démon inactif compatible de `.gradle/` (jusqu’à 3 h
  d’inactivité), et la compilation Kotlin reprend de même un démon Kotlin
  vivant. Un agent ou une option JVM présents au lancement de ces démons,
  par exemple lors d’un `validate_project.ps1` lancé hors de l’outil sans
  `-GradleUserHome` depuis un shell qui définit `JAVA_TOOL_OPTIONS`,
  s’appliquent donc aussi à la compilation release, sans figurer dans les
  reçus. Avant `build` ou `apk-build`, lancer `gradlew.bat --stop` depuis
  `android/`, `GRADLE_USER_HOME` pointant sur le `.gradle/` du checkout : le
  démon Kotlin s’arrête ensuite, faute de client.
- La version lue dans `pubspec.yaml` et la validation locale complète via
  [validate_project.ps1](https://github.com/FuzeVPN/android-app/blob/main/tools/validate_project.ps1) : Flutter, polices,
  tous les tests Python, JVM/lints rejoués et contrôles natifs/provenance.
  Les comptes sont recalculés depuis les résultats exécutés, sans nombre
  historique codé en dur. Les timestamps, fichiers JUnit frais et empreintes
  des preuves sont recontrôlés avant la synthèse finale.
- Les étapes `build`, `validate`, `qualify`, `compare`, `export`,
  puis `finalize`. Fournir à `compare` et à `finalize` l’APK universel retesté
  de cette campagne. Les deux étapes comparent dans les deux sens les noms
  et les octets des DEX, assets Flutter et bibliothèques natives de chaque
  ABI. Les préfixes propres au bundle sont retirés et un doublon, une entrée
  manquante ou supplémentaire dans ce périmètre entraîne un refus. Seul le
  module `base` peut fournir ces fichiers. Les métadonnées du bundle et de
  sa signature restent hors du périmètre de comparaison. La preuve
  d’exécution sur appareil reste distincte de cette comparaison de fichiers.
- Les reçus de tests complets et leur intégrité avant toute synthèse `PASS`.
  Le kit externe de qualification/signature demeure un prérequis explicite ;
  la nouvelle version ne le remplace pas et ne lit pas ses valeurs secrètes.
  Le statut final reste local : la fonction de publication n’existe pas.
- Le tag public des sources, vérifié en lecture seule par `finalize` juste
  après les contrôles de source et avant toute synthèse. Ce contrôle concerne
  la distribution Android ; pour iOS, chaque build a son propre tag
  `ios-v<version>-<build>` (voir [LICENSING.md](../LICENSING.md) et
  `tools/check_source_url.py`). La page Licences de
  l’application Android renvoie vers `sourceCodeRepository/tree/v<version>`
  (`lib/widgets/third_party_notices.dart`) : `source_repository`, sans
  `.git`, doit être ce dépôt ; un miroir ou un fork est refusé. Un
  `git ls-remote --tags` anonyme de cette URL, égale à l’origine, est lancé
  depuis un dossier temporaire vide, sans configuration système, globale ni
  de dépôt (`GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL` vide, `HOME` et
  `USERPROFILE` vides, donc sans `.netrc`), sans variable `GIT_*` de
  l’opérateur, assistant d’identifiants, askpass ni `http.extraHeader`, avec
  `GIT_TERMINAL_PROMPT=0` et une origine HTTPS. Sa réponse pour
  `refs/tags/v<version>` et `refs/tags/v<version>^{}` doit montrer ce tag sur
  le commit épinglé, après déréférencement pour un tag annoté. Cette seule
  requête réseau est limitée à 60 s ; à l’échéance, tout l’arbre de
  processus `git` est arrêté. Un tag absent, un tag sur un autre commit
  (version réutilisée), un listing inattendu, un dépôt illisible sans
  identifiants (non public) ou muet dans le délai est refusé. L’outil ne
  crée ni ne pousse aucun tag : avant `finalize`, le propriétaire publie ce
  tag sur le commit construit (`git tag -a v<version> <commit>` puis
  `git push origin refs/tags/v<version>`).
  Ce contrôle n’est pas dans `validate_project.ps1` ni la CI, où les commits
  de développement n’ont pas de tag.

`validate` enregistre dans `project-validation.coverage.json` les empreintes des
reçus d’entrée et de sortie de la compilation et les résultats des commandes
de construction vérifiés avant et après les tests. Avant le premier appel au
signataire, `qualify` et `apk-sign` contrôlent cette association, le commit,
l’arbre, la version et le mode de construction. Ils recalculent les résultats
et empreintes des preuves locales puis vérifient les fichiers non signés et
les mappings R8 de toute la campagne, y compris les trois ABI en mode APK.
Le signataire reçoit l’empreinte attendue inscrite à la compilation. Les
anciennes preuves sans association de compilation restent lisibles lors de la
vérification finale. Une nouvelle signature exige une validation avec cette
association.

La finalisation relie les entrées de construction au commit, à l’arbre et à
la version courants, puis rapproche les empreintes des sorties, de la
signature, de la qualification, de la comparaison avec l’APK retesté et de
l’association de sources avec les fichiers réels. Le SHA-256 du reçu final
est calculé depuis l’AAB présent. Un reçu d’une autre campagne ne suffit pas
à donner une identité à ce binaire.

Le périmètre AAB impose les sept fichiers attendus et un `SHA256SUMS` complet,
sans doublon ni entrée inconnue. Un inventaire vide ou interrompu est refusé,
même si le sous-processus d’export de sources avait réussi. Un marqueur de fin
d’export, écrit après vérification complète, relie aussi l’inventaire et tous
les hashes. Le schéma du qualificateur conservé a été contrôlé sans exécution :
deux artefacts `aab` et `universal-apk`, avec ces sept noms de fichiers.

## APK GitHub par ABI

Le même outil produit les trois APK joints aux GitHub Releases par les étapes
`apk-build`, `validate`, `apk-sign`, `apk-export` puis `apk-finalize`
(commandes dans [DEVELOPMENT.md](DEVELOPMENT.md#construire-les-apk)). Elles
gardent le commit épinglé, la source propre, le nom de campagne neuf, les
reçus exclusifs, la validation locale recalculée et le tag public de l’AAB.
`apk-build` compile `android-arm64`, `android-arm` et `android-x64` une à une,
retire avant chaque compilation la sortie Flutter précédente et garde l’APK
non signé et le mapping de chaque ABI dans le rapport privé.

`apk-sign` délègue la signature au signataire du kit (`--kind apk`) et exige
son reçu, puis vérifie sans lui : `apksigner verify --verbose --print-certs`
des Build Tools 36.0.0 (vérification v2 et v3, un seul signataire, certificat
égal à l’empreinte que publient `docs/APK.md` et `docs/APK.fr.md` du commit),
`zipalign -c -P 16 4`, `aapt2 dump badging` (paquet `com.fuzevpn`, version de
`pubspec.yaml`, code natif de la seule ABI, sans `alt-native-code`,
`application-debuggable` ni `testOnly`), les bibliothèques natives
(`APK_NATIVE_LIBRARIES` : exactement `libapp.so`, `libc++_shared.so`,
`libflutter.so`, `libfuzevpn_openvpn.so` et `libwg-go.so` sous `lib/<abi>/`,
aucune autre ABI ni aucun `.so` ailleurs, donc ni `libwg.so` ni
`libwg-quick.so`) et chaque entrée de l’APK non signé, octet pour octet ; la
signature ne peut ajouter que des fichiers de signature `META-INF`.
`apk-build` contrôle déjà ces bibliothèques sur l’APK non signé. `apk-export`
produit l’archive de sources liée au commit et `SHA256SUMS.txt` (lignes LF,
lisibles par `sha256sum -c`), puis un marqueur de fin d’export.

Le signataire du kit doit accepter `--kind apk`, `--input`, `--output`,
`--expected-sha256` et `--report`, n’écrire dans le répertoire de livraison
que le fichier `--output` (signature v4 désactivée, par exemple
`apksigner sign --v4-signing-enabled false`, donc aucun `.idsig` ni autre
fichier annexe), et écrire dans le rapport
`<APK signé>.signature.json` avec `kind` (`apk`), `status` (`PASS`),
`signature_verified` et `payload_unchanged` (`true`), `input`, `output`,
`unsigned_sha256`, `signed_sha256`, `bytes` et `certificate_sha256`. Un reçu
absent ou différent arrête `apk-sign` avant toute qualification. Juste après
chaque signature, `apk-sign` exige que la livraison ne contienne que les APK
déjà signés et nomme tout autre fichier ; `apk-export` refait ce contrôle
avant son premier reçu. Un fichier laissé par le signataire arrête donc la
campagne avant la qualification et l’inventaire exclusif : corriger le
signataire, puis reprendre avec un nouveau nom de campagne. Ce contrat n’a pas
été vérifié sur le kit réel ; un essai sur un kit de test précède la prochaine
livraison APK.

`apk-finalize` exige exactement les trois APK, l’archive de sources et
l’inventaire, et relie entrées de construction (mode `apk`, trois ABI), APK
non signés et mappings R8 conservés, reçus de signature, qualification
(bibliothèques natives comprises), association de sources et marqueur aux
octets présents. Le reçu `release-validation.json` (`kind`
`github-apk`) reste local : l’outil ne crée pas de release GitHub et
n’exécute pas les APK sur un appareil.

L’aide de l’outil décrit les paramètres. Exécuter une étape de construction
ou de signature n’est pas requis pour relire ces corrections. Le cycle réel
de livraison de cette nouvelle version de l’outil n’a pas été exécuté dans
la correction ; les tests utilisent uniquement des fichiers synthétiques et
des processus simulés.

## Vérification des gardes sans action de livraison

```powershell
python -m unittest discover -s tools/tests -p test_release_evidence.py
python -O -m unittest discover -s tools/tests -p test_release_evidence.py
```

Les tests couvrent les écarts de commit, dépôt, état de travail et version,
le refus de finaliser un reçu en échec, l’absence d’action à l’import,
l’absence d’assertion de garde, le refus d’écraser un journal ou campagne,
un payload différent, le refus de résultats JUnit anciens ou de polices
manquants malgré un ancien PASS, la couverture du runner complet, ainsi que
la copie de preuve exacte, son reçu, les chemins privés et jonctions Windows
refusés et le nettoyage limité à la nouvelle copie en échec.
Ils couvrent aussi la substitution de commit, de binaire ou d’archive dans les
reçus, les inventaires vides/partiels/dupliqués et l’absence de marqueur de fin
d’export. Le calcul des empreintes par blocs ne dépend pas de l’API
`hashlib.file_digest` apparue après Python 3.10. Pour le tag public, avec
`git` simulé : tag absent, tag sur un autre commit (léger ou annoté), tag
annoté déréférencé vers le commit épinglé, tag léger sur ce commit, origine
non HTTPS, dépôt autre que celui que lie l’application (lu dans sa source
réelle), listing inattendu (tag leurre, SHA court ou non hexadécimal, ligne
dupliquée, séparateur espace), échec ou délai dépassé de la lecture
anonyme ; la commande reste un seul `ls-remote` sans identifiants, isolé de
la configuration et des variables `GIT_*` de l’opérateur, et un délai
dépassé arrête tout l’arbre de processus `git`.
Dans un vrai dépôt temporaire, ils montrent que `git status --porcelain` reste
vide pour une modification sous `skip-worktree` ou `assume-unchanged`, un
fichier ignoré dans `assets/` ou `lib/` et un fichier non suivi masqué par
`status.showUntrackedFiles=no`, et que la garde refuse chacun d’eux tout en
acceptant les sorties de compilation. Dans `.gradle/`, que `git status` ne
détaille pas, un `gradle.properties`, un `init.gradle(.kts)` et, dans
`init.d/`, un script modifié, un script absent du commit, la copie d’un
fichier qui n’est pas un script Gradle ou un dossier sont refusés avant
`build`, `apk-build` et `validate` ; les caches, la distribution Gradle et la
copie exacte d’un script Gradle du commit restent admis. Les options JVM et Gradle de l’opérateur ne sont pas transmises et
`pub get` impose le verrou. Une sortie de compilation antérieure
(`build/`, `android/app/.cxx/`, `.dart_tool/flutter_build/`) arrête `build` et
`apk-build` avant toute commande. Pour le mode APK, avec des APK
synthétiques et des commandes simulées : une compilation par ABI sans réemploi
de la sortie précédente, un second signataire, un autre certificat, une
signature v3 absente, un reçu d’une autre entrée ou d’un AAB, une autre
version, plusieurs ABI, un APK debuggable ou `testOnly`, une bibliothèque
native manquante, en trop (`libwg.so`, `libwg-quick.so`, non revue), d’une
autre ABI ou hors de `lib/`, un payload modifié ou une entrée ajoutée, un APK
remplacé malgré un inventaire régénéré, un mapping R8 remplacé, un fichier
inattendu, un marqueur absent et des entrées d’une campagne AAB sont refusés.
Un signataire simulé qui laisse un `.idsig` dans la livraison arrête
`apk-sign` juste après sa signature, sans qualification ni inventaire, et un
fichier étranger arrête `apk-export` avant tout reçu.

Le contrôleur historique [check_validation.py](https://github.com/FuzeVPN/android-app/blob/main/tools/check_validation.py)
vérifie la structure, les liens et les empreintes publiques. Il exige qu’une
preuve lie par SHA-256 chaque artefact qu’elle cite. Une preuve dynamique
doit compter au moins un test exécuté. Si `test_counts.skipped` est positif,
l’objet `skipped_tests` associe le nom de chaque test ignoré à son motif.
Un verdict validé exige pour chaque artefact une preuve avec au moins un
succès ou une inspection statique. Les preuves et artefacts 74016 antérieurs
à cette règle restent exemptés nommément, chaque preuve par son empreinte.
Son `PASS`
ne certifie pas la vérité d’un texte ou l’état d’un service distant. Une
qualification binaire locale n’atteste ni les tests de code omis par une
option de runner, ni ARM natif, ARM32 dynamique, pages 16 Kio dynamiques,
Google, achats ou production.
