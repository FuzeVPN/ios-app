# Demande de suppression de compte sur iOS

**Contrat proposé, en attente de déploiement serveur.** Confirmer le chemin,
le corps, les réponses et les exigences de réauthentification avec le service
avant de soumettre l’app. Les tests du dépôt simulent l’API.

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
de suppression.

Si la demande échoue et que le compte est toujours connecté, une seconde boîte
le dit aussitôt, quelle que soit la position de la page. **Réessayer** envoie
une nouvelle demande. **Fermer** n’envoie rien. L’avis partagé reste affiché en
haut de la page.

## Requête et réponses

```http
POST /v1/me/deletion-requests
Authorization: Bearer <jeton de la session confirmée>
Content-Type: application/json; charset=utf-8
Cache-Control: no-store

{"confirm":true}
```

Le service déduit le compte de la session. Il doit autoriser l’invité
propriétaire sans conversion, contrôler les permissions des inscrits et
traiter les répétitions de façon idempotente, y compris si une réponse se
perd. Aucun identifiant de compte ne vient du corps de la requête.

| Réponse | Comportement |
|---|---|
| 202 | Le service a enregistré la demande de manière durable. L’app indique son acceptation. |
| 204 | La suppression est terminée. L’app indique l’acceptation de la demande. |
| Autre statut, délai dépassé ou erreur réseau | L’app ne confirme aucune suppression, l’indique dans une boîte et propose un nouvel essai. Les règles habituelles d’expiration de session restent applicables, sauf la répétition après révocation décrite plus bas. |

Si un jeton invité a expiré, le client vérifie le nouveau jeton auprès de
`/v1/me`. Il ne renvoie la demande qu’une fois, pour le même invité et
après un refus explicite d’authentification.

La répétition idempotente et la révocation immédiate des sessions ne se
concilient pas toujours : si le service a enregistré la demande mais que la
réponse s’est perdue, le nouvel essai arrive avec une session déjà révoquée.
Le client mémorise donc, en mémoire et pour ce seul compte, un échec ambigu,
c’est-à-dire un délai dépassé, une coupure pendant l’échange HTTP ou une
réponse 5xx. Un échec avant l’envoi (résolution, connexion, TLS, défaut du
client) n’en est pas un. Au nouvel essai de ce compte, une réponse 401 suivie
d’un refus explicite du renouvellement vaut traitement probable. Pour un
invité, le service refuse l’identifiant invité en 401, 403, 404 ou 410. Pour
un inscrit, le service refuse le jeton de renouvellement de sa session
renouvelable (`session_unauthorized` ou `session_refresh_expired`). Une
session classique, une conversion encore due, un renouvellement
momentanément impossible ou qui rend le même jeton laissent l’échec en
l’état. Le client termine alors la session comme après une acceptation, avec
les causes de suppression décrites plus bas, et indique que la demande a
probablement déjà été traitée. Sans échec ambigu préalable, le même refus
reste un échec. Une réponse explicite autre que 401, 429 ou 5xx efface la
mémoire de l’échec ambigu.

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
   inscrit et profil restreint. Vérifier les réponses de l’API et la perte
   de l’accès après redémarrage.
2. Vérifier le traitement effectif côté serveur, les données supprimées,
   les éventuels délais et la confirmation finale communiquée au titulaire.
3. Vérifier qu’aucune suppression ne résilie par erreur une souscription et
   que les liens de gestion correspondent au fournisseur.

Les tests automatisés sont dans [account_deletion_test.dart](../test/core/account_deletion_test.dart)
et [onboarding_return_test.dart](../test/widget/onboarding_return_test.dart).
