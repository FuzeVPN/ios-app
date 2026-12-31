# Architecture et comportement

Qualification Android du 14 octobre 2026 — [Q008](VALIDATION.md#q008), [Q009](VALIDATION.md#q009), [Q010](VALIDATION.md#q010), [Q011](VALIDATION.md#q011), [Q014](VALIDATION.md#q014), [Q017](VALIDATION.md#q017), [Q018](VALIDATION.md#q018), [Q025](VALIDATION.md#q025), [Q026](VALIDATION.md#q026), [Q027](VALIDATION.md#q027), [Q028](VALIDATION.md#q028), [Q029](VALIDATION.md#q029), [Q032](VALIDATION.md#q032).


Ce guide décrit le code Flutter repris du client Android et des parcours propres
à chaque plateforme. Certaines différences iOS sont signalées dans le corps du texte.
Les réponses attendues de l’API décrivent le contrat du client. L’état d’un
service et le comportement sur appareil se vérifient séparément.

- **iOS** — [Guide de compilation](IOS.md), [moteurs et stockage](IOS.md#moteurs-et-stockage),
  [versions Go](../tools/dependency-pins.json) et [OpenVPN](../tools/openvpn-pins.json).
- **Android** — [Préparation du poste](DEVELOPMENT.md) et
  [dépendances natives](NATIVE_DEPENDENCIES.md) dans le contexte du
  [projet Android](https://github.com/FuzeVPN/android-app).

## Répartition du code

| Partie | Responsabilité | Sources |
| --- | --- | --- |
| Flutter | Interface, compte, appels API et coordination des opérations | `lib/app.dart`, `lib/app_controller*.dart`, `lib/features/` |
| Contrat réseau | Requêtes, validation des réponses, erreurs structurées et diagnostics | `lib/core/` |
| Localisation | Registre des langues, packs de traduction et catalogues générés | `lib/l10n/` |
| Bridge Android | Opérations typées, stockage chiffré, autorisation VPN et cycle des tunnels | `lib/native_vpn_bridge.dart`, `android/app/src/main/kotlin/com/fuzevpn/android/` |
| Moteurs natifs | WireGuard Android, AmneziaWG 3.1 et Xray-core (mode furtif) dans `libwg-go` (voir [NATIVE_DEPENDENCIES.md](NATIVE_DEPENDENCIES.md#moteur-furtif-xray-core)), et OpenVPN 3 Core/OpenSSL via JNI | `android/third_party/wireguard-android/`, `android/app/src/main/cpp/` |

L'application porte l'identifiant `com.fuzevpn` et requiert Android 8
ou ultérieur. Le namespace Kotlin `com.fuzevpn.android` reste celui des classes
et des symboles JNI ; les composants du manifeste sont entièrement qualifiés.
Elle utilise l'origine `https://api.fuzevpn.com/`. La variable
de compilation `FUZEVPN_API_BASE_URL` n'est lue qu'en debug ; release et profile
utilisent toujours l'origine de production. Le renouvellement natif du
certificat OpenVPN suit la même règle : Gradle lit cette variable dans
`dart-defines` pour le seul type de build debug (`BuildConfig.DEBUG_API_BASE_URL`),
et le natif ne l'accepte qu'en HTTPS, le trafic en clair étant interdit par le
manifeste.

`MainActivity`, l'activité Flutter, est exportée pour le lanceur : toute app
peut la démarrer. Le lanceur, la tuile, la notification et les autres apps la
trouvent à la racine d'une tâche à elle (`singleTask`, affinité vide qu'aucune
autre app ne peut revendiquer) et, si elle existe déjà, lui remettent leur
intention par `onNewIntent`. Elle remplace l'intention reçue par celle du
lanceur, au démarrage comme dans `onNewIntent` : Flutter et ses plugins n'en
lisent ni extras ni données, et moteur, point d'entrée, route et options du
moteur sont fixes. L'app n'a aucun lien profond. Les options que `flutter run`
passe par extras (`--route`, `--start-paused`, `--dart-flags`…) sont donc sans
effet. Seule une instance à la racine de sa tâche et démarrée sans demande de
résultat exécute Dart et reçoit les ponts natifs (VPN, facturation, connexion
Google, Turnstile). Android garde un démarrage pour un résultat dans la tâche
de l'appelant : cette copie se ferme aussitôt sans exécuter Dart, même si
l'appelant s'est fermé et l'a laissée à la racine. Une instance qui en remplace
une autre encore vivante (tâche vidée par une autre app) reprend les ponts ; les
demandes que l'ancienne attendait (autorisation VPN, permission de
notification, export de diagnostic) échouent au lieu de rester ouvertes. Toute
réouverture de la tâche, depuis l'icône, la tuile, la notification ou une autre
app, ferme ce qui était ouvert au-dessus de `MainActivity` (autorisation
Android, achat Play, sélecteur de fichier) : l'opération est annulée.

## Interface et choix d'emplacement

La charte reprend celle du site officiel : ivoire `#F3EFE6`, surfaces
`#FAF8F3`, encre `#101820`, panneau réseau `#17242C` et signal doré `#F4C95D`.
Archivo compose les titres et le texte ; IBM Plex Mono les valeurs et petits
libellés. Noto Sans Arabic est embarquée en police de repli pour les textes
arabes, persans et ourdous. Les ressources sont embarquées. `lib/app_theme.dart` définit les
thèmes clair et sombre et `lib/widgets/fuze_design.dart` leurs panneaux,
entêtes et états vides. Les boutons dorés portent un texte encre ; les liens,
contrôles de sélection et champs actifs utilisent une couleur contrastée.

La connexion associe l'état réel du tunnel, un motif réseau décoratif, l'action
VPN et la destination. Sur un écran court, les espacements et le motif se
réduisent pour garder l'action visible ; avec des caractères agrandis, les
textes restent complets et le contenu défile. La navigation passe d'une barre
inférieure à une barre latérale à partir de 720 points. Authentification,
inscription, restauration, fin de session et diagnostics suivent cette même
charte. Les compositions et flèches tiennent compte du sens de lecture ; le
logotype latin conserve son sens d'origine.

Les trois onglets présentent la connexion, les emplacements et le compte.
L'écran de connexion affiche l'état natif, l'emplacement actif, la durée et
les compteurs reçus/envoyés. WireGuard et AmneziaWG ajoutent l’âge de la
dernière poignée de main.
Ces mesures proviennent du moteur local et ne créent pas d'historique serveur
de navigation ou de trafic.

Les emplacements suivent la hiérarchie pays → villes → serveurs. La zone
principale d'une carte de pays ou de ville propose une sélection automatique ;
la zone avec chevron ouvre le niveau suivant sans lancer de connexion. Le choix
automatique prend le serveur actif compatible du groupe, sinon le serveur
sélectionné compatible, sinon le premier nom dans l'ordre naturel. Il ne
prétend pas mesurer le serveur le plus rapide.

Choisir un autre emplacement ouvre une confirmation indiquant le serveur exact.
Le pays, la ville et le serveur suivent le protocole choisi pour la prochaine
connexion. Automatique essaie normalement WireGuard en premier. Sur iOS, après
un repli réussi, il saute les protocoles directs reconnus bloqués pour le
même appareil, le même réseau et le même lieu, pendant 24 h au maximum.
Le bandeau indique le protocole du tunnel en cours.
À la confirmation, l'app vérifie à nouveau la compatibilité avant de quitter
le sélecteur. Si Furtif est imposé, elle vérifie aussi sa disponibilité pour
la destination avant l'arrêt du tunnel, le retrait de profils et l'inscription.
Une destination encore compatible ouvre Connexion, où l'app attend l'arrêt du
tunnel existant, sélectionne la destination et lance la connexion.
Annuler ne change rien. Une opération concurrente, un arrêt non confirmé ou un
changement de session empêche la suite du démarrage. Le contrôle correspondant est
`changeLocationAndConnect()` dans `lib/app_controller_location_change.dart`.

La recherche locale et les clés de ville utilisent la même décomposition
canonique Unicode (NFD) avant de neutraliser la casse, les accents latins et
grecs et les séparateurs. Les marques distinctives des autres écritures sont
conservées, notamment le tréma de ё et le voisement de ば.
Les libellés restent ceux du catalogue.
La recherche compare ville, nom de serveur, code pays et noms de pays des
soixante-dix langues embarquées. Recherche et favoris affichent directement
les serveurs. Quitter ces modes rétablit la navigation hiérarchique. Les
serveurs incompatibles avec le protocole choisi ne sont pas sélectionnables.

Le filtre « P2P », à côté de « Favoris », garde la navigation pays, ville,
serveur, limitée aux serveurs dont `p2p_allowed` vaut `true`. Un badge doré
« P2P » suit le nom :
- d'un serveur qui autorise le P2P ;
- d'un pays ou d'une ville dont le serveur qu'ils sélectionnent (le serveur
  choisi quand il s'y trouve, sinon le choix automatique) l'autorise.

Dans le filtre « P2P », chaque ligne porte donc le badge. Revenir depuis ses pays
réaffiche tous les emplacements.

Les favoris sont des identifiants d'emplacement stockés dans une préférence
Android chiffrée, locale au téléphone et indépendante du compte, avec une limite
de 500. Ils survivent à la déconnexion et à l'absence temporaire d'un serveur
du catalogue. Chaque étoile exécute uniquement l'action affichée. Un second
appui avant son actualisation ne peut donc pas inverser le premier.
Les écritures sont ordonnées et un échec rétablit les étoiles dans leur
dernier état sauvegardé. Les autres préférences d'interface prennent effet
dans la session même si leur enregistrement échoue, avec un message explicite.

Le catalogue utilise `GET /v1/locations`, sans requête de disponibilité par
serveur. Un refus `409 server_full` ou `503 capacity_unavailable` retire
localement la destination et provoque une seule actualisation du catalogue.
L'erreur initiale reste visible si cette actualisation échoue. Une actualisation
ultérieure réussie peut réadmettre la destination. Le client ne choisit pas
automatiquement un autre serveur pour relancer la connexion.

Sur iOS, avant la première inscription WireGuard, l'app conserve l'emplacement
dans le stockage chiffré du compte avec l'empreinte de la clé publique. Si
l'écriture échoue, elle n'envoie rien. Si la réponse de l'API se perd, la
préparation et la connexion gardent cet emplacement, même hors catalogue ou
au quota. Un autre choix explicite peut le remplacer. Une annulation ou un
refus avant le marquage de ce choix laisse la première inscription prioritaire,
y compris pour les préparations déclenchées par une actualisation ou une
reprise de l'application. La nouvelle inscription
avec la même clé donne l'identifiant de l'appareil, sans le déduire du nom ni
de l'ordre des appareils. L'enregistrement de cet identifiant et l'effacement
du lieu en attente sont atomiques. Un changement de clé invalide aussi ce lieu.

Hors de cette première inscription, si l'emplacement choisi quitte le catalogue,
l'app sélectionne celui où cet appareil a un profil actif ou, à défaut, le premier
de la liste. En sélectionner un autre d'office déplacerait l'appareil à la
connexion suivante. L'emplacement de l'appareil reste donc sélectionné même s'il
est absent du catalogue, ou si le catalogue est vide : l'API y accepte encore
ses profils, mais pas de nouvel appareil. L'app en garde alors la dernière ligne
lue au catalogue et laisse l'API répondre pour chaque protocole. Sans cette
ligne, après un lancement par exemple, il ne propose que les protocoles de ces
profils. La page Connexion indique qu'il est indisponible tant que le VPN est
arrêté. Le choix d'un autre emplacement ou le retrait de l'appareil y met fin.
D'ici là, le catalogue est relu à l'arrêt du VPN et à chaque retour dans l'app.
Il en va de même si l'emplacement quitte le catalogue pendant une connexion, ou
s'il en est retiré par un refus de capacité.

La connexion ordinaire peut elle aussi déplacer l'appareil vers un lieu
mémorisé. Elle revalide les protocoles de la destination après la lecture du
catalogue, avant les retraits, à l'envoi des mutations et avant le démarrage.
Le retrait explicite d'un protocole arrête la tentative. L'absence de la ligne
du lieu actuel permet toujours de réutiliser les profils de l'appareil.

Retrouver l'emplacement de l'appareil suppose de connaître la liste des
appareils. Si sa lecture échoue au lancement, elle est refaite une fois, sans
message. Si elle échoue encore, un autre emplacement peut être sélectionné. La
connexion relit alors la liste avant tout retrait ou toute inscription, et n'y
déplace pas l'appareil : sauf si l'emplacement sélectionné est le dernier choisi
par l'utilisateur, la sélection revient à celui où l'appareil est enregistré.
L'app s'y connecte aussitôt s'il est de nouveau proposé. Sinon, l'essai
s'arrête, la page Connexion indique que l'emplacement est indisponible, et
l'appui suivant tente quand même de s'y connecter.

Tant qu'aucun emplacement n'est connu, l'appui sur « Se connecter » relit
d'abord le catalogue, puis connecte. Cette attente s'affiche et peut être
annulée comme une connexion. Au démarrage, une fois le compte restauré, la page
d'ouverture attend le catalogue au plus deux secondes. Une réponse plus tardive
complète l'accueil déjà affiché.

Les drapeaux, polices et noms de pays sont embarqués. Un pays inconnu utilise un
globe ; son libellé reste accessible. Le compte donne accès aux appareils, à
l'apparence, à la langue, à la protection Android, aux diagnostics, à l'adresse
du support et aux informations. Le panneau des appareils conserve son état
ouvert pendant le défilement grâce au stockage de page. L'application et les surfaces Android suivent la même préférence
de langue ; voir [la procédure de localisation](DEVELOPMENT.md#localisation).

### Demande d'avis Google Play

L'app demande l'avis de l'utilisateur avec la fenêtre officielle de Google Play
(In-App Review API, `com.google.android.play:review`). Play seul décide de
l'afficher et ne dit jamais ce que l'utilisateur a fait. Les règles sont dans
`ReviewPromptState` (`lib/core/review_prompt.dart`) :
- **Première demande** : après une déconnexion demandée par l'utilisateur
  depuis un tunnel connecté, une fois cinq connexions réussies.
- **Deuxième demande** : quatre semaines après la première, au même moment.
- **Dernière demande** : trois mois (90 jours) après la deuxième.

**Ce qui compte comme connexion réussie :** chaque passage à « Connecté » vu
par l'app. Une reprise de la même connexion (OpenVPN, WireGuard, reprise
système) ne compte pas.

**Ce qui ne déclenche rien :**
- une annulation pendant la connexion ;
- un arrêt en erreur ;
- un arrêt fait depuis la tuile.

**Quand l'arrêt passe par les réglages VPN d'Android** (Android 8 et 9, VPN
permanent), la demande attend le retour dans l'app, et seulement si le tunnel y
a bien été arrêté. Quand ces réglages ne s'ouvrent pas (appareil qui n'en a
pas), l'arrêt se fait dans l'app et la demande suit la règle d'un arrêt dans
l'app : rien n'attend un retour des réglages.

**Une demande ne compte que si Play a lancé son flux.** L'état (connexions,
demandes, date de la dernière en UTC) est une préférence opaque du stockage
natif chiffré (`fuzevpn.preference.review.prompt`), indépendante du compte. Un
enregistrement illisible ne fait plus jamais demander. Une horloge reculée fait
attendre la demande suivante. Rien de tout cela n'apparaît à l'écran et ne
touche au VPN.

## Compte invité et connexion depuis Réglages

L’identité invitée porte les droits et appareils sans email ni mot de passe.
**Créer mon compte** transforme cette même identité ; le client conserve la
session initiatrice, les clés et le tunnel lors d’un claim confirmé.
La fenêtre **Se connecter** des Réglages, ajoutée dans **0.2.4+74010**, propose
email/mot de passe et Google pour un compte existant. Elle vérifie la session
cible avant son adoption. Fermeture, annulation et échec préservent l’invité ;
une connexion réussie remplace le compte sans fusion ni transfert d’abonnement.
Sur iOS, consulter les parcours de [connexion](IOS.md#google-et-turnstile),
de [restauration](APP_STORE.md#récupération-dun-invité) et de
[suppression du compte invité](ACCOUNT_DELETION.md#compte-invité).
Les références [compte invité](GUEST_ACCOUNTS.md) et
[connexion Google](GOOGLE_AUTH.md) détaillent le parcours Android.

Gestionnaire de mots de passe (audit du 9/12/2026, B9) : les formulaires de
connexion, d’inscription et de **Créer mon compte** ne proposent leurs
identifiants à l’enregistrement d’Android qu’une fois acceptés par le serveur,
formulaire encore affiché : une connexion séparée ferme d’abord la session
invitée, ce qui recrée toute l’application avant la fin de la connexion. Un
formulaire qui disparaît autrement (fermeture, Retour, « Plus tard », refus,
compte à rejoindre, saisie jamais envoyée) abandonne son contexte de
remplissage sans rien proposer. **Créer mon compte** garde son formulaire tant
que la demande n’a pas de réponse, même si une autre actualisation affiche
déjà le compte créé, et un message affiché au-dessus ne le recrée pas. Hors de
portée : Android valide aussi de lui-même la session de remplissage quand
l’activité se termine.

## Contrats API appliqués

Le client valide les types, identifiants, états et statuts HTTP attendus. Un
état d'abonnement, une méthode de connexion ou un fournisseur d'identité inconnu
est accepté : `has_access` et `can_use_vpn` décident seuls des droits. Les
routes d'appareil, d'activation et de migration exigent une réponse
`Cache-Control: no-store`. Une réponse incompatible produit
`invalid_api_response` ; le client n'invente aucun endpoint, port ou profil de
secours. Les identifiants incorporés aux chemins sont encodés.

La suppression de compte et les demandes de courriel de réinitialisation
ou de liaison Google sont acceptées dès les en-têtes attendus. Le corps
facultatif est ignoré. Une réponse métier `2xx` avec données requises doit
tenir dans 1 Mio et utiliser UTF-8, sous peine d’erreur de protocole.
Dans une enveloppe d’erreur, les octets UTF-8 invalides sont remplacés
avant la lecture du JSON. Si la décompression échoue ou si le corps dépasse 1 Mio, une fois
décompressé compris (la lecture s'arrête alors au plafond et le corps est
ignoré), le statut HTTP et `Retry-After` sont conservés, de sorte qu'un `5xx`
reste une indisponibilité temporaire. Il en va de même, dès lors que les
en-têtes sont arrivés avant l'échéance, pour un corps tronqué, un découpage
`chunked` invalide, une connexion fermée ou un corps encore incomplet à
l'échéance : la réponse garde son statut avec un corps vide, sans prolonger
l'échéance, et aucune enveloppe partielle n'est interprétée. Un corps `2xx` obligatoire
interrompu reste une erreur réseau. Derrière un proxy
d'environnement, la réponse `CONNECT` est lue comme par le SDK (fins de ligne
CRLF ou LF seul, obs-fold, réponse fragmentée en plusieurs lectures), dans la
limite de 16 Kio d'en-têtes au total, réponses intermédiaires comprises, et de
quatre réponses intermédiaires.

| Opération | Réponse attendue / traitement |
| --- | --- |
| Connexion et inscription | `POST /v1/auth/login` et `/v1/auth/register` : `201` |
| Déconnexion et renvoi de vérification | `POST /v1/auth/logout` et `/v1/auth/email/resend` : `204` |
| Confirmation d'e-mail | `POST /v1/auth/email/verify` : `200` avec `email_verified: true` |
| Réinitialisation de mot de passe | `/v1/auth/password/reset/request` : `202` ; `/confirm` : `204` |
| Suppression du compte | Pour un inscrit, `POST /v1/account/delete` avec le mot de passe renvoie `202`. Pour un invité, `POST /v1/me/deletion-requests` est disponible depuis l’API 073. Le client accepte `202` (demande enregistrée) et, par compatibilité, `204` (suppression terminée). Voir [Suppression de compte](ACCOUNT_DELETION.md#requêtes-et-réponses). |
| Profil du compte | `GET` et `PUT /v1/me` : `200`. L'absence de `email_verified` signifie inconnu, pas faux. |
| Catalogue | `GET /v1/locations` : `200`. `supported_protocols` détermine les protocoles proposés. `supported_ip_families` n'est qu'un indice : IPv6 n'est proposé que si la valeur est une liste qui contient à la fois `ipv4` et `ipv6` (comparaison exacte, casse comprise), quel que soit l'ordre ; ses autres éléments (doublons, familles inconnues ou futures, autre casse, valeurs non textuelles) sont ignorés. Une liste à laquelle manque l'une de ces deux valeurs, ou une forme inattendue (champ absent, texte, objet), laisse l'emplacement en IPv4. Aucune de ces formes n'invalide le catalogue ni la liste des appareils. Une ligne dont `display_name` est un texte que le natif refuserait (vide ou blanc, plus de 96 unités UTF-16, caractère de contrôle ISO) n'est pas proposée ; les autres lignes restent disponibles. Un `display_name` absent ou non textuel et des identifiants dupliqués refusent toujours tout le catalogue. `p2p_allowed` (choix du propriétaire du nœud) n'autorise le P2P que s'il vaut exactement `true` ; absent ou d'une autre forme, il vaut `false` sans invalider la ligne. |
| Activation WireGuard | `POST /v1/devices` : `201`. Envoie nom, clé publique locale et `location_id`, puis importe l'activation dans le composant natif. |
| AmneziaWG direct | Création par `POST /v1/devices`, rattachement, lecture ou retrait par `POST`, `GET` ou `DELETE /v1/devices/{id}/profiles/amneziawg`. Voir [AmneziaWG direct](#amneziawg-direct). |
| Offre du mode furtif | `GET /v1/me/stealth` : `200`, `no-store`. `{"available": false}` seul, ou `available: true` avec `location_ids`, `transports` et `engine` (`name` `xray-core`, `min_version`). Un `404` vaut API antérieure au mode. Voir « Mode furtif et protocole Automatique ». |
| Accès furtifs de l'appareil | `POST /v1/devices/{id}/stealth` : `200`, `no-store`. Envoie `transports` (`vless-reality-raw`, `vless-reality-xhttp`) et `engine_version` ; le `device_id` de la réponse doit être celui demandé. Le corps brut est remis au natif, qui le vérifie de nouveau et le garde chiffré. |
| Liste et suppression d'appareils | `GET /v1/devices` : `200` ; `DELETE /v1/devices/{id}` : `204` |
| Métadonnées des profils | `GET /v1/devices/{id}/profiles` : `200`, sans activation ni secrets |
| Création / renouvellement OpenVPN | `POST /v1/devices/{id}/profiles/openvpn` et `/renew` : `201`, avec `csr_pem` |
| Révocation OpenVPN ciblée | `DELETE /v1/devices/{id}/profiles/openvpn` : `204` |
| Migration OpenVPN | `POST /v1/devices/{id}/location-migrations` : `200` ou `202` ; suivi `GET .../{migration_id}` : `200` |

Une demande double pile ajoute `ip_families: ["ipv4", "ipv6"]` aux activations
qui le permettent, quand le catalogue annonce IPv6 à l'emplacement. Sinon, les
activations WireGuard et OpenVPN omettent ce champ : l'API garde les familles
de l'appareil. `["ipv4"]` lui retire son IPv6, pour tous ses profils. Pour
WireGuard, le client ne l'envoie qu'une fois, après un refus
`503 ipv6_unavailable`, quand l'utilisateur se connecte à un emplacement dont
l'IPv6 est en panne ; la préparation en arrière-plan ne l'envoie jamais.
AmneziaWG nomme toujours les familles : l'API refuse elle-même de retirer
l'IPv6 d'un tel profil. Quand sa connexion inscrit d'abord la clé WireGuard et
que l'emplacement refuse l'IPv6, elle ne le redemande pas pour AmneziaWG. Dans
tous les modes, l'app annonce ce repli si le tunnel obtenu n'a que l'IPv4. Le
modèle valide la cohérence des adresses et familles
retournées ; aucune route IPv6 n'est déduite d'une donnée manquante. Familles,
adresses et routes d'une activation sont lues comme des ensembles, dans
l'ordre choisi par le serveur : IPv4 obligatoire, IPv6 facultatif, aucun
doublon ni valeur inconnue, chaque adresse rattachée à sa famille. Le natif
reçoit toujours la forme canonique (IPv4 puis IPv6). Les
adresses IPv4 reçues (DNS, endpoint OpenVPN, adresses de tunnel) suivent la
forme décimale stricte du natif : quatre octets de 0 à 255 en chiffres ASCII,
sans signe, espace ni zéro initial.

Un appareil logique peut porter les profils WireGuard, AmneziaWG et OpenVPN
au même emplacement. La liste accepte aussi un appareil navigateur avec `location: null`
et un profil `browser_proxy` : il reste gérable, mais n'est pas un protocole VPN
sélectionnable. Un refus `device_limit` doit conduire à la gestion des appareils,
pas à une création supplémentaire ; un invité, qui n'y voit que le sien, est
conduit à la création de son compte (voir [Appareils d’un
invité](GUEST_ACCOUNTS.md#appareils-dun-invité)). Le libellé textuel d'emplacement d'un
appareil existant, quelle que soit sa longueur, est ramené à une forme acceptée
par le natif (contrôles remplacés, 96 unités au plus, identifiant de
l'emplacement s'il est vide ou blanc) sans écarter l'appareil. Un nom d'appareil
absent ou vide reste vide dans le modèle ; l'interface affiche alors un libellé
traduit. L'app iOS inscrit son appareil sous le nom « FuzeVPN — iPhone » ou
« FuzeVPN — iPad ». Plusieurs appareils peuvent porter le même nom : la liste et
la confirmation d'un retrait montrent aussi leur emplacement et leur date d'ajout.

### AmneziaWG direct

AmneziaWG est disponible en sélection manuelle et en deuxième étape du
mode Automatique. Pour le proposer, le client vérifie dans
`GET /v1/locations` que `supported_protocols` contient `amneziawg` et que
`protocol_capabilities.amneziawg` annonce la version `3.1` et IPv4.
Le client lit la disponibilité d’IPv6 dans
`protocol_capabilities.amneziawg.supported_ip_families`. Si le réseau bloque
UDP 51821, le choix manuel aboutit à un échec. Automatique continue en mode
furtif si l’appareil a les accès requis.

`lib/app_controller_amneziawg.dart` rattache le profil à l’appareil
existant, y compris pour un invité. Sans appareil connu, si l’emplacement
propose aussi WireGuard, l’app inscrit d’abord l’appareil avec sa clé
WireGuard, puis lui rattache AmneziaWG. Si la réponse d’une première
inscription s’est perdue, l’API reconnaît ainsi cette clé et aucun second
appareil n’est créé. À un emplacement sans WireGuard, l’appareil est créé
avec sa clé AmneziaWG. Dans l’autre sens,
`POST /v1/devices/{id}/profiles/wireguard`
permet d’ajouter WireGuard à ce même appareil. Le rattachement conserve la
place dans le quota. L’API lie un profil AmneziaWG à son nœud : le client
le retire lui-même quand l’appareil change d’emplacement (voir
[Déplacement et révocation](#déplacement-et-révocation)). L’interface ne
propose aucun retrait manuel.

Le client mémorise l’identifiant dès l’acceptation, y compris sur `202`.
Pendant `activating`, il relit le profil avec une attente bornée et annulable
(`Retry-After`, deux secondes par défaut). Sur `amneziawg_ipv6_profile_locked`,
il relit le profil existant et exige la double pile. Les erreurs temporaires
conservent l’identité. Le remplacement de la clé AmneziaWG révoquée exige
confirmation tant que l’app reste ouverte. Sans réponse, la clé est remplacée
au lancement suivant, sans confirmation : l’appareil n’a plus de profil
AmneziaWG avec elle, et l’app l’a marquée « retrait en cours » (voir
[Déplacement et révocation](#déplacement-et-révocation)). Sinon, Automatique
perdrait cette étape à chaque lancement.
Si l’appareil n’est plus dans la liste au moment de cette
confirmation, toute l’identité locale du compte est remplacée : sa clé
WireGuard serait refusée de la même façon. Lors du rattachement WireGuard,
ou de l’inscription qui remplace un appareil retiré, si l’API refuse la clé
WireGuard avec `409 device_identity_revoked`, le pont contrôle le compte,
l’appareil et la clé refusée. Il renouvelle uniquement la clé WireGuard et
le client réessaie une fois. La clé AmneziaWG reste disponible.

Quand un nouvel appareil remplace l’ancien, le pont efface la clé AmneziaWG
de l’ancien, sauf si c’est la clé que l’API vient d’accepter : l’app la
nomme en enregistrant l’appareil (`amnezia_public_key`).

Pour `ready`, `lib/core/amneziawg.dart` et le pont Android vérifient le schéma
JSON 1, la version réseau 3.1, l’adresse IPv4 du nœud, les paramètres, les
adresses et les routes. Le moteur utilise le service VPN partagé et protège
les sockets UDP avant l’activation du pair. `WireGuardController` valide la
connexion dès la poignée de main avec le pair prévu. La
[surveillance initiale](#mode-furtif-et-protocole-automatique) intervient
ensuite. La réponse de l’API ne conditionne pas l’état « connecté ».

La qualification sur un nœud réel reste à faire. Elle doit comparer l’IP
de sortie observée à une référence externe, tester séparément IPv4 et IPv6,
la résolution AAAA, la reprise après redémarrage, la protection lors des
changements de réseau et le blocage après révocation.

### Réseau IPv6 seul (NAT64) sur iOS

Les endpoints reçus de l'API restent des IPv4 littérales, et les contrôles
de l'app et de l'extension continuent de l'exiger. Sur un réseau IPv6 seul
avec NAT64 et DNS64, comme celui de l'App Review, ces adresses ne sont
joignables que par l'adresse IPv6 que le système synthétise. L'extension la
demande au résolveur système avec `getaddrinfo` (`AF_UNSPEC`, sans option,
comme `withReresolvedIP` de WireGuardKit ; `AI_ADDRCONFIG` compterait les
adresses du tunnel). Elle ne garde que l'IPv4 d'origine ou une IPv6 qui la
porte dans ses 32 derniers bits (préfixe NAT64 de /96, RFC 6052). Les formes
`::/80` (IPv4 compatible ou mappée), lien local et multidiffusion sont
refusées. Toute autre réponse laisse l'adresse précédente.

- WireGuard et AmneziaWG : le moteur Go (`ios/engine/nat64.go`) synthétise
  l'endpoint IPv4 au démarrage, puis de nouveau à chaque changement de
  rattachement (interface, disponibilité, prise en charge d'IPv4, passerelles)
  et au réveil si ce rattachement a changé pendant la veille, avant de relier
  ses sockets. Un réveil sur le même réseau ne relie rien d’emblée et envoie
  une sollicitation dans le tunnel. Si du trafic est parti et qu’aucun octet
  ni aucune poignée de main ne revient dans les 6 s qui suivent l’envoi,
  l’extension relie ses sockets comme après un changement de réseau et relance
  la reprise (journal « wireguard wake_unanswered »), sauf si une reprise est
  déjà en cours ; un changement qui ne touche que la prise en
  charge d'IPv6 ne relie rien non plus, ce qui préserve les connexions REALITY
  du Furtif. Une poignée de main partie sur les sockets fermées est perdue : si
  les clés datent de plus de 120 s, le moteur en lance une autre sur les
  nouvelles, au moins 200 ms après la première, car le serveur ignore deux
  demandes à moins de 20 ms d'écart. La sonde DNS du moteur AmneziaWG
  est bornée à 25 s après le démarrage. Le pair et l'autorisation d'envoi
  du moteur passent alors à la nouvelle adresse. Un endpoint IPv6 natif de
  WireGuard n'est jamais résolu de nouveau. `profile.go` accepte aussi pour
  AmneziaWG une IPv6 synthétisée sur le port 51821 dont l'IPv4 portée est
  globale.
- Furtif : le moteur synthétise l'entrée IPv4 à chaque connexion TCP vers
  Xray, qui suit donc le chemin courant. Xray ne connaît que l'IPv4 du profil.
- OpenVPN : voir [Profil et renouvellement OpenVPN](#profil-et-renouvellement-openvpn).

Les sockets du fournisseur n'entrent pas dans son tunnel. L'adresse
synthétisée n'a donc besoin d'aucune route d'exclusion : la route IPv6 par
défaut du tunnel ne crée pas de boucle. Le contrôle sur un iPhone relié au
partage Internet NAT64 de macOS reste à faire pour les quatre protocoles.

### Connexion interrompue par le passage en arrière-plan sur iOS

La connexion, sa préparation et l'arrêt demandent à iOS le délai
d'exécution en arrière-plan (`beginBackgroundTask`, sur le fil principal).
Les échanges avec l'API entre l'arrêt d'un tunnel et la connexion suivante
sont couverts de la même façon : Flutter annonce le début et la fin de ce
travail (`setAppRequest`). iOS limite ce délai (environ 30 s) : un
changement d'emplacement plus long peut encore être suspendu, puis reprend
au retour dans l'app.
À l'expiration de ce délai, la tâche est rendue proprement et iOS peut
suspendre l'app. L'extension, elle, poursuit la connexion. Trois mécanismes
évitent alors de couper un tunnel qui fonctionne :

- l'attente d'une réponse de l'extension relit le résultat une dernière fois
  après l'échéance : une réponse arrivée pendant la suspension compte ;
- si `connect` reste sans réponse dans le délai, l'app interroge l'extension
  (deux échantillons) avant d'arrêter quoi que ce soit. Elle adopte le tunnel
  si le rapport de l'extension prouve que le même moteur a terminé son
  `connect` : phase tunnel, moteur actif et aucune connexion en cours, ou
  reprise en cours (que l'extension n'arme qu'après un `connect` réussi), même
  si le pair n'est pas encore sain ou si OpenVPN se reconnecte. Une seule
  exception au même moteur : en Automatique, l'extension peut changer d'elle-même
  de protocole. Elle quitte un protocole figé ou muet (voir
  [IOS.md](IOS.md)) et reconstruit un tunnel Furtif en WireGuard direct quand ses
  entrées ont expiré. Elle annonce alors le moteur remplacé (`replacedOwner`) :
  le nouveau moteur prouve la tentative, et c'est lui qui est enregistré.
  L'observation habituelle publie ensuite Connecté, Vérification ou Reconnexion ;
- avant chaque `connect`, un marqueur chiffré « connexion en cours, non
  prouvée » (`fuzevpn.vpn.pending_tunnel` : compte, appareil, lieu, moteur)
  est enregistré. Il est effacé à la preuve, à tout arrêt (même expiré), à la
  fin du tunnel et avec les autres clés de session. Si l'app a été tuée
  entre-temps, le relancement qui trouve un fournisseur actif sans
  enregistrement prouvé l'adopte seulement avec ce marqueur, pour le compte
  et l'appareil toujours liés, et sur la même preuve de l'extension, à tout
  moment. Une adoption faite alors que le système est encore en connexion
  publie Vérification. Un rapport manquant fait attendre, sans échéance,
  comme pour un tunnel enregistré. Un `connect` encore en cours du même moteur
  fait attendre pendant 120 s à partir du début de la tentative (préparation
  20 s et `connect` 80 s), puis il est arrêté, comme l'aurait fait l'app
  d'origine. Pendant l'attente, l'app publie « connecting /
  tunnel_status_unknown » avec le lieu et le protocole du marqueur, sans
  enregistrement actif : Flutter propose l'arrêt, et cet arrêt efface le
  marqueur. Un arrêt expiré de cette tentative garde le lieu et n'est pas
  relancé à chaque observation : il attend l'arrêt suivant ou la fin du
  fournisseur, comme pour un tunnel prouvé. Un fournisseur en veille sans
  connexion en cours, un autre moteur (sauf l'exception ci-dessus) ou un moteur
  arrêté sont arrêtés comme avant. Pendant cette attente, les appels d'identité
  traitent la tentative comme un tunnel prouvé : arrêt préalable avant toute
  suppression d'une identité utilisée, `openvpn_identity_in_use` pour un nouveau CSR de la même
  identité OpenVPN, sauf celui d'un renouvellement, préparé à côté de
  l'identité en service (voir [IOS.md](IOS.md#moteurs-et-stockage)).
  `tunnel_stop_failed` est réservé à un fournisseur inconnu
  que l'app n'a pas pu arrêter. Une adoption OpenVPN au relancement retire le
  dernier profil WireGuard validé, comme le fait sa preuve ; le retrait de
  l'ancienne identité attend la preuve suivante. Une adoption WireGuard
  n'enregistre pas le profil adopté comme dernier profil validé : la prochaine
  connexion prouvée le fera.

Un tunnel peut aussi finir sans demande de l'app. iOS garde la cause de la
dernière fin (`fetchLastDisconnectError`) : aucune erreur pour un arrêt depuis
Réglages, le code de l'extension pour un échec.

- Un arrêt depuis Réglages pendant une connexion est une annulation. L'extension
  répond `connection_cancelled` à toute demande qu'elle abandonne en s'arrêtant,
  l'app publie « idle » puis termine l'appel par `session_operation_cancelled`.
  Flutter n'affiche alors aucun avis, à deux conditions : la partie native avait
  commencé la tentative, et l'état est revenu à « idle ». Sans ce début, le même
  code reste un refus affiché.
- Le VPN d'une autre app arrête la tentative de la même façon, mais iOS désactive
  aussi la configuration FuzeVPN. L'app la relit donc après tout échec d'une
  tentative commencée : désactivée, elle publie `tun_permission_revoked`, comme
  pour un tunnel déjà connecté.
- Si le tunnel a fini pendant que l'app était fermée, le relancement lit cette
  cause avant d'effacer l'enregistrement ou le marqueur, pour le compte et
  l'appareil toujours liés. Un échec est publié une fois. Un arrêt depuis
  Réglages laisse « idle », de même qu'une absence de réponse du système en
  0,5 s : rien ne distingue alors un échec d'un arrêt.

L'enregistrement de la configuration VPN (`saveToPreferences`) d'une
configuration nouvelle affiche l'alerte système « Ajouter des configurations
VPN ». Cette attente n'a pas d'échéance : seule une nouvelle commande
(connexion, déconnexion, préparation) ou la fin de la session l'annule. La
réactivation d'une configuration existante désactivée, par exemple après
l'activation d'un autre VPN, garde la borne précédente de 120 s.

### Déplacement et révocation

L’API refuse de déplacer un appareil qui porte un profil AmneziaWG
(`409 device_location_locked`) et n’a pas de migration pour ce profil. Si
le client détecte ce profil à un autre emplacement que la destination, il
le libère lui-même avant le déplacement, sans rien demander à l’utilisateur
(`_releaseAmneziaForMove`) : tunnel arrêté, `DELETE` du profil, clé
AmneziaWG locale effacée. Les autres profils sont préservés, et la
préparation qui suit rattache un profil AmneziaWG au nouveau nœud. Si ce
profil était le seul de l’appareil, l’API retire l’appareil avec lui : le
client remplace alors son identité locale et la connexion enregistre de
nouveau l’appareil à la destination. Si l’API refuse le retrait, rien n’est
déplacé et le profil reste en place. Un rattachement concurrent peut encore
faire échouer un déplacement par `device_location_locked` : le client ne
retire alors rien, et l’essai suivant libère le profil.

Avant d’envoyer un retrait AmneziaWG, l’app enregistre « retrait en cours »
dans le stockage chiffré (`storageWriteAmneziaRelease`). Elle fait de même
quand l’API refuse la clé (`device_identity_revoked`) d’un appareil qui n’a
pas de profil AmneziaWG, à la connexion comme pendant la préparation. Cette
marque disparaît avec la clé.
Si l’app est fermée entre les deux, la préparation ou
la connexion suivante lit la liste des appareils avant de présenter la clé :
le profil n’y est plus, la clé est effacée et une nouvelle est rattachée ;
il y est encore, la clé reste et la marque est retirée.

À l’arrêt du tunnel, Android détruit les sockets du réseau du VPN, et une
connexion ouverte dans l’instant qui suit part encore par lui : le `DELETE`
du profil peut mourir avant d’atteindre l’API. Ce retrait est idempotent :
sur un échec de transport (hors délai dépassé), une réponse illisible ou un
`502`, `503` ou `504` d’une passerelle, sans code de l’API, le client le
renvoie après 0,4 s puis 1,2 s. Un `404` à un renvoi signifie que le premier envoi avait
abouti et que sa réponse s’est perdue ; le déplacement continue. La lecture
du catalogue qui ouvre toute connexion est renvoyée de la même façon dans
les cinq secondes qui suivent un arrêt de tunnel demandé par l’application :
c’est la première requête d’un changement d’emplacement.

Pendant tout le travail de connexion de l’application (de l’appui à la fin
de l’essai), Flutter le signale au pont (`setAppRequest`) ; un changement
d’emplacement le signale avant d’arrêter son tunnel. Tant qu’aucun tunnel n’existe, la tuile affiche alors
« Opération VPN en cours… », inactive, au lieu de proposer le profil
enregistré que cette demande est en train de remplacer, et un clic ne
connecte rien. Le signal ne vit qu’en mémoire et tombe avec l’activité qui
l’a posé. iOS n’a pas de tuile : le même signal y garde le délai d’exécution
en arrière-plan.

Ensuite, WireGuard tente directement
`POST /v1/devices` avec la destination. Si le serveur renvoie
`device_location_locked`, le client révoque uniquement le profil OpenVPN.
Après le `204`, il efface atomiquement l'identité OpenVPN locale et
retente WireGuard une seule fois. La session, le `device_id` et la clé WireGuard
restent préservés. Ce chemin ne lance pas de migration d'appareil.

Cette inscription déplace l'appareil aussitôt, sans attendre le nœud quitté.
AmneziaWG et OpenVPN choisis à la main la prennent aussi, si l'appareil a un
profil WireGuard et que la destination propose WireGuard, dans trois cas :

- AmneziaWG, sans profil OpenVPN actif : la clé WireGuard est inscrite à la
  destination, puis AmneziaWG y est rattaché. Un nœud quitté en panne ne
  retient donc plus l'appareil ;
- le certificat OpenVPN expire dans moins de dix minutes, ou a expiré,
  d'après l'`expires_at` de la liste des appareils. L'API refuse une migration
  sous cinq minutes (`409 location_migration_blocked`) et le vérifie encore
  quand l'ancien nœud libère l'appareil, où elle reste alors bloquée pour de
  bon : la marge double couvre la durée du déplacement. Le profil OpenVPN est
  d'abord révoqué ; OpenVPN en crée un nouveau à la destination, avec une clé
  neuve ;
- l'API refuse la migration par `503 target_unavailable`, ne l'a pas
  enregistrée, et le nœud quitté n'est plus au catalogue : il ne confirmera
  peut-être jamais son départ. Le profil OpenVPN est révoqué de même (l'API ne
  demande rien à ce nœud). Si le nœud quitté est encore proposé, l'échec est
  affiché et rien n'est révoqué.

Dans tous les autres cas, le profil OpenVPN est gardé et l'appareil passe par
la migration décrite plus bas.

**Appareil à vérifier.** La réponse à une demande qui déplace ou retire
l'appareil peut se perdre, ou arriver après une annulation. L'app marque
donc l'appareil « à vérifier » avant l'envoi (`_changingDevice`), et une
liste demandée plus tôt ne compte plus. La liste suivante lève cette marque.
Elle est lue en arrière-plan à la fin de l'essai, ou à l'appui suivant avant
de réutiliser un profil préparé. Cette vérification dure quatre secondes au
plus. Si l'API ne répond pas, le profil préparé est gardé et démarre comme
avant.

OpenVPN utilise les états `draining`, `activating`, `ready` et `blocked` de la
migration asynchrone. L'identifiant opaque, l'appareil, la destination et l'état
sont chiffrés avec une portée compte/appareil. `Retry-After` (secondes ou
HTTP-date, mesurée depuis l'en-tête `Date` de la réponse) prime sur
`retry_after_seconds` ; sans valeur lisible, l'attente est de 0,5 s, puis 1 s,
puis deux secondes, et l'écran n'affiche pas de délai. Un
délai supérieur à 300 s est ramené à 300 s et un délai illisible est ignoré : il
ne fait jamais perdre une migration acceptée. Le nombre de vérifications est
borné. L'application enregistre `ready` dès sa réception, que ce soit à la
demande initiale ou pendant le suivi. Une lecture des appareils doit ensuite
confirmer la destination avant de préparer le tunnel.

Si l'application a été fermée entre `ready` et cette vérification, la liste
des appareils lue à la restauration suffit à confirmer le même appareil à la
destination prévue. Cette destination remplace une ancienne préférence de
lieu. Si sa sauvegarde échoue, l'application conserve la destination affichée
et l'état `ready` pour permettre la reprise. Une fois la destination
mémorisée, l'application efface la migration et libère les
choix de protocole et de lieu, même si le serveur ne propose plus le protocole
mémorisé. Si la liste manque, si le rattachement diffère ou si l'effacement
échoue, « Reprendre le changement » relit la liste sans relancer la migration
ni arrêter un tunnel déjà en service.

Un appareil retiré du compte pendant sa migration n'a plus rien à suivre. Si
une liste fraîche ne le contient plus, l'app oublie la migration, libère les
choix de protocole et de lieu et annonce que l'appareil a changé sur le serveur ;
la connexion suivante inscrit de nouveau l'appareil. Si l'API ne connaît plus
la migration (`404` ou `410`), la liste tranche aussi : à la destination, le
changement est terminé ; ailleurs, il est abandonné. Une panne de réseau, un
`429`, une erreur du serveur ou une liste illisible ne font rien oublier, et
la restauration du compte n'efface rien à elle seule.

La demande de migration part elle aussi une fois le tunnel arrêté. Si sa
réponse se perd (réseau, réponse illisible, `502`, `503` ou `504` d'une
passerelle, sans code de l'API), elle est renvoyée après 0,4 s, puis 1,2 s :
l'API rend la migration déjà commencée. Un délai dépassé ou un refus de l'API,
comme `503 target_unavailable`, ne sont pas renvoyés.

Pendant le suivi, le tunnel est déjà arrêté alors que le serveur continue. Une
lecture qui échoue pour une raison passagère (réseau, `429`, panne du service
en `5xx`) est donc
refaite, après le délai demandé par l'API ou deux secondes : lecture de la
migration, liste des appareils après `ready`, activation AmneziaWG. Cette
règle inclut la première interrogation de la migration après une reprise.
Un refus explicite comme `503 capacity_unavailable` interrompt le suivi
et déclenche l'actualisation du catalogue prévue pour cette erreur.
Seule la lecture est répétée. L'arrêt ne l'est pas et le suivi ne reconnecte
aucun tunnel de lui-même. Le suivi
s'arrête au quatrième échec de suite, ou si l'API demande plus de 30 s. La
migration reste alors enregistrée, l'erreur s'affiche et le bouton principal
devient « Reprendre le changement », comme quand le nombre de vérifications
est atteint. La carte de migration ne garde son propre bouton de reprise que si
le bouton principal sert à autre chose, par exemple à arrêter un tunnel.

Une migration mémorisée encore en attente n'est suivie d'elle-même, à la
restauration du compte ou au renouvellement du jeton invité, que sans tunnel
à couper : tunnel au repos, erreur hors OpenVPN (que le suivi n'arrête pas),
ou erreur OpenVPN publiée une fois le moteur libéré (son arrêt préalable ne
coupe rien). Ces trois cas valent même si le service VPN de l'app reste actif
sans tunnel, par exemple après l'échec d'une connexion par la tuile des
réglages rapides, sur Android 9 comme sur Android 14 : ce service ne porte
aucun trafic. Un
tunnel qui tourne déjà (lancé par exemple par la tuile, qui ne lit pas la
migration) n'est jamais coupé sans demande : la carte de migration et son
bouton de reprise restent, et c'est la reprise qui l'arrête. Dès que ce
tunnel ne tourne plus (échec, « Se déconnecter », « Annuler » ou arrêt hors
de l'app, jugés comme ci-dessus), le suivi retenu part de lui-même, une
fois, sans rien connecter. Une connexion, un changement d'emplacement ou
d'identité, ou un arrêt en cours le diffère jusqu'à l'état suivant du
tunnel ou la fin de l'arrêt. Il tombe si le compte, l'appareil, la session
ou la migration change ; « Reprendre le changement » le remplace.

Limite, inchangée depuis la 1.1.0 : l'arrêt préalable d'une erreur OpenVPN
laisse actif le service VPN de l'app resté sans tunnel et publie le repos, qui
ne propose pas de l'arrêter. Après l'échec définitif d'une reprise OpenVPN par
le VPN permanent, qui garde ce service, le suivi remplace donc l'erreur de la
reprise par « Déconnecté » et met fin à son enregistrement de reprise, déjà
bloqué. « Reprendre le changement » fait de même.

La migration normale conserve l'identité OpenVPN. Après une révocation ciblée,
la prochaine création OpenVPN produit une nouvelle clé P-256 et un nouveau CSR.
Une révocation distante échouée ne vaut pas autorisation d'effacer les secrets
locaux nécessaires à sa reprise. Cette révocation est idempotente : si sa
réponse se perd (transport, réponse illisible, `502`, `503` ou `504` d'une
passerelle), le client la renvoie après 0,4 s puis 1,2 s, sauf délai dépassé.
Si aucune réponse n'arrive, ou si l'app est fermée entre-temps, la connexion
OpenVPN suivante tranche : quand la liste des appareils qu'elle vient de lire
ne montre plus de profil OpenVPN alors qu'un certificat local existe, elle
efface cette identité et crée un profil avec une clé neuve. L'API refuserait
l'ancienne à chaque essai.

**Limite, côté serveur.** Une migration acceptée attend sans échéance la
confirmation du nœud quitté. S'il ne répond plus, elle reste en `draining` :
l'API refuse alors l'inscription, le retrait du profil et celui de l'appareil
(`409 location_migration_pending`), et l'app ne peut rien faire d'autre que
reprendre l'attente. Le serveur doit :

- terminer la migration sans cette confirmation quand le nœud quitté n'a rien
  signalé depuis quelques minutes, ou qu'il est désactivé ou retiré (le
  certificat reste à révoquer pour ce nœud), ou l'annuler et rendre l'appareil
  à son ancien état ;
- accepter le retrait de l'appareil pendant `draining` ;
- ne pas exiger que le nœud quitté soit à jour pour accepter une migration
  quand il est muet, désactivé ou retiré. L'app contourne ce refus
  (`503 target_unavailable`) seulement si ce nœud a quitté le catalogue ;
- répondre `409 openvpn_profile_revoked`, que l'app sait traiter, au CSR d'un
  certificat révoqué, au lieu de `503 openvpn_signer_invalid_response`
  (création) ou `404 not_found` (renouvellement).

### Profil et renouvellement OpenVPN

L'activation fournit un endpoint IPv4 sans port ; l'adaptateur natif impose
UDP/1194. Le client refuse ici DNS, URI, port explicite et endpoint de transport
IPv6. Le tunnel peut transporter IPv6 indépendamment de cet endpoint.

L'adresse IPv4 d'activation reste le CIDR `/32` reçu. La validation TLS impose
`remote-cert-tls server` et `verify-x509-name` avec le `server_name` fourni.
Le Core épinglé applique `remote-cert-tls server` grâce au rétroportage amont
de CVE-2026-106017 (`patches/openvpn3`, voir
[NATIVE_DEPENDENCIES.md](NATIVE_DEPENDENCIES.md)) : le certificat du serveur doit
porter une extension d'usage de clé et l'usage étendu d'authentification de
serveur TLS (serverAuth). Le validateur refuse tout autre `remote-cert-tls` et
toute directive `remote-cert-ku` ou `remote-cert-eku`, et l'adaptateur n'en
ajoute aucune : chacune remplacerait une moitié de ce contrôle.

Sur iOS, le profil passe `proto udp` sans forcer de famille
(`protoVersionOverride = 0`). Core résout le littéral IPv4 à chaque connexion
et reconnexion avec le résolveur système (`AF_UNSPEC`, sans option) : sur un
réseau IPv6 seul, il obtient l'adresse NAT64 synthétisée. `socket_protect` et
`tun_builder_set_remote_address` n'acceptent que l'IPv4 autorisée ou une IPv6
qui la porte (voir [Réseau IPv6 seul](#réseau-ipv6-seul-nat64-sur-ios)). La
socket IPv6 est liée à l'interface physique (`IPV6_BOUND_IF`), comme la
socket IPv4. Le profil contient aussi `float` : le résolveur peut donner à
l'adresse NAT64 une portée que le système omet dans les réponses, et Core les
rejetterait comme venant d'un autre hôte. La socket reste connectée au point
d'accès autorisé.

Core n'a pas de délai de connexion propre (`connTimeout = 0`). Le premier essai
reste borné par l'attente de 25 s de l'extension. Une session établie se
reconnecte ensuite sans limite après une coupure, routes conservées, jusqu'à
l'arrêt du tunnel. Avec 30 s, Core réarmait ce minuteur à chaque reconnexion :
une coupure plus longue (métro, portail captif) mettait fin au tunnel. Au
réveil de l'appareil, l'extension ne relance le transport que si l'interface
physique n'est plus celle de la socket, ou si le rattachement a changé
pendant la veille : disponibilité, prise en charge d'IPv4 ou passerelle IPv4
(à défaut, IPv6). Un changement de chemin qui ne touche que la prise en
charge d'IPv6 ne relance rien. La même comparaison est faite quand la session
est validée : si le réseau a changé pendant la négociation, le transport est
relancé aussitôt. Deux réseaux de même interface et de même
passerelle (deux box en `192.168.1.1`) restent indiscernables : le
`ping-restart` poussé par le serveur couvre ce cas.

L'adaptateur natif ajoute au profil validé des directives fixes
(`openvpn_core_directives.h`) et ses réglages de compression et de TLS avant de
le donner au Core :

- compression désactivée (mode `no` du Core) : du serveur, seul le cadrage
  `compress stub-v2`, sans compression, est accepté ; une compression ou un
  autre cadrage poussé termine la session (`openvpn_compression_failed`) ;
- TLS 1.2 au minimum, TLS 1.3 dès que le serveur le propose ;
- le profil de certificats `preferred` (niveau de sécurité OpenSSL 2) : clés
  RSA, DSA et DH d'au moins 2 048 bits, clés EC d'au moins 224 bits, aucune
  signature SHA-1 ni suite TLS 1.2 à MAC SHA-1. Ces seuils valent pour toute
  la chaîne du serveur (sauf la signature de la racine) et pour la clé du
  certificat client (P-256 : accepté) ;
- un chiffrement de données poussé par le serveur n'est accepté que s'il
  figure dans la liste `data-ciphers` validée. Tout autre, `none` compris, est
  refusé par un `pull-filter` du Core avant l'ouverture du canal de données et
  termine la session (`openvpn_client_restart`). Une liste vide ou un nom hors
  `A-Z`, `0-9` et `-` est refusé avant le Core (`profile_rejected`).

Avant de créer un profil, une action de connexion consulte le `NotAfter` X.509
et sa métadonnée chiffrée. Un certificat expiré ou arrivant à échéance dans les
sept jours passe directement par `/renew`. Le renouvellement utilise deux
générations Keystore : l'identité active reste disponible pendant l'appel, le
nouveau CSR est réutilisé après interruption et la nouvelle génération n'est
publiée qu'avec une activation validée. La même écriture chiffrée désigne
l'ancienne génération à effacer. Si le premier démarrage échoue, la prochaine
preuve native de connexion déclenche cet effacement, même après un redémarrage
du processus et une reconnexion locale. Un échec du nettoyage conserve la
marque pour la preuve suivante. Une divergence entre `not_after` API et le
certificat produit `openvpn_certificate_expiry_mismatch`.
Avant de persister le certificat ou de démarrer Core, le natif vérifie qu'il
porte la clé de l'appareil et n'a pas expiré ; il ne juge pas son `NotBefore`,
que le serveur vérifie avec sa propre horloge (audit du 9/12/2026, B7). Un
téléphone dont l'horloge retardait sur celle du signataire refusait auparavant
un certificat tout juste émis, renouvellement compris, comme celui d'une autre
identité (`openvpn_certificate_identity_mismatch`).

Les reconnexions que le natif fait seul renouvellent aussi un certificat à
échéance : reprise après une perte de transport ou un changement de réseau,
clic sur la tuile, reprise système du VPN permanent. Sans Flutter, le pont
envoie alors la seule requête API qu'il connaisse, `POST .../openvpn/renew`
(`OpenVpnRenewalContract`, `OpenVpnRenewalApi`), avec le jeton de la session
stockée (renouvelé d'abord s'il expire dans moins de 5 min, voir « Sessions
renouvelables ») et le CSR de la génération en attente, puis démarre Core avec
l'activation reçue, validée comme celle d'une connexion Flutter. La requête
n'envoie pas `ip_families` : le serveur garde les familles de l'appareil. Elle
part sur un réseau physique validé (`Network.openConnection`), parce que le TUN
retenu pendant une reprise rejette tout paquet routé par le VPN ; Android le
permet à l'application propriétaire du VPN, y compris avec « Bloquer les
connexions sans VPN ». Elle n'est jamais répétée : après une réponse perdue, la
tentative suivante présente le même CSR, auquel le serveur répond par le
certificat déjà émis. Si le serveur vérifie que le certificat de ce même CSR
a expiré, il répond `409 openvpn_renewal_expired`. Le pont jette la clé en
attente, en crée une nouvelle et renouvelle
aussitôt avec son CSR, une seule fois. Une commande reçue entre-temps
l'abandonne aussitôt.

Tout refus (session, abonnement, profil révoqué, serveur ou réseau
injoignable, réponse invalide, second `openvpn_renewal_expired`) termine comme
avant ce renouvellement : arrêt avec `openvpn_renewal_required`, notification,
reprise bloquée. Sans réseau physique pour la requête (`network_unavailable`),
ou avec une API injoignable (transport, délai dépassé, passerelle qui répond
`502`, `503` ou `504`), une reprise après interruption ou une reprise système
réessaie plus tard (voir « Tunnels et protection Android ») ; la tuile s'arrête
sur ce code. Un `429` finit en `openvpn_renewal_rate_limited` (voir
ci-dessous). Un `401` qu'une rotation de la session explique (voir « Sessions
renouvelables ») est renvoyé une fois, avec l'accès qu'elle laisse. L'identité
active et le CSR en attente sont
conservés ; une connexion lancée dans l'application renouvelle alors avec le
traitement d'erreurs du compte. Seuls un motif fixe ou le statut HTTP sont
journalisés, jamais le corps, l'URL ni le jeton. Après un renouvellement
réussi, l'état de reprise et le profil de la tuile sont réécrits pour la
nouvelle identité et le réseau de l'activation, sans rendre la reprise sur
échec déjà consommée. L'identité renouvelée est active avant le démarrage de
Core : si ce démarrage reste sans réponse, la tentative suivante de la même
reprise, locale, prouve cette identité et réécrit l'état et la tuile pour elle.

Création et renouvellement sont limités par l'API à six essais par heure et
par appareil, dans une heure fixe (UTC) ; un rejeu exact qui retrouve le
profil enregistré n'est pas compté. Au-delà, le `429 rate_limited` donne en
`Retry-After` les secondes jusqu'à la fin de l'heure. Le pont garde cette
échéance pour l'appareil (`OpenVpnRequestGate`, en mémoire, sur une horloge
monotone qui compte la veille profonde) :
rien n'est envoyé avant, ni par Flutter, ni par la tuile, une reprise ou la
relance du VPN permanent. Flutter lit le délai restant dans
`getOpenVpnCertificateStatus` (`retry_after_seconds`) avant toute création ou
tout renouvellement, et donne au pont celui d'un `429` reçu
(`deferOpenVpnProfileRequests`). L'app affiche alors « Trop de tentatives »
et « Réessayez dans X minutes », sans rien envoyer. Un renouvellement natif refusé
ainsi par un clic sur la tuile finit en `openvpn_renewal_rate_limited`, et
l'état d'erreur publié porte l'échéance (`retry_at`, en millisecondes) pour le
même message. Une reprise après interruption ou une reprise système attend
cette échéance (TUN gardé, ou état restant réservé), puis renouvelle. L'échéance est
perdue à la mort du processus : la requête suivante reçoit alors du serveur le
délai restant. Un `409 openvpn_renewal_expired` reçu par Flutter, à une
création comme à un renouvellement, est traité comme dans le pont : nouvelle
clé (`getOrCreateOpenVpnCsr` avec `replace_pending`), un seul renouvellement
aussitôt, puis connexion avec la nouvelle génération.

Le serveur révoque l'ancien certificat à chaque renouvellement. Sur Android,
un tunnel resté connecté n'est donc pas interrompu pour renouveler : il l'est
à sa prochaine reconnexion. Sur iOS, l'extension ne peut pas renouveler
elle-même : au démarrage de l'app et à chaque retour au premier plan, l'app
renouvelle le certificat d'un tunnel OpenVPN connecté qui expire dans 7 jours
ou moins, ou qui a expiré, puis se reconnecte. Le nœud ferme la session de
l'ancien certificat avant que l'API réponde : l'app arrête alors le tunnel et
renvoie la même demande hors de lui
([IOS.md](IOS.md#moteurs-et-stockage)).

Les options de connexion n'affichent ni l'échéance du certificat ni action de
renouvellement : rien n'est demandé à l'utilisateur. Le contrôleur garde un
renouvellement explicite (`renewOpenVpnProfile`), qu'aucun écran n'appelle et
qui suit le même ordre que celui d'iOS. Il relit d'abord la liste des
appareils pour connaître l'emplacement de l'appareil actuel. Si le lieu reste
inconnu ou si le catalogue y exclut OpenVPN, le renouvellement est suspendu.
Si la liste est injoignable et qu'aucun tunnel n'est actif, la demande reste
en attente dans le pont et la prochaine connexion renouvelle. Sinon, il
demande le nouveau certificat pendant que le tunnel fonctionne, ou sans lui si
la réponse se perd, puis demande au pont de reconnecter OpenVPN au lieu
confirmé, même si la préférence mémorisée désigne un autre lieu.

### Erreurs et reprises

| Code ou situation | Réaction du client |
| --- | --- |
| `401 unauthorized` sur le contrôle du compte | Session renouvelable : un seul renouvellement forcé puis une seule reprise de l'appel ; un refus du renouvellement termine la session. Session classique ou refus : termine la session et le tunnel concerné, puis demande une reconnexion. |
| `403 email_verification_required` | Affiche l'encadré « Confirmez votre adresse e-mail » et son bouton de renvoi, avec le délai de renvoi applicable. Après une connexion par e-mail, cet encadré s'affiche déjà quand le profil (`GET /v1/me`) porte `email_verified: false` pour un compte inscrit. Il ne part que lorsque le profil relu porte une adresse confirmée : une connexion VPN réussie ne la prouve pas. Sans droit VPN ni achat permis, **Se connecter** affiche ce même motif et le bouton de renvoi, avant toute offre d'abonnement. |
| `403 subscription_required` | Affiche l'offre (`guest.premiumRequired`) à la place d'une erreur d'API, puis relit `GET /v1/me`. Pendant une préparation en arrière-plan, relit le profil sans rien afficher ; si le droit y est toujours, la préparation suivante attend 60 s. |
| `device_identity_revoked`, `openvpn_profile_revoked` | Invalide l'identité concernée et exige une action explicite. |
| `openvpn_profile_exists` | Conserve la clé locale. Même si la liste des appareils indique une échéance passée, ce refus ne prouve pas que le certificat correspond au CSR présenté. |
| `409 openvpn_renewal_expired` | Le certificat obtenu par ce CSR a expiré : nouvelle clé et nouveau CSR, puis un seul renouvellement aussitôt, y compris après une création. |
| `429 rate_limited` sur une création ou un renouvellement OpenVPN | Affiche le délai de `Retry-After` (« Réessayez dans X minutes ») ; le pont garde l'échéance de l'appareil et rien n'est envoyé avant, par l'app ou sans elle. |
| `openvpn_operation_pending`, `location_migration_pending` | Garde une attente contrôlée et l'opération en cours, sans multiplier les activations. Un renouvellement OpenVPN renvoie le même CSR, tunnel arrêté, trois fois au plus, en respectant `Retry-After` et un minimum de 2 s entre renvois. En file, une pause peut durer 30 s. Au-delà, le VPN reste coupé et l’app rend la main. |
| `location_migration_blocked`, `target_ca_mismatch` | Conserve l'état et indique l'intervention nécessaire. Un certificat OpenVPN trop près de son échéance n'arrive plus à ce refus : son profil est révoqué avant la demande (voir [Déplacement et révocation](#déplacement-et-révocation)). |
| `location_migration_conflict` | Actualise les appareils avant un nouvel essai contrôlé. |
| `target_unavailable`, `node_unavailable`, `openvpn_signer_unavailable` | Affiche l'indisponibilité et respecte les délais applicables sans recréer l'appareil. Un `target_unavailable` à une demande de migration mène à l'inscription directe si le nœud quitté n'est plus au catalogue. |
| `stealth_entries_unavailable` | Furtif exige des accès valables pour le profil WireGuard actif du nœud sélectionné. S’ils manquent, la tentative échoue, y compris sans API. Le choix reste Furtif. Automatique peut essayer ses étapes directes sans ces accès. |

Le `Retry-After` d'une erreur accepte des secondes ou une HTTP-date (mesurée
depuis l'en-tête `Date`, sinon l'horloge locale) ; une valeur supérieure à
24 h est ramenée à 24 h au lieu d'être perdue, et des en-têtes répétés gardent
le délai lisible le plus long. Une valeur illisible est ignorée. Un délai
exact sous forme d'HTTP-date suppose l'en-tête `Date` : sans lui, une horloge
d'appareil en avance sur le serveur raccourcit le délai, et une date passée
vaut 0 (réessai immédiat), comme `Retry-After: 0`.

Les messages sont des identifiants traduits au moment de l'affichage, avec des
paramètres sûrs. Un changement de langue actualise les notices déjà visibles.
Un code inconnu utilise un repli traduit ; les corps API et les textes libres
du moteur ne sont pas affichés.

## Tunnels et protection Android

Les commandes de tunnel sont sérialisées : arrêt confirmé, préparation,
autorisation Android, démarrage, puis preuve native. WireGuard et AmneziaWG
requièrent une poignée de main après démarrage. OpenVPN requiert
l’événement Core `CONNECTED`.
Un arrêt expiré interdit le lancement d'un deuxième tunnel.

Avec l'AAR local approuvé, `GoBackend$VpnService` est l'unique `VpnService`
partagé entre les trois protocoles. Le contrôleur décide de la restauration
locale et de la libération du service. Le démarrage WireGuard protège les
sockets avant d'ajouter les pairs ; le détail des patches est dans
[NATIVE_DEPENDENCIES.md](NATIVE_DEPENDENCIES.md).

`SharedVpnHost` démarre et arrête ce service sur le fil principal, où ses
`onCreate()` et `onDestroy()` s'exécutent d'un bloc : publié juste avant
`startForeground()`, un hôte arrêté entre les deux fait tuer l'application par
Android 8 à 11, et un démarrage tombé au milieu de `onDestroy()` ne démarre rien.
Un arrêt attend la fin de `onDestroy()` ; un passage au fil principal expiré est
annulé, il ne démarre ni n'arrête plus rien ensuite.

Le tunnel peut rester actif en arrière-plan. Le VPN permanent et le blocage
des connexions sans VPN sont deux réglages Android distincts que l'utilisateur
active dans les paramètres système. Une notification persistante ne prouve pas
que le blocage est activé. Si le VPN permanent empêche un arrêt applicatif,
l'interface et la tuile orientent vers les réglages Android. C'est aussi le cas
sur Android 8 et 9, où ce réglage ne peut pas être lu. Le pont note alors le
tunnel concerné, le temps de ce passage par les réglages, quel que soit le
bouton de l'app ou la tuile qui les a ouverts : la note est levée dès que l'app
revient à l'écran, et au plus tard après cinq minutes (un passage ouvert par la
tuile peut finir sur l'écran d'accueil). Des réglages qui n'ont pas pu s'ouvrir
ne notent rien. Pendant ce passage, sa révocation, la destruction de l'hôte et
la fin que le moteur en signale (tunnel WireGuard tombé, interruption OpenVPN
`tun_permission_revoked`) sont l'arrêt demandé : l'état finit « Déconnecté »,
sans code d'erreur, sans reprise, et rien n'est restauré ensuite. Les autres
pannes OpenVPN de ce tunnel gardent leur reprise. Sans ce passage par les
réglages, ou après lui, une révocation reste signalée
(`tun_permission_revoked`).

L'app ne décide elle-même que l'arrêt d'un tunnel connecté, d'après les
réponses d'Android que le pont publie pour le VPN qu'il a établi : VPN
permanent actif ou inconnu, les réglages ; inactif, l'arrêt dans l'app. Pour
tout autre état, elle confie la décision au pont (`disconnectByUser`). Ce
qu'une reprise système affiche sans tunnel s'arrête dans l'app (voir plus
bas). Le reste suit la réponse directe d'Android pour le service, pas l'état
publié : c'est le cas d'une erreur qui a pu garder un moteur (arrêt non
confirmé) et d'une reprise de tunnel. Leur VPN n'est plus forcément tenu pour
établi (interface peut-être partie, copie de l'interface OpenVPN absente), et
l'état publié dit alors le VPN permanent « inconnu » sur Android 12 et plus :
l'app, qui lisait cet « inconnu », envoyait l'arrêt dans les réglages d'Android
même sans VPN permanent, au lieu de réessayer l'arrêt (septième relecture,
27/11/2026). Android répond « inactif » : le pont arrête, ou réessaie l'arrêt,
dans l'app ; « actif », ou rien (Android 8 et 9) : les réglages. Un arrêt déjà
en cours n'en reçoit pas un second : un second appui parti de l'image encore à
l'écran, avant que le bouton soit désactivé, ne fait rien.

Certains appareils n'ont pas ces réglages (Google TV 16, par exemple) : leur
ouverture échoue. Sur Android 8 et 9, où l'arrêt d'un tunnel connecté passe
par eux, l'app ne pouvait alors plus arrêter le VPN : sur Android 9, réglages
VPN désactivés pour simuler un téléviseur qui n'en a pas, « Se déconnecter »
d'un tunnel WireGuard connecté n'ouvrait rien et ne l'arrêtait pas ; l'app
restait « Connecté » sous la phrase qui renvoie à ces réglages, le trafic
passait toujours par le tunnel, et un second appui faisait de même (campagne VM
du 11/12/2026). Quand les réglages ne s'ouvrent pas, l'arrêt se fait désormais
dans l'app, par le chemin ordinaire d'un arrêt sans VPN permanent : l'app, dont
l'ouverture a échoué, demande l'arrêt au pont (`disconnectByUser`) ; le pont
essaie à son tour les réglages et, faute de pouvoir les ouvrir, arrête le
tunnel dans l'app au lieu de répondre `vpn_settings_unavailable`. Seul
`openVpnSettings` répond encore cette erreur, que l'app ne montre pas. Il en
va de même pour les arrêts que le pont décide seul (« Annuler » d'une reprise
de tunnel, « Se déconnecter » d'une erreur dont le service reste). L'état finit
« Déconnecté », sans code d'erreur, rien n'est restauré ensuite, et la demande
d'avis suit la règle d'un arrêt dans l'app. Un second appui pendant cet arrêt
n'en lance pas un autre. Après un premier échec d'ouverture, la phrase qui
renvoie aux réglages (jamais affichée sur un téléviseur) disparaît jusqu'à la
destruction de `MainActivity` : le moteur Flutter, détruit avec elle (touche
Retour sur l'accueil de l'app, par exemple), oublie cet échec même quand le
service VPN garde le processus, et l'app rouverte affiche de nouveau la phrase
jusqu'au prochain échec. Sur Android 10 et plus, l'arrêt du service suit la
règle de tout arrêt dans l'app : il s'arrête, sauf si Android le dit VPN
permanent.

Limites connues de ce cas. Sous Android 10, l'app n'arrête jamais le service
(le VPN permanent ne s'y lit pas) : il reste au premier plan, et sa
notification dit « Action requise dans les réglages Android », réglages
absents sur ces appareils (texte inchangé, aucune nouvelle traduction). Le clic
de la tuile qui envoie l'arrêt dans des réglages qui ne s'ouvrent pas ne fait
toujours que la rafraîchir, tunnel maintenu : il y faudrait un autre chemin
d'arrêt du pont pour la tuile, et aucun cas n'a été observé (la campagne
passait par l'app). Si FuzeVPN est malgré tout le VPN permanent d'un tel
appareil (réglage posé sans ces réglages, par une gestion d'appareil par
exemple), « Se déconnecter » arrête quand même le tunnel dans l'app, et le pont
ne restaure rien de lui-même. Sous Android 10, le service reste ; sur Android
10 et plus, il s'arrête aussi : le pont ne lit la réponse d'Android qu'une fois
l'interface fermée, et Android répond alors « inactif » même au VPN permanent
(toujours pour une reprise OpenVPN dont le VPN n'est plus établi, d'ordinaire
aussi pour un tunnel connecté, dont l'interface est fermée avant cette
lecture). Un démarrage ultérieur par Android (au redémarrage de l'appareil, par
exemple) ne trouve aucun état prêt : il finit en erreur, service gardé, avec
« Se déconnecter », comme après tout arrêt explicite. Avec le blocage
d'Android, le trafic reste bloqué sans tunnel jusqu'à une nouvelle connexion.

La tuile reste cliquable (active) pendant une reprise de tunnel, WireGuard
comme OpenVPN (« Reconnexion… »), et pendant ce qu'une reprise système affiche
sans tunnel entre ses essais (son attente d'un réseau, sa pause) : son clic
décide comme « Annuler » dans l'app. Pendant une reprise OpenVPN, VPN permanent
de FuzeVPN actif ou inconnu, les réglages VPN d'Android s'ouvrent et la reprise
continue ; sinon la reprise s'arrête dans l'app. La tuile d'une reprise OpenVPN
était grisée (`STATE_UNAVAILABLE`) : SystemUI ne transmettait aucun clic, et
avec FuzeVPN en VPN permanent elle ne pouvait pas ouvrir les réglages (campagne
VM du 28/11/2026, E3). Sans VPN permanent, elle laissait la reprise ; une tuile
active qui ne fait rien tromperait, elle l'arrête donc comme « Annuler ». Le
clic sur ce qu'affiche une reprise système termine cette reprise dans l'app.
La poignée de main d'une connexion (explicite, de la tuile, essai d'une reprise
système) garde sa tuile grisée, comme avant. Sous Android 10, une tuile n'a pas
de sous-titre : active et seulement « FuzeVPN », l'attente ou la pause d'une
reprise système, sans aucun tunnel, se rendait exactement comme un tunnel
connecté. Une tuile active autre que celle d'un tunnel connecté (reprise de
tunnel, attente ou pause d'une reprise système) y porte donc le détail dans son
libellé (« En attente de réseau · WireGuard », « Reconnexion… · OpenVPN ») ; le
tunnel connecté garde « FuzeVPN », et rien ne change à partir d'Android 10, où
le sous-titre le dit (relecture d'E1-E3, 28/11/2026). Un clic d'arrêt reste un
arrêt : la tuile transmet au pont l'intention qu'elle a décidée sur l'état lu
(tunnel connecté, reprise), et si ce tunnel s'est terminé pour de bon entre-temps
(fin définitive d'une reprise, révocation), le pont ne connecte rien au lieu de
recalculer une connexion depuis le profil de la tuile (même relecture).

Une erreur publiée pendant qu'un service VPN de l'app tourne sans tunnel de
l'app le dit (`host_without_tunnel`) : le service que garde, pour le VPN
permanent d'Android, une reprise qui échoue pour de bon (démarrage par Android
sans état prêt, par exemple après un arrêt explicite puis un redémarrage), ou
celui qu'a démarré le moteur d'une connexion explicite. L'app n'offrait que
« Se connecter » sous « Connexion indisponible », et rien dans l'app n'arrêtait
ce service (campagne VM du 28/11/2026, E2). Elle offre aussi « Se déconnecter »
(accueil ; page de restauration du compte, qui est aussi l'écran d'un démarrage
hors ligne ; page d'accueil sans compte, après une déconnexion du compte puis un
redémarrage), que le pont décide comme tout arrêt d'une erreur : dans l'app sur
Android 10 et plus, dans les réglages VPN d'Android sur 8 et 9. Sur Android 10
et plus, c'est aussi le cas de l'erreur ordinaire d'une connexion explicite
après le démarrage de son moteur (poignée de main WireGuard absente, OpenVPN
sans réponse, TLS ou authentification refusés) : son service reste, et
« Se déconnecter » l'arrête. Sous Android 10, l'app n'arrête aucun service et
les réglages n'arrêtent qu'un VPN établi : seule l'erreur d'une reprise système
y porte le champ, jamais celle d'une connexion explicite, dont rien dans les
réglages ne pourrait arrêter le service, qui reste là jusqu'à la fin du
processus (relecture d'E1-E3, 28/11/2026). Une erreur qui ne laisse aucun
service de l'app garde son seul « Se connecter » (refus de l'API, identité
invalide avant tout moteur), et la page de restauration ne propose plus
« Se déconnecter » pour elle. Le pont lit le service au moment de chaque
publication et de chaque `getState` ; quand ce service disparaît sans tunnel ni
reprise (arrêté par Android, par exemple), l'erreur est publiée de nouveau sans
lui, avec la vue de la reprise qu'elle était. Désactiver le VPN permanent, ou le
confier à une autre app, ne l'arrête pas : Android ne révoque que le service
d'un VPN établi (`prepareInternal`), et celui-ci n'en a jamais établi ;
« Se déconnecter » reste donc, et l'arrête dans l'app sur Android 10 et plus.
Sur Android 8 et 9, les réglages ouverts par « Se déconnecter » ne l'arrêtent
pas non plus : on y gère le VPN permanent, et le service reste jusqu'à la fin
du processus (limite connue). Une erreur que l'app construit pour sa propre
étape ratée (un « Se connecter » qui échoue avant tout moteur) garde le service
que le pont disait gardé.

Une reprise OpenVPN dont le VPN n'est plus établi (sa copie de l'interface a
échoué, l'arrêt de Core n'est pas confirmé, ou l'échec d'un redémarrage a
libéré la copie) fait exception, pour « Annuler »
comme pour la tuile : Android y répond « inactif » sans le savoir, même à l'app
VPN permanent, et « Annuler » arrêtait alors dans l'app le VPN permanent de
FuzeVPN et son service, sans ouvrir les réglages. Le pont ne prend plus ce
« inactif » pour une réponse et décide d'après ce que l'app peut savoir : sur
Android 10 et 11, le réglage du VPN permanent (FuzeVPN, ou illisible : les
réglages ; aucune app ou une autre : l'arrêt dans l'app) ; sur Android 12 et
plus, le blocage lu (activé, pour quelque app que ce soit : les réglages, par
prudence, puisque le VPN de l'app était établi jusqu'à la reprise et qu'une
autre app VPN permanent l'en aurait empêchée), sinon la dernière réponse
qu'Android a donnée tant que le VPN de l'app était établi (« actif », ou jamais
lue : les réglages ; « inactif » : l'arrêt dans l'app). Les réglages ouverts, la
reprise continue avec son service ; l'arrêt dans l'app ne vise qu'un tunnel que
les réglages disent hors VPN permanent, dont le service peut alors s'arrêter.
Seule exception, un appareil dont les réglages VPN d'Android ne s'ouvrent pas :
l'arrêt s'y fait dans l'app même quand le VPN permanent est lu, et son service
s'arrête alors (voir plus haut).
L'annulation d'une connexion explicite, le tunnel connecté, une reprise qui
garde son interface et l'erreur d'un arrêt non confirmé suivent toujours la
réponse d'Android (seconde relecture de la septième, 28/11/2026).

Limites connues : quand l'interface d'un moteur gardé par un arrêt non confirmé
est déjà partie, Android répond « inactif » même si FuzeVPN est le VPN
permanent. « Se déconnecter » de cette erreur reste alors dans l'app (nouvel
essai d'arrêt, puis arrêt du service), comme avant le suivi du VPN établi. Le
cas est ancien et étroit (VPN permanent, arrêt du moteur expiré, interface
déjà partie) et il est laissé tel quel : l'app y a encore un moteur à arrêter,
ce que les réglages d'Android ne feraient pas, et l'état publié garde le
blocage que dit le réglage. Sur Android 12 et plus sans blocage, l'arrêt d'une
reprise OpenVPN dont le VPN n'est plus établi suit la dernière réponse
d'Android : un VPN permanent sans blocage choisi ou retiré dans les réglages
pendant la reprise est lu comme avant. Une fin que le pont n'apprend qu'après
coup n'est levée qu'alors : quand Core interrompt lui-même sa session (coupure
du transport, keepalive) sans copie de l'interface, il ferme le seul
descripteur, et l'« inactif » d'Android compte jusqu'au début de l'arrêt de ce
moteur par la reprise ; une relecture y dit « Protection système inactive » et
« Annuler » y arrête dans l'app le VPN permanent de FuzeVPN. Lever « établi »
dès l'échec signalé toucherait toute interruption OpenVPN sans copie, y compris
celles qui finissent en erreur sans reprise : ce n'est pas fait (troisième
relecture de la septième, 28/11/2026). De même, un arrêt non confirmé qui
libère lui-même la copie (l'arrêt du moteur interrompu par la reprise, ou celui
du démarrage raté d'un redémarrage) n'est levé qu'au retour de cet arrêt ou de
ce démarrage, comme l'interface qu'un redémarrage n'a pas pu copier et que Core
ferme à l'arrêt de son démarrage raté : le pont ne sait pas d'avance qu'un
arrêt ne sera pas confirmé.

Un seul VPN est actif à la fois sur Android. Quand le VPN d'une autre app prend
la place (campagne Android 17 du 20/11/2026), Android appelle `onRevoke()`,
puis `onDestroy()` du même hôte pendant l'arrêt lancé par la révocation. Le
pont traite cette perte une seule fois : l'état finit en
`tun_permission_revoked`, sans `vpn_host_destroyed`, qui part en rapport
automatique. Sous « Connexion indisponible », l'app indique qu'un autre VPN a
pris la place, ou que le VPN a été coupé dans les réglages d'Android, et
qu'« Se connecter » reprend la protection.

Pour les autres erreurs, l'état dit que le VPN n'est pas connecté et que le
trafic n'est pas protégé, avec un lien vers le guide de la protection Android
(pas sur un téléviseur : ce guide, écrit pour un téléphone, mène aux réglages
VPN d'Android, qu'aucun bouton dédié de l'app ne propose sur TV, pas même sur
la page d'une fin de session bloquée ; un arrêt demandé dans l'app
(« Se déconnecter », « Annuler » d'une reprise de tunnel) y est pourtant encore
envoyé sur Android 8 et 9, comme sur un téléphone, et se fait dans l'app quand
le téléviseur n'a pas ces réglages ; audit du 9/12/2026, B10, et campagne VM du
11/12/2026) ;
il garde le message général si Android bloque les connexions sans VPN, ou si un
arrêt non confirmé (du pont ou de l'app) a pu laisser le moteur actif. Une
erreur construite par l'app garde la dernière protection connue. La
notification d'une erreur dit « non connecté · trafic non protégé », dans les
mêmes cas seulement, et jamais tant qu'un tunnel ou son interface retenue reste
en place (une connexion refusée avant d'arrêter le tunnel précédent, faute de
consentement VPN par exemple) ; sinon, « interrompu ». Pendant une reprise, l'état et la notification
annoncent le blocage du trafic quand le moteur conserve l'interface du tunnel.
Pour OpenVPN, le pont transmet `openvpn_interface_held` et réévalue cette
information à chaque tentative. Sans copie du descripteur, Core peut laisser
le trafic passer hors du tunnel pendant son arrêt. Si Android ne signale pas
de blocage, l'accueil indique alors que le VPN ne protège pas le trafic.
Si le pont ne précise pas l'état de la copie, l'accueil décrit uniquement
la connexion en cours. Une reprise système n'a pas encore d'interface : sauf blocage par Android, son état
et sa notification disent que le trafic n'est pas protégé, avec le même lien.
C'est aussi le cas de la relance qui, après la mort du processus, attend le
réseau. Tant qu'une reprise système (cette relance, ou le démarrage du VPN
permanent par Android) attend un réseau, la notification et la tuile disent
« En attente de réseau · OpenVPN » (ou WireGuard), comme pendant la reprise
WireGuard, et l'état publié porte `resume_state` `waiting_network` (campagne VM
du 28/11/2026, E1). Avec blocage, c'est le texte de la notification, et rien
n'y dit « non protégé ». Sans blocage connu, l'attente devient le titre et le
texte garde « OpenVPN non connecté · trafic non protégé » : les deux restent
visibles dans la notification repliée sur toute version d'Android, sans nouvelle
chaîne, et l'avertissement reste à la place où la restauration le dit aussi,
avant chaque essai et pendant ses pauses. L'accueil de l'app suit le même
partage depuis l'audit du 9/12/2026 (B11 ; il disait « Reconnexion… ») : il
titre « En attente de réseau », avec en détail l'absence de réseau si Android
bloque le trafic, sinon « trafic non protégé » et le lien du guide. La page de
restauration du compte, affichée tant que le profil n'est pas chargé (un
démarrage hors ligne), dit toujours « Connexion en cours ». Limite connue,
ancienne : pendant la poignée de main d'un essai, sans blocage, la notification
du moteur dit « Connexion OpenVPN en cours » (ou WireGuard) sans cet
avertissement ; au retour du réseau, « non protégé » n'apparaît donc qu'un
instant avant elle (relecture d'E1-E3, 28/11/2026). Une pause entre deux
essais, réseau présent, n'est pas une attente : elle dit la restauration
(`restoring`, « Reconnexion… »). Un réseau perdu pendant
cette pause redevient une attente, dite dès qu'elle commence ; le réseau revenu,
la reprise dit de nouveau sa restauration avant son essai, puis « connecté ».
Les mots de la notification viennent de `VpnNotificationText`, que la suite
hôte du pont compile et rend. Android ne dit le blocage qu'au service d'un VPN établi ; avant, il
répond « inactif » sans le savoir, et le pont lit le réglage. Pour le pont, le
VPN d'un tunnel est établi à partir de son état connecté, et le reste pendant
une reprise qui garde son interface, jusqu'au début de son arrêt, à la perte de
son interface retenue ou de son service : jamais pendant la poignée de main
d'une connexion (explicite, de la tuile, essai d'une reprise système). Core
n'établit l'interface d'OpenVPN qu'une fois connecté, jusqu'à 30 s par essai,
avec de nouveaux essais. Une reprise OpenVPN dont la copie de l'interface a
échoué ne le garde pas, ni un redémarrage de reprise dont l'échec a libéré la
copie. Chaque fin que le pont décide est marquée avant qu'il arrête le moteur
qui tient l'interface, y compris l'arrêt, par une reprise, d'un Core qui tient
seul le descripteur (copie absente) ; une perte du service l'est dès qu'Android
la signale. Une réponse « inactif » d'Android ne compte que si le VPN de la même
instance du tunnel était établi avant la question et l'est encore une fois la
réponse reçue : une relecture partie pendant une poignée de main ne reprend pas,
après l'état connecté, l'« inactif » qu'Android a donné avant l'établissement,
une relecture faite à cheval sur le début d'un arrêt ne reprend pas l'« inactif »
qu'Android donne une fois l'interface partie, et l'échantillon du VPN permanent,
pris toutes les deux secondes tant que le tunnel est connecté, suit la même
règle (seconde et troisième relectures de la septième, 28/11/2026). Les fins que
le pont n'apprend qu'après coup, ou dont un arrêt non confirmé libère lui-même
la copie, sont des limites connues (voir plus haut). Seul l'état
connecté du tunnel lui-même le pose, sous
le verrou du tunnel : une republication de cet état (la réponse à un refus des
notifications, lue sur le fil principal) ne le repose jamais, sans quoi un
arrêt commencé entre-temps retrouverait un VPN « établi » et son erreur
reprendrait l'« inactif » d'Android. Android 12 et plus
laissent toute app lire `always_on_vpn_lockdown` (mais pas `always_on_vpn_app`),
qu'Android écrit à 1 exactement quand le VPN permanent bloque le trafic sans
lui, quelle que soit l'app ; Android 8 à 11 laissent lire les deux, et seul le
blocage de l'app qu'ils nomment VPN permanent compte. L'état publié (`lockdown`)
porte ce blocage connu comme la notification : sans tunnel de l'app, l'app et la
notification disent la même chose, et ne disent « non protégé » que sans
blocage connu. Un réglage illisible compte comme sans blocage, par prudence.

La préparation d'une connexion depuis l'app (`prepareTunnelRequest`) annule une
reprise système en cours, mais laisse au tunnel actif sa reprise automatique et
son état de reprise : seule la commande qui l'arrête ou le remplace les retire.
Une demande abandonnée entre-temps (un renouvellement dépassé, par exemple)
laisse donc le tunnel protégé ; sans tunnel actif, la préparation invalide
l'état de reprise comme avant. Une connexion (depuis l'app ou la tuile) ne
retire l'état de reprise qu'après son dernier contrôle (consentement VPN
d'Android, arguments, tunnel d'un autre compte), juste avant d'arrêter le
tunnel en place : refusée avant, elle le laisse à ce tunnel, que la relance
après une mort du processus restaure encore (audit du 9/12/2026, B5). Limite
connue : la reprise automatique OpenVPN de ce tunnel est, elle, retirée dès la
réception de la commande ; après une connexion refusée, l'interruption suivante
signalée par Core n'est pas reprise et termine le tunnel
(`openvpn_recovery_exhausted`).

Si une autre app est le VPN permanent, Android refuse l'autorisation à FuzeVPN
sans rien demander. Après un refus, Flutter demande au pont si le VPN d'une
autre app couvre l'app (`anotherVpnActive`, réseau par défaut en
`TRANSPORT_VPN`, jamais pendant un tunnel de l'app). Si c'est le cas, le refus
devient `vpn_permission_other_vpn`, dans l'état publié par le pont comme dans
le contrôleur : le message explique la cause et propose
d'ouvrir les réglages VPN d'Android. Ce code, comme un refus de l'utilisateur,
n'est jamais envoyé en rapport automatique.

### Apps hors VPN (split tunneling)

« Options avancées » ouvre la liste des apps à garder hors du VPN : elles
passent par le réseau habituel, avec l'adresse IP réelle. L'app ne liste que
les apps qui ont une icône dans le lanceur : le manifeste déclare seulement
cette intention dans `<queries>`, jamais `QUERY_ALL_PACKAGES`. FuzeVPN
lui-même n'est jamais exclu.

La liste est enregistrée tout de suite, en noms de paquets, dans une
préférence chiffrée (`fuzevpn.preference.vpn.excluded_apps`). Le pont la lit à
chaque nouveau tunnel, qu'il vienne de l'app, de la tuile ou du VPN permanent,
et en retire les apps désinstallées depuis : Android refuse d'établir un VPN
qui exclut un paquet inconnu. Quand l'écran charge les apps du lanceur, celles
de la liste enregistrée qui n'y figurent plus (désinstallées, désactivées ou
sans icône) en sont retirées : le nombre affiché suit, et une app installée
plus tard sous le même nom n'hérite pas de l'exclusion. WireGuard la reçoit
dans sa configuration
(`ExcludedApplications`), que `GoBackend` passe à
`VpnService.Builder.addDisallowedApplication` ; OpenVPN l'applique à chaque
`establish()`, et l'interface retenue pendant une reprise n'est réutilisée que
pour la même liste. Les reprises d'un tunnel gardent la liste de son
démarrage.

Android applique la liste à la création de l'interface VPN. L'état connecté
publie les exclusions transmises au moteur au démarrage (`excluded_apps`) et,
s'il y en a, les paquets introuvables alors (`skipped_exclusions`). Ces derniers
ne motivent pas de reconnexion tant que le lanceur ne les propose pas de
nouveau. La disparition d'une icône ne retire jamais un paquet de la liste
du tunnel en cours. Aucune de ces listes n'entre dans les diagnostics.

Les options avancées et l'écran des exclusions distinguent la connexion en
cours et les choix du prochain démarrage. Sans liste native connue, le résumé
ne garantit rien sur les exclusions. Quand le blocage Android est actif, il
concerne les paquets effectivement exclus. Le message qui désigne les cases
cochées ne s'affiche que si elles correspondent à la liste du tunnel connecté.
Sans ce tunnel, Android 12 et plus peuvent annoncer le blocage d'un autre VPN,
qui n'applique jamais cette liste.

« Reconnecter » reprend le même emplacement et le même protocole après une
brève coupure. Si le catalogue ne les propose plus, l'écran permet de
l'actualiser et le tunnel reste en place. La progression, l'état final du VPN
et l'éventuel message d'erreur s'affichent sur l'écran des exclusions.

La reprise système utilise seulement un profil local ayant déjà obtenu une
preuve native de connexion, avec vérification de sa session et de son identité.
Elle ne prépare pas une nouvelle identité par l'API, sauf pour renouveler un
certificat OpenVPN à échéance (voir « Profil et renouvellement OpenVPN »).
La tuile utilise également le dernier profil validé. Le
[cache de préparation](#mode-furtif-et-protocole-automatique) sert à une
connexion demandée depuis l’app même si le service devient inaccessible.
La préparation seule n’établit aucune preuve de connexion.
L'accès au stockage
Keystore peut nécessiter le premier déverrouillage après redémarrage. La
reprise système attend un réseau physique validé aussi longtemps qu'il le
faut, et ne réserve l'état qu'avec un réseau : le démarrage du VPN permanent
par Android comme la relance après la mort du processus attendent ce réseau
avant de rien réserver, l'état restant prêt (voir plus bas). Sans réseau, un
état absent, bloqué ou déjà réservé, une session ou une identité illisible et
un consentement retiré échouent aussitôt, sans attente affichée ; l'empreinte
de la session et celle de l'identité ne sont comparées qu'à la réservation :
un état qui ne leur correspond plus affiche l'attente, puis est refusé au
retour du réseau. Une fois l'état réservé, il le reste jusqu'à la preuve du
tunnel : un démarrage resté sans réponse (réseau perdu après la réservation,
pas de réponse du serveur, transport perdu pendant la négociation) est relancé
après un changement de réseau ou une pause bornée (5 s, doublée jusqu'à une
minute, qui repart de 5 s quand le réseau revient ou change), sans publier
d'erreur pour cette tentative. Un renouvellement OpenVPN que l'API
retient (`429`) attend de même son `Retry-After`. Limite : une extinction ou
une mort du processus pendant ces essais laisse l'état réservé, qui n'est
jamais repris (garde contre une boucle de plantages) ; seule l'attente d'avant
la réservation y échappe. Un autre
échec de reprise reste bloqué jusqu'à une nouvelle connexion explicite. Une
commande explicite admise (une connexion, un ancien clic de tuile que cet
échec laisse passer) met fin aussitôt à la reprise en attente, réservée ou
non. Un ancien clic de tuile, reçu avant le démarrage par Android et encore en
lecture, passe tant que ce démarrage n'a rien réservé, donc pendant toute son
attente du réseau : sa connexion remplace l'état de reprise (si elle échoue
faute de réseau, plus rien n'est repris), et s'il est refusé avant d'être
admis, son erreur s'affiche par-dessus une attente qui continue.

Après une interruption, la reprise OpenVPN garde l'interface TUN : tant qu'elle
dure, le trafic est bloqué, jamais envoyé hors du tunnel. Elle attend un réseau
validé sans délai limite, réveillée par le rappel réseau d'Android, sans
interrogation périodique, puis redémarre le moteur. Un redémarrage resté sans
réponse est relancé après la même pause bornée, qu'un changement de réseau
abrège et fait repartir de 5 s ; un renouvellement que l'API retient (`429`)
attend son `Retry-After`, TUN gardé. Un changement de réseau, et la première
autre interruption, redémarrent après 2 s ; cette reprise sur échec est unique
par connexion explicite et conservée avec l'état de reprise. Une interruption
suivante d'une session prouvée depuis moins de cinq minutes attend 30 s, ou un
changement de réseau,
avant son redémarrage ; après une session plus longue, 2 s. Un échec que Core
signale pour un redémarrage de la reprise elle-même ne la termine pas. Seuls
« Se déconnecter », la révocation par un autre VPN, la fin de session, un
changement d'identité (un autre appareil ou une autre session enregistrés
pendant l'attente terminent le tunnel avec `openvpn_recovery_exhausted`) ou un
échec définitif (refus TLS ou d'authentification, profil ou certificat
inutilisable, renouvellement refusé, autorisation VPN retirée, arrêt non
confirmé) libèrent l'interface : la protection prend fin. La reprise ne
contourne ni une révocation ni un renouvellement refusé. Quand elle reconnecte
avec le même plan réseau, elle réutilise l'interface TUN conservée au lieu d'en
établir une nouvelle : sur Android 11 à 16, chaque nouvelle interface fait
couper par le système les connexions TCP en cours.
L'interface conservée est identifiée par `ioctl(TUNGETIFF)` sur son descripteur :
une app release n'est pas « dumpable » et, sur Android 11, son propre
`/proc/self/fdinfo` lui est illisible.

Sur Android 11 seulement, le `ConnectivityManager` est unique par processus. Une
mise à jour de proxy que le système envoie à tous les processus (à chaque fin de
réseau VPN, par exemple) et qui arrive pendant le démarrage du processus le lie
au paquet « android » jusqu'à la mort du processus : l'abonnement réseau et la
lecture des capacités lèvent alors `SecurityException`. Le démarrage ne doit pas
en mourir. Le pont journalise une fois « Physical network callback refused by
Android » et continue sans abonnement : WireGuard ne suit plus les pertes de
réseau ; tant qu'OpenVPN est actif, les réseaux physiques sont relus chaque
seconde et un réseau disparu déclenche la reprise comme l'abonnement l'aurait
fait ; toute autre interruption garde la reprise unique. Chaque relecture
réveille aussi une reprise en attente de réseau. Le réseau par défaut, le
type VPN et les interfaces se lisent par les appels sans contrôle de paquet
(`getAllNetworks`, `getActiveNetworkInfo`, `getNetworkInfo`, `getLinkProperties`).
Android 12 a corrigé la cause.

Le Core OpenVPN envoie chaque paquet UDP de façon synchrone sur son unique fil.
Si les paquets sont retenus sous le socket sans être jetés, cet envoi attend sans
limite. Le tunnel ne transporte plus rien, aucun événement ne remonte, et une
demande d'arrêt n'est jamais traitée. L'adaptateur natif garde une copie du
socket de transport protégé et s'en sert de deux façons :
- **pendant la connexion :** une surveillance suit les battements que le Core
  émet chaque seconde (`clock_tick`). Quinze regards de suite sans battement,
  tunnel connecté, comptent comme une interruption récupérable
  (`openvpn_reconnect_required`) et lancent la reprise habituelle ;
- **à l'arrêt :** si le fil du Core n'a pas fini au bout de 3 s, l'adaptateur
  coupe ce socket (`shutdown`) ; il le coupe aussitôt quand ce fil a déjà été
  signalé figé. L'envoi bloqué échoue, et l'arrêt se termine bien avant les
  10 s qu'Android lui accorde.

Les requêtes d'état au moteur (connexion, compteurs) n'attendent jamais plus de
2 s derrière un démarrage ou un arrêt en cours : une session dans cet état est
rapportée non connectée. Une défaillance publiée après une demande d'arrêt de
l'app appartient à cet arrêt, qui la rapporte lui-même : elle ne lance pas de
reprise. De même, l'état que lit l'app (`getState`, au démarrage, au retour au
premier plan et chaque seconde pendant la connexion) n'attend pas plus d'une
seconde une commande en cours, par exemple une connexion lancée par la tuile ou
une reprise système jusqu'à sa poignée de main : il rend alors le dernier état
publié. Les autres lectures de la restauration du démarrage suivent la même
règle : la révocation OpenVPN enregistrée est alors lue telle quelle, et la
réécriture de la session qui vient d'être lue, qui ne changerait rien, répond
sans attendre. Une écriture qui change la session attend toujours son tour.

Après la mort du processus, Android ne relance pas le service VPN qu'il a déjà
délié. Un service sans liaison ni premier plan, `SystemVpnResumeSentinel`
(START_STICKY), est donc démarré tant qu'une mort serait suivie d'une reprise :
Android 10 ou plus, état de reprise prêt, aucune commande d'arrêt ni perte du
service en cours, et soit le VPN permanent constaté pendant que le tunnel est
connecté, soit une reprise qui attend le réseau avant de rien réserver (relance
ou démarrage par Android, voir plus bas).
Une commande d'arrêt le désarme dès sa réception. Relancé par Android, il
vérifie d'abord sans rien écrire ni afficher l'état, la session, l'identité,
le consentement et l'absence d'un autre VPN.

Sans réseau physique validé, la relance attend ensuite le réseau sans délai
limite. Elle abandonnait après 30 s, et rien ne la reprenait au retour du
réseau : le trafic sortait alors hors du VPN (campagne du 26/11/2026, N4).
Pendant cette attente :
- le service VPN tourne au premier plan : Android ne met pas le processus en
  veille, ne le gèle pas et lève ses blocages réseau (Doze, économiseur de
  batterie) ;
- l'état publié et la notification disent que le trafic n'est pas protégé,
  sauf blocage des connexions sans VPN connu par le réglage (voir plus haut,
  Android 8 et plus), et la notification et la tuile disent « En attente de
  réseau » (campagne VM du 28/11/2026, E1, voir plus haut) ;
- Android répond au service, qui n'a établi aucun VPN, que le VPN permanent et
  le blocage sont inactifs, sans le savoir. Sans VPN établi par l'app (voir
  plus haut : aucun tunnel, ou un tunnel encore dans sa poignée de main, en
  cours d'arrêt ou sans interface), l'état publié ne reprend jamais ces
  « inactif » d'un service qui tourne, quels que soient l'état affiché et ce
  qui tient ou a laissé ce service : cette attente, celle du démarrage par
  Android, la poignée de main d'une connexion (essai d'une reprise, connexion
  explicite ou de la tuile, OpenVPN comme WireGuard), l'erreur d'une reprise qui
  échoue pour de bon en gardant son service pour le VPN permanent d'Android
  (identité WireGuard invalide, session expirée, aucun état prêt au démarrage
  par Android), l'erreur d'une connexion explicite dont le moteur l'a démarré,
  et ce qui remplace ces états sans établir de tunnel (déconnexion interne,
  changement de lieu, renouvellement refusé, nouvel essai qui échoue). Il dit
  alors ce que disent les réglages, ou « inconnu » (le VPN permanent, sur
  Android 12 et plus). Seul « actif » vient toujours d'Android. Sans service, l'état publié
  dit « inconnu », sauf pour ce que la reprise affiche sans tunnel, où les
  réglages répondent encore : cette règle-là suit l'état affiché, pas la tâche
  de la reprise ni la présence du service, jusqu'à l'état qui le remplace
  (« Déconnecté », connecté, état d'une commande, erreur d'une perte du service,
  fin de session), donc aussi pendant le nettoyage qui arrête le service
  d'attente. Ce service s'arrête avant l'état « Déconnecté » qui termine
  l'attente, et un « Déconnecté » publié pendant qu'il tournait encore
  (« Annuler », déconnexion interne) est publié de nouveau une fois ce service
  arrêté, avec ce qui est connu sans lui. Une relecture (démarrage à froid,
  retour au premier plan) n'affiche donc jamais « Protection système inactive »
  tant que FuzeVPN reste dans les réglages le VPN permanent avec blocage ;
- l'état de reprise reste prêt et la relance reste armée : une nouvelle mort
  pendant l'attente est suivie de la même reprise (il en va de même de
  l'attente du démarrage par Android, voir plus bas). La relance n'arme qu'une
  fois le service au premier plan, car Android refuse le démarrage de la
  sentinelle à une app inactive ; un service en retard (fil principal occupé)
  est attendu, et la relance est armée de nouveau dès qu'il tourne ;
- une commande explicite ou la fin de session y mettent fin aussitôt.
  « Annuler » et « Se déconnecter » l'arrêtent dans l'app, même quand le VPN
  permanent est inconnu (ailleurs, un VPN permanent inconnu envoie l'arrêt dans
  les réglages d'Android) : une reprise sans tunnel n'a rien que les réglages
  puissent couper, et l'attente y continuerait (voir la limite connue
  ci-dessous). Le service s'arrête avec elle, et rien n'est restauré ensuite.
  Sur Android 8 et 9, l'app ne peut arrêter aucun service : l'arrêt dans l'app
  termine la reprise, mais le service du VPN permanent reste au premier plan
  avec la notification « Action requise dans les réglages Android ».
  Il en va de même jusqu'à l'état qui remplace ce que la reprise affiche,
  service d'attente déjà arrêté ou non : pour l'erreur d'une reprise qui garde
  son service (Flutter confie au natif l'arrêt de toute erreur, qu'elle ait
  laissé un tunnel ou non), pour le « Déconnecté » qui vient de terminer l'attente quand
  l'arrêt que Flutter a envoyé pour elle arrive après lui, ou quand Flutter
  l'a déjà lu mais que l'écran montrait encore « Annuler » (Flutter confie au
  natif l'arrêt demandé depuis un « Déconnecté », sauf pendant sa propre
  connexion, et depuis une connexion qu'Android n'a pas encore établie, essai
  d'une reprise compris), et pour un clic sur la tuile. Sur Android 8 et 9, une fois la reprise terminée,
  « Se déconnecter » de son erreur ouvre en revanche les réglages VPN
  d'Android, comme avant le suivi de cette erreur : l'app n'y arrêterait pas
  le service gardé. Cette exception ne vaut que pour cette erreur et pour ces
  versions : à partir d'Android 10 l'arrêt reste dans l'app, comme, sur
  Android 8 et 9, celui du « Déconnecté » qui a terminé l'attente et celui
  d'une reprise qui tourne encore, son moteur déjà lancé ou non (sinon l'arrêt
  serait suivi d'une restauration). Un « Déconnecté » qui n'a terminé aucune reprise suit la
  réponse d'Android (sans service : inconnue, donc les réglages). Le
  démarrage du VPN permanent par Android la remplace et reprend ce service, sans
  afficher « Déconnecté » entre les deux, même pendant le nettoyage de la
  relance (qui décide et publie « Déconnecté » en une étape avec ce
  démarrage) ; s'il se termine avant d'avoir rien
  affiché, il retire l'attente affichée. Ce démarrage par Android ne réserve
  rien sans réseau, comme au démarrage de l'appareil : il poursuit l'attente
  avec le service qu'Android a démarré, l'état prêt et la relance armée, et une
  nouvelle mort pendant la suite de l'attente est suivie de la même reprise
  (voir « Démarrage par Android sans réseau » plus bas). Il remplace aussi
  une relance qui n'a rien réservé jusqu'à la fin de son nettoyage, au lieu
  d'être refusé pendant ce nettoyage, y compris quand sa réservation a été
  refusée ou n'a pas pu être écrite (l'état reste prêt) ; une fois ce nettoyage
  fini, la relance ne retient plus sa place. Rejoué après l'arrêt du service
  d'attente, il n'est accepté qu'à ces conditions, avant qu'un service soit
  lancé pour lui, et reprend de même l'attente affichée, même quand une
  commande a terminé la relance. Chaque démarrage accepté exécute son
  nettoyage, même annulé avant d'avoir commencé.

La relance qui trouve un réseau à son premier regard n'attend pas : la
réservation regarde de nouveau le réseau sous le verrou du tunnel, juste avant
de rien lire ou écrire. Un réseau disparu entre les deux regards ramène la
relance à l'attente avec son service, son état affiché et la relance armée,
jamais à une attente sans service ni état.

Le réseau revenu, la réservation vérifie tout de nouveau : état, session,
identité, consentement, absence d'un autre VPN et VPN permanent (là où Android
le dit), avant toute préparation. Un autre VPN, le VPN permanent passé à une
autre app ou un état qui n'est plus prêt arrêtent la relance sans rien réserver
ni préparer : le service lancé pour l'attente s'arrête, et sa notification avec
lui. Sinon, la relance réserve l'état, démarre le moteur puis suit la reprise
système. Entre la validation du réseau par Android et la poignée de main
(quelques secondes), aucun tunnel n'existe encore : seul le blocage des
connexions sans VPN retient alors le trafic. Rien n'est restauré sur Android 8
et 9 ni dans le runtime de debug, ni, hors de l'attente du démarrage par
Android (voir ci-dessous), sans VPN permanent constaté pendant la connexion (sa
désactivation pendant l'attente n'est vue que sur Android 10 et 11, voir la
limite connue) ; une reprise
interrompue par une nouvelle mort après la réservation n'est pas retentée.

Démarrage par Android sans réseau (audit du 9/12/2026, A3). Le démarrage du
VPN permanent par Android (démarrage de l'appareil, service relancé par
Android) attend de la même façon : sans réseau, une fois l'état lu prêt, la
session et l'identité lues et le consentement vérifié, il affiche l'attente
(« En attente de réseau ») sur le service qu'Android a démarré, sans rien
réserver ni admettre. L'état reste prêt, et la relance est armée pendant cette
attente à partir d'Android 10, même quand Android ne dit pas encore le VPN
permanent actif (aucun tunnel n'est établi) : une extinction ou une mort du
processus pendant l'attente est suivie de la même reprise, par le démarrage
suivant d'Android ou par la relance. Sur Android 8 et 9, rien n'est armé :
seul le démarrage suivant d'Android reprend, ce que l'état resté prêt permet.
Le réseau revenu, le pont revérifie sous le verrou du tunnel l'état, la session,
l'identité, le consentement et le réseau. Avant chaque préparation, y compris
la première après déverrouillage, il abandonne si un autre VPN transporte
désormais le trafic de l'app ou si le réglage lisible ne désigne plus FuzeVPN.
Le service d'attente peut survivre à ce changement. L'état reste alors prêt.
Sinon, le pont réserve l'état, ce qui désarme la relance jusqu'à la preuve du
tunnel. Chaque tentative après réservation revérifie aussi le choix du VPN.
Si ce choix a changé, la reprise interrompue garde sa réservation et demande
une nouvelle connexion explicite.
Un réseau disparu entre le réveil de l'attente et ce regard ramène à
l'attente, sans rien réserver ni afficher de nouveau. Une commande explicite,
la fin de session ou la perte du service terminent cette attente comme toute
reprise ; quand la commande laisse l'état de reprise en place, le
« Déconnecté » qui la termine relit cet état (prêt), au lieu de garder
l'attente affichée. Un second démarrage par Android pendant l'attente est
refusé comme pendant tout démarrage en cours.

Le service lancé pour l'attente s'arrête dès que l'attente finit sans tunnel,
sans reprise en cours et sans rien d'autre à afficher, quel que soit l'ordre
dans lequel finissent l'attente et la commande qui l'a arrêtée : une
déconnexion interne de l'app (changement d'identité, appareil révoqué), qui
garde le service et affiche « Déconnecté », ne le laisse plus au premier plan.
Une connexion explicite qui l'a repris le garde, connectée ou avec son erreur.

Limites connues, sur Android 12 et plus : Android ne laisse pas lire quelle app
est le VPN permanent (`always_on_vpn_app`), et il répond au service sans VPN
établi que le VPN permanent est inactif, avant comme après un changement. Elles
valent pour l'attente de la relance comme pour celle du démarrage par Android.
- Si l'utilisateur retire FuzeVPN du VPN permanent pendant l'attente puis active
  une autre app VPN qui n'établit son interface qu'une fois le réseau revenu,
  rien ne la voit : la préparation de FuzeVPN au retour du réseau lui retire
  alors son autorisation. Il faut un VPN établi pour qu'Android le dise (une
  interface sans tunnel pendant l'attente le permettrait).
- Si l'utilisateur retire seulement FuzeVPN du VPN permanent pendant l'attente,
  sans autre app VPN, rien ne le signale à l'app : son service d'attente n'est
  lié à rien qu'Android révoque, et `VpnService.prepare()` prépare de nouveau,
  sans rien demander, l'app déjà consentie. Au retour du réseau, la relance
  restaure donc le tunnel, alors que le VPN permanent est désactivé ; l'attente
  peut avoir duré des heures (elle durait 30 s au plus avant la correction de
  D1). Le blocage lisible ne suffit pas à le voir (il ne bouge pas s'il était
  déjà inactif), et le pont n'en tire aucune heuristique. Android 13 et plus
  envoient à l'ancienne app un événement `VpnManager`
  (`CATEGORY_EVENT_ALWAYS_ON_STATE_CHANGED`) ; FuzeVPN ne déclare aucun service
  pour le recevoir. Pour arrêter l'attente : « Annuler » dans l'app, qui l'arrête
  sans passer par les réglages d'Android. Une fois connecté, le tunnel s'arrête
  comme d'habitude (« Se déconnecter »).

Quand le processus meurt pendant qu'Android délie son service VPN,
ActivityManager retire ce service du processus mort sans l'arrêter. Sa fiche
reste au premier plan, sans processus, avec la dernière notification du
processus mort : « Reconnexion… · trafic bloqué » sans aucun tunnel, même
après « Déconnecté » (campagne du 26/11/2026, N4). Le service VPN que lance le
processus suivant reprend cette fiche et remplace la notification. Sinon, au
démarrage du processus, une fois traité ce que le fil principal avait en
attente, et sans tunnel ni reprise en cours, le pont arrête cette fiche. Android
ne la liste jamais à l'app : `getRunningServices` ne montre à une app que ses
services qui ont un processus. Le pont arrête donc, par son composant, chaque
service VPN de l'app qu'aucun de ses processus ne fait tourner : `stopService`
retrouve la fiche laissée par le processus mort, et Android la retire avec sa
notification ; sans fiche, il ne fait rien. Une relance qui se termine sans
restaurer fait de même. Rien n'est arrêté tant qu'un service VPN tourne dans le
processus, ni un service qu'Android y a déjà créé quand le pont lit la liste (il
est listé avec ce processus avant même son `onCreate`).

Android ne laisse pas lire la liste et arrêter d'un seul geste. Si Android
démarre son VPN permanent entre les deux (FuzeVPN choisi de nouveau dans les
réglages), il crée le service dans ce processus, et l'arrêt du pont l'arrête
avec lui ; Android ne renvoie pas ce démarrage. Il n'est pas perdu : le service
l'a reçu (`onStartCommand`), et le pont compte chaque démarrage d'Android avant
de rien poster. Quand l'arrêt a trouvé une fiche, le fil principal traite
d'abord ce qu'Android lui a envoyé avant l'arrêt (création, démarrage, puis
arrêt du service), un service créé entre-temps est attendu jusqu'à son
`onDestroy()`, puis le pont relance ce démarrage avec un service à lui, comme
s'il était arrivé juste après. De même, un démarrage d'Android qui atteint le
service d'attente pendant que la relance l'arrête est différé à la fin de cet
arrêt, puis relancé de la même façon : il n'est plus refusé, ni tué avec le
service (deux `vpn_host_destroyed`). Pas après une commande ou une perte du
service survenue pendant l'arrêt, ni par-dessus le VPN d'une autre app.

Limite : sur Android 15 et plus, un redémarrage qu'Android a seulement
programmé pour un service qu'il avait démarré lui-même (START_STICKY, processus
mort avant `establish()`) n'a pas encore de processus quand le pont lit la
liste. Il ressemble alors à une fiche laissée par un processus mort, et l'arrêt
l'annule. Un état RESERVED n'est jamais repris de toute façon : seule l'erreur
qu'aurait affichée ce redémarrage est perdue. Un état resté prêt (mort pendant
l'attente du réseau, avant toute réservation) n'est pas perdu non plus : la
relance, armée pendant cette attente, passe avant ce nettoyage.

Ce nettoyage demande que le processus redémarre. Sans VPN permanent armé, seul
un autre composant le relance (la tuile Réglages rapides, si elle est ajoutée)
ou l'ouverture de l'app : sans tuile, la notification périmée reste jusque-là.

Android 10 à 13 abandonnent parfois ce redémarrage quand un autre composant (la
tuile, une tâche d'une bibliothèque) relance d'abord le processus (observé sur
Android 11 à 13). Tant que la sentinelle est armée, une tâche JobScheduler en
attente (`SystemVpnRestartMark`, jamais exécutée avant 30 jours) la marque.
Chaque démarrage du processus consomme cette marque et lance la même reprise,
sur Android 11 ou plus, si le processus principal vient de mourir (2 min au
plus) d'une mort qu'Android fait suivre d'un redémarrage : plantage, signal,
mémoire, ANR, ressources, permission retirée ou fournisseur mort. Un arrêt forcé
annule la marque, même processus déjà mort ; un démarrage d'appareil l'efface.
Android 10 n'enregistre pas la raison d'une mort : seule la sentinelle y reprend.

La tuile Réglages rapides reconnecte ce dernier profil validé sans nouvelle
préparation par l’API, sauf renouvellement d’un certificat OpenVPN à échéance.
Elle ouvre
l'application lorsqu'une préparation ou un consentement VPN est requis, ou
quand ce renouvellement est refusé. La déconnexion du compte et la suppression de
l'identité invalident ce raccourci. Le runtime Maven de debug ne propose pas
le mode VPN permanent.

## Mode furtif et protocole Automatique

Dans Connexion > Options avancées > Protocole, l’app présente toujours les
cinq mêmes choix, dans cet ordre : Automatique, WireGuard, OpenVPN,
[AmneziaWG](#amneziawg-direct) et Furtif (`ProtocolOptions.order`). Chacun
porte une description de ce qu’il apporte, pas de son fonctionnement. Un
choix que l’emplacement ou le compte n’offre pas reste listé, libellé
« indisponible » et inactif : l’offre Furtif est décidée par l’API pour
chaque compte. La préférence `fuzevpn.preference.ui.selected_protocol`
conserve le choix de l’utilisateur. Une valeur inconnue ou absente vaut
Automatique. Une connexion réussie laisse ce choix intact.

| Choix | Ordre des essais au même emplacement |
| --- | --- |
| Automatique (par défaut) | WireGuard direct, puis AmneziaWG, puis Furtif. Chaque étape nécessite son profil et ses accès. Le premier succès arrête la séquence. |
| WireGuard | WireGuard direct uniquement. |
| OpenVPN | OpenVPN uniquement, sur sélection manuelle. |
| AmneziaWG | AmneziaWG 3.1 uniquement, aux emplacements compatibles. |
| Furtif | WireGuard via les entrées furtives, dans l’ordre de l’API. Aucun essai direct. |

**Préparation.** Dès que la session autorise l’accès VPN et que l’API a
fourni le catalogue et les appareils, `lib/app_controller_preparation.dart`
prépare les profils en arrière-plan, quel que soit le mode choisi. L’app
réévalue les besoins au retour au premier plan et à l’actualisation des
données du compte. Si l’utilisateur se connecte pendant l’inscription du
premier appareil, la connexion attend le rattachement en cours pour éviter
deux inscriptions. La préparation ne démarre aucun tunnel.

1. Pour un nouvel appareil, l’app inscrit WireGuard à l’emplacement choisi.
   Sur un appareil existant, elle réutilise son identifiant et rattache
   WireGuard si nécessaire via `POST /v1/devices/{id}/profiles/wireguard`.
2. À un emplacement compatible, elle prépare le profil AmneziaWG sur le
   même appareil via `POST /v1/devices/{id}/profiles/amneziawg`. Les deux clés
   sont distinctes et les deux profils occupent ensemble une place dans le
   quota. La préparation ne déplace aucun appareil.
3. Dès que WireGuard est actif, l’app peut obtenir ses entrées furtives.
   Cette demande est indépendante du succès d’AmneziaWG. Une entrée
   furtive mène au nœud du profil WireGuard de l’appareil, y compris
   lorsqu’elle utilise un relais.

**Profil préparé sans réponse.** Un réseau qui bloque le VPN, un appareil
retiré depuis un autre téléphone et un nœud qui a changé d’adresse ou de clé
donnent le même échec (`wireguard_handshake_timeout` ou
`stealth_handshake_timeout`). Après cet échec, l’app relit une fois la liste
des appareils, puis redemande les profils WireGuard et AmneziaWG de cet
emplacement. L’ancien profil reste en place tant que l’API n’a pas répondu.
Si l’appareil n’est plus dans la liste, ses profils sont écartés, l’app dit
qu’il a été retiré du compte et l’appui suivant l’inscrit de nouveau, ou annonce
la limite d’appareils. Chaque échec donne lieu à une seule vérification. Si elle n’a pas pu se faire, l’appui
suivant s’en charge, dans la limite de quatre secondes. Il en va de même pour un
emplacement gardé alors que le catalogue ne le propose plus. Un emplacement
sans WireGuard n’est pas préparé en arrière-plan : dès que la liste est relue,
l’appui suivant redemande le profil et se connecte avec lui.

**Appareil retiré ailleurs.** Une liste lue avec succès qui ne contient plus
l’appareil courant annonce son retrait une fois : au lancement, à
l’actualisation ou après un échec. L’avis remplace l’échec de connexion qu’il
explique, jamais un autre avis. Si un tunnel tourne, il demande de l’arrêter ;
l’app ne l’arrête pas d’elle-même.

**Disponibilité de Furtif.** Le moteur
[Xray-core](NATIVE_DEPENDENCIES.md#moteur-furtif-xray-core) doit atteindre
la version minimale de l’offre (`min_version`). L’app tient compte des
emplacements annoncés (`location_ids`), de l’appareil courant et des
accès encore valables (`valid_until`). Si le mode enregistré est Furtif
et qu’il est indisponible, la connexion échoue sans changer de mode.
Trois états en découlent (`_stealthOffer`) :

- refusé : application sans moteur, moteur trop ancien, appareil refusé,
  connexion au compte exigée, API sans ce mode ou offre fermée
  (`available: false`). Le choix et « Se connecter » sont inactifs ;
- inconnu : offre pas encore lue, ou `409 stealth_unavailable` sans accès encore
  valables. Le choix reste actif et la connexion suivante redemande l’offre ou
  les entrées. L’app ne propose ni n’utilise Furtif d’elle-même, et un tunnel
  en place n’est pas quitté pour un emplacement Furtif ;
- offert.

Un moteur trop ancien (minimum de l'API plus
élevé, ou `409 stealth_engine_outdated`) fait afficher dans les options qu'une
mise à jour est nécessaire. Les deux liens de mise à jour ouvrent la fiche
Google Play si Android identifie Play comme installateur. Sur Fire TV, pour
un APK installé directement ou si l'installateur est inconnu, ils ouvrent le
guide des APK du projet en français ou en anglais. Le guide indique les
canaux de mise à jour et les contraintes de signature. Ce choix du lien ne
change pas les droits de facturation.

**Offre et accès.** À chaque ouverture de session, démarrage et retour
au premier plan, l’app vérifie l’offre par `GET /v1/me/stealth`. Un
`404` indique une API antérieure au mode furtif. Un
`409 account_login_required` suspend l’offre jusqu’à une lecture réussie.
Sur erreur temporaire, l’app conserve les informations disponibles.

Avec une offre compatible (`available: true`, version du moteur suffisante),
l’app demande les entrées par `POST /v1/devices/{id}/stealth` pour l’appareil,
l’emplacement et la destination WireGuard (`IPv4:51820`). Elle renouvelle
les entrées quand la cible change ou à partir de `refresh_after`, par le
tunnel s’il est ouvert. Elle cesse de les utiliser à `valid_until`. Aucune
demande ne part pendant une migration d’emplacement.

Après l’échec de tous les candidats (`stealth_handshake_timeout`), l’app
peut anticiper le renouvellement une fois. Si les mêmes entrées et les
mêmes identifiants reviennent, elle attend `refresh_after`.

| Réponse à la demande d’entrées | Traitement |
| --- | --- |
| `404` ou `409 device_not_wireguard` | Effacer les accès, suspendre les demandes pour cet appareil et relire une fois la liste des appareils. |
| `409 stealth_unavailable` | Conserver les accès encore valables. Réessayer à une occasion ultérieure. |
| `409 stealth_engine_outdated` | Inviter à mettre à jour l’app et suspendre les demandes avec ce moteur. |
| `409 account_login_required` | Appliquer la même règle que pour l’offre. |
| `invalid_json` ou `invalid_stealth_request` | Bloquer la répétition de la demande invalide. |
| `409 account_changed_concurrently` | Réessayer immédiatement une fois. |
| `429` | Respecter `Retry-After` ou attendre 60 s s’il manque. |
| Erreur temporaire du serveur ou du réseau | Garder les accès valables pour une tentative ultérieure. |

**Cache chiffré.** Les configurations WireGuard et AmneziaWG sont stockées
séparément dans la portée du compte. Pour réutiliser un profil préparé,
Android vérifie le protocole, le compte, l’appareil, l’emplacement et
l’empreinte de la clé locale correspondante. Ces deux configurations
restent distinctes du dernier profil de connexion validé pour la tuile et
la reprise système. Si le serveur confirme le retrait d’un profil, l’app
écarte sa configuration. Le retrait de WireGuard invalide également les
entrées furtives associées.

Pour les entrées furtives, Flutter vérifie la réponse puis en remet le corps
brut au natif, qui la vérifie de nouveau (même `device_id`, appareil courant), la
rattache à la cible et la range, chiffrée, dans le créneau
`fuzevpn.stealth.current` de la portée du compte, avec les secrets porteurs qui
ouvrent les entrées (UUID VLESS, clé publique et `short_id` REALITY). Flutter
n'en relit que des métadonnées : emplacement, destination, `refresh_after`,
`valid_until` et une empreinte. Ce créneau, unique par compte, fait partie de la
session : la purge de fin de session l'efface. Il l'est aussi quand l'appareil
courant change ou est effacé, quand l'identité du compte est supprimée, après
un `404` ou un `409 device_not_wireguard`, et quand l'enregistrement relu est
illisible.

**Ordre des entrées.** Le pair WireGuard envoie ses datagrammes au moteur
Xray local sur `127.0.0.1`. Chaque nouvelle séquence furtive commence à la
première entrée de la réponse (`policy.order: as_listed`), même si le dernier
succès passait par un relais. Le client parcourt les entrées dans cet ordre,
le nœud d’abord puis les relais. Pour chaque entrée, il essaie REALITY sur
TCP brut (`vless-reality-raw`) puis XHTTP (`vless-reality-xhttp`) quand
proposé. Pour chaque transport, IPv4 précède IPv6 si l’entrée dispose
d’IPv6 et que le réseau physique a une route IPv6 par défaut. Les trois
entrées possibles donnent au plus douze candidats. Si aucun port local
n’est libre, Furtif échoue avec `stealth_engine_unavailable`.

**Connexion et gel initial.** Chaque essai direct et chaque candidat
furtif disposent d’environ 8 s après démarrage pour obtenir une poignée
de main du pair attendu. En mode furtif, le compteur de réception de la
sortie Xray permet d’écarter un paquet tardif du chemin précédent. Une
fois la poignée de main obtenue, le pont publie l’état connecté. Une
connexion furtive porte `transport: stealth`. L’interface indique le mode
utilisé, même avec la préférence Automatique.

Juste après la connexion, le pont surveille la progression du trafic reçu.
Au besoin, il lance en arrière-plan des sondes HTTPS sans authentification
vers `GET /healthz` à travers le réseau VPN du profil, au début du suivi,
puis après 5 et 10 s. Le statut HTTP n’entre pas dans la preuve de connexion.
Si les envois restent sans réponse pendant environ 15 s, le client considère
l’essai comme bloqué et passe au prochain essai autorisé. Un tunnel au
repos sans envoi et un relevé de compteurs manquant ne suffisent pas à
conclure à un gel. Pendant une même séquence furtive, le pont poursuit
au candidat suivant. Un changement de réseau interrompt ce suivi initial.
Les [essais sur téléphone](DEVELOPMENT.md#essais-sur-téléphone) doivent
encore permettre d’ajuster ces deux délais.

**Mémoire des blocages.** Le pont retient en mémoire les échecs de
WireGuard direct et d’AmneziaWG pour le compte, l’appareil, l’emplacement
et le réseau physique en cours. Automatique saute les étapes bloquées au
prochain démarrage. Un changement de réseau physique Android
(`INTERNET` et `NOT_VPN`), la perte puis le retour du réseau ou 24 h
écoulées depuis le premier blocage rétablissent l’ordre initial. Un
redémarrage du processus efface aussi cette mémoire. Les échecs hors
réseau ou pendant un changement de réseau ne marquent aucune étape.
Si les blocages excluent toutes les étapes encore disponibles, le pont
rétablit l’ordre initial. Une sélection manuelle ignore ces blocages.
Sur iOS, un protocole qui échoue à la connexion, ou que le suivi des données
juge figé juste après la connexion ou après une reprise, n’est retenu qu’une
fois une autre étape réussie sur le même réseau. Un protocole quitté après 20 s
sans aucune réponse, poignée de main comprise, ne l’est pas : le réseau a pu
être coupé un moment. Si toutes les étapes échouent, les blocages de ce lieu sont oubliés : le
serveur ou le réseau était en panne. Une autre passerelle, ou un changement
compté par l’extension pendant que l’app était suspendue, compte comme un autre
réseau (voir [IOS.md](IOS.md)).
Un blocage vaut pour l’adresse et la clé publique du nœud essayé :
si le profil en reçoit d’autres, l’étape est de nouveau tentée. Exception :
pour un tunnel retrouvé après un relancement de l’app, l’extension ne redonne
que le nom du protocole figé. L’étape est alors sautée quel que soit le nœud,
jusqu’au changement de réseau ou pendant 24 h.
Le pont ne conserve aucun
SSID ni aucun rang de relais pour les prochains essais.

**Reprise du tunnel.** En cas de perte du réseau physique, la reprise
furtive repart du premier candidat. Elle relit les accès conservés,
y compris ceux renouvelés depuis le dernier démarrage. Sans preuve, elle
essaie le candidat suivant après environ 8 s et applique une attente
croissante après chaque tour complet. Sans accès utilisable sous Furtif,
le tunnel existant reste en place (voir « Reprise Stealth sans accès
utilisable » dans les [corrections de reprise](#corrections-de-reprise-02774013)).

**Tuile, VPN permanent et reprise système.** Le dernier profil validé
conserve le mode demandé. Quand Automatique démarre depuis le profil
WireGuard, la tuile et la reprise conservent ce point de départ même
après un succès par AmneziaWG ou Furtif. Elles suivent le même ordre
de tentatives en tenant compte des blocages encore mémorisés.
Si seul AmneziaWG est prêt au premier démarrage, le profil chiffré
conserve le choix Automatique. Dès qu’un profil WireGuard est prêt sur
le même nœud, la tuile et la reprise le réintègrent à la séquence.
Pour un profil Furtif sans accès utilisable, la tuile invite à ouvrir
l’app et la reprise système signale `stealth_entries_unavailable`.
La préparation en arrière-plan ne remplace jamais ce dernier succès.
Sans tunnel, la tuile nomme le mode que son profil demande : « Prêt ·
Furtif · … » pour un profil Furtif, comme ce que lance son clic ;
« WireGuard » pour un profil Automatique, dont l’issue n’est connue
qu’à la connexion, ou direct ; AmneziaWG garde son nom. Un état qui
porte un protocole (connecté, en connexion, interrompu) nomme le sien.

**Connexion sans API.** Depuis l’app, `connectPreparedProfile` peut
démarrer un profil préparé avec une session locale utilisable et une
identité correspondante. Les étapes directes d’Automatique restent
possibles sans entrées furtives. Si seul le profil AmneziaWG est prêt,
Automatique peut utiliser ce profil. Le choix Furtif exige toujours des accès
valides pour l’appareil, l’emplacement et l’endpoint du profil WireGuard.
Un appareil « à vérifier » fait d’abord relire la liste, quatre secondes au
plus (voir [Déplacement et révocation](#déplacement-et-révocation)).
Un cache incohérent ou absent ne permet jamais d’emprunter la configuration
d’un autre appareil ou d’un autre nœud. OpenVPN conserve son parcours de
certificat et de renouvellement séparé.

Au démarrage à froid, l’écran de restauration peut proposer de se connecter
à l’emplacement enregistré tant que l’API ne permet pas de conclure sur le
compte : réseau muet, 429, 5xx ou réponse illisible à `GET /v1/me`, ou accès
d’une heure expiré dont le renouvellement échoue temporairement. L’accès local
doit être lié au compte de l’appareil, sans migration en attente, et encore
valide si la session n’est pas renouvelable. `readPreparedTarget` renvoie
uniquement les identifiants de compte, d’appareil et d’emplacement et le nom
de l’emplacement. Le pont vérifie de nouveau la cible au démarrage du tunnel.
L’app relance la lecture de `/me` après la poignée de main. Un refus explicite
du service (4xx autre que 429, renouvellement refusé) exclut ce parcours.

Pendant ces lectures, la page de démarrage montre l’état d’un tunnel déjà
actif et son bouton **Déconnecter**.

## Sessions renouvelables

Le serveur convertit la session de 30 jours d'un compte personnel en un accès
d'une heure et un droit de renouvellement de 365 jours (contrat
`session-renewal` de l'API). Le natif est le seul à faire tourner les jetons ;
Dart ne voit jamais le jeton de renouvellement.

- **Stockage.** L'accès garde son format `{access_token, expires_at}`. Deux
  créneaux propres au compte s'y ajoutent, purgés en fin de session :
  `fuzevpn.session.refresh` (droit de renouvellement) et
  `fuzevpn.session.renewal_pending` (demande en attente : route, jeton
  présenté, `request_id`). Les déconnexions que le serveur n'a pas encore
  confirmées vont dans `fuzevpn.session.logout_pending` (global, huit au plus),
  que la purge de fin de session ne touche pas.
- **Rotation (`SessionRenewal`).** La demande est enregistrée avant l'envoi et
  renvoyée à l'identique après un délai dépassé, une réponse perdue ou un
  redémarrage. Le nouveau couple, la suppression de la demande et le
  déplacement de la reprise système vers le nouvel accès forment une seule
  écriture atomique. Un seul `SessionRenewal` par processus (celui du pont,
  unique) et son verrou de renouvellement sérialisent conversion et
  renouvellement : une demande en attente est toujours reprise avec son propre
  `request_id`, jamais doublée par une autre. Ce verrou précède toujours le
  verrou du tunnel, et un chemin qui tient déjà le verrou du tunnel ne l'attend
  jamais. Une rotation retire aussitôt l'accès précédent : quand le
  renouvellement d'un certificat OpenVPN sans Flutter reçoit un `401` pour
  l'accès gardé, une rotation restée sans réponse est reprise (même
  `request_id`) et le renouvellement renvoyé une fois avec le nouvel accès ;
  si un autre renouvellement tient le verrou, la tentative échoue comme sans
  réseau et une reprise réessaie plus tard. Les échéances (accès, droit,
  `Retry-After`) se jugent sur la durée annoncée par le serveur et une horloge
  monotone qui compte la veille profonde (`elapsedRealtime`), pas sur
  l'horloge de l'appareil.
- **Canal.** Dart appelle `sessionUpgrade` après l'établissement d'une session
  personnelle (jamais pour un invité), `sessionEnsureFresh` au démarrage, au
  retour au premier plan, avant les opérations principales et, avec `force`,
  une seule fois sur un `401`. Une rotation retire aussitôt l'accès précédent :
  ce renouvellement forcé nomme l'accès refusé (`refused_access_token`), le
  natif n'en fait aucun si la session en tient déjà un autre et renvoie
  celui-ci, et Dart partage un seul renouvellement entre les `401` reçus pour un
  même accès. Un échec transitoire garde la session locale ; seuls un refus
  (`session_unauthorized`) ou un droit expiré (`session_refresh_expired`) la
  terminent.
- **Déconnexion.** Avant l'effacement d'une session (invitée ou restreinte
  comprise), Dart appelle `sessionLogout` avec l'accès qu'il tient. Sans
  attendre le verrou du tunnel ni celui de renouvellement, le natif écrit la
  déconnexion à présenter : le jeton de renouvellement stocké (toute génération
  suffit), sinon cet accès et l'accès stocké s'il diffère, avec le dernier
  jeton de renouvellement reçu par le processus quand celui stocké est
  illisible. Il répond `queued` une fois l'écriture faite,
  puis l'envoie sur un réseau physique si un tunnel de l'app existe (il
  s'arrête dessous), sinon par la route par défaut. Tout `2xx` la termine, un
  `401` (en-tête absent, défaut du client) l'abandonne ; toute autre issue la
  garde, renvoyée après 5, 10, 20… 300 s tant que le processus vit, puis au
  démarrage suivant. S'il n'a rien pu écrire, le natif répond `unsent` et Dart
  envoie lui-même la déconnexion avec son accès. Rien n'est affiché :
  l'effacement local ne dépend pas du serveur.
- **Natif seul.** Une session est utilisable localement si son accès est
  valable ou si son droit de renouvellement l'est : la tuile, la reprise
  système et la reprise OpenVPN fonctionnent après une heure sans l'app.
- **Côté Dart.** L'identité d'une session survit à la rotation de son accès ;
  une nouvelle session reste reconnue comme différente. La facturation et le
  diagnostic obtiennent un accès frais avant leurs envois.
- **Serveur sans le contrat.** Un `404` à la conversion, au premier envoi
  comme à un renvoi, garde la session classique et retire la demande en
  attente ; la conversion est réessayée au démarrage suivant.

## Stockage et confidentialité

Les jetons, identités et préférences persistantes passent par des opérations
Android typées. Le canal Flutter/Kotlin n'accepte pas un nom arbitraire de clé
de stockage. Les données sensibles sont chiffrées avec AES-GCM et une clé
protégée par Android Keystore. Les portées compte/appareil empêchent la reprise
d'une opération dans une autre session. Une portée de compte est nommée par une
empreinte de son identifiant, jamais par l'identifiant lui-même. L'indication
« adresse e-mail à confirmer » y est rangée et part avec la session ; celle
qu'une version précédente rangeait sous une clé globale nommée par le compte
est déplacée à sa première lecture, tant que la session admet des écritures,
et cette lecture efface aussi ces anciennes clés pour tous les comptes. Une fin
de session les efface également, tout comme un démarrage sans compte connecté.

Pour chaque compte, Android génère et chiffre localement deux clés privées
X25519 distinctes, une pour WireGuard et une pour AmneziaWG, lors de la
préparation de chaque profil. Seules les clés publiques sont envoyées à
l’API. La clé P-256 OpenVPN est non exportable. Le fournisseur XKey amont
délègue les signatures à Keystore. Activation, CSR, certificat, profil et clé
`tls-crypt-v2` ne doivent pas entrer dans des journaux, captures ou rapports.
Le raccourci de reprise référence l'identité chiffrée sans dupliquer ces secrets.
Les profils préparés et les accès furtifs, secrets porteurs compris, ont
leurs propres créneaux chiffrés dans la portée du compte et partent avec
la session (voir [Mode furtif et protocole Automatique](#mode-furtif-et-protocole-automatique)).

La déconnexion du compte retire le jeton et conserve l'identité chiffrée du
compte pour retrouver le même appareil ; une révocation réussie efface les
secrets concernés. Sur iOS, une suppression de compte acceptée ou
probablement traitée termine au contraire la session avec la cause
`deletedAccount`, qui efface toute la portée du compte dans la transaction de
fin de session (voir [Suppression de compte](ACCOUNT_DELETION.md#purge-locale-du-compte)). Le manifeste désactive la sauvegarde de l'application et le
trafic en clair. Une politique de build vérifie les permissions du manifeste
fusionné avant l'empaquetage.

## Diagnostics

Le pont Android identifie le tunnel par `amneziawg` pour l’interface.
Le schéma de diagnostic v1 accepte `wireguard`, `openvpn` et `unknown`.
Les rapports manuels et automatiques utilisent donc `unknown` pour
AmneziaWG. Ils excluent les clés et les paramètres du profil.

La référence affichée suit la forme `<étape> · <code stable>`, par exemple
`WG-STOP · wireguard_stop_timeout`. Le mapping est défini par
`_diagnosticStage()` dans `lib/app_controller.dart` et les erreurs API par
`lib/core/api_exception.dart`. Quand une erreur `500` porte un
`request_id`, la carte l'ajoute à la fin de la référence et le bouton **Copier**
le prend aussi : l'assistance s'en sert pour retrouver l'erreur sur le serveur.
Il disparaît avec le message et n'entre ni dans les journaux, ni dans les
rapports de diagnostic, ni dans le stockage.

| Étape | Origine |
| --- | --- |
| `WG-START`, `WG-SERVICE`, `WG-CONFIG`, `WG-IDENTITY`, `WG-HANDSHAKE`, `WG-STOP` | Démarrage, service, configuration, identité, handshake ou arrêt WireGuard |
| `WG-STEALTH`, `WG-CACHE` | Mode furtif (codes `stealth_*`) ou profil local indisponible (`cached_profile_unavailable`). Voir [Mode furtif et protocole Automatique](#mode-furtif-et-protocole-automatique). |
| `OVPN-SERVICE`, `OVPN-PROFILE`, `OVPN-TLS`, `OVPN-TUN`, `OVPN-CORE`, `OVPN-STOP` | Service, profil, TLS, interface TUN, Core ou arrêt OpenVPN |
| `VPN-AUTH`, `VPN-STORAGE`, `VPN-BRIDGE`, `VPN-STATE`, `VPN-STOP` | Autorisation, stockage, canal natif, état ou arrêt partagé |
| `API-HTTP-<statut>`, `API-NETWORK` | Réponse HTTP ou absence de réponse exploitable |
| `APP-*` | Erreur de coordination applicative |

`wireguard_stop_timeout` et `openvpn_stop_timeout` restent distincts.
`openvpn_core_status_error`, `openvpn_stopped_before_connected` et
`openvpn_connection_timeout` distinguent aussi les échecs avant connexion.
Le code original reste disponible même si plusieurs codes partagent une
traduction. Pour reproduire un défaut, relever ce code, le protocole, la version
et les étapes ; aucun secret n'est nécessaire.

Sur iOS, l'envoi décrit ci-dessous est coupé tant que le service refuse cette
plateforme : le rapport est seulement préparé et exporté (voir
[Envoi des diagnostics](IOS.md#envoi-des-diagnostics)).

Dans Compte > Diagnostics, l'envoi automatique des erreurs importantes est
désactivé par défaut. Le réglage chiffré contient l'empreinte du compte qui a
donné son accord. Au démarrage, seule une session restaurée et vérifiée par
`/me` pour ce même compte peut le réactiver. L'ancien booléen `true`, dont
le titulaire est inconnu, demande un nouvel accord. Une nouvelle admission
(connexion, inscription, Google, compte invité) retire l'accord en mémoire
puis dans le stockage. La purge de session efface aussi ce réglage.

Un refus coupe les envois automatiques dès l'appui. Le stockage tente à la
fois de poser un marqueur de refus indépendant et de supprimer l'accord
chiffré. Si les deux écritures échouent lors d'un refus manuel, l'écran
signale l'échec. Le même compte peut alors retrouver son ancien choix après
redémarrage. Un autre compte ne peut pas utiliser cet accord.

Le diagnostic manuel et sa case d'envoi sont indépendants. Un utilisateur
déconnecté ou invité peut préparer et exporter un rapport, mais ne peut pas
l'envoyer : la route exige un compte.
L'export utilise le sélecteur de fichiers Android et un JSON lisible.

Le rapport contient des champs et codes autorisés, des observations et des
contrôles explicitement réussis, échoués, inconnus ou non exécutés. Il exclut
logcat, traces d'exception brutes, paquets, adresses IP, noms de serveurs,
historique de navigation, identités, profils, certificats, clés et jetons.
Une information absente ne devient pas un succès ou une valeur zéro.
Les lectures de diagnostic ne reprennent pas le VPN et ne nettoient pas le
stockage.

| Livraison | Limite appliquée |
| --- | --- |
| Route et schéma | `POST /v1/diagnostics`, schéma 1, origine API du client et jeton de session courant |
| Rapport simple / complet | 8 Kio / 512 Kio maximum |
| Rapport complet | 1 000 événements sur dix minutes, 64 contrôles maximum |
| File en mémoire | 32 rapports, 2 Mio, durée maximale de 24 heures |
| Réessais | Trois tentatives par rapport, `Retry-After` partagé par la file du compte même après le dernier essai, attente croissante avec aléa, plafond de 30 tentatives par heure |
| Erreurs automatiques | Au plus un nouveau rapport par minute |
| Accusé de réception | `201` ou `200` validé, identifiant client inchangé et expiration annoncée à 30 jours |

L'UUID et le contenu sont figés avant l'envoi et réutilisés à l'identique lors
des reprises. Un changement de compte retire les rapports de la session.
Désactiver le consentement automatique retire ses envois en attente ; annuler
un envoi manuel arrête ses reprises, sans retirer une requête déjà reçue par
le serveur. Une erreur du collecteur ne crée pas elle-même un rapport, ne
révoque pas la session VPN et ne réduit pas la protection Android.

Les rapports et événements restent en mémoire jusqu'à un export explicite.
La collecte ne récupère pas les événements antérieurs au processus ni les
crashes système. Elle ne lance aucun test réseau actif ni réparation : les
sondes Internet, DNS, routage et certificat restent non exécutées. L'état
« connecté » ne prouve donc ni l'efficacité du blocage hors VPN, ni l'accès
Internet, ni la fraîcheur du handshake. Ces propriétés nécessitent les essais
sur appareil décrits dans [DEVELOPMENT.md](DEVELOPMENT.md).

## Corrections de reprise 0.2.7+74013

Un tunnel WireGuard déjà établi reste créé quand tous les réseaux physiques
INTERNET/NOT_VPN disparaissent. Son état public devient `connecting` avec
`wireguard_waiting_network`. Le retour du réseau produit `wireguard_recovering` :
une première mesure fixe le compteur reçu et le handshake de référence ; seul un
handshake plus récent ou une augmentation des octets reçus confirme la reprise.
L'envoi de paquets et un ancien handshake ne constituent pas cette preuve.
Une lecture échouée conserve l'attente. Aucun endpoint de contrôle ni appel API
n'est ajouté ; cette preuve du pair ne certifie pas toutes les destinations Internet.
La surveillance native continue sans interface Flutter, avec une mesure par seconde
pendant la reprise. Les événements d'une ancienne session ou instance sont rejetés.
Application, notification et tuile suivent ces états ; l'arrêt reste accessible.

Reprise Stealth sans accès utilisable (1.2.1). Un tunnel passé par le moteur
furtif sous la préférence Stealth a un troisième code de reprise,
`stealth_recovery_stalled` (statut `connecting`, transport `stealth`). Le pont
le publie quand une fenêtre entière de reprise s'est écoulée sans preuve et
qu'aucun accès Stealth stocké n'est utilisable (absent, passé `valid_until`, ou
d'un autre appareil, emplacement ou nœud). Il ne démonte alors rien :
l'interface VPN reste et retient le trafic, la sortie en place reste, le moteur
n'est pas appelé, l'état de reprise système reste prêt. Démonter le tunnel
laisserait sortir le trafic hors du VPN, sans action de l'utilisateur, dès que
le verrouillage Android n'est pas actif. Automatique n'est pas concerné : sans
accès utilisable, le même tunnel revient à son nœud.

Ce code compte comme une reprise WireGuard dans `VpnState.isWireGuardRecovery`
(Kotlin) et `VpnRuntimeState.isWireGuardRecovery` (Dart) : l'observateur natif
continue, la tuile reste active (« Reconnexion… · Stealth », un clic arrête),
l'accueil affiche « Reconnexion… » et « Annuler ». S'y ajoutent l'avis
« Stealth n'est pas prêt » (celui de `stealth_entries_unavailable` : posé une
fois par reprise, sans erreur enregistrée au diagnostic, retiré quand la
reprise finit) et le titre de notification « Ouvrez d'abord l'application »
au-dessus de « Reconnexion… · Stealth · trafic bloqué ». « Non protégé » n'est
jamais affiché : le trafic est bloqué.

Le pont ne met jamais fin à cet état de lui-même. Il finit par un arrêt par
l'utilisateur (« Annuler », tuile, réglages Android), par une preuve revenue
par la sortie en place (`connected`) ou par des accès redevenus utilisables,
que chaque redémarrage de la sortie relit (retour à `wireguard_recovering`).
Comme pour tout tunnel, la fin de session (déconnexion du compte, session
expirée ou refusée à son renouvellement) et la révocation par un autre VPN
libèrent aussi l'interface : la protection prend fin. Une attente de réseau le
suspend sans l'effacer : au retour en reprise il est redit aussitôt, tant
qu'aucune preuve n'est revenue. Flutter et la tuile arrêtent toujours le tunnel
avant de reconnecter.

Limites. L'app ne peut pas renouveler ses accès dans cet état : ses appels
passent par le tunnel, qui ne porte rien. Ouvrir l'app ne renouvelle donc pas
ces accès. Elle peut en revanche renouveler la session, que le natif envoie par
le réseau physique pendant une reprise : une session que le serveur refuse, ou
dont le renouvellement a expiré, prend fin et le tunnel avec elle, sans arrêt
demandé. Pour repartir, le seul geste utile est d'annuler, puis de se
reconnecter quand FuzeVPN est joignable, ce que ni le titre de notification ni
l'avis réutilisés ne nomment.
Sur un réseau où seul Stealth passe, annuler rend le seul tunnel qui pouvait
encore se reprouver. Hors verrouillage Android, Internet reste coupé jusqu'à
ce geste, comme pour un tunnel WireGuard direct qui ne revient pas, et la
notification est silencieuse. Si le processus meurt dans cet état, la reprise
système lit un profil Stealth sans accès utilisable et échoue pour de bon
(`stealth_entries_unavailable`, action requise). Un renouvellement natif des
accès à `refresh_after`, hors du tunnel, reste à prévoir.

Le chargement des favoris est indépendant de leur sauvegarde. Le démarrage attend
au plus quatre secondes, mais accepte une lecture tardive ; la nouvelle tentative
réutilise une lecture encore en cours. Avant une lecture réussie, les modifications
sont bloquées pour ne pas écraser des identifiants enregistrés mais inconnus.
Une erreur de lecture possède son propre message et une action de nouvelle tentative.
Les erreurs d'écriture conservent le retour au dernier ensemble durable.

Un échec se montre là où l'utilisateur regarde. Sur l'accueil, l'avis partagé
suit la carte de connexion, et la page défile juste assez pour le montrer quand
il change ; il n'est jamais placé au-dessus, car le bouton de connexion sortirait
alors de l'écran. Un compte sans abonnement y trouve un bouton vers l'offre. La
même règle amène à l'écran le refus d'une adresse ou d'un serveur SmartDNS et
l'échec d'enregistrement du rapport de diagnostic. Dans Compte, l'avis est loin
des actions : le retrait d'un appareil et la suppression du compte annoncent
leur échec dans une boîte, avec un nouvel essai, ou le support quand un nouvel
essai serait refusé de la même façon.

Dans Compte, l'actualisation des appareils annonce son échec de la même façon.
Un retrait confirmé pendant une connexion ou un changement d'emplacement n'envoie
rien : la boîte demande d'attendre et propose un nouvel essai. Un appareil que
l'API a retiré quitte la liste aussitôt. Quand la liste n'a pas pu être relue,
une ligne dit qu'elle n'est peut-être pas à jour, jusqu'à la lecture suivante.

Un avis d'échec part quand il ne vaut plus. Une lecture réussie des emplacements
ou des appareils retire l'avis posé par l'échec de cette même lecture, et aucun
autre. Fermer la page de connexion au compte retire le refus qu'elle affichait.
SmartDNS et le bloqueur oublient le refus du dernier changement quand leur état
est relu avec succès, sauf lors de la relecture que ce refus provoque.

Une zone d'annonce (`liveRegion`) entoure seulement le texte à lire : VoiceOver
annonce le libellé de ce nœud, vide si la zone contient aussi des boutons.

Les formulaires conservent e-mail et mot de passe en mémoire après une erreur et
la fermeture de sa notice. Les titres adaptent leur taille de base à la largeur
des mots avec les polices et la langue actives, jusqu'à 20 points minimum, sans
limiter le TextScaler d'accessibilité ni tronquer le texte.

## Observation réseau WireGuard 0.2.8+74014

À partir d’Android 12, la requête INTERNET/NOT_VPN inclut les réseaux des autres
UID (`setIncludeOtherUidNetworks(true)`). Android filtre autrement les callbacks
aux réseaux applicables à l’UID appelant, ce qui peut masquer le réseau physique
pendant un VPN. L’observation utilise les capacités reçues par callback, sans
lecture synchrone dans le callback. Le filtre conserve INTERNET, NOT_VPN,
TRUSTED et NOT_RESTRICTED.

Un observateur natif continue chaque seconde pendant toute la durée du tunnel
WireGuard établi. Il recoupe le cache des événements avec l’inventaire local
Android sur un worker IO ; une génération empêche ce recoupement d’écraser un
callback plus récent. Une lecture d’inventaire échouée conserve le cache. Cette
mesure couvre aussi les événements manqués et Android 8–11, où l’inclusion des
autres UID n’est pas disponible. Les statistiques du pair sont lues pendant la
reprise ; aucun trafic de sondage ni appel API n’est ajouté.

La durée de cet observateur dépend de la session et de l’instance du tunnel,
pas du compteur des commandes de préparation. Une commande annulée ne retire
pas la surveillance d’un tunnel encore actif. Un arrêt ou un remplacement
annule l’observateur et empêche une publication tardive. Les conditions de
preuve de reprise et les trois affichages introduits en 74013 restent identiques.

Références Android : [état réseau](https://developer.android.com/develop/connectivity/network-ops/reading-network-state),
[portée des UID](https://developer.android.com/reference/android/net/NetworkRequest.Builder#setIncludeOtherUidNetworks(boolean)).

## Chargement WireGuard différé 0.2.9+74015

Le contrôleur conserve un backend lazy synchronisé. La construction de GoBackend
charge libwg-go et initialise le runtime Go ; elle se produit désormais sur le
worker WireGuard lors du premier démarrage natif. La construction du bridge, les
lectures d’état au repos, les statistiques sans tunnel, l’arrêt sans tunnel et
les opérations de clé publique n’initialisent pas ce moteur. OpenVPN et
l’interface ne dépendent donc pas de sa compatibilité avec un pont ARM de VM.

Le runtime Go ARM64 1.24.3 lit MIDR_EL1 lorsque HWCAP_CPUID est annoncé. Le pont
ndk_translation 0.2.3 des VM Android 13 rejette cette instruction ; les VM
Android 12 atteignent une assertion de l’optimiseur lors de WireGuard. Cette
correction isole les parcours inutilisant WireGuard ; elle ne modifie pas Go,
les moteurs précompilés, les verrous ou les paramètres cryptographiques.
Le vrai moteur reste initialisé à la connexion WireGuard et les blocages de
traduction sont reproduits dans les VM : [Q010](VALIDATION.md#q010).
La recette ARM native est bloquée par l’absence d’environnement :
[Q011](VALIDATION.md#q011).

## Statuts lisibles avec texte agrandi 0.2.10+74016

FuzeAdaptiveText partage la mesure des mots entre les titres et le statut de
connexion. Le statut conserve sa taille de base lorsqu’il tient, y compris
avec le scaleur non linéaire Android 14 et suivants. Si un mot dépasse la
largeur intérieure de la carte, sa taille de base est réduite, au minimum
14 points pour les statuts ; les titres gardent leur minimum de 20 points.
La police, les fallbacks, la langue et le TextScaler actifs sont utilisés.
Le TextScaler n’est pas plafonné ou remplacé ; les espaces et retours à la
ligne restent naturels, sans ellipse ajoutée. La ponctuation accolée, notamment
l’ellipse déjà traduite de Reconnexion, participe à la largeur du mot.
Le libellé, la région sémantique live et les actions de connexion/arrêt restent
identiques. Les neuf statuts utilisent cette même présentation.
