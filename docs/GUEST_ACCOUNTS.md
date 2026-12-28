# Accueil et abonnements avec compte invité

> Cette page décrit le parcours Android avec Google Play. Pour iOS, voir la
> [connexion](IOS.md#google-et-turnstile), la [restauration d’un achat](APP_STORE.md#récupération-dun-invité)
> et la [suppression du compte invité](ACCOUNT_DELETION.md#compte-invité).

Audit de qualification du 14 octobre 2026 : [Q020](VALIDATION.md#q020), [Q022](VALIDATION.md#q022), [Q024](VALIDATION.md#q024), [Q025](VALIDATION.md#q025), [Q029](VALIDATION.md#q029).


Version source **1.4.0+80400**. Les contrats ci-dessous sont ceux attendus
par le client ; le backend et son état en production ne sont pas inclus ni
vérifiés par cette publication.

L’application permet de consulter les formules et de souscrire avec Google Play
sans saisir d’adresse e-mail ni de mot de passe FuzeVPN. Une identité invitée
existe néanmoins côté API : elle porte les droits, les appareils et la référence
opaque associée aux achats. Le serveur reste la seule autorité pour l’accès VPN.

Après activation, créer un compte est facultatif. Cette création demande
uniquement une adresse e-mail et un mot de passe. Elle transforme l’identité
invitée existante ; elle ne crée pas un second propriétaire de l’abonnement.

### Correction des sources du 19 octobre 2026 : reçu suspendu

La découverte et la restauration invitée incluent les abonnements Play
suspendus dans la lecture native. Le reçu acheté conserve son propriétaire
opaque d’origine et le booléen `suspended` ; cette information sert à retrouver
une identité et à la faire vérifier au serveur. Elle n’active ni ne transfère
un abonnement localement. Un reçu pending ou suspendu ne justifie pas un
nouveau paiement tant qu’il reste détenu. La session et le droit d’accès ne
proviennent que de la réponse API de restauration/vérification ; le corps de
requête ne substitue pas l’état client au jeton Play et à la preuve invitée.
Voir le [contrat de lecture et vérification](PLAY_BILLING.md).

Cette correction ne constitue pas une recette réelle de paiement suspendu ou
de restauration sur un autre appareil ; les limites datées du registre sont
conservées.

## Parcours de l’application

- Sans session récupérable : accueil FuzeVPN avec **Démarrer**, **Se connecter**
  et **Déjà acheté ?**.
- **Démarrer** ouvre une page présentant les forfaits `monthly` et `yearly` du
  produit `premium`. Les prix affichés viennent exactement du SDK Google Play.
  Aucun forfait n’est sélectionné d’avance. La session invitée est préparée
  après le choix, avant le lancement du paiement.
- Le client recherche les achats existants ou en attente avant un nouveau
  paiement. Un reçu permet de retrouver son propriétaire invité via l’API ;
  il ne permet pas d’attribuer arbitrairement le même achat à un autre compte.
- **Se connecter** ouvre l’identification FuzeVPN classique. Une connexion
  séparée depuis un invité valide le compte cible avant de quitter la session
  invitée ; elle ne fusionne aucun abonnement.
- **Déjà acheté ?** recherche les reçus détenus par le compte Google Play du
  téléphone et demande leur restauration vérifiée au serveur.
- Sur iOS, une session technique jamais activée ne cache pas l’abonnement payé
  par un autre invité avec le même compte Apple. **Déjà acheté ?** et le choix
  d’une formule présentent alors ce reçu au serveur, et la session technique
  n’est quittée qu’après sa réponse positive. Elle est gardée si elle possède un
  droit, un abonnement passé ou un achat à régler, ou si un tunnel est actif ou
  en cours de connexion.
- Sur iOS, quitter la page des forfaits avant l’ouverture de la feuille de
  paiement abandonne l’achat : la feuille ne s’ouvre plus. L’invité déjà demandé
  au serveur est conservé.
- Après un achat vérifié et un accès serveur actif : proposer **Créer mon
  compte** et **Plus tard / Utiliser mon VPN**. Le paiement en attente et une
  fenêtre de paiement simplement fermée ne constituent pas une activation.
- Une session invitée ouvre l’espace VPN après une activation confirmée par les
  droits serveur, ou si une activation antérieure a été conservée pour cette
  identité. La session technique créée avant le paiement ne suffit pas : sans
  activation, un paiement annulé suivi d’un retour revient à l’accueil initial.
  Le bouton **Démarrer** conserve son libellé après un retour depuis la connexion
  ou les formules. Dans Réglages, le profil invité
  indique **Compte non rattaché**, explique la restauration avec le même compte
  Google Play et propose **Créer mon compte**. Le bloc **Fuze Premium** reste
  disponible, notamment après expiration. Sur Android, la
  suppression d’un compte inscrit n’est pas proposée aux invités. Sur iOS,
  l’invité peut demander la [suppression de son compte](ACCOUNT_DELETION.md).
- Depuis **0.2.4+74010**, **Se connecter** dans les Réglages de l’invité ouvre
  une fenêtre dédiée avec email/mot de passe et Google. Elle permet de choisir
  un compte existant après vérification de sa session. Fermer la fenêtre ou
  échouer conserve l’invité ; une connexion réussie change de compte et ne
  transforme pas l’invité, ne fusionne pas les droits et ne transfère pas son
  abonnement. **Créer mon compte** conserve son parcours de conversion distinct.
  Pendant un travail invité, une connexion VPN ou une opération d’identité, le
  formulaire de la fenêtre est désactivé et dit pourquoi.

L’historique local d’activation sert uniquement à choisir l’écran d’entrée. Il
est conservé par identité dans le stockage protégé Android pour garder l’accès
aux réglages et au réabonnement après expiration, y compris après redémarrage.
Il n’accorde aucun droit VPN : les permissions serveur restent obligatoires.
L’annulation du paiement ou le retour n’effacent pas la credential invitée,
afin de reprendre le même propriétaire lors d’une nouvelle tentative.

## Contrat HTTP

Les réponses sensibles utilisent `Cache-Control: no-store`. Les trois méthodes
Android refusent un autre code de succès que celui documenté. Les jetons,
credentials, mots de passe et reçus ne doivent pas être journalisés.

| Route | Authentification et corps | Succès attendu |
| --- | --- | --- |
| `POST /v1/auth/guest` | Sans Bearer ; `guest_credential`, `terms_accepted`, `privacy_accepted` | **201** : `access_token`, `expires_at`, `user_id`, `identity_kind: guest` |
| `POST /v1/auth/guest/google-play/restore` | Sans Bearer ; `purchase_token`, `guest_credential` | **201** : même session et identité, `purchase_status` et `subscription` |
| `POST /v1/auth/guest/claim` | Bearer invité ; `email`, `password` uniquement | **200** : `identity_kind: registered`, `email_verified`, `verification_email_sent` ; aucun jeton de remplacement |

La credential doit être persistée avant la première requête. La création est
idempotente pour cette credential. Lors d’une première création, les accords
doivent avoir été acceptés ; le client les envoie explicitement après l’action
de continuation accompagnée des liens vers les textes. Le renouvellement d’une
identité déjà créée réutilise la même credential sans fabriquer une nouvelle
acceptation utilisateur.

La session invitée a une durée de 30 jours. La credential permet de la renouveler
tant que le compte invité demeure actif. Après inscription, cette credential
ne permet plus de délivrer une nouvelle session invitée.

Les sessions renouvelables (accès d’une heure, jeton de renouvellement gardé
par le code natif) ne concernent pas l’invité : une session invitée, ou
restreinte (`profile_redacted`), n’est jamais convertie ni renouvelée par le
code natif. Elle garde ce parcours de reprise. Sa déconnexion, avec son jeton
d’accès, est écrite puis envoyée par le code natif jusqu’à la réponse du
serveur, comme celle d’une session personnelle. Un invité devenu compte
inscrit (`claim`) a une session personnelle : elle est convertie au prochain
retour au premier plan ou au prochain démarrage.

La restauration vérifie le reçu auprès de Google et récupère l’ancien
propriétaire invité. La credential proposée est associée à ce propriétaire de
façon atomique et idempotente : une réponse perdue ne doit pas transformer une
nouvelle tentative en création d’un autre invité. Android garde une credential
de restauration dans un slot en attente distinct du slot actif, jusqu’à la
confirmation et la promotion locales. La même credential peut occuper les deux
slots lors d’une restauration explicite du même appareil.

`purchase_status` accepte uniquement `verified` ou `pending` sur cette route.
`subscription` reprend le DTO de droit commun de
[PLAY_BILLING.md](PLAY_BILLING.md) : `status`, `has_access`, `provider`,
`expires_at`. Le client conserve ces valeurs serveur et n’accorde aucun accès
à partir de l’état local du reçu. La récupération d’un achat expiré dépend de
sa vérifiabilité par Google ; elle ne promet pas la restauration de tout achat
historique absent des reçus accessibles.

Un achat appartenant à un compte inscrit retourne **409**
`account_login_required`, sans informations personnelles. L’utilisateur doit
se connecter à ce compte. Un fournisseur temporairement indisponible retourne
**503** avec `Retry-After` ; le client affiche une erreur récupérable et borne
le délai de nouvelle tentative.

Le claim est atomique et conserve le `user_id`, la référence opaque Play,
l’abonnement, les appareils et la session initiatrice. Une adresse déjà utilisée
retourne **409** `email_exists` et laisse l’invité intact. **Aucune fusion** ni
attribution de son achat au compte existant n’est effectuée. La confirmation
d’e-mail peut être proposée ensuite ; elle ne retire pas le droit VPN déjà
acquis par l’invité abonné.

## Identité et permissions de session

`GET /v1/me` distingue `identity_kind: guest | registered` du statut administratif
du compte et expose quatre booléens explicites :

| Champ | Usage Android |
| --- | --- |
| `profile_redacted` | Le profil personnel est absent de cette projection. |
| `can_manage_account` | La session peut afficher et gérer le compte inscrit. |
| `can_claim_account` | La session peut transformer l’invité en compte inscrit. |
| `can_use_vpn` | La session est autorisée à utiliser le VPN selon les droits serveur. |

Les invités utilisent une projection expurgée : nom, prénom, e-mail, coordonnées
et `email_verified` sont omis. Android représente les textes personnels absents
par des chaînes vides et la vérification absente par `null`, jamais par une
fausse adresse ou une valeur `false` inventée.

Une session issue de la récupération d’un achat est limitée. Si le compte est
ensuite inscrit ailleurs, elle ne devient pas automatiquement une session
personnelle de ce compte. L’API évalue les permissions selon la credential et
l’initiateur de la conversion ; Android emploie les booléens reçus, pas une
permission déduite du seul mot `registered`. Un profil inscrit expurgé demande
une connexion pour afficher et gérer ses informations.

Le parseur exige tous les booléens lorsque `identity_kind` est présent et refuse
une projection expurgée contenant des champs personnels. Pour les réponses
legacy dépourvues de l’ensemble de ces nouveaux champs, il conserve le profil
inscrit historique : gestion autorisée, claim absent et contrôle VPN final
toujours assuré par l’API. Les noms absents ou vides sont acceptés pour permettre
l’inscription par e-mail et mot de passe seulement.

## Persistance et continuité

La credential est générée avec un générateur cryptographique : **32 octets
aléatoires**, encodés en base64url canonique sans padding, soit 43 caractères.
Elle reste dans le stockage natif chiffré adossé au Keystore Android. Les
opérations de stockage sont typées ; aucune clé arbitraire de préférences ni
credential visible dans les diagnostics n’est utilisée.

Le stockage distingue credential active, credential de restauration en attente
et autorisation de reprise automatique. Promouvoir la credential active
supprime la credential en attente dans le même commit. La credential ne doit
jamais être interprétée comme un identifiant Google ou un reçu d’achat.

Une restauration explicite sur le même appareil propose la credential active
conservée, dans le slot de restauration en attente, avant la première requête.
Le serveur doit vérifier le reçu et confirmer le même propriétaire : cette
reprise conserve le binding de l’appareil, ses clés et ses certificats. Sans
credential locale, le client en génère une nouvelle. Une paire déjà en attente
est toujours réutilisée après une réponse perdue ou une panne fournisseur.
Seul **409 `guest_credential_conflict`**, qui confirme un autre propriétaire,
autorise un essai avec une nouvelle credential en attente. Une erreur **503**
ou **409 `account_login_required`** ne remplace aucune credential.

Un achat sans reçu à restaurer réutilise la credential active conservée. Si le
serveur la refuse pour de bon (**401**, **403**, **404** ou **410**, invité
supprimé ou révoqué), le client essaie **une seule fois** avec une autre
credential, écrite dans le slot en attente avant la requête :

- acceptée, elle devient la credential active et remplace l’ancienne ;
- réponse perdue ou panne, elle reste en attente et sert à l’essai suivant ;
- refusée à son tour, le slot en attente est vidé et l’ancienne credential
  reste active. Un réseau qui filtre les requêtes peut répondre les mêmes
  codes : l’ancien invité n’est donc jamais oublié avant qu’un autre soit
  accepté.

Une panne réseau, une réponse **429** ou **5xx** et `account_login_required` ne
déclenchent pas cet essai. La reprise automatique au lancement n’est pas
concernée : elle ne crée jamais un autre invité.

- **Expiration du jeton** : garder la credential pour tenter le renouvellement
  du même invité. Une indisponibilité réseau reste récupérable.
- **Déconnexion volontaire** : désactiver la reprise automatique avant de
  terminer la session. Ne pas reconnecter l’utilisateur silencieusement au
  lancement suivant. C’est la **seule** fin de session qui révoque la reprise.
- **Cause transmise au natif** : `storageClearSession` reçoit `reason`
  (`voluntary`, `expired` ou `abandoned`), en plus du drapeau
  `session_expired` gardé pour les ponts plus anciens. Les demandes qui
  rejoignent une même fin sont fusionnées : elle est expirée si l’une l’est
  (seule cause qui affiche « session expirée »), et la reprise est révoquée
  dès qu’une demande est volontaire. Rejoindre au démarrage une fin native en
  cours n’ajoute aucune intention (`expired` ou `abandoned`).
- **Admission automatique abandonnée** (reprise ou renouvellement annulé, ou
  dont l’écriture native a échoué après sa soumission, corruption avérée,
  tunnel orphelin au démarrage) : ne pas adopter la session, effacer seulement
  ce qu’elle a pu écrire, sans révoquer la reprise ni effacer son message ou
  son délai `Retry-After`, et sans avis « session expirée ». Une session
  valide qui n’appartient pas à cette admission n’est jamais purgée.
- **Indisponibilité temporaire** (réseau, 429, 5xx, Keystore illisible,
  renouvellement refusé parce qu’une autre opération est en cours, délai
  `Retry-After` en cours) : conserver la session et le tunnel, avec l’avis
  « service temporairement indisponible ». La restauration reste en attente,
  avec un réessai. Tout renouvellement, au premier plan comme en arrière-plan,
  respecte `Retry-After` : aucune session n’est créée avant l’échéance. Une
  session déjà renouvelée et écrite reste en attente si seule sa restauration
  échoue. Une lecture transitoire de la liaison du slot ou du marqueur de
  reprise ne décide rien : ni « session non inscrite », ni fin expirée. Chaque
  réessai qui échoue affiche de nouveau l’avis ; la première session délivrée
  le retire, avec le message d’invité de cette panne, et rien d’autre. Un
  réessai demandé et refusé par le service termine la session avec l’avis
  « session expirée », sauf si un tunnel tourne encore ; un essai automatique
  refusé affiche cet avis et garde la session en attente.
- **Aucun invité à reprendre** : sans session, un identifiant que le service ne
  connaît pas (`400 invalid_guest_request`, la création n’est jamais arrivée)
  ou dont l’invité est fermé (`401 unauthorized`) n’affiche rien. Le service
  fonctionne ; l’identifiant et la reprise restent pour le prochain achat.
- **Clé Keystore disparue** (`secure_storage_corrupt`) : une session illisible
  est purgée comme une admission abandonnée ; une liaison illisible compte
  comme une session inscrite ; un appareil courant illisible est oublié, la
  session est gardée et l’app peut préparer un nouvel appareil si le quota
  et les droits de la session le permettent.
- **Jeton renouvelé refusé à son tour** : pas de second renouvellement ; la
  session est gardée avec l’avis « service temporairement indisponible ».
- **Report lié à l’identité** : une reprise différée ne vaut que pour la
  session (ou l’absence de session) pour laquelle elle a été différée ; une
  connexion explicite par e-mail ou Google désactive la reprise automatique
  avant d’écrire sa propre session.
- **Session inscrite stockée** : une session inscrite stockée, même expirée ou
  jamais restaurée (slot natif en attente), vaut intention explicite de
  quitter l’invité. Sa fin ne relance jamais la reprise invitée automatique :
  l’opt-out est réessayé d’abord. Tant qu’il échoue, la reprise automatique
  reste bloquée et rien n’est purgé ; le lancement suivant réessaie.
- **Délai `Retry-After`** : la page de restauration affiche le compte à
  rebours et son bouton « Réessayer » reste inactif jusqu’à l’échéance.
- **Expiration côté serveur** : une session que le serveur vient de délivrer
  n’est jamais refusée par l’horloge de l’appareil ; seuls ses 401 comptent.
  Si cette horloge la juge déjà échue, l’avis « Heure de l’appareil en avance »
  (`device_clock_ahead`) invite à activer la date et l’heure automatiques ; une
  connexion ou un changement de lieu ne l’efface pas. Dans le processus, cette
  session n’est jamais renouvelée préventivement sur l’horloge (premier plan,
  connexion, changement de lieu) : seul un 401 la renouvelle. Les diagnostics
  gardent son compte et son jeton, sans échéance jugée sur cette horloge.
  Limite connue : au lancement suivant, la copie stockée est jugée sur
  l’horloge de l’appareil, sans appel au serveur. Une session inscrite se
  termine alors avec l’avis « session expirée », et un invité reçoit une
  nouvelle session à chaque lancement. Sans le serveur, l’appareil ne
  distingue pas une horloge en avance d’une vraie expiration, et un jeton jugé
  échu n’est jamais envoyé.
- **Jeton inscrit échu pendant un changement de lieu** : la session se termine
  comme une expiration (avis « session expirée »), jamais par un arrêt
  silencieux du tunnel.
- **Fin bornée** : une fin qui attend une écriture native bloquée aboutit en
  10 s ; le renouvellement invité bloqué est abandonné et les écritures
  suivantes repartent d’une file neuve, pour que l’application reste
  utilisable (connexion, accueil).
- **Claim confirmé** : nettoyer les credentials invitées sans modifier le
  jeton courant. Un échec du nettoyage ne peut annuler la conversion serveur.
  La réponse du claim suffit : si la relecture du profil échoue, la création
  est annoncée quand même et le profil est relu aussitôt, puis à chaque retour
  dans l’app. L’avis dit si l’e-mail de confirmation n’a pas pu partir
  (`verification_email_sent: false`).
- **Réponse de claim perdue** : relire le profil avec la session initiatrice
  inchangée. Une identité inscrite cohérente permet de constater la réussite
  sans mémoriser le mot de passe ni effectuer une nouvelle souscription. Si
  cette relecture échoue aussi, l’échec est annoncé, puis corrigé par la
  première lecture qui montre le compte.
- **Page de création quittée** : son refus ne s’affiche nulle part ailleurs,
  sauf « connectez-vous à ce compte » (`guest.loginRequired`).
- **Renouvellement de session** : remplacer le jeton dans le scope du même
  compte. La procédure native vérifie le tunnel, l’appareil et les empreintes
  avant de conserver une reprise système valide ; elle ne migre pas les clés.
  Si l’horloge locale juge déjà échu le jeton invité que le serveur vient
  de confirmer avec `/me`, le pont enregistre ce jeton et invalide la reprise
  système dans la même écriture. Le tunnel en cours reste connecté. Une
  relance autonome exige toujours un accès valable sur l’appareil.

Chaque adoption de session vérifie le `user_id` retourné avec le profil serveur
avant de publier un compte utilisable. Les barrières d’opération de session
empêchent une réponse ancienne ou un HTTP 401 tardif de modifier une autre
autorisation. Les opérations de connexion, migration et révocation conservent
leurs protections existantes. Quand un 401 renouvelle le jeton invité, une
connexion ou une révocation d’appareil est relancée une fois avec le nouveau
jeton, et le suivi d’une migration repart du renouvellement, sauf si un tunnel
tourne encore (lancé par la tuile, par exemple) : seule la reprise demandée
l’arrête, et le suivi retenu part de lui-même, une fois, dès que ce tunnel
ne tourne plus ; un second 401 garde la session avec l’avis « service
temporairement indisponible ».
Une restauration en attente apparue derrière une page poussée (connexion par
email ouverte pendant une reprise invitée automatique, par exemple) ferme
cette page pour montrer la restauration et son bouton « Réessayer ».

Le rattachement du compte conserve la session native et le même `user_id`.
Le tunnel courant, les clés distinctes WireGuard et AmneziaWG, le CSR et le
certificat OpenVPN, le `device_id` et les informations de reprise restent
associés à cet utilisateur.

La [préparation des profils](ARCHITECTURE.md#mode-furtif-et-protocole-automatique)
de l’invité utilise un même appareil pour WireGuard et AmneziaWG, y compris
si l’un de ces profils existe déjà. Seule la création d’un appareil consomme
une place dans le quota. Les entrées furtives exigent un profil WireGuard
actif et une offre compatible avec cette session.
Le [cycle de vie du profil](ARCHITECTURE.md#amneziawg-direct)
précise les conditions de retrait et de changement d’emplacement.

### Appareils d’un invité

L’API attache la credential d’un invité à son premier appareil, pour toujours :
`GET /v1/devices` ne lui rend que celui-là et, une fois cet appareil retiré,
`POST /v1/devices` répond `404 not_found` à toute inscription. À la limite
d’appareils de l’abonnement (`409 device_limit`), un invité ne voit pas les
autres. Dans les deux cas, l’app ne s’en sort qu’avec un compte inscrit.

- Compte n’affiche pas le nombre d’appareils utilisés à un invité.
- Avant le retrait de son appareil, la confirmation l’avertit et propose de
  créer le compte.
- Après l’un de ces refus, l’accueil l’explique et ouvre la création du
  compte. Quand le compte est inscrit, l’avis part et l’app relit la liste,
  qui contient alors tous les appareils.
- Après un `404`, la préparation en arrière-plan ne redemande plus
  d’inscription pendant la session.

## Qualification

Les tests de contrat et de contrôleur doivent couvrir les statuts HTTP stricts,
le refus d’une rotation dans le résultat de claim, les projections expurgées,
les permissions explicites, la compatibilité legacy, les réponses perdues,
callbacks tardifs et 401 concurrents. Vérifier également redémarrage après
expiration, déconnexion volontaire, credential de restauration et paiement pending.

La recette de bout en bout reste propre à l’environnement ciblé. Utiliser un
compte Google testeur de licence et un moyen de paiement explicitement de test.
Confirmer l’accès via l’API, la restauration du même propriétaire sur un nouvel
appareil et le claim sans perte des identités/appareils/clés. Vérifier la
continuité des tunnels WireGuard, AmneziaWG et OpenVPN pendant la conversion.

La fenêtre de connexion des Réglages doit conserver l’invité à la fermeture,
l’annulation Google et l’échec. Une connexion à un autre compte doit remplacer
le scope après vérification du profil cible et refuser tout transfert implicite.
Le claim réel 74008 conservant WireGuard est documenté en
[Q024](VALIDATION.md#q024). Les parcours OpenVPN déjà actif, restauration
sur autre appareil et cycles d’achat manquants ont leurs prérequis en
[Q022](VALIDATION.md#q022), sans extrapolation des tests simulés.
