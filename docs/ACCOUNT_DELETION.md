# Demande de suppression de compte sur iOS

Sur iOS, l’app envoie la demande à l’API depuis la boîte de confirmation.
La suppression du compte et la [gestion de l’abonnement](APP_STORE.md)
sont deux opérations distinctes.

| Compte | Requête iOS |
|---|---|
| [Inscrit avec un mot de passe](#compte-inscrit) | `POST /v1/account/delete` |
| [Invité](#compte-invité) | `POST /v1/me/deletion-requests` |

Les tests du client simulent l’API. Si la route de suppression d’un invité
est indisponible, l’app propose de contacter le support. Avant soumission,
vérifier avec le service cible qu’un invité peut lancer la suppression
depuis l’app ([règle 5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage)).

## Parcours

Après annulation du paiement, un invité connecté trouve **Supprimer mon
compte** sur l’écran de bienvenue. Une fois l’accès activé, cette action se
trouve dans **Compte**, comme pour les inscrits autorisés. Un profil inscrit
restreint doit d’abord retrouver ses droits de gestion.

La boîte de dialogue demande confirmation de la suppression définitive,
annonce la fin de session et rappelle que le renouvellement se gère
séparément. Le fournisseur connu détermine le lien de gestion. En son absence
l’avertissement reste neutre. Un abonnement souscrit sur le site n’a pas de
lien dans l’app iOS : la boîte indique seulement qu’il se gère sur le site
FuzeVPN, sans lien vers le portail de paiement (règle 3.1.1 de l’App Store).
Annuler la boîte ou ouvrir la gestion des abonnements n’envoie aucune demande
de suppression. La confirmation reste valable si la page change derrière la
boîte, par exemple quand un avis y apparaît ou en disparaît.

Un inscrit saisit en plus son mot de passe FuzeVPN. L’app l’envoie à la seule
route de suppression, ne l’inscrit nulle part et l’efface du champ dès la
confirmation : chaque nouvel essai le redemande. **Mot de passe oublié ?**
demande au service un lien de réinitialisation pour l’adresse du compte.

Un compte ouvert avec Google seul n’a pas de mot de passe (`has_password` faux
dans `/v1/me`). La boîte ne montre alors ni champ, pour que personne n’y tape
son mot de passe Google, ni bouton de suppression, mais ce même lien. Le
service l’accepte pour un tel compte. Choisir le mot de passe ferme toutes les
sessions : il faut se reconnecter avec l’adresse et ce mot de passe, puis
recommencer. Si l’envoi du lien échoue, la boîte ajoute **Contacter le
support**. Le service accepte aussi une preuve Google
(`reauth_token`, défi `delete`) ; l’app ne l’utilise pas, car la connexion
Google n’est pas activée dans la version destinée à l’App Store.

Si la demande échoue et que le compte est toujours connecté, une seconde boîte
le dit aussitôt, quelle que soit la position de la page. **Réessayer** envoie
une nouvelle demande, après une nouvelle saisie du mot de passe pour un
inscrit. **Fermer** n’envoie rien. L’avis partagé reste affiché en haut de la
page. Un mot de passe refusé rouvre directement la première boîte, avec
l’erreur sous le champ.

## Requêtes et réponses

### Compte inscrit

```http
POST /v1/account/delete
Authorization: Bearer <jeton de la session confirmée>
Content-Type: application/json; charset=utf-8
Cache-Control: no-store

{"current_password":"<mot de passe saisi>"}
```

| Réponse | Comportement |
|---|---|
| 202 | Le service a supprimé l’identité et les sessions, et nettoie le reste en différé. L’app indique l’acceptation et termine la session. |
| 401 `invalid_current_password` | La session est valide, le mot de passe est faux. L’app garde la session, ne la renouvelle pas, ne renvoie rien et redemande le mot de passe. |
| 401 `unauthorized` | La session est refusée : un seul renouvellement, puis un seul nouvel envoi. Sans autre jeton, la demande échoue. |
| 409 `billing_operation_in_progress` | Une opération de paiement est en cours. L’app le dit et propose un nouvel essai. |
| 429 | Trop de demandes : le service en accepte trois par heure et par compte, mots de passe faux compris, et dix par heure et par adresse IP. L’app affiche le délai de `Retry-After` ou `retry_after_seconds`, sinon « Réessayez plus tard ». Le service n’envoie pas encore ce délai sur cette route. |
| 404 ou 409 `account_login_required` | La suppression n’est pas possible pour cette session. L’app le dit et propose le support, sans nouvel essai. |
| Autre statut, délai dépassé ou erreur réseau | L’app ne confirme aucune suppression, l’indique dans une boîte et propose un nouvel essai. |

### Compte invité

```http
POST /v1/me/deletion-requests
Authorization: Bearer <jeton de la session confirmée>
Content-Type: application/json; charset=utf-8
Cache-Control: no-store

{"confirm":true}
```

| Réponse | Comportement |
|---|---|
| 202 | Le service a enregistré la demande de manière durable. L’app indique son acceptation. |
| 204 | La suppression est terminée. L’app indique l’acceptation de la demande. |
| 404 ou 409 `account_login_required` | La route manque ou refuse les invités. L’app indique que la suppression n’est pas encore possible et ouvre un e-mail au support, sans nouvel essai. |
| 409 `billing_operation_in_progress`, 429, autre statut, délai dépassé ou erreur réseau | Comme pour un inscrit. |

Le service actuel n’a aucune voie pour un invité : cette route n’existe pas
(404), et `/v1/account/delete` lui est fermée (409 `account_login_required`).
Il doit ajouter :

1. **Route et autorisation.** `POST /v1/me/deletion-requests`, ouverte aux
   sessions invitées (liste `guestRouteAllowed`). Le compte vient de la session,
   jamais du corps. `{"confirm":true}` est exigé, sinon 400. Un inscrit y reçoit
   un refus : il passe par la route avec mot de passe. `beginAccountDeletion`
   refuse aujourd’hui tout client sans mot de passe ni preuve Google : il faut
   une autorisation propre à l’invité, fondée sur sa session en cours et
   revérifiée sous le verrou du compte.
2. **Gardes financières.** Les mêmes que pour un inscrit, avec le même 409
   `billing_operation_in_progress`.
3. **Révocation.** Dans la même transaction, supprimer toutes les sessions du
   compte, révoquer ses identifiants invités et mettre en file le nettoyage des
   appareils et des paiements. L’identifiant invité est ensuite refusé en 401,
   403, 404 ou 410, et un achat restauré ne rouvre pas le compte supprimé.
4. **Réponse.** 202 avec `Cache-Control: no-store` une fois la demande
   enregistrée de façon durable. Une répétition avec le même jeton reçoit 401,
   puisque la session est supprimée : l’app en déduit une suppression
   probablement traitée (voir plus bas).
5. **Limites de fréquence.** Par compte et par adresse IP, avec un 429
   `rate_limited` et `Retry-After`. Ajouter aussi `Retry-After` à
   `/v1/account/delete`.

### Réponse perdue

Si un jeton invité a expiré, le client vérifie le nouveau jeton auprès de
`/v1/me`. Il ne renvoie la demande qu’une fois, pour le même invité et
après un refus explicite d’authentification.

La répétition idempotente et la révocation immédiate des sessions ne se
concilient pas toujours : si le service a enregistré la demande mais que la
réponse s’est perdue, le nouvel essai arrive avec une session déjà révoquée.
Le client mémorise donc, en mémoire et pour ce seul compte, un échec ambigu,
c’est-à-dire un délai dépassé, une coupure pendant l’échange HTTP ou une
réponse 5xx. Un échec avant l’envoi (résolution, connexion, TLS, défaut du
client) n’en est pas un. Au nouvel essai de ce compte, une réponse 401
`unauthorized` suivie d’un refus explicite du renouvellement vaut traitement
probable. Pour un invité, le service refuse l’identifiant invité en 401, 403, 404 ou 410. Pour
un inscrit, le service refuse le jeton de renouvellement de sa session
renouvelable (`session_unauthorized` ou `session_refresh_expired`). Une
session classique, une conversion encore due, un renouvellement
momentanément impossible ou qui rend le même jeton laissent l’échec en
l’état. Le client termine alors la session comme après une acceptation, avec
les causes de suppression décrites plus bas, et indique que la demande a
probablement déjà été traitée. Sans échec ambigu préalable, le même refus
reste un échec. Une réponse explicite autre que 401 `unauthorized`, 429 ou 5xx
efface la mémoire de l’échec ambigu. C’est le cas d’un mot de passe refusé
(401 `invalid_current_password`) : le service vient de répondre pour ce compte.

Une preuve que le compte existe encore l’efface aussi : une requête de ce
compte envoyée après l’échec et réussie, une nouvelle connexion au même compte,
ou une nouvelle session du même invité confirmée par `/v1/me`. Un refus
ultérieur redevient alors une expiration ordinaire, sans purge. Une requête
partie avant l’échec, ou un renouvellement qui rend le même jeton sans
interroger le service, ne prouve rien. Limite : si le service traite la
suppression en différé et répond encore entre-temps, la mémoire est effacée à
tort. La session expire alors comme après un redémarrage, sans annoncer la
suppression.

La même déduction vaut hors de la boîte de suppression. Pour un invité,
après un échec ambigu, toute requête dont le 401 déclenche un renouvellement
refusé de cette façon (retour au premier plan, liste des appareils,
connexion) termine la session avec les causes `deletedAccount` et
`deletedGuest` et le même message, au lieu d’une expiration qui garderait
les identifiants. Pour un inscrit, après un échec ambigu de ce compte, un
renouvellement de sa session que le code natif refuse
(`session_unauthorized` ou `session_refresh_expired`) termine de même la
session avec les causes `deletedAccount` puis `voluntary` et le même
message, au lieu d’une expiration qui garderait la portée du compte. Cela
vaut pour le renouvellement forcé après un 401 (`_handleSessionFailure`,
quelle que soit la requête), pour celui du retour au premier plan, pour
celui qui précède une opération (`_renewAccessForOperation`), pour la
conversion de la session et pour la restauration d’un accès expiré. Comme
dans la boîte, une session classique ou un renouvellement qui rend le même
jeton laissent l’expiration en l’état, un renouvellement momentanément
impossible garde la session, et le même refus sans échec ambigu préalable
reste une expiration. La mémoire ne survit pas à un redémarrage de l’app :
après un redémarrage, la session révoquée expire comme avant, les
identifiants invités restent dans le trousseau et la portée du compte reste
en place. Une route d’état de la demande, ou un délai de grâce pendant
lequel la session révoquée peut encore répéter la demande, rendrait cette
déduction inutile.

Après acceptation, le client demande l’arrêt du VPN et termine la session.
Il envoie d’abord au code natif la cause `deletedAccount`, qui vaut à elle
seule une fin volontaire, puis la cause habituelle de la fin : `voluntary`
pour un inscrit, `deletedGuest` pour un invité. La purge
native `deletedGuest` retire les deux identifiants de récupération invité et
la reprise automatique dans la même transaction que la session ; la cause
`deletedAccount` y ajoute la portée du compte (voir plus bas). Une déconnexion
ordinaire conserve ces identifiants. Si l’arrêt ou le nettoyage
échoue, l’écran de reprise reste disponible. Une réponse tardive ne doit pas
fermer une nouvelle session. Le serveur doit révoquer les sessions et empêcher
qu’un ancien identifiant invité recrée l’accès au compte supprimé.

## Purge locale du compte

Une suppression acceptée, ou probablement traitée (y compris quand un
renouvellement refusé après un échec ambigu termine la session d’un invité
ou d’un inscrit), purge aussi les données locales du compte (portée
`account_<hash>`), qu’il soit inscrit ou invité ; la fin de session la complète (voir plus bas). Le
compte et l’appareil courant sont relevés avant la fin de session, qui les efface de la mémoire.
La purge passe par les mêmes appels que la révocation de l’appareil courant :

1. `clearAccountIdentity`, avec l’appareil relevé comme appareil attendu.
   Le code natif arrête d’abord le tunnel de ce compte et attend la
   confirmation de l’arrêt. Il retire ensuite les clés privées WireGuard et
   AmneziaWG, les profils préparés, les entrées Furtif et tous les
   enregistrements OpenVPN du compte, pour chacun de ses appareils.
   Si l’appareil enregistré ne correspond plus à celui relevé, rien n’est
   retiré à cette étape.
2. L’effacement de l’identifiant de l’appareil courant, qui arrête aussi le
   tunnel par le chemin de fin de session.
3. Si l’étape 1 a été refusée (autre appareil enregistré côté natif, tunnel
   que ce chemin n’a pas pu arrêter) et que l’étape 2 a réussi, une nouvelle
   tentative de `clearAccountIdentity`, sans appareil attendu.
4. L’effacement de la migration de lieu en attente de l’appareil relevé et,
   après un refus à l’étape 1, de l’appareil enregistré côté natif s’il
   diffère.

Chaque étape est tentée même si une précédente échoue. Le code natif
n’accepte ces appels que tant que la session du compte est enregistrée. La
purge est donc placée dans la file des écritures de session juste avant la
fin, qui vide cette file avant d’effacer la session. Un échec de la purge
n’empêche ni la fin de session ni le message de suppression : la fin
n’attend pas la file plus de 10 s, et le code natif refuse la purge une fois
la fin commencée. Cet échec n’est pas transmis au diagnostic : la session,
et avec elle le compte auquel l’attribuer, est déjà effacée, et une erreur
inscrite sans compte serait effacée à la connexion suivante. Une suppression
refusée, une réponse tardive après une déconnexion et une simple expiration
ne purgent rien.

La fin de session elle-même efface ensuite toute la portée `account_<hash>`
du compte supprimé, inscrit ou invité : clés WireGuard, AmneziaWG et OpenVPN,
profils préparés, entrées Furtif, appareil courant, migrations de lieu de tous
ses appareils, y compris d’anciens appareils de ce téléphone, et marqueur
d’accueil d’un invité. Le code natif reçoit pour cela la cause
`deletedAccount`, envoyée pour toute suppression acceptée ou probablement
traitée, et jamais pour une déconnexion, une expiration ou une suppression
refusée. Elle part la première : si la fin qu’elle ouvre se termine avant
l’arrivée de la cause habituelle, celle-ci ouvre une nouvelle fin sans rien
retirer de plus, alors qu’une suppression arrivée après une fin déjà
terminée ne connaîtrait plus le compte. Une suppression d’invité
(`deletedGuest`) vaut aussi suppression de compte. Après l’arrêt confirmé du tunnel, `SessionModule` lit le compte actif
avant d’effacer son pointeur et retire la portée de ce compte dans la
transaction qui purge la session ; les autres comptes gardent la leur. Une
cause qui rejoint une fin dont la purge a déjà effacé le pointeur reprend le
compte que cette purge a relevé. Ni une nouvelle tentative ni une fin jointe
n’affaiblissent cette purge. Les étapes ci-dessus ne sont donc qu’une
première passe : même si elles échouent toutes (file d’écritures qui ne se
vide pas en 10 s, tunnel actif sans enregistrement), la portée part avec la
session.

Si l’arrêt du tunnel n’est pas confirmé, la session est purgée mais la portée
attend, comme les clés de `clearAccountIdentity`, un arrêt confirmé : la fin
reste incomplète, l’écran de reprise la propose de nouveau, et cette nouvelle
tentative garde le compte relevé et retire la portée. Seul un arrêt de l’app
avant cette nouvelle tentative laisse la portée en place : la session et le
pointeur du compte n’existent plus, et rien ne la retente.

Une déconnexion ou une expiration conserve la portée du compte, pour
retrouver le même appareil à la connexion suivante. Sur un magasin illisible
que l’utilisateur accepte de réinitialiser, toutes les portées disparaissent
avec l’enveloppe. Les données restantes sont chiffrées dans le conteneur de
l’app et disparaissent à sa désinstallation. Le test Swift `StorageTests`
vérifie que `accountScopes()` ne contient plus la portée après la purge d’un
inscrit et d’un invité supprimés, et la contient encore après une fin
`voluntary` ou `expired` ; `SessionTests` vérifie la fusion des causes et,
avec les fonctions de purge qu’appelle `SessionModule`, l’ordre d’envoi, une
suppression qui rejoint une fin déjà purgée et l’attente d’un arrêt confirmé.

## Validation avant diffusion

1. Utiliser des comptes de test dédiés, invité avant et après activation,
   inscrit, inscrit avec Google seul et profil restreint. Vérifier les réponses
   de l’API et la perte de l’accès après redémarrage. Pour un inscrit, essayer
   d’abord un mot de passe faux : la session reste ouverte.
2. Vérifier le traitement effectif côté serveur, les données supprimées,
   les éventuels délais et la confirmation finale communiquée au titulaire.
3. Vérifier qu’aucune suppression ne résilie par erreur une souscription et
   que les liens de gestion correspondent au fournisseur.

Les tests automatisés sont dans [account_deletion_test.dart](../test/core/account_deletion_test.dart),
[onboarding_return_test.dart](../test/widget/onboarding_return_test.dart) et
[audit6_suppression_test.dart](../test/audit6_suppression_test.dart).
