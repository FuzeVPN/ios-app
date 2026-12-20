# Contrat d’abonnement App Store

Ce document décrit **le contrat attendu par le client iOS**. Les trois routes
`app-store` restent à déployer sur le service FuzeVPN. Sans contexte d’achat
valide, l’application peut afficher les prix mais elle ne lance aucun paiement.
Elle continue de lire les droits existants sur la route commune. Elle n’envoie
jamais un justificatif Apple à une route Google Play.

La [demande de suppression de compte](ACCOUNT_DELETION.md) dépend aussi
d’une route à déployer. La suppression ne résilie pas un abonnement.

## Catalogue à créer dans App Store Connect

L’app `com.fuzevpn.ios` utilise un seul groupe d’abonnements renouvelables.
Les deux produits donnent les mêmes droits Premium.

| Identifiant de produit Apple | Offre du canal Flutter | Période |
|---|---|---|
| `com.fuzevpn.premium.monthly` | `premium` / `monthly` | `P1M` |
| `com.fuzevpn.premium.yearly` | `premium` / `yearly` | `P1Y` |

Configurer soit le tarif de base seul, soit un essai gratuit de **14 jours**
suivi du tarif de base. L’application interroge StoreKit pour connaître
l’éligibilité à l’essai, utilise ses prix localisés et vérifie l’offre à nouveau
avant de lancer la feuille de paiement. Le service reçoit uniquement la preuve
de transaction. Il détermine le produit et les droits associés côté serveur.

## Requêtes et réponses

L’origine de production est `https://api.fuzevpn.com/`. Les échanges utilisent
JSON et exigent `Cache-Control: no-store`. Les appels authentifiés portent
`Authorization: Bearer <access_token>`. Les corps, justificatifs JWS, identifiants
de rattachement, jetons et secrets invités doivent rester hors des journaux,
des traces et des rapports de diagnostic.

### Lecture des droits

`GET /v1/billing/subscription` requiert une session. La réponse HTTP 200
contient directement l’objet d’abonnement. Ce même objet apparaît dans le
champ `subscription` des réponses de vérification et de restauration.

```json
{
  "status": "active",
  "has_access": true,
  "provider": "app_store",
  "expires_at": "2027-01-15T12:00:00Z"
}
```

Le client accepte `inactive`, `active`, `past_due`, `expired`, `canceled` et
`withdrawn`. Le champ `expires_at` contient une date RFC 3339 ou `null`.
`provider` vaut `app_store` pour Apple, `google_play` pour Google, `sumup` pour
le Web ou `null` en l’absence de fournisseur. Un incident de paiement Apple
peut être signalé avec `past_due`. Seul le booléen `has_access` détermine les
droits d’abonnement. Le profil de compte doit également autoriser le VPN.

### Contexte avant achat

`GET /v1/billing/providers/app-store/purchase-context` requiert une session.
La réponse HTTP 200 contient deux champs obligatoires.

```json
{
  "obfuscated_account_id": "724b2228-6ac6-4b6c-8e98-5f34b941e6fd",
  "purchase_allowed": true
}
```

Le service attribue un UUID opaque, stable et unique par compte FuzeVPN,
y compris pour un invité. Il le renvoie en minuscules avec tirets. StoreKit
reçoit cet UUID dans `appAccountToken`. Conserver cette liaison lors de la
conversion d’un compte invité en compte personnel. Refuser un second achat
avec `purchase_allowed: false` si le compte possède déjà un abonnement actif,
quelle que soit la boutique, ou attend le règlement d’un achat précédent.

### Vérification d’une transaction

`POST /v1/billing/providers/app-store/purchases/verify` requiert une session.
Le seul champ du corps est `purchase_token`, la chaîne JWS signée complète
de la transaction StoreKit. La preuve reste en mémoire côté Flutter.

```json
{
  "purchase_status": "verified",
  "subscription": {
    "status": "active",
    "has_access": true,
    "provider": "app_store",
    "expires_at": "2027-01-15T12:00:00Z"
  }
}
```

| HTTP | `purchase_status` | Traitement du client |
|---|---|---|
| 200 | `verified` | Applique les droits rendus et demande la finalisation StoreKit de la transaction encore ouverte, y compris si les droits ont expiré. |
| 200 | `pending` | Conserve le paiement en attente. Une restauration ultérieure peut reprendre la vérification. |
| 202 | `processing` | Réessaie au premier plan au plus cinq fois. Le délai vient de `Retry-After` entre 1 et 60 secondes, sinon de la série 2, 4, 8, 12 et 16 secondes. |

Traiter chaque transaction de façon idempotente. Vérifier côté serveur la
signature Apple, l’environnement, l’identifiant d’app, le produit et son groupe,
la validité des droits, les éventuels remboursements et la correspondance
avec le compte. Lier la chaîne de renouvellements par `originalTransactionId`
et dédupliquer par environnement et `transactionId`. Ne jamais transférer de
droits à un autre compte lors d’une restauration. Sans rattachement connu,
refuser l’attribution automatique.

Un réabonnement dans le même groupe garde l’`originalTransactionId` de la
chaîne, même s’il est payé par un autre compte FuzeVPN. Une nouvelle
transaction achetée sur une chaîne **expirée** rattache cette chaîne au compte
de son `appAccountToken`, à partir de cette transaction. Les périodes
antérieures restent à l’ancien compte. Une chaîne encore **active** n’est
jamais transférée. Avant tout paiement, l’app relit les abonnements actifs du
groupe. Si l’un d’eux porte un autre `appAccountToken`, ou aucun, elle refuse
l’achat avec le code `account_mismatch` et affiche
`billing.playReceiptUnlinked`, avec l’accès à la gestion des abonnements.
Si la vérification répond tout de même HTTP 409 `app_store_account_mismatch`,
l’app ne finalise pas la transaction et ne la présente pas comme un paiement
en attente. Elle affiche ce même message, bloque un nouvel achat et propose
la gestion de l’abonnement. Une restauration ultérieure renvoie la
transaction au serveur.

### Transactions inachevées

Une fois le compte et son contexte d’achat rétablis, le canal iOS
`queryUnfinishedPurchases` relit `Transaction.unfinished`. Cette lecture est
indépendante du catalogue des droits actifs fourni par `queryOwnedPurchases`.
Un renouvellement plus récent ou une expiration ne dispensent pas de vérifier
une ancienne transaction encore ouverte. Le champ `transactionId` circule
entre Swift et Flutter sous forme de chaîne décimale. Le justificatif JWS
reste le seul champ envoyé à la route de vérification.

Pour tester la reprise en sandbox, interrompre l’app après la réponse
`verified` et avant `finish()`, laisser passer un renouvellement, puis
relancer l’app sur le même compte. Vérifier la finalisation de l’ancienne
transaction et les droits de la période courante. Refaire le test sur un
autre compte et vérifier que sa session ne finalise pas la transaction.

### Récupération d’un invité

`POST /v1/auth/guest/app-store/restore` ne requiert aucune session. Flutter
n’appelle cette route que s’il dispose d’un seul reçu. Le corps contient
`purchase_token` (même JWS) et `guest_credential` (32 octets aléatoires
encodés en base64url sans remplissage et conservés dans le stockage chiffré).
Le service doit vérifier la transaction et retrouver son propriétaire
initial avant d’émettre une session. La réponse HTTP 201 contient les champs
suivants.

| Champ | Valeur |
|---|---|
| `identity_kind` | `guest` |
| `user_id` | Identifiant du compte invité, 3 à 128 caractères parmi `A-Za-z0-9_-` |
| `access_token`, `expires_at` | Jeton de session et échéance RFC 3339 |
| `purchase_status` | `verified` ou `pending` |
| `subscription` | Objet commun d’abonnement |

Une répétition du même couple après perte de la réponse retrouve le même
invité. Si le propriétaire a créé un compte personnel, répondre HTTP 409
avec `{"error":"account_login_required"}`. Si le secret invité est déjà lié à
un autre compte, répondre HTTP 409 avec `{"error":"guest_credential_conflict"}`.
Le client réessaie une seule fois avec un secret neuf dans ce dernier cas.
Il n’appelle `finishTransaction` qu’après adoption de la session vérifiée.

### Erreurs proposées pour le service

Employer le format commun `{"error":"code_stable"}`. Les erreurs ne doivent
contenir aucune copie du reçu ou du contexte d’achat.

| HTTP | Code proposé |
|---|---|
| 400 | `app_store_purchase_invalid` |
| 409 | `app_store_account_mismatch`, `app_store_purchase_unsupported` ou `app_store_test_purchase_not_allowed` |
| 503 | `app_store_unavailable` |

## Cycle de vie et validation

Le canal `com.fuzevpn/billing` garde les cinq méthodes communes. Sur iOS,
`syncPurchases` sans argument déclenche `AppStore.sync()` uniquement à la
demande de l’utilisateur. Les lectures automatiques au démarrage ou au retour
au premier plan restent silencieuses. Le retour au premier plan ne relit les
achats qu’après un vrai passage en arrière-plan : la feuille de paiement
StoreKit rend seulement l’app inactive et ne déclenche aucune restauration.
Une restauration automatique ne remplace pas le message affiché, par exemple
le résultat d’un achat, et n’annonce ni `billing.restoreEmpty` ni
`billing.restored`, sauf si l’accès revient. Ces deux messages restent
réservés à la restauration demandée par l’utilisateur. La méthode `finishTransaction` reçoit
`{"purchaseToken":"<JWS>"}` après vérification serveur. Si elle échoue, la
transaction peut être relue lors d’une restauration. Le canal
`com.fuzevpn/billing/events` accepte aussi `pending` avec
`obfuscatedAccountId` quand StoreKit attend une autorisation sans avoir émis
de reçu. Une mise à jour de transaction déclenche alors la vérification.

Configurer côté serveur les notifications App Store Server Notifications V2 et
les accès App Store Server API pour suivre les renouvellements, interruptions
de paiement, remboursements et révocations hors application. Garder les clés
privées exclusivement sur le serveur. Isoler les données de test des données
de production. Tester séparément les transactions locales Xcode et celles de
la sandbox Apple, y compris TestFlight.

Avant publication, vérifier sur appareil l’achat avec et sans essai, le refus
du paiement, l’approbation différée, la fermeture de l’app avant vérification,
le rétablissement du réseau, la restauration après réinstallation et le
changement de compte FuzeVPN sur le même compte Apple. Pour ce dernier cas,
laisser expirer l’abonnement du compte A, se réabonner avec un compte B sur le
même compte Apple, puis vérifier que B reçoit les droits, que la transaction
est finalisée et que A ne les retrouve pas. Vérifier aussi qu’un compte B ne
peut pas payer tant que l’abonnement de A est actif, et qu’il voit le message
de blocage.
