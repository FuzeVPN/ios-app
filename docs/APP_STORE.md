# Contrat d’abonnement App Store

L’API 073 est en production depuis le 29 décembre 2026. **Les achats et la
restauration App Store restent fermés** (`503 app_store_unavailable`).
[`IosServices.appStore`](../lib/core/ios_services.dart) reste à `false`.
Le client ne souscrit pas au canal StoreKit et ne lance aucun paiement.
La suppression d’un invité est ouverte indépendamment de ce réglage.

Le parcours ci-dessous s’applique après ouverture du service. Le contrat
`app-store-billing.md` de l’API fait foi. Les noms Flutter en `Play` viennent
du client Android. Sur iOS, [le sélecteur de boutique](../lib/core/play_billing.dart)
utilise `app-store` et le [pont natif](../ios/Runner/Billing/BillingBridge.swift)
appelle StoreKit. Aucun reçu Apple ne part vers Google Play.

| Parcours | Requête | Session |
|---|---|---|
| [Création ou reprise d’un invité](#récupération-dun-invité) | `POST /v1/auth/guest` | Aucune |
| [Lecture des droits](#droits-communs) | `GET /v1/billing/subscription` et `GET /v1/me` | Compte ou invité |
| [Contexte avant achat](#contexte-avant-achat) | `GET /v1/billing/providers/app-store/purchase-context` | Compte ou invité |
| [Vérification d’une transaction](#vérification-dune-transaction) | `POST /v1/billing/providers/app-store/purchases/verify` | Compte ou invité |
| [Récupération d’un invité](#récupération-dun-invité) | `POST /v1/auth/guest/app-store/restore` | Aucune |
| [Suppression d’un invité](ACCOUNT_DELETION.md#compte-invité) | `POST /v1/me/deletion-requests` | Invité |

## Catalogue dans App Store Connect

L’app `com.fuzevpn.app` (Apple ID `6851749040`) utilise un seul groupe
d’abonnements renouvelables. Les deux produits donnent les mêmes droits
Premium sur toutes les plateformes du compte.

| Identifiant de produit Apple | Offre API | Formule du canal Flutter | Période |
|---|---|---|---|
| `com.fuzevpn.premium.month` | `monthly` | `premium` / `monthly` | `P1M` |
| `com.fuzevpn.premium.yearly` | `annual` | `premium` / `yearly` | `P1Y` |

[PremiumOffer.swift](../ios/Runner/Billing/PremiumOffer.swift) associe
explicitement chaque formule à son identifiant. Le serveur lit le produit
dans la transaction signée. Le client ne lui envoie aucun nom de formule.

### Présentation du prix

Les deux abonnements utilisent **le tarif de base seul**, sans essai gratuit.
Chaque offre contient une phase payante récurrente et `offerId: null`.
Le prix localisé et la période viennent de StoreKit. L’écran met en avant le
montant facturé par période, sans promettre de gratuité. Le pont compare le
devis choisi au prix actuel avant d’ouvrir la feuille de paiement. Si le prix
a changé, l’app présente les nouvelles offres et attend un nouveau choix.

### Achats multipostes à refuser

Pour chacun des deux produits, choisir **No, don’t allow multiseat purchases**
dans App Store Connect. Les licences attribuées (`ASSIGNED`) et les quantités
multiples ne donnent aucun accès. L’API répond `409 app_store_purchase_unsupported`.

<a id="partage-familial-et-codes-doffre-interdits"></a>

### Partage familial et codes d’offre

Garder le partage familial désactivé sur les deux produits. Une transaction
`familyShared` appartient à un autre membre. Le pont l’écarte de la
vérification et de la restauration et la laisse non terminée. Elle ne bloque
pas l’achat personnel du bénéficiaire. L’API refuse aussi le partage familial
avec `409 app_store_purchase_unsupported`.

Le catalogue ne nécessite aucun code d’offre. Un achat individuel vérifié
par StoreKit peut arriver sans `appAccountToken`, notamment depuis la page
App Store. Il suit alors le [rattachement à une session](#vérification-dune-transaction).

## Requêtes et réponses

L’origine de production est `https://api.fuzevpn.com/`. Les échanges utilisent
JSON. Les réponses portent `Cache-Control: no-store`. Les appels authentifiés
portent `Authorization: Bearer <access_token>`. Les corps, justificatifs JWS,
identifiants de rattachement, jetons et secrets invités restent hors des
journaux, des traces et des rapports de diagnostic. Les clés privées Apple
(`.p8`) restent exclusivement côté serveur.

<a id="contrôles-communs-à-étendre"></a>

### Droits communs

`GET /v1/billing/subscription` renvoie le même objet que le champ
`subscription` des réponses de vérification et de restauration.

```json
{
  "status": "active",
  "has_access": true,
  "provider": "app_store",
  "expires_at": "2027-01-15T12:00:00Z"
}
```

`has_access` détermine les droits d’abonnement, y compris après un HTTP 202.
Pour utiliser le VPN, `can_use_vpn` de `GET /v1/me` doit également être vrai.
Après un changement de droits, relire le profil. Si cette lecture échoue,
**Actualiser l’accès** permet de la reprendre.

Pour Apple, le statut public est `active` pendant la période payée et le
délai de grâce, `expired` après expiration et `canceled` pendant une nouvelle
tentative de prélèvement, après remboursement ou après révocation. Un droit
actif acquis chez un autre fournisseur peut rester valable.

### Contexte avant achat

`GET /v1/billing/providers/app-store/purchase-context` renvoie HTTP 200
avec les deux champs suivants.

```json
{
  "obfuscated_account_id": "724b2228-6ac6-4b6c-8e98-5f34b941e6fd",
  "purchase_allowed": true
}
```

Chaque achat commencé ou poursuivi dans l’app exige un contexte frais
pour la session choisie. Le pont transmet l’UUID `obfuscated_account_id`
à StoreKit dans `.appAccountToken(...)`. Cet UUID reste stable lors de la
conversion d’un invité en compte personnel. Sans contexte valide ou si
`purchase_allowed` vaut `false`, aucune feuille d’achat ne s’ouvre.

L’API refuse notamment un abonnement actif chez un autre vendeur, une
opération en attente, un achat Apple ou Google encore en cours ou une
adresse non confirmée pour un compte qui ne vient pas d’un invité. Un accès
offert ne bloque pas l’achat. Ces règles concernent le lancement d’un
nouveau paiement. Une transaction déjà payée doit être vérifiée même quand
un autre abonnement existe. Dans ce cas, les deux abonnements peuvent
coexister. Le client doit résilier celui qu’il ne souhaite pas conserver.

Avant le paiement, si StoreKit signale un abonnement individuel actif sans
jeton, le pont répond `already_owned`. Flutter relit les transactions pour
faire vérifier le reçu et éviter un second débit. Si l’abonnement porte le
jeton d’un autre compte, le pont signale `account_mismatch` et le client
peut [retrouver le compte propriétaire](#conflit-de-compte-ou-propriétaire-supprimé).

#### Achat commencé sur la page App Store

À partir d’iOS 16.4, le pont écoute `PurchaseIntent.intents` lorsque Flutter
s’abonne à `com.fuzevpn/billing/events`. Il vérifie le produit et sa période
puis émet, par exemple, `{"type":"purchaseIntent","basePlanId":"monthly"}`.
Flutter attend une session choisie et le retour au premier plan. Il relit
`purchase-context`, puis, si l’achat est permis, le prix de la formule
demandée. Il lance le même achat avec le même jeton de compte que depuis
l’écran d’abonnement. Une intention seule ne prouve aucun paiement.

### Vérification d’une transaction

Une fois la session choisie, traiter les mises à jour de `Transaction.updates`,
parcourir `Transaction.unfinished` puis `Transaction.currentEntitlements`.
Envoyer chaque abonnement individuel FuzeVPN vérifié par StoreKit à
`POST /v1/billing/providers/app-store/purchases/verify`, **avec ou sans
`appAccountToken`**. Le seul champ du corps contient la valeur complète
de `VerificationResult.jwsRepresentation`.

```json
{"purchase_token":"<JWS>"}
```

Une transaction sans jeton ni propriétaire revient à la première session
qui la présente, même si la réponse initiale est HTTP 202. Laisser le client
se connecter ou choisir le mode invité avant cet envoi. Un jeton fourni
mais inconnu de l’API entraîne un conflit de compte.

L’API identifie la chaîne par l’environnement et `originalTransactionId`.
Une chaîne active ne se transfère pas entre deux comptes ouverts. Un nouvel
achat après expiration peut rattacher la nouvelle période à l’autre compte.
La décision appartient à l’API. Le client ne déduit pas le propriétaire de
la seule présence ou absence d’un jeton.

| Réponse de vérification | Traitement |
|---|---|
| `200` et `purchase_status: "verified"` | Appliquer les droits renvoyés et appeler `finish()` pour la transaction ouverte, même si la période est expirée. |
| `202` et `purchase_status: "processing"` | Lire `subscription.has_access`, laisser la transaction ouverte et réessayer après `Retry-After`. L’API conserve la transaction et la relit aussi. |
| `409` | Garder la transaction ouverte. Traiter le code précis ci-dessous. |
| `429 rate_limited` | Attendre une minute avant de réessayer, sans finaliser. |
| `503 app_store_unavailable` | Laisser la transaction ouverte et respecter `Retry-After` lorsqu’il est fourni. |

Seul **HTTP 200 avec `verified` sur `purchases/verify`** autorise la
finalisation. Un refus ne doit pas empêcher l’envoi des autres transactions.
StoreKit redonne les transactions non terminées au prochain lancement.

### Transactions inachevées

Le canal iOS `queryUnfinishedPurchases` lit la file indépendamment des
droits actuels de `queryOwnedPurchases`. Un renouvellement plus récent ou
une expiration ne dispense pas de vérifier une ancienne transaction encore
ouverte. Le champ `transactionId` circule entre Swift et Flutter sous forme
de chaîne décimale.

Si une entrée échoue à la vérification locale, le canal renvoie
`{"complete":false,"purchases":[…]}` avec les seuls reçus lisibles et
vérifiés. Une lecture complète renvoie une liste. Une lecture partielle ne
prouve pas qu’une transaction a disparu.

### Récupération d’un invité

La route `POST /v1/auth/guest/app-store/restore` ne requiert aucune session.
S’il y a plusieurs reçus actifs, l’app ne choisit pas leur propriétaire à
la place du client. Pour un reçu, elle envoie le corps suivant.

```json
{"purchase_token":"<JWS>","guest_credential":"<secret invité>"}
```

Le secret contient 32 octets aléatoires encodés en base64url sans remplissage.
L’app le conserve en stockage protégé avant l’envoi. En cas de réponse perdue,
le même couple reçu et secret retrouve le même invité.

- **HTTP 201** renvoie la session (`identity_kind: "guest"`, `user_id`,
  `access_token`, `expires_at`), `purchase_status` et `subscription`. Une fois
  la session adoptée, faire vérifier à nouveau une transaction encore ouverte
  par `purchases/verify`. Le 201 seul n’autorise jamais `finish()`.
- **409 `app_store_purchase_unclaimed`** indique un achat sans propriétaire
  présenté avec un secret inconnu. Rien n’a été enregistré. Proposer de se
  connecter ou de continuer en invité. Après le choix et, pour une création,
  les consentements, envoyer le même JWS à `purchases/verify` avec la session
  choisie. Ne pas déclencher un second paiement.
- **409 `account_login_required`** demande de se connecter au compte personnel.
  **409 `guest_credential_conflict`** indique un secret déjà lié à un autre
  invité. Réessayer une seule fois avec un secret neuf.
- **503 `app_store_unavailable`** ne crée aucune session. Conserver le couple
  et attendre `Retry-After` lorsqu’il est fourni. Après **429**, attendre
  une minute.

Pour créer un invité, `POST /v1/auth/guest` envoie les consentements recueillis
et l’origine iOS. Le champ `store` ne change aucun droit.

```json
{
  "guest_credential": "<secret invité>",
  "terms_accepted": true,
  "privacy_accepted": true,
  "store": "app_store"
}
```

Un invité devenu compte personnel se reconnecte à ce compte. Si la route
répond `401 unauthorized`, le secret peut appartenir à un invité supprimé ou
suspendu. Proposer de repartir avec un nouveau secret et attendre l’accord du
client.

### Conflit de compte ou propriétaire supprimé

**409 `app_store_account_mismatch`** peut désigner un autre compte FuzeVPN,
un invité encore ouvert ou un compte supprimé. La transaction reste non
terminée. Le client choisit d’abord de se connecter à l’autre compte ou de
restaurer l’achat avec un secret invité neuf. Ne proposer les réglages
d’abonnement Apple pour résilier que si **cette restauration répond aussi
409 `app_store_account_mismatch`**. Les autres codes de restauration suivent
leur traitement propre.

La [suppression de l’invité](ACCOUNT_DELETION.md#compte-invité) passe par
`POST /v1/me/deletion-requests` avec `{"confirm":true}`. Dès le
`202 deletion_pending`, effacer le secret invité. La suppression du compte
ne résilie pas l’abonnement Apple. Prévenir le client et lui indiquer où
arrêter le renouvellement. Les paiements de l’ancienne période ne rouvrent
jamais le compte supprimé. L’API décide du rattachement d’un achat ultérieur.

### Autres erreurs

Les erreurs utilisent le format `{"error":"code_stable"}`.

| Réponse | Signification et traitement |
|---|---|
| `400 app_store_purchase_invalid` | Signature, bundle ou contenu invalide. |
| `409 app_store_purchase_unsupported` | Produit ou type d’achat non pris en charge. |
| `409 app_store_test_purchase_not_allowed` | Transaction locale Xcode ou Sandbox refusé par le serveur. |
| `409 account_changed_concurrently` | Compte ou achat occupé. Reprendre la même demande lors de la prochaine tentative. |

### Transactions Sandbox et Xcode

L’App Review et TestFlight achètent en Sandbox. L’API identifie l’environnement
dans la transaction signée et interroge le serveur Apple correspondant. Les
achats Sandbox acceptés ouvrent les droits pour leur durée réelle et restent
hors des chiffres de production, du parrainage et des commissions.
`APP_STORE_ALLOW_SANDBOX=false` les refuse. Les transactions signées par
Xcode sont toujours refusées. Aucune de ces erreurs n’autorise la finalisation.

## Cycle de vie et validation

### Paiement et autorisation parentale

Sur `com.fuzevpn/billing/events`, la réponse directe de la feuille d’achat
porte `obfuscatedAccountId` au niveau de l’événement. Une mise à jour
spontanée de `Transaction.updates` peut déclencher la vérification d’un reçu
du même compte sans clore cette attente. Le renouvellement du jeton de la
même session conserve l’attente. Une nouvelle session n’en hérite pas.

L’événement `pending` sans reçu indique une autorisation en attente
(« Demander l’autorisation d’achat »). Après approbation, une vérification
réussie ou un refus définitif du reçu courant met fin à cette attente.
Le champ local `purchaseDateMillis` donne la date d’achat vérifiée par
StoreKit, en millisecondes depuis l’époque Unix. Une transaction antérieure
au lancement de la feuille reste indépendante de la demande, même si
l’app la découvre après coup. Seul le service décide de l’accès.
Une [suppression de compte](ACCOUNT_DELETION.md#paiement-en-cours) en cours
empêche le lancement d’un achat.

Si une période expirée arrive pendant la vérification du prix, le pont
relit les droits et le statut du groupe avant de présenter la feuille.
Une période de grâce ou de relance du paiement bloque le nouvel achat.
L’utilisateur peut toujours annuler pendant cette relecture.

**Limite à reproduire en Sandbox.** Si la feuille ne rend jamais sa réponse
directe, un reçu spontané vérifié peut ouvrir les droits. L’app permet alors
de relire l’accès, mais bloque encore les nouveaux achats, la restauration
et la suppression pendant cette session. Tester la fermeture complète de
l’app et l’arrivée tardive d’une autorisation.

### Restauration et finalisation

Sur `com.fuzevpn/billing`, seul un geste de l’utilisateur déclenche
`syncPurchases` et donc `AppStore.sync()`. Si la synchronisation échoue ou
si l’utilisateur ferme l’invite, l’app consulte les reçus présents. Fermer
l’invite n’annule aucun achat. L’autorisation en attente reste visible.
Une synchronisation explicite réussie sans reçu du compte peut lever cette
attente, par exemple après un refus parental sans notification.

Au retour d’arrière-plan, une lecture réussie écarte les reçus disparus et
les avis devenus sans objet. Une lecture en erreur ne vaut pas inventaire
vide. Tant que l’accès reste acquis, une panne temporaire ne remplace pas le
résultat de l’achat. Fermer la feuille StoreKit sans passer en arrière-plan
ne déclenche aucune restauration.

Après HTTP 200 `verified`, `finishTransaction` reçoit
`{"purchaseToken":"<JWS>"}`. Si la file révèle plus tard que le reçu
du même propriétaire reste ouvert, l’app demande une seule finalisation
dans ce cycle, même si StoreKit a renouvelé la signature. Une file
incomplète ne confirme aucune disparition. En cas d’échec, la restauration
suivante peut reprendre la transaction.

### Révocation et remboursement

Si `Transaction.updates` livre une révocation vérifiée, le pont émet
`revoked` avec `obfuscatedAccountId` quand le jeton existe. Une révocation
sans jeton déclenche aussi une relecture des droits. Le reçu révoqué
reste exclu des preuves d’achat. Pour le compte concerné, l’app relit
`GET /v1/billing/subscription`, puis le profil si les droits ont changé.
Le serveur reçoit également les notifications App Store Server Notifications
V2 et relit les droits chez Apple.

### Contrôles avant diffusion

Les [tests Flutter](../test/app_store_billing_test.dart) simulent les événements
StoreKit. [Les tests Swift](../tools/tests/PremiumOfferTests.swift) exercent la
sélection, les preuves et les règles de rattachement sur des données locales.
Après ouverture du service de test, vérifier les parcours suivants sur
[iPhone signé](IOS.md#api-de-recette-sur-appareil-signé) en Sandbox.

- Vérifier les deux prix au tarif de base, le changement de prix, l’annulation
  de la feuille et l’approbation différée. Tester une intention d’achat depuis
  la page App Store avec et sans session préalable sur iOS 16.4 ou ultérieur.
- Présenter un achat sans jeton, choisir la connexion ou le mode invité avec
  consentements, puis vérifier les droits et établir une connexion VPN.
  Après réinstallation, restaurer l’invité et refaire la connexion VPN.
- Interrompre l’app après `200 verified` et avant `finish()`, laisser passer
  un renouvellement, puis vérifier à la reprise la finalisation de l’ancienne
  période et les droits de la nouvelle. Tester les reprises après perte réseau,
  `202`, `429` et `503`.
- Sur le même compte Apple, vérifier le conflit entre deux comptes FuzeVPN,
  la restauration avec un secret neuf, puis le réabonnement après expiration.
  Vérifier la propagation d’un remboursement avec et sans jeton.
- Vérifier en configuration App Review l’acceptation des transactions Sandbox
  sur `purchases/verify` et sur la restauration invitée. Confirmer le refus
  d’une transaction locale Xcode, sans finalisation.

Avant soumission, vérifier dans App Store Connect que les achats multipostes
sont refusés et que le partage familial est désactivé sur les deux produits.
Confirmer que seuls les tarifs de base sont configurés.
