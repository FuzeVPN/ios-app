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
l’avertissement reste neutre. Annuler la boîte ou ouvrir la gestion des
abonnements n’envoie aucune demande de suppression.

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
| Autre statut, délai dépassé ou erreur réseau | L’app ne confirme aucune suppression et permet un nouvel essai. Les règles habituelles d’expiration de session restent applicables. |

Si un jeton invité a expiré, le client vérifie le nouveau jeton auprès de
`/v1/me`. Il ne renvoie la demande qu’une fois, pour le même invité et
après un refus explicite d’authentification.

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
