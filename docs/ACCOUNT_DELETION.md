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
| Autre statut, délai dépassé ou erreur réseau | L’app ne confirme aucune suppression et permet un nouvel essai. Les règles habituelles d’expiration de session restent applicables, sauf la répétition après révocation décrite plus bas. |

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
la purge `deletedGuest` pour un invité, et indique que la demande a
probablement déjà été traitée. Sans échec ambigu préalable, le même refus
reste un échec. Une réponse explicite autre que 401, 429 ou 5xx efface la
mémoire de l’échec ambigu.

Pour un invité, la même déduction vaut hors de la boîte de suppression :
après un échec ambigu, toute requête dont le 401 déclenche un renouvellement
refusé de cette façon (retour au premier plan, liste des appareils,
connexion) termine la session avec la purge `deletedGuest` et le même
message, au lieu d’une expiration qui garderait les identifiants. La mémoire
ne survit pas à un redémarrage de l’app : après un redémarrage, la session
révoquée expire comme avant et les identifiants invités restent dans le
trousseau. Une route d’état de la demande, ou un délai de grâce pendant
lequel la session révoquée peut encore répéter la demande, rendrait cette
déduction inutile.

Après acceptation, le client demande l’arrêt du VPN et termine la session.
La purge native `deletedGuest` retire les deux identifiants de récupération
invité et la reprise automatique dans la même transaction que la session.
Une déconnexion ordinaire conserve ces identifiants. Si l’arrêt ou le nettoyage
échoue, l’écran de reprise reste disponible. Une réponse tardive ne doit pas
fermer une nouvelle session. Le serveur doit révoquer les sessions et empêcher
qu’un ancien identifiant invité recrée l’accès au compte supprimé.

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
