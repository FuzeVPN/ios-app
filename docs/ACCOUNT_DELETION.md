# Demande de suppression de compte sur iOS

Sur iOS, l’app envoie la demande à l’API depuis la boîte de confirmation.
La suppression du compte et la [gestion de l’abonnement](APP_STORE.md)
sont deux opérations distinctes.

| Compte | Requête iOS |
|---|---|
| [Inscrit avec un mot de passe](#compte-inscrit) | `POST /v1/account/delete` |
| Inscrit lié à Apple, après ouverture | `POST /v1/account/delete` avec `reauth_token` |
| [Invité](#compte-invité) | `POST /v1/me/deletion-requests` |

La suppression invitée est ouverte dans l’API 073. Les tests simulent le service.
Si la route de suppression d’un invité
est indisponible, l’app propose de contacter le support. Avant soumission,
vérifier avec le service cible qu’un invité peut lancer la suppression
depuis l’app ([règle 5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage)).

## Parcours

Après annulation du paiement, un invité connecté trouve **Supprimer mon
compte** sur l’écran de bienvenue. Une fois l’accès activé, cette action se
trouve dans **Compte**, comme pour les inscrits autorisés. Un profil inscrit
restreint doit d’abord retrouver ses droits de gestion. Après la conversion
d’un invité, l’app attend la lecture du profil personnel.

La boîte de confirmation annonce la fin de session et rappelle que la
suppression ne résilie pas l’abonnement. Pour un abonnement App Store ou
Google Play, le lien ouvre la gestion dans la boutique concernée. Pour
`sumup`, la boîte indique que l’abonnement se gère sur le site FuzeVPN, sans
lien vers le portail de paiement. Dans les autres cas, l’avertissement reste
neutre. Annuler la boîte ou ouvrir la gestion n’envoie aucune suppression.

**Après ouverture de la connexion Apple**, un inscrit dont `linked_identities`
contient `apple` peut confirmer la suppression avec Apple. La session réserve
un contexte, demande un défi natif `purpose=delete` et envoie la réponse
d’Apple à `/v1/auth/apple/verify`. Seule la réponse `200 reauthenticated`
donne la preuve temporaire. La demande finale transmet `{"reauth_token":"art_…"}`
avec la session du même compte. Une annulation ou un refus du défi n’envoie
aucune demande de suppression. La preuve reste en mémoire pour cette action.
Le bouton reste masqué pendant la fermeture `503 apple_auth_disabled`.

Pour confirmer par mot de passe, un inscrit saisit son mot de passe FuzeVPN. L’app le transmet uniquement à
la route de suppression et vide le champ dès la confirmation. **Mot de passe
oublié ?** demande un lien de réinitialisation pour l’adresse du compte.
Si le service exige un défi `password_reset`, l’app attend sa réussite et
une confirmation explicite avant un second envoi. Une annulation ou une
expiration interrompt ce parcours.

Sans confirmation Apple disponible, pour un compte sans mot de passe FuzeVPN (`has_password` faux dans
`/v1/me`), par exemple créé avec Google seul, la boîte propose ce lien et
masque le champ et le bouton de suppression. Après avoir choisi un mot de
passe, se reconnecter puis redemander la suppression. Dès la réponse,
la boîte défile jusqu’au début du résultat de l’envoi. En cas d’échec,
elle propose **Contacter le support**. L’app ne demande jamais le mot
de passe Google.

En cas d’échec, **Réessayer** exige une nouvelle preuve pour un inscrit. Un mot de passe refusé rouvre directement la première boîte avec
l’erreur sous le champ. En cas d’erreur 500, la boîte de suppression ou de
réinitialisation permet de copier la référence d’assistance si elle est
disponible et valide.

### Paiement en cours

- Une demande de suppression invalide la préparation de l’achat et empêche
  l’ouverture d’une nouvelle feuille StoreKit tant qu’elle est en cours.
- Si la feuille attend déjà sa réponse ou si une autorisation parentale est
  en attente, l’app n’envoie aucune suppression. Un reçu spontané ne remplace
  pas la [réponse directe de StoreKit](APP_STORE.md#paiement-et-autorisation-parentale).
- En cas d’autorisation parentale en attente, **Restaurer les achats** permet
  de vérifier à nouveau les reçus. L’utilisateur doit ensuite redemander la
  suppression. L’app ne la relance jamais à la fin de la restauration.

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
| 401 `unauthorized` | Un seul renouvellement, puis un seul nouvel envoi si le jeton change. Sans autre jeton, voir [Réponse perdue](#réponse-perdue). |
| 401 sans code lisible ou avec un autre code | L’app ne renvoie pas le mot de passe. Une réponse tronquée peut cacher un refus qui a déjà consommé un essai. |
| 409 `billing_operation_in_progress` | Une opération de paiement est en cours. L’app le dit et propose un nouvel essai. |
| 429 | L’app affiche le délai de `Retry-After` ou `retry_after_seconds`, sinon « Réessayez plus tard ». |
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
| 204 (compatibilité) | La suppression est terminée. L’app indique l’acceptation de la demande. |
| 404 ou 409 `account_login_required` | La route manque ou refuse les invités. L’app propose de contacter le support, sans nouvel essai. |
| 409 `billing_operation_in_progress`, 429, autre statut, délai dépassé ou erreur réseau | Comme pour un inscrit. |

La route de l’inscrit ne permet pas de supprimer un invité. Le contrat
073 pour la route invitée prévoit les contrôles suivants.

1. Identifier le compte par la session invitée et exiger `{"confirm":true}`.
   Refuser une session inscrite et une confirmation absente ou invalide.
2. Refuser les opérations de paiement en cours avec le même 409 que pour
   un inscrit. En cas de limitation de fréquence, fournir `Retry-After`.
3. Enregistrer durablement la demande, révoquer les sessions et les
   identifiants invités et engager le nettoyage des appareils et des
   paiements. Un achat restauré ne doit pas rouvrir le compte supprimé.
4. Répondre avec `Cache-Control: no-store`. Un second envoi avec le jeton
   révoqué peut recevoir un 401. Ce seul statut ne prouve aucune suppression.

### Réponse perdue

Les en-têtes reçus dans le délai suffisent pour confirmer l’acceptation
sur les deux routes de suppression (202 pour un inscrit, 202 ou 204 pour
un invité). L’app n’attend pas le corps de ces réponses. Une interruption
du corps ne demande donc aucun nouvel envoi.

Pour un inscrit, le service peut fermer les sessions avant que la réponse
202 parvienne à l’app. Si une autre opération constate l’expiration de cette
même session pendant la demande, elle attend le résultat de la suppression.
Le 202 déclenche la purge du compte. En cas de refus, l’expiration reprend
selon la réponse reçue. Une déconnexion volontaire n’attend pas cette réponse.
Elle invalide les réponses tardives, même après reconnexion au même compte.

Si un jeton invité a expiré, le client vérifie le nouveau jeton auprès de
`/v1/me`. Il ne renvoie la demande qu’une fois, pour le même invité et
après un refus explicite d’authentification.

Le [contrôleur de suppression](../lib/app_controller_account_deletion.dart)
distingue trois cas.

| Situation | Conséquence |
|---|---|
| Échec certain avant envoi, y compris un délai d’ouverture dépassé | La tentative ne crée aucun doute sur une suppression éventuelle. |
| Envoi possible suivi d’une coupure, d’un délai dépassé ou d’une réponse 5xx | L’app garde un doute en mémoire pour ce compte uniquement. Elle ne répète pas automatiquement la demande. |
| Refus définitif du renouvellement pour ce même compte tant que le doute subsiste | L’app annonce une suppression **probablement traitée**, termine la session et lance la même purge locale qu’après acceptation. |

Cette déduction s’applique aussi hors de la boîte de suppression, par
exemple au retour au premier plan. Pour un invité, elle exige un refus de
l’identifiant invité (401, 403, 404 ou 410). Pour un inscrit, elle exige un
refus du renouvellement par le code natif (`session_unauthorized` ou
`session_refresh_expired`). Une session sans renouvellement, une panne
temporaire ou un renouvellement qui restitue le même jeton ne suffisent pas.

Un refus explicite de la demande autre que 401, 429 ou 5xx lève le doute.
Le 401 `invalid_current_password` le lève aussi, car le service reconnaît
encore le compte. Un 401 illisible ne permet pas cette déduction.

L’app lève aussi le doute en cas de nouvelle connexion au même compte ou de
succès d’une requête de ce compte envoyée après l’échec. Si le code natif
fournit un jeton différent pour un inscrit, l’app vérifie l’identité via
`GET /v1/me`. Elle conserve le doute si la lecture échoue ou désigne un
autre compte. L’envoi correspond à la première écriture HTTP, après
l’ouverture de la connexion et les éventuelles écritures locales. Une
requête partie avant l’échec ne permet pas de conclure, même si sa réponse
arrive après. Chaque nouvelle demande de suppression à l’issue incertaine
crée son propre doute.

**Limites.** Ce doute disparaît au redémarrage. Si le service répond
encore pendant une suppression différée, l’app peut aussi le lever à tort.
Dans les deux cas, un refus ultérieur risque de produire une expiration
ordinaire sans annonce de suppression ni purge du compte.

## Purge locale du compte

Pour une suppression acceptée ou probablement traitée, le client enregistre
le compte et l’appareil visés avant de terminer la session. Une suppression
refusée, une réponse reçue après déconnexion ou une expiration ordinaire
ne déclenchent pas cette purge.

1. `sessionLogout` demande au [code natif](../ios/Runner/Session/LogoutQueue.swift)
   d’enregistrer la déconnexion et son motif dans le coffre, `deletedAccount`
   pour un inscrit ou `deletedGuest` pour un invité. Cette écriture désactive
   la reprise automatique. L’accusé de réception du serveur ne retire pas ce
   motif.
2. Avant l’effacement de la session, `clearAccountIdentity` vérifie
   l’appareil attendu et attend l’arrêt du tunnel avant de retirer les clés
   et les profils. L’app efface aussi l’appareil courant et ses migrations
   de lieu en attente. Si le premier retrait échoue et que l’appareil
   courant a été effacé, elle réessaie sans appareil attendu. La fin de
   session attend au plus 10 secondes que la file d’écritures se vide.
3. Pour `storageClearSession`, l’app transmet d’abord `deletedAccount`,
   puis `voluntary` pour un inscrit ou `deletedGuest` pour un invité. Le
   [cycle de vie natif](../ios/Runner/Session/SessionLifecycle.swift) conserve
   le motif de suppression si plusieurs fins de session se rejoignent.
   L’invité perd ses deux identifiants de récupération. Après confirmation
   de l’arrêt du tunnel, le code natif retire la portée `account_<hash>`
   du compte visé, même si le premier nettoyage a échoué.

La portée comprend les clés et profils WireGuard, AmneziaWG et OpenVPN,
les entrées Furtif, l’appareil courant, les migrations de tous ses appareils
et le marqueur d’accueil invité. Les autres comptes gardent leurs données.
Une déconnexion ordinaire ou une expiration conserve la portée du compte.

Si l’arrêt du tunnel reste incertain, l’app purge la session et conserve
dans le coffre le motif de suppression et l’identifiant du compte à effacer.
Elle propose de réessayer et reprend ce travail au prochain lancement avant
toute restauration de session ou reprise du VPN. La confirmation de l’arrêt
permet de retirer ensemble la portée du compte et ces deux indications.
Une interruption avant la première écriture durable du motif peut encore
empêcher cette reprise.

Tant que l’app reste ouverte, l’écran de nettoyage puis l’accueil indiquent
si la suppression a été acceptée ou si elle a probablement été traitée.
Réessayer le nettoyage ne renvoie aucune demande de suppression. Après un
redémarrage, le motif conservé pour la purge ne permet pas de distinguer
ces deux résultats.

## Validation avant diffusion

Utiliser des comptes de test dédiés sur iPhone avec
[l’API de recette sur appareil signé](IOS.md#api-de-recette-sur-appareil-signé).

1. Essayer un invité avant et après activation, un inscrit avec et sans mot
   de passe et un profil restreint. Vérifier le mot de passe faux, le 401
   tronqué et la réinitialisation avec défi réussi, annulé ou expiré.
2. Déclencher une expiration pendant la demande, puis une déconnexion suivie
   d’une reconnexion. Vérifier qu’un 202 tardif ne ferme aucune nouvelle
   session. Distinguer une panne avant envoi d’une réponse perdue.
3. Interrompre l’app après enregistrement du motif et avant l’arrêt confirmé
   du tunnel. Vérifier au redémarrage la purge du seul compte visé et
   l’absence de reprise automatique.
4. Essayer une demande pendant un achat et une autorisation parentale.
   Vérifier les liens de gestion et la poursuite de l’abonnement après
   suppression. Contrôler séparément la révocation des accès, les données
   supprimées côté serveur, les délais et la confirmation finale.

Les tests automatisés sont dans [account_deletion_test.dart](../test/core/account_deletion_test.dart),
[onboarding_return_test.dart](../test/widget/onboarding_return_test.dart) et
[audit6_suppression_test.dart](../test/audit6_suppression_test.dart).
Des tests couvrent aussi les [opérations concurrentes](../test/account_deletion_races_test.dart)
et les [avis de réinitialisation](../test/password_reset_notice_test.dart).
Les [tests Swift de session](../tools/tests/SessionTests.swift) et de
[stockage](../tools/tests/StorageTests.swift) contrôlent la reprise et la purge.
