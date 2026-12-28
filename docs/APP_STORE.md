# Contrat d’abonnement App Store

Le client iOS utilise StoreKit pour l’achat et demande au service FuzeVPN de
confirmer les droits. Les requêtes suivantes décrivent le contrat attendu.
Vérifier leur disponibilité sur le service utilisé pour les essais.

| Parcours | Requête attendue |
|---|---|
| [Contexte avant achat](#contexte-avant-achat) | `GET /v1/billing/providers/app-store/purchase-context` |
| [Vérification d’une transaction](#vérification-dune-transaction) | `POST /v1/billing/providers/app-store/purchases/verify` |
| [Récupération d’un invité](#récupération-dun-invité) | `POST /v1/auth/guest/app-store/restore` |
| [Suppression d’un invité](ACCOUNT_DELETION.md#compte-invité) | `POST /v1/me/deletion-requests` |

Sans contexte valide, l’app peut afficher les prix et lire les droits
existants, mais elle ne lance aucun paiement. Vérifier aussi les
[contrôles communs](#contrôles-communs-à-étendre) pour qu’un invité ayant
payé puisse utiliser le VPN. La suppression du compte ne résilie pas
l’abonnement.

Certains noms Flutter en `Play` sont hérités du client Android. Sur iOS,
[`BillingStore.current`](../lib/core/play_billing.dart) sélectionne
`app-store` et le [pont natif](../ios/Runner/Billing/BillingBridge.swift)
appelle StoreKit. Aucun reçu Apple n’est envoyé aux routes Google Play.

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

### Présentation du prix et de l’essai

La [page Abonnements d’Apple](https://developer.apple.com/app-store/subscriptions/)
demande que le montant facturé soit l’élément de prix le plus visible. Sur iOS,
l’écran d’abonnement applique donc ces règles :

- le grand titre et le sous-titre ne parlent jamais de l’essai ;
- après le choix d’une formule avec essai, le résumé commence par le prix
  facturé et sa période, en 24 points. « Aujourd’hui, rien à payer » et la
  durée de l’essai viennent dessous, en 14 points, puis le prix suivant et la
  date prévue du premier débit ;
- sur un écran de 375 × 667 points, le prix, la mention de l’essai et le bouton
  sont visibles en même temps. Dans quelques langues aux textes plus longs
  (tamoul, birman), un léger défilement peut rester nécessaire : à contrôler
  sur iPhone ;
- le résultat d’un achat ou d’une restauration s’affiche juste au-dessus du
  bouton. La page y revient d’elle-même, sans qu’il faille la faire défiler.

`test/audit5_comptes_paywall_test.dart` vérifie le prix et l’essai en français
et en anglais, à la taille de texte par défaut, et le résultat d’un achat ou
d’une restauration en français, avec un texte agrandi aussi.
L’App Review reste seule juge de cette présentation.

### Achats multipostes à refuser

App Store Connect autorise **par défaut** l’achat de plusieurs sièges d’un
abonnement, y compris par une organisation. La personne qui reçoit un siège
obtient une transaction de type `assigned`, qui peut n’avoir aucun
`appAccountToken`. L’app ne la reconnaît pas : elle ne l’envoie pas au service,
et **Déjà acheté ?** ne trouve rien. L’organisation paierait donc sans que la
personne ait accès.

Sur `com.fuzevpn.premium.monthly` et sur `com.fuzevpn.premium.yearly`, choisir
**No, don’t allow multiseat purchases** dans les options d’achat, avant de
soumettre les produits à l’approbation.

### Partage familial et codes d’offre interdits

**Ne jamais activer le partage familial** sur `com.fuzevpn.premium.monthly`
ni sur `com.fuzevpn.premium.yearly`. Dans App Store Connect, ce réglage est
irréversible : une fois activé, il ne se désactive plus pour le produit. Une
transaction partagée en famille (`ownershipType` = `familyShared`) relève de
l’achat d’un autre membre et n’est rattachée à aucun compte FuzeVPN du
bénéficiaire. Le client iOS l’écarte : il ne l’envoie ni à la vérification,
ni à la restauration, ni à la récupération invitée, et ne s’en sert pas pour
refuser l’achat du bénéficiaire. Celui-ci peut donc s’abonner lui-même, mais
le partage ne lui donne aucun droit. Quand StoreKit la livre par
`Transaction.updates`, l’app la finalise sans la transmettre à Flutter, pour
qu’elle ne revienne pas à chaque lancement.

Ce traitement est vérifié par `tools/tests/storekit.sh` sur les champs de la
transaction (`StoreReceipt.isEvidence` et `StoreReceipt.isFamilyShared`).
Une `Transaction` ne se construit pas hors de StoreKit : le passage d’une
vraie transaction partagée par `owned()`, `finish()` et `Transaction.updates`
n’est pas exercé. Il demanderait le partage familial actif sur un produit, ce
qui est interdit sur les deux produits de production.

**Ne créer aucun code d’offre**, ni aucune autre offre que l’essai gratuit
décrit ci-dessus, tant que l’app ne les gère pas. Un code utilisé dans l’App
Store produit une transaction sans `appAccountToken` : le service ne peut la
rattacher à aucun compte et l’abonné paierait sans accès. L’app ne l’envoie
pas à la vérification et refuse tout nouvel achat de ce compte Apple avec le
code `account_mismatch`. Elle affiche `billing.playReceiptUnlinked` (« ce
compte de l’App Store détient déjà un abonnement Fuze Premium qui n’est pas
actif pour ce compte FuzeVPN ») et propose la gestion de l’abonnement. Prendre
en charge les codes d’offre demanderait une feuille d’échange dans l’app et un
rattachement côté serveur, qui restent à concevoir.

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
La carte **Compte** identifie le fournisseur connu (`app_store`, `google_play`,
`sumup` pour le Web ou `paypal`). Si `provider` est inconnu ou nul, elle
affiche le statut sans répéter le titre Premium. Un incident de paiement
Apple peut être signalé avec `past_due`. Seul le booléen `has_access`
détermine les droits d’abonnement. Le profil doit aussi autoriser le VPN.

### Contrôles communs à étendre

Dans la version du serveur examinée, seuls les achats Google Play ouvrent
des droits aux invités. Pour prendre en charge les achats `app_store`,
adapter aussi les contrôles communs.

- Autoriser `purchase-context` et `purchases/verify` pour une session invitée.
- Tenir compte de l’achat vérifié dans `can_use_vpn` de `GET /v1/me`.
- Renvoyer les mêmes droits dans `GET /v1/billing/subscription` et dans
  l’objet `subscription` de la vérification et de la restauration.
- Appliquer ces droits à la création d’un appareil, aux profils WireGuard,
  AmneziaWG et OpenVPN, à leur renouvellement et aux entrées Furtif.

La même règle vaut après la création du compte, tant que l’adresse e-mail n’est
pas confirmée.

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
quelle que soit la boutique, ou attend le règlement d’un achat précédent. Un
compte inscrit dont l’adresse n’est pas confirmée le reçoit aussi, sauf s’il
vient d’un invité : l’app lui demande alors de confirmer son adresse au lieu
de proposer un abonnement.

Refuser aussi tant qu’un autre fournisseur doit encore retenter le paiement d’un
abonnement (`past_due`) : le client paierait chez Apple, puis serait débité par
la relance. De son côté, une relance par carte ne doit débiter aucun compte qui
a un autre abonnement actif, comme c’est déjà le cas des relances PayPal. Une
fois l’abonnement `expired`, l’achat est de nouveau permis.

Quand l’achat est refusé, l’app n’ouvre aucune feuille de paiement et le dit :

- `billing.otherPaymentDue` si l’abonnement lu est `past_due` chez un autre
  fournisseur que l’App Store. L’app applique ce refus même si le service
  répond `purchase_allowed: true` ;
- `verification.message` si l’adresse du compte reste à confirmer, avec
  **Renvoyer l’e-mail** et le résultat de ce renvoi ;
- `billing.purchaseRefused` dans les autres cas.

L’écran d’abonnement propose alors **Réessayer**, qui relit les droits, le
contexte et les offres.

Si cette lecture ou celle des droits échoue, l’app n’ouvre aucun paiement et
choisit son message d’après la réponse. Elle ne dit rien si l’accès vient d’être
confirmé et que seul le contexte manque, car un abonné n’a rien à acheter. Une
restauration demandée par l’utilisateur a besoin de ce contexte : son échec est
toujours annoncé.

| Échec | Message affiché |
|---|---|
| Réseau du téléphone | Le message de cette panne (absence de réseau, connexion à un réseau Wi-Fi, etc.). |
| HTTP 404 (route absente) | `billing.comingSoon` : les abonnements ne sont pas encore proposés. |
| Toute autre réponse, dont 429 et 5xx | `guest.serviceUnavailable` : le service est momentanément indisponible. |

Quand c’est StoreKit qui ne rend pas les offres, l’app affiche
`billing.catalogError` pour une panne de réseau et `billing.storeUnavailable`
pour tout autre échec. Si l’offre choisie a changé entre-temps, elle affiche
`billing.offerChanged` et présente les nouvelles offres.

Un achat peut donner les droits d’abonnement sans que le profil de compte ait
pu être relu. Tant que ce profil n’autorise pas le VPN, l’app relit `/v1/me` au
retour au premier plan, à l’événement de facturation suivant et par
**Actualiser l’accès**. Un échec n’est pas répété en boucle. À l’inverse, la
fin d’un abonnement lue par `GET /v1/billing/subscription`, quelle que soit la
boutique, fait relire `/v1/me` une fois : un droit retiré se voit sans
redémarrer l’app.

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
| 202 | `processing` | Réessaie au premier plan au plus cinq fois par transaction. Le délai vient de `Retry-After` entre 1 et 60 secondes, sinon de la série 2, 4, 8, 12 et 16 secondes. |

Chaque transaction a son propre décompte et son propre délai de relance.
Le traitement d’une ancienne transaction inachevée ne consomme donc aucun
des essais prévus pour un renouvellement.

Pendant ce délai, une restauration ou une notification StoreKit peut révéler
qu’une transaction de la file donne désormais un droit courant. L’app met à
jour le justificatif de cette transaction sans avancer la vérification.
Si le service confirme le retrait du droit Apple (`withdrawn`), la relance
est annulée lorsque deux lectures complètes du même cycle confirment
l’absence de la transaction dans les droits courants et la file, et
qu’aucune notification simultanée ne la signale.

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
Un abonnement partagé en famille n’est pas un achat du compte Apple : il
n’entre pas dans ce contrôle et ne bloque aucun achat.
Si la vérification répond tout de même HTTP 409 `app_store_account_mismatch`,
l’app ne finalise pas la transaction et ne la présente pas comme un paiement
en attente. Elle affiche ce même message, bloque un nouvel achat et propose
la gestion de l’abonnement. Une restauration ultérieure renvoie la
transaction au serveur.

Dans une même session, le refus définitif d’un reçu Apple par le service
reste valable après l’expiration d’un abonnement Web ou la résolution d’un
impayé chez un autre fournisseur. Le blocage et le lien de gestion persistent
jusqu’à ce qu’un inventaire confirme la disparition du reçu ou que le service
rende une nouvelle décision sur cette transaction. Une panne de vérification
conserve le refus.

### Transactions Sandbox et Xcode

L’App Review achète avec des comptes Sandbox, dans la build de production qui
appelle le serveur de production, avec ou sans compte FuzeVPN. Ce serveur
**doit** donc accepter une transaction dont le champ `environment` du JWS vaut
`Sandbox`, sur les deux routes qui reçoivent un JWS :
`POST /v1/billing/providers/app-store/purchases/verify` (avec session) et
`POST /v1/auth/guest/app-store/restore` (parcours invité). Il la vérifie
comme une transaction `Production` : signature Apple, identifiant d’app
(`bundleId`), produit et groupe, `appAccountToken` et correspondance avec le
compte. Les appels à l’App Store Server API qui la concernent visent
l’environnement Sandbox (`https://api.storekit-sandbox.itunes.apple.com`) et
non la production (`https://api.storekit.itunes.apple.com`). Choisir
l’environnement d’après le champ `environment` du JWS dont la signature a été
vérifiée. Une transaction Sandbox validée accorde les droits Premium au compte
qui l’a payée, puis le client la finalise comme une transaction réelle.
Enregistrer l’environnement avec chaque transaction pour tenir ces achats de
test à l’écart des achats réels (rapports, chiffre d’affaires). Les achats
TestFlight relèvent aussi de l’environnement Sandbox.

Le code HTTP 409 `app_store_test_purchase_not_allowed` est **réservé** aux
transactions de l’environnement `Xcode`, c’est-à-dire aux tests StoreKit
locaux. Leur JWS est signé par le certificat local d’Xcode, et non par Apple :
elles n’accordent jamais de droits. Leur signature échoue donc toujours à la
vérification de la chaîne de certificats Apple, et la règle précédente ne
peut pas s’appliquer. Règle explicite : si la chaîne de certificats du JWS
n’est pas celle d’Apple **et** que sa charge utile, lue sans vérification,
porte `environment` = `Xcode`, répondre HTTP 409
`app_store_test_purchase_not_allowed`. Cette valeur non vérifiée ne sert qu’à
choisir ce code d’erreur : ne jamais lire d’autre champ pour décider, ni
accorder de droits, ni enregistrer la transaction. Tout autre échec de
signature reste en HTTP 400 `app_store_purchase_invalid`. Ne jamais répondre
`app_store_test_purchase_not_allowed` pour une transaction `Sandbox` ou
`Production`. Sur la route avec session, le client traite ce refus comme
définitif : il ne finalise pas la transaction et ne la présente pas comme un
paiement en attente. Il affiche `billing.testPurchaseRejected`, bloque un
nouvel achat et propose la gestion de l’abonnement, comme pour
`app_store_account_mismatch`. Une restauration ultérieure renvoie la
transaction au serveur. La route invitée applique les mêmes règles ; son
client affiche aussi `billing.testPurchaseRejected`, sans accorder de droits.

### Transactions inachevées

Une fois le compte et son contexte d’achat rétablis, le canal iOS
`queryUnfinishedPurchases` relit `Transaction.unfinished`. Cette lecture est
indépendante du catalogue des droits actifs fourni par `queryOwnedPurchases`.
Un renouvellement plus récent ou une expiration ne dispensent pas de vérifier
une ancienne transaction encore ouverte. Le champ `transactionId` circule
entre Swift et Flutter sous forme de chaîne décimale. Le justificatif JWS
reste le seul champ envoyé à la route de vérification.

En cas d’échec de la vérification locale d’une entrée, le canal renvoie
`{"complete":false,"purchases":[…]}` avec les seuls reçus lisibles et
vérifiés. Une lecture complète conserve la réponse habituelle en liste.
L’app peut vérifier les reçus lisibles auprès du service. Elle attend une
lecture complète des droits et de la file avant de conclure au retrait
d’une transaction incertaine et de remplacer l’invité.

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

Si un achat abandonné a laissé un invité sans droits sur l’écran de
bienvenue, la restauration peut retrouver l’invité qui a payé. Le service
doit alors rétablir le compte propriétaire, sans transférer l’abonnement.
Si la vérification d’une ancienne transaction inachevée échoue en 503,
l’app conserve le compte courant. Une fois cette incertitude levée, par
exemple après un refus définitif de cette ancienne transaction, l’utilisateur
peut relancer la restauration sans redémarrer l’app.

#### Reçu dont le propriétaire a été supprimé

**Contrat proposé. La réponse actuelle du service n’est pas connue : elle
reste à confirmer.** Quand un compte FuzeVPN est supprimé, son abonnement Apple
continue et son reçu désigne un propriétaire qui n’existe plus. Le service doit
alors répondre HTTP 409 avec `{"error":"app_store_account_mismatch"}`. Il ne
doit pas répondre `account_login_required` : ce code demande de se connecter à
un compte qui n’ouvre plus. Il ne doit pas non plus créer un invité ni
transférer l’abonnement.

Sur ce code, choisir une formule ou toucher **Déjà acheté ?** affiche
`billing.playReceiptUnlinked` et propose la gestion de l’abonnement Apple.
Aucun paiement n’est lancé et la transaction n’est pas finalisée. L’utilisateur
peut arrêter le renouvellement, puis s’abonner de nouveau après l’échéance.
Tant que le service répond `account_login_required` dans ce cas, l’app
continue de demander une connexion impossible : la correction n’est complète
qu’avec cette réponse du service.

### Erreurs proposées pour le service

Employer le format commun `{"error":"code_stable"}`. Les erreurs ne doivent
contenir aucune copie du reçu ou du contexte d’achat.

| HTTP | Code proposé | Emploi et traitement du client |
|---|---|---|
| 400 | `app_store_purchase_invalid` | Justificatif illisible ou invalide, y compris toute signature invalide hors du cas `Xcode` ci-dessous. |
| 409 | `app_store_account_mismatch` | Chaîne liée à un autre compte FuzeVPN. Sur la route invitée, propriétaire supprimé (proposé, à confirmer). Refus définitif, sans finalisation. |
| 409 | `app_store_purchase_unsupported` | Transaction que le service ne prend pas en charge. Le client la garde non réglée et affiche `billing.verificationError`. |
| 409 | `app_store_test_purchase_not_allowed` | Uniquement pour une transaction de l’environnement `Xcode` (chaîne de certificats non Apple et charge utile `environment` = `Xcode`), jamais pour `Sandbox` ni `Production`. Sur les deux routes. Refus définitif, sans finalisation. |
| 503 | `app_store_unavailable` | Indisponibilité temporaire. |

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

Après vérification serveur, `finishTransaction` reçoit
`{"purchaseToken":"<JWS>"}`. Si la file révèle plus tard que le reçu
du même propriétaire reste ouvert, l’app demande une seule finalisation
dans ce cycle, même si StoreKit a renouvelé la signature. Une file
incomplète ne confirme aucune disparition. En cas d’échec, la restauration
suivante peut reprendre la transaction.

### Révocation et remboursement

Si `Transaction.updates` livre une révocation vérifiée d’un achat Premium
avec un `appAccountToken`, le canal émet `revoked` avec le seul champ
`obfuscatedAccountId`. Le reçu révoqué reste exclu des preuves d’achat.
Pour le compte correspondant, l’app relit `GET /v1/billing/subscription`
même si la lecture précédente date de moins d’une minute. Si une opération
empêche cette lecture, l’app la reporte à la fin de l’opération. Seule la
réponse du service détermine les droits. Si elle annonce leur retrait, l’app
relit aussi le profil. Vérifier en Sandbox avec l’onglet Compte ouvert, puis
avec un autre compte FuzeVPN connecté sur le même appareil. Mesurer le délai
entre le remboursement, l’événement Apple et la mise à jour du service.

### Contrôles avant diffusion

Les [tests de facturation](../test/app_store_billing_test.dart) simulent
les événements StoreKit. Vérifier les justificatifs réels et la propagation
des remboursements avec [l’API de recette sur appareil signé](IOS.md#api-de-recette-sur-appareil-signé).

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

Avant soumission, vérifier dans App Store Connect que les achats multipostes
sont refusés (voir
[Achats multipostes à refuser](#achats-multipostes-à-refuser)) et que le partage
familial est désactivé sur `com.fuzevpn.premium.monthly` et sur
`com.fuzevpn.premium.yearly`, et qu’aucun code d’offre ni aucune offre autre
que l’essai gratuit de 14 jours n’existe pour ces produits (voir
[Partage familial et codes d’offre interdits](#partage-familial-et-codes-doffre-interdits)).
Le partage familial activé par erreur ne peut pas être retiré : ne pas
soumettre, et prévoir sa prise en charge côté service avant toute publication.

Avant soumission, reproduire aussi l’achat de l’App Review : avec un compte
Sandbox, acheter dans une build de production qui appelle le serveur de
production. Vérifier que la transaction `Sandbox` est acceptée, qu’elle
accorde les droits et qu’elle est finalisée, sans réponse
`app_store_test_purchase_not_allowed`. Refaire cet achat Sandbox en mode
invité, sans compte FuzeVPN, sur la même build et le même serveur : l’app crée
la session invitée puis fait vérifier la transaction par `purchases/verify`.
Réinstaller ensuite l’app et restaurer en mode invité : la route
`POST /v1/auth/guest/app-store/restore` doit accepter la transaction
`Sandbox` et rendre la session invitée avec les droits. Dans les deux cas,
établir une vraie connexion VPN : le message de réussite ne prouve pas que les
contrôles communs ont été étendus. Vérifier enfin
qu’une transaction locale Xcode reçoit ce refus et que l’app l’affiche, sans
paiement en attente.
