# Android 1.4.0+80400 — 2026-12-19

## Français

- SmartDNS : dans Compte > Protection, sous le bloqueur de publicité, une
  page sert aux appareils du domicile qui ne peuvent pas utiliser de VPN
  (TV, console, routeur). Elle montre l’adresse que le compte a autorisée
  et celle du réseau en cours, autorise ou remplace cette adresse, la
  retire après confirmation, donne les adresses DNS à saisir sur ces
  appareils, laisse choisir le serveur et liste les services compatibles.
- L’adresse s’autorise sur le Wi-Fi du domicile, VPN déconnecté. Tant
  qu’un tunnel est actif, la page le dit et ne propose rien à autoriser.
  Elle indique aussi pourquoi une adresse est refusée : pas d’IPv4, adresse
  non publique, adresse déjà autorisée par un autre compte, limite de
  changements atteinte.
- SmartDNS n’est pas proposé aux comptes invités. Sur Android TV, la page
  se pilote à la télécommande. Les textes existent dans les soixante-dix
  langues.

Vérifié avec le service réel sur un téléphone Android 14 et sur Android
TV 16 émulés : autorisation de l’adresse, retrait confirmé, échec hors
ligne sans changement, rien à autoriser VPN connecté, télécommande. Restent
à vérifier : le remplacement d’une adresse autorisée par une autre, les
refus que seul le service provoque (pas d’IPv4, adresse non publique,
adresse déjà autorisée par un autre compte, limite de changements
atteinte), couverts par les tests automatisés seulement, et un appareil
physique. Les textes autres que le français et l’anglais n’ont pas été
relus par des locuteurs natifs.

- Tuile des réglages rapides : après une session Furtif, la tuile au
  repos affiche « Prêt · Furtif · … », le mode que son appui relance, et
  non plus « Prêt · WireGuard · … ». Un profil Automatique reste annoncé
  « WireGuard ».

## English

- SmartDNS: in Account > Protection, under the ad blocker, a page serves
  the home devices that cannot run a VPN (TV, console, router). It shows
  the address the account has authorized and the one of the network in
  use, authorizes or replaces that address, removes it after confirmation,
  gives the DNS addresses to enter on those devices, lets you choose the
  server and lists the supported services.
- The address is authorized on the home Wi-Fi with the VPN disconnected.
  While a tunnel is up, the page says so and offers nothing to authorize.
  It also says why an address is refused: no IPv4, an address that is not
  public, an address another account has authorized, or the limit of
  changes reached.
- SmartDNS is not offered to guest accounts. On Android TV, the page is
  driven with the remote. The texts exist in all seventy languages.

Verified against the real service on an emulated Android 14 phone and
Android TV 16: authorizing the address, removing it after confirmation, an
offline failure that changes nothing, nothing to authorize with the VPN
connected, the remote. Still to verify: replacing an authorized address
with another one, the refusals only the service produces (no IPv4, an
address that is not public, an address another account has authorized,
the limit of changes reached), covered by automated tests only, and a
physical device. The texts in languages other than French and English
have not been reviewed by native speakers.

- Quick settings tile: after a Stealth session, the idle tile shows
  "Ready · Stealth · …", the mode its tap starts again, instead of
  "Ready · WireGuard · …". An Automatic profile is still shown as
  "WireGuard".

# Android 1.3.1+80301 — 2026-12-15

## Français

- **Automatique**, le choix par défaut, essaie WireGuard direct, AmneziaWG
  3.1 puis Furtif au même emplacement. Si une étape directe échoue, l’app
  peut la sauter sur le même réseau pendant 24 h au maximum. Un changement
  de réseau rétablit l’ordre initial.
- Dans Connexion > Options avancées > Protocole, les cinq choix sont
  toujours listés dans le même ordre, chacun avec ce qu’il apporte :
  Automatique, WireGuard, OpenVPN, AmneziaWG, Furtif. Un choix que
  l’emplacement ou le compte n’offre pas est indiqué « indisponible ».
  OpenVPN reste manuel. Furtif essaie toujours le nœud avant le relais, avec
  REALITY puis XHTTP pour chaque entrée disponible.
- L’app prépare et chiffre les profils WireGuard et AmneziaWG disponibles
  et les accès furtifs dès que le service est joignable. Les deux profils
  utilisent des clés distinctes sur le même appareil, y compris pour un
  invité. Ils occupent une seule place dans le quota.
- Changer de protocole conserve le profil et son emplacement. Quand vous
  choisissez un autre emplacement, l’app retire elle-même le profil
  AmneziaWG, lié à son emplacement, et en prépare un nouveau à l’arrivée.
  Les autres profils sont conservés.
- Le certificat OpenVPN se renouvelle seul à la connexion : les options
  n’affichent plus son échéance ni de bouton « Renouveler ».
- Sur Android 12 et plus, la notification du VPN apparaît dès le démarrage
  du tunnel. Sur Android TV, la touche OK de la télécommande agit dès le
  premier appui.
- Pendant que l’app change d’emplacement ou de protocole, la tuile des
  réglages rapides indique « Opération VPN en cours… » au lieu de proposer
  l’ancien profil.
- Un changement d’emplacement en AmneziaWG ne s’arrête plus sur une erreur
  de réseau au moment où Android rend la main au Wi-Fi ou au réseau mobile.

Les délais de connexion et de détection d’un gel restent à calibrer sur
appareil. L’IP de sortie reste à vérifier sur un nœud réel.

## English

- **Automatic**, the default, tries direct WireGuard, AmneziaWG 3.1 and
  then Stealth at the same location. The app can skip blocked direct
  protocols on the same network for up to 24 hours. A network change
  restores the original order.
- In Connection > Advanced options > Protocol, the five choices are always
  listed in the same order, each with what it brings: Automatic, WireGuard,
  OpenVPN, AmneziaWG, Stealth. A choice the location or the account does
  not offer is marked “unavailable”. OpenVPN remains manual. Stealth
  always tries the node before the relay, using REALITY then XHTTP for
  each available entry.
- As soon as the service is reachable, the app prepares and encrypts the
  available WireGuard and AmneziaWG profiles and Stealth entries. Both
  profiles use separate keys and share a single device slot, including
  for guests.
- Switching protocols keeps the profile and its location. When you choose
  another location, the app removes the AmneziaWG profile itself, as it is
  tied to its location, and prepares a new one on arrival. Other profiles
  stay in place.
- The OpenVPN certificate renews itself when connecting: the options no
  longer show its expiry date or a “Renew” button.
- On Android 12 and later, the VPN notification appears as soon as the
  tunnel starts. On Android TV, the remote's OK button acts on the first
  press.
- While the app changes location or protocol, the Quick Settings tile says
  that a VPN operation is under way instead of offering the previous
  profile.
- A change of location in AmneziaWG no longer stops on a network error at
  the moment Android hands the connection back to Wi-Fi or mobile data.

Connection and stall detection timeouts still need testing on devices.
Exit IP verification on a live node is pending.

---

# Android 1.2.2+80202 — 2026-12-12

## Français

- « Apps hors VPN » distingue les exclusions du tunnel en cours des choix
  enregistrés pour la prochaine connexion. Une app sans icône reste comptée
  si elle passe encore hors du VPN. Si la reconnexion échoue, l'écran affiche
  l'état du VPN et la cause de l'échec.
- Vous pouvez annuler une connexion dès le renouvellement des accès, même
  après deux appuis sur le bouton. Une demande en cours ne reprend pas sous
  un autre compte.
- Quand le VPN permanent attend le réseau ou le déverrouillage, FuzeVPN cède
  la place si Android lui signale qu'un autre VPN a pris le relais.
- OpenVPN vérifie l'emplacement de l'appareil avant de renouveler son profil.
  Pendant une reconnexion, l'écran indique que le trafic est bloqué seulement
  si l'app confirme que l'interface VPN est toujours en place.
- Un échec de Stealth sur un serveur ne bloque plus les essais sur les autres.
  Si vous choisissez Automatique quand Stealth est indisponible, ce choix
  reste enregistré. Le bouton « Mettre à jour » ouvre Google Play pour une
  installation Play confirmée et le guide des APK dans les autres cas.
- Au redémarrage, l'app vérifie si un changement d'emplacement s'est terminé
  et rend alors les sélecteurs d'emplacement et de protocole disponibles.
- La restauration des achats Google Play tient compte des achats reçus en
  cours de vérification. Pour les invités, le message d'attente disparaît
  après confirmation de l'achat. Une réponse tardive du serveur ne rétablit
  plus le profil invité après le rattachement du compte.
- L'envoi automatique des diagnostics est lié au compte. Si votre ancien
  accord ne précisait pas le compte, réactivez « Envoyer les erreurs
  importantes » dans « Diagnostic de l’application » si vous le souhaitez.
- Sur TV, la navigation reste accessible pendant la recherche d'un
  emplacement. Sur Fire TV, l'app masque les commandes Google Play.

La bibliothèque WireGuard a été reconstruite pour les quatre architectures.
Elle libère les connexions XHTTP de Stealth à l'arrêt et limite les journaux
WireGuard aux codes d'erreur. Les contrôles locaux couvrent le code et les
moteurs. Ils ne constituent pas un essai sur appareil ou sur émulateur.

## English

- “Apps outside the VPN” distinguishes the apps excluded from the current
  tunnel from the choices saved for the next connection. An app still counts
  if it loses its launcher icon but continues to bypass the VPN. If
  reconnection fails, the screen shows the VPN status and the error.
- You can cancel a connection while the app renews your access, even if you
  tapped Connect twice. A pending connection cannot resume under another
  account.
- When always-on VPN is waiting for a network or for you to unlock the
  device, FuzeVPN steps aside if Android reports another active VPN.
- OpenVPN checks the device's location before renewing its profile. During
  reconnection, the screen says traffic is blocked only if the app confirms
  that the VPN interface is still in place.
- A failed Stealth connection to one server no longer prevents you from
  trying another. If you choose Automatic while Stealth is unavailable,
  the app remembers that choice. The Update button opens Google Play for
  confirmed Play installations and the APK guide otherwise.
- On startup, the app checks whether a pending location change has completed.
  Once confirmed, you can choose a location and protocol again.
- Restoring Google Play purchases now accounts for purchases that arrive
  during verification. For guests, the pending message clears after purchase
  confirmation. A late server response no longer restores the guest profile
  after you link your account.
- Automatic diagnostic reports are tied to your account. If your previous
  consent was not tied to an account, you can turn “Send important errors”
  back on under “App diagnostics”.
- On TVs, navigation stays accessible during location searches. On Fire TV,
  the app hides Google Play controls.

The WireGuard library was rebuilt for all four architectures. It releases
Stealth's XHTTP connections on shutdown and limits WireGuard logs to error
codes. Local checks cover the code and engines. They do not establish how
this build performs on devices or emulators.

---

# Android 1.2.1+80201 — 2026-12-06

## Français

- Protocole : Connexion > Options avancées > Protocole propose quatre choix,
  chacun avec une courte description : Automatique (par défaut), WireGuard,
  OpenVPN et Stealth. Un choix WireGuard ou OpenVPN déjà fait est conservé.
- Stealth : pour les réseaux et les pays qui bloquent les VPN, la connexion
  WireGuard passe pour du trafic Web ordinaire (VLESS + REALITY, par Xray-core
  intégré à l'app). Plus lent, il sert de secours. La notification et la tuile
  indiquent « Stealth » quand il est utilisé. Il n'est proposé que lorsque le
  service FuzeVPN l'active pour le compte.
- Automatique : l'app se connecte en WireGuard et, si WireGuard est bloqué,
  essaie Stealth dans le même tunnel, sans couper la protection. Les accès
  Stealth sont essayés dans l'ordre remis par le service : les serveurs avant
  les relais.
- Stealth choisi : tant que l'écran affiche Stealth, l'app ne se connecte
  jamais en WireGuard direct à sa place. Sans accès Stealth utilisable pour
  l'emplacement, la connexion échoue avec « Stealth n'est pas prêt » :
  réessayez, ou choisissez Automatique. Après un refus du service (Stealth
  retiré au compte ou à l'appareil, version de l'app trop ancienne), la
  connexion échoue aussi, l'écran passe à Automatique et l'avis l'annonce : la
  connexion suivante se fait en Automatique si Stealth reste refusé. Quand
  Stealth est enregistré mais n'est proposé à aucun moment de la tentative,
  l'écran affiche Automatique et l'app se connecte en Automatique, avec un
  avis.
- Stealth, reconnexion : si les accès Stealth ne sont plus valables pendant
  une reconnexion, l'app garde le tunnel et le trafic reste bloqué au lieu de
  couper le VPN. L'écran reste sur « Reconnexion… » et affiche « Stealth n'est
  pas prêt » ; la notification renvoie à l'app. Pour repartir, annulez puis
  reconnectez-vous quand FuzeVPN est joignable : ouvrir l'app ne suffit pas.
- Hors ligne ou service injoignable : l'app distingue un téléphone sans
  Internet, un portail captif (Wi-Fi d'hôtel ou de gare), un réseau sans accès
  validé et un service FuzeVPN injoignable, au lieu d'afficher une erreur
  d'API. Cela vaut pour la connexion au compte, Google, l'abonnement et la
  restauration des achats ; pour les invités, un réseau sans accès validé est
  traité comme un service injoignable.
- VPN permanent : au démarrage sans réseau, un redémarrage ou une extinction
  pendant l'attente ne bloque plus la reprise. Limite : une reprise déjà
  tentée (serveur injoignable, réseau perdu ensuite) reste bloquée si
  l'appareil s'éteint pendant ses essais ; une reprise déjà bloquée demande
  une connexion depuis l'app ou la tuile.
- Service injoignable : le conseil de choisir Automatique ou Stealth n'est
  plus donné qu'avec WireGuard choisi et des accès Stealth encore valables
  sur cet appareil pour l'emplacement choisi ; jamais avec OpenVPN. Limite :
  le conseil peut encore mener à un échec si la dernière connexion réussie
  n'a pas été faite à cet emplacement en WireGuard, Automatique ou Stealth.
- Changement d'emplacement en attente : à l'ouverture de l'app ou au
  renouvellement d'une session invité, un VPN lancé entre-temps par la tuile
  des réglages rapides n'est plus coupé. La carte « Changement
  d'emplacement » reste affichée ; « Reprendre le changement » arrête le VPN
  pour terminer le changement. Dès que ce VPN s'arrête (échec, « Se
  déconnecter », « Annuler »), le changement se termine de lui-même.
- Page d'accueil : après une déconnexion du compte, « Se déconnecter »,
  proposé quand le service VPN de l'app tourne sans tunnel, agit de nouveau
  sans devoir quitter l'app.
- VPN permanent : une connexion refusée avant d'arrêter le tunnel en place
  ne retire plus à ce tunnel sa restauration si Android arrête l'app.
  Limite : en OpenVPN, ce tunnel perd encore sa reconnexion automatique ;
  coupé ensuite, il s'arrête avec une erreur.
- Mention VPN : quand l'accord à la mention manque (installation ancienne,
  enregistrement illisible) alors qu'Android avait déjà autorisé FuzeVPN,
  l'app n'interroge plus Android avant l'acceptation de la mention : elle
  pouvait ainsi couper le VPN d'une autre app avant même d'afficher la mention.
- Gestionnaire de mots de passe : fermer la connexion ou « Créer mon compte »
  ne propose plus à Android d'enregistrer un mot de passe refusé ou jamais
  envoyé. Des identifiants acceptés sont proposés dès leur acceptation, y
  compris lors de la connexion à un autre compte depuis un compte invité.
- Android TV, Google TV et Fire TV : quand le trafic n'est pas protégé,
  l'écran de connexion ne propose plus le guide de la protection Android,
  écrit pour un téléphone et qui menait aux réglages VPN d'Android, et la page
  d'un arrêt de session bloqué ne propose plus « Ouvrir les réglages Android ».
  Le message qui dit que le trafic n'est pas protégé reste affiché.
- VPN permanent : pendant une reprise par Android qui attend un réseau,
  l'écran de connexion affiche « En attente de réseau », comme la notification
  et la tuile, au lieu de « Reconnexion… ». Sans blocage par Android, il dit
  toujours que le trafic n'est pas protégé.
- OpenVPN : un téléphone dont l'horloge retarde n'affiche plus « Identité
  OpenVPN incohérente » pour un certificat tout juste émis, renouvellement
  compris : l'app ne juge plus le début de sa validité, que le serveur
  vérifie avec sa propre horloge. Un certificat expiré reste refusé.
- Automatique et Stealth : quand une autre app occupe tous les ports locaux
  dont Stealth a besoin, Automatique se connecte en WireGuard direct au lieu
  d'échouer avec « Démarrage WireGuard refusé », et Stealth échoue avec
  « Stealth indisponible ».
- Appareils sans réglages VPN d'Android (téléviseurs Android 8 et 9
  notamment) : quand ces réglages ne s'ouvrent pas, « Se déconnecter » arrête
  le VPN dans l'app au lieu de ne rien faire en le laissant actif.

Limite : les traductions autres que le français et l'anglais n'ont pas toutes
été relues par un locuteur natif.

Limite : la tuile des réglages rapides et le VPN permanent ne suivent pas le
protocole affiché. Ils rejouent le transport de la dernière connexion réussie
(WireGuard direct, Automatique ou Stealth), même si Stealth a été choisi
depuis.

## English

- Protocol: Connection > Advanced options > Protocol offers four choices, each
  with a short description: Automatic (the default), WireGuard, OpenVPN and
  Stealth. A WireGuard or OpenVPN choice already made is kept.
- Stealth: for networks and countries that block VPNs, the WireGuard
  connection looks like ordinary web traffic (VLESS + REALITY, through
  Xray-core built into the app). Slower, it is meant as a fallback. The
  notification and the tile show "Stealth" while it is in use. It is offered
  only once the FuzeVPN service enables it for the account.
- Automatic: the app connects with WireGuard and, if WireGuard is blocked,
  tries Stealth in the same tunnel, without dropping the protection. Stealth
  entries are tried in the order the service gives: servers before relays.
- Stealth chosen: while the screen shows Stealth, the app never connects with
  direct WireGuard in its place. Without a usable Stealth entry for the
  location, the connection fails with "Stealth not ready": try again, or
  choose Automatic. After a refusal by the service (Stealth withdrawn from the
  account or the device, an app version too old), the connection fails too,
  the screen switches to Automatic and the notice says so: the next connection
  is an Automatic one if Stealth is still refused. When Stealth is saved but
  not offered at any point of the attempt, the screen shows Automatic and the
  app connects with Automatic, with a notice.
- Stealth, reconnection: if the Stealth entries are no longer valid during a
  reconnection, the app keeps the tunnel and traffic stays blocked instead of
  dropping the VPN. The screen stays on "Reconnecting…" and shows "Stealth not
  ready"; the notification points to the app. To get going again, cancel, then
  connect again once FuzeVPN is reachable: opening the app is not enough.
- Offline or service unreachable: the app tells apart a phone without
  Internet, a captive portal (hotel or station Wi-Fi), a network without
  validated access and an unreachable FuzeVPN service, instead of showing an
  API error. This applies to account sign-in, Google, the subscription and
  purchase restore; for guests, a network without validated access is treated
  as an unreachable service.
- Always-on VPN: when it starts without a network, a restart or a shutdown
  during the wait no longer blocks the restore. Limit: a restore already
  attempted (server unreachable, network lost afterwards) stays blocked if the
  device shuts down during its attempts; a restore already blocked needs a
  connection from the app or the tile.
- Unreachable service: the advice to choose Automatic or Stealth is now given
  only with WireGuard chosen and Stealth entries still valid on this device
  for the chosen location; never with OpenVPN. Limit: the advice can still
  lead to a failure if the last successful connection was not made to that
  location with WireGuard, Automatic or Stealth.
- Pending location change: when the app opens or a guest session is renewed,
  a VPN started meanwhile from the quick settings tile is no longer stopped.
  The "Location change" card stays; "Resume location change" stops the VPN to
  finish the change. As soon as that VPN stops (failure, "Disconnect",
  "Cancel"), the change finishes by itself.
- Welcome page: after signing out of the account, "Disconnect", offered when
  the app's VPN service runs without a tunnel, works again without leaving
  the app.
- Always-on VPN: a connection refused before it stops the tunnel in place
  no longer takes away that tunnel's restore if Android stops the app.
  Limit: with OpenVPN, that tunnel still loses its automatic reconnection;
  cut afterwards, it stops with an error.
- VPN disclosure: when the agreement to the disclosure is missing (older
  installation, unreadable record) while Android had already allowed
  FuzeVPN, the app no longer asks Android before the disclosure is accepted:
  it could thereby stop another app's VPN before even showing the disclosure.
- Password manager: closing the sign-in or "Create my account" no longer hands
  Android a refused or never-sent password to save. Accepted credentials are
  offered as soon as they are accepted, including when signing in to another
  account from a guest account.
- Android TV, Google TV and Fire TV: when traffic is not protected, the
  connection screen no longer offers the Android protection guide, written
  for a phone and leading to Android's VPN settings, and the page of a blocked
  session end no longer offers "Open Android settings". The message saying
  traffic is not protected stays.
- Always-on VPN: while a restore by Android waits for a network, the
  connection screen shows "Waiting for network", like the notification and
  the tile, instead of "Reconnecting…". Without Android's blocking, it still
  says traffic is not protected.
- OpenVPN: a phone whose clock is behind no longer shows "Inconsistent
  OpenVPN identity" for a certificate just issued, renewals included: the app
  no longer judges the start of its validity, which the server checks against
  its own clock. An expired certificate is still refused.
- Automatic and Stealth: when another app holds every local port Stealth
  needs, Automatic connects with direct WireGuard instead of failing with
  "WireGuard start rejected", and Stealth fails with "Stealth unavailable".
- Devices without Android's VPN settings (Android 8 and 9 TVs in
  particular): when those settings cannot open, "Disconnect" stops the VPN in
  the app instead of doing nothing and leaving it up.

Limit: translations other than French and English have not all been reviewed
by a native speaker.

Limit: the quick settings tile and the always-on VPN do not follow the
protocol shown. They replay the transport of the last successful connection
(direct WireGuard, Automatic or Stealth), even if Stealth was chosen since.

## Qualification / Validation

Local validation: 24 steps passed (4,365 Flutter, 691 JVM, 299 Python and 408
bridge-host tests; lint without errors or warnings). The WireGuard native
library is rebuilt with Go 1.27.4 and Xray-core 26.11.9, so it also changes the
direct WireGuard path. On x86_64 emulators, the build of the tagged commit
passed connection, location change and disconnection with WireGuard, OpenVPN
and Automatic on Android 14, the pending location change after a forced stop
and the quick settings tile on Android 14, and disconnection without Android's
VPN settings on Android 9 and on a Google TV (Android 16). On 12 December, the
release build passed the same WireGuard, OpenVPN and Automatic checks and the
forced-stop case on Android 14, and WireGuard and "Disconnect" on the Google TV
emulator: the universal APK derived from the Play bundle, re-signed with the
debug key, whose code, assets and native libraries are identical to the
bundle's. Not tried: a real Stealth entry, the arm64-v8a and armeabi-v7a builds
on a device, and two cases the emulators could not produce (opening the app
during a tile attempt, and a tile tunnel connected with a pending location
change).

---

# Android 1.1.0+80100 — 2026-12-03

## Français

- Android TV, Google TV et Fire TV : l'app s'installe sur les téléviseurs et
  se pilote à la télécommande. Le focus est toujours visible, le clavier de la
  TV ne cache plus le champ, et les liens s'affichent avec un QR code à scanner
  depuis un téléphone. Les apps propres à la TV peuvent passer hors du VPN.
  Sur Fire TV, aucun abonnement ne s'achète dans l'app : on se connecte avec un
  compte déjà abonné.
- Bloqueur de publicité : dans Compte > Protection, un interrupteur fait
  bloquer par les serveurs FuzeVPN les domaines de publicité et de pistage
  connus, en WireGuard comme en OpenVPN, sans reconnexion.
- OpenVPN : le certificat du serveur est de nouveau contrôlé
  (remote-cert-tls server), et les clés, signatures et chiffrements faibles
  sont refusés.
- OpenVPN : après une coupure, le trafic reste bloqué jusqu'au retour d'un
  réseau utilisable, puis le tunnel reprend.
- VPN permanent : quand Android arrête l'app, le tunnel attend le réseau puis
  revient seul ; la notification et la tuile affichent « En attente de
  réseau ». « Se déconnecter » est proposé si le service VPN de l'app tourne
  sans tunnel.
- Déconnexion du compte : elle est confirmée auprès du serveur, même si le
  téléphone était hors ligne au moment du geste.
- Les réglages VPN d'Android sont cités sous le libellé exact qu'Android
  affiche, dans 44 langues de plus.
- Divers : les apps désinstallées quittent la liste des apps hors VPN, et les
  champs de mot de passe n'ont plus de correction automatique.

Limite : les traductions autres que le français et l'anglais n'ont pas toutes
été relues par un locuteur natif.

## English

- Android TV, Google TV and Fire TV: the app installs on TVs and is driven
  with the remote. The focus is always visible, the TV keyboard no longer hides
  the field, and links appear with a QR code to scan from a phone. TV-only apps
  can be kept outside the VPN. On Fire TV, no subscription is sold in the app:
  sign in with an account that is already subscribed.
- Ad blocker: in Account > Protection, a switch makes the FuzeVPN servers
  block known advertising and tracking domains, with WireGuard and OpenVPN
  alike, without reconnecting.
- OpenVPN: the server certificate is checked again (remote-cert-tls server),
  and weak keys, signatures and ciphers are refused.
- OpenVPN: after a drop, traffic stays blocked until a usable network is back,
  then the tunnel resumes.
- Always-on VPN: when Android stops the app, the tunnel waits for the network
  and comes back by itself; the notification and the tile show "Waiting for
  network". Disconnect is offered when the app's VPN service runs without a
  tunnel.
- Signing out: it is confirmed with the server, even when the phone was
  offline at the time.
- The Android VPN settings are named with the exact label Android shows, in
  44 more languages.
- Also: uninstalled apps leave the list of apps outside the VPN, and password
  fields no longer use autocorrection.

Limit: translations other than French and English have not all been reviewed
by a native speaker.

## Qualification / Validation

Local validation: 24 steps passed (4,141 Flutter, 616 JVM, 275 Python and 352
bridge-host tests; lint without errors or warnings). The audit fixes were
checked on Android 8.0 to 17 emulators (x86_64) with internal builds (26 and
28 November, 1 December). On 2 December, a Google TV emulator (Android 16,
x86_64) driven by a virtual remote passed WireGuard and OpenVPN connection,
location change and disconnection, checked by the exit address, plus remote
navigation, the TV keyboard, links and apps outside the VPN. Not tried: a Fire
TV, a real TV, the TV home screen banner (the emulator's launcher needs a
Google account) and the arm64-v8a and armeabi-v7a builds on a device. On 4
December, the 1.1.0 release build passed the same WireGuard and OpenVPN checks
on the Google TV emulator: the universal APK derived from the Play bundle,
re-signed with the debug key, whose code, assets and native libraries are
identical to the bundle's.

---

# Android 1.0.0+80000 — 2026-11-25

## Français

- Apps hors VPN (split tunneling) : dans « Options avancées », les apps cochées
  passent par le réseau habituel, en WireGuard comme en OpenVPN. FuzeVPN reste
  toujours dans le VPN. Une liste changée pendant une connexion s'applique à la
  suivante, et l'écran propose « Reconnecter ».
- Emplacements : la puce « P2P » ne garde que les serveurs qui autorisent le
  P2P, et un badge doré les signale dans la liste.
- OpenVPN : le certificat se renouvelle seul, y compris pendant une reprise
  (changement de réseau, tuile, VPN permanent), sans ouvrir l'app. Son
  échéance et un bouton « Renouveler » sont dans les options de connexion.
  Après trop de demandes, l'app indique dans combien de temps réessayer.
- OpenVPN : un tunnel resté « Connecté » sans trafic, moteur bloqué, est
  détecté et repris, et son arrêt n'attend plus sans fin.
- Comptes personnels : la session se renouvelle seule, y compris en
  arrière-plan (tuile, VPN permanent).
- Quand un autre VPN prend la place, « Connexion indisponible » en donne la
  cause et, si besoin, ouvre les réglages Android.
- Android 8 et 9 : un arrêt fait dans les réglages VPN d'Android se termine sur
  « Déconnecté », et non plus sur « Connexion indisponible ».
- Après une connexion par e-mail, une adresse non confirmée affiche l'encadré
  de confirmation et son bouton « Renvoyer l'e-mail ».
- 70 langues, dont 40 nouvelles.
- Après une déconnexion, l'app peut demander un avis Google Play, trois fois
  au plus ; Google Play décide d'afficher ou non sa fenêtre.
- Fiabilité : les états de l'app et du pont VPN sont désormais explicites, ce
  qui corrige plusieurs blocages rares (demande d'autorisation VPN perdue, page
  de fin de session restée affichée, etc.).

Limite : les traductions autres que le français et l'anglais n'ont pas toutes
été relues par un locuteur natif, en particulier les 40 nouvelles langues.

## English

- Apps outside the VPN (split tunneling): in Advanced options, the checked apps
  use the usual network, with WireGuard and OpenVPN alike. FuzeVPN itself
  always stays in the VPN. A list changed while connected applies to the next
  connection, and the screen offers Reconnect.
- Locations: the P2P chip keeps only the servers that allow P2P, and a gold
  badge marks them in the list.
- OpenVPN: the certificate renews itself, including during a recovery (network
  change, tile, always-on VPN), without opening the app. Its expiry and a Renew
  button are in the connection options. After too many requests, the app says
  how long to wait.
- OpenVPN: a tunnel left "Connected" without traffic, its engine stuck, is
  detected and recovered, and stopping it no longer waits forever.
- Personal accounts: the session renews itself, including in the background
  (tile, always-on VPN).
- When another VPN takes over, "Connection unavailable" gives the cause and,
  when needed, opens the Android settings.
- Android 8 and 9: a stop made in the Android VPN settings now ends on
  "Disconnected" instead of "Connection unavailable".
- After an email sign-in, an unconfirmed address shows the confirmation box and
  its Resend email button.
- 70 languages, 40 of them new.
- After a disconnection, the app may ask for a Google Play review, three times
  at most; Google Play decides whether to show its window.
- Reliability: the states of the app and of the VPN bridge are now explicit,
  which fixes several rare hangs (lost VPN permission request, session-end page
  left on screen, and so on).

Limit: translations other than French and English have not all been reviewed
by a native speaker, especially the 40 new languages.

## Qualification / Validation

Local validation: 26 steps passed (4,003 Flutter, 538 JVM, 238 Python and 147
bridge-host tests; lint without errors or warnings). The changes were checked
on Android emulators (x86_64) with internal builds as they were made: a
pre-release campaign on Android 8 to 17 (15 November), then targeted runs for
the API limits, P2P, the review request, another VPN and split tunneling
(Android 11, 14 and 17). On 25 November, the published x86_64 build, re-signed
with the emulators' key and otherwise identical, passed a full campaign on
Android 8.0 to 17 phone emulators, a 16 KB page-size emulator and an Android 14
tablet emulator: WireGuard and OpenVPN traffic checked by the exit address,
network changes, always-on VPN, tile, certificate renewal, apps outside the
VPN, P2P filter, another VPN, review request and 200 % text. The arm64-v8a and
armeabi-v7a builds come from the same sources but were not tried on a device.
The email confirmation box was not tried on a device: no test account has an
unconfirmed address.

---

# Android 0.2.11+74018 — 2026-11-05

## Français

- La carte de connexion indique « Préparation » dès le tap sur « Se connecter »,
  au lieu de rester sur « Déconnecté » jusqu'à la réponse du tunnel. Chaque
  changement d'emplacement OpenVPN affiche sa progression : préparation,
  activation du nouveau serveur, emplacement mis à jour.
- VPN permanent : depuis Android 11, le tunnel revient seul après un arrêt de
  l'app par un plantage ou par Android, même quand la tuile des réglages
  rapides ou un autre composant relance l'app en premier. Jamais après un arrêt
  forcé, un arrêt par l'utilisateur ou une mise à jour.
- OpenVPN : une reprise automatique réutilise l'interface du tunnel, et les
  transferts ne sont plus coupés au retour du Wi-Fi (Android 11 à 16).
- Android 11 : plus de plantage au démarrage. Android 8 à 11 : plus de
  plantage quand le service VPN est arrêté juste après son démarrage.
- Texte agrandi à 200 % : les dialogues de confirmation ne coupent plus les
  mots. La page des
  licences s'intitule « Licences des composants ».
- Moins de travail pendant la connexion : les compteurs ne redessinent plus
  toute l'application, et le relevé WireGuard s'arrête quand l'app est cachée.
  L'onglet Compte ne relit plus l'abonnement à chaque visite.

Limite : Android 10 n'a pas été testé. Si la tuile ou un autre composant de
l'app (une tâche planifiée, par exemple) relance l'app avant le service de
reprise, le VPN permanent peut ne pas être rétabli : Android 10 n'indique pas
la cause de l'arrêt.

## English

- The connection card says "Preparing" as soon as Connect is tapped, instead of
  "Disconnected" until the tunnel answers. Every OpenVPN location change shows
  its progress: preparing, activating the new server, location updated.
- Always-on VPN: from Android 11, the tunnel comes back on its own after the
  app is stopped by a crash or by Android, even when the quick settings tile or
  another component restarts the app first. Never after a force stop, a user
  stop or an update.
- OpenVPN: an automatic recovery reuses the tunnel interface, so transfers are
  no longer cut when Wi-Fi comes back (Android 11 to 16).
- Android 11: no more crash at startup. Android 8 to 11: no more crash when the
  VPN service is stopped right after it starts.
- 200 % text: confirmation dialogs no longer cut words. The licenses page is
  titled
  "Component licenses".
- Less work while connected: counters no longer redraw the whole app, and the
  WireGuard sample stops while the app is hidden. The Account tab no longer
  rereads the subscription on every visit.

Limit: Android 10 was not tested. There, if the quick settings tile or another
app component (for example a scheduled job) restarts the app before the
recovery service, always-on VPN may not be restored: Android 10 does not
report why the app stopped.

## Qualification / Validation

Local validation: 24 steps passed (2,894 Flutter, 464 JVM, 237 Python and 94
bridge-host tests; lint without errors). The always-on and OpenVPN fixes were
verified on Android 11 to 17 emulators (x86_64) with the previous internal
build, which has the same recovery code. The published build ran on an Android
14 emulator (x86_64) and on a phone (arm64-v8a). The armeabi-v7a build comes
from the same sources but was not tried on a device.

---

# Android 0.2.10+74016 — 2026-10-14

Audit de qualification du 14 octobre 2026 : [Q003](VALIDATION.md#q003), [Q008](VALIDATION.md#q008), [Q009](VALIDATION.md#q009), [Q010](VALIDATION.md#q010), [Q011](VALIDATION.md#q011), [Q018](VALIDATION.md#q018), [Q020](VALIDATION.md#q020), [Q022](VALIDATION.md#q022), [Q023](VALIDATION.md#q023), [Q024](VALIDATION.md#q024), [Q025](VALIDATION.md#q025), [Q032](VALIDATION.md#q032).


## Français

- Le statut de connexion ajuste sa taille de base à la largeur des mots :
  Déconnecté reste entier sur les téléphones à texte 200 %, notamment avec
  les scaleurs linéaires Android 12/13. Les autres statuts suivent cette règle.
- L’agrandissement demandé et les libellés restent complets ; les statuts qui
  tiennent déjà gardent leur taille, y compris avec le scaleur non linéaire
  Android 14 et suivants. La région live et les boutons sont conservés.

## English

- Connection status labels fit whole words on narrow phones with 200% text,
  including Android 12/13 linear scaling. Labels keep the full accessibility
  scaler and their original size whenever they already fit. Live semantics
  and connection/stop actions are retained.

## Qualification / Validation

The **74016** client retest completed on eight VM profiles: 252/256 checks
passed, eight visual reviews and 110 display changes passed. The status word
fix is observed on Android 12/13 phones at 320/360 dp and 200% text.
Real OpenVPN passes on all eight profiles; real WireGuard/recovery passes on
Android 14–17 phones. Four Android 12/13 WireGuard translation crashes remain
reproduced. See [Q008–Q011](VALIDATION.md#q008) for exact scope.
The 14 October audit also records failed byte reproduction, isolated VM tests
and the memory-blocked 16KiB run; these do not alter the delivered APK.
One universal signed ARM APK; no AAB, Play publication or backend change.

---

# Android 0.2.9+74015 — 2026-10-14

## Français

- WireGuard charge son moteur natif au premier démarrage du tunnel, sur son
  worker. L’interface, les lectures d’état au repos et OpenVPN ne chargent
  plus ce moteur au démarrage. Cela isole ces parcours du SIGILL du runtime
  Go ARM64 traduit dans les VM Android 13.
- Les moteurs natifs et les corrections réseau/interface/favoris de 74014
  restent inchangés. La connexion WireGuard dans les VM Android 12/13 garde
  une limite de traduction ARM ; elle doit être qualifiée sur matériel ARM.

## English

- WireGuard loads its native engine on its worker when first starting a tunnel.
  Startup, idle state reads and OpenVPN no longer load that engine, isolating
  those paths from the translated ARM64 Go runtime SIGILL on Android 13 VMs.
- Native engines and the 74014 network/UI/favorites corrections are unchanged.
  WireGuard on the Android 12/13 VMs still requires native ARM qualification.

## Qualification / Validation

The user retest validates 74014 real WireGuard/OpenVPN tunnels and network recovery
on Android 14/17. This release fixes eager loading of the unused WireGuard engine;
isolated ARM tests cover initialization, idle operations and deferred worker use.
They do not establish real ARM hardware or live VPN compatibility on Android 12/13.
One universal signed ARM release APK; no AAB, Play publication or backend changes.

---

# Android 0.2.8+74014 — 2026-10-13

## Français

- L’observation des réseaux physiques WireGuard inclut les réseaux des autres
  UID sur Android 12 et suivants. Le cache des événements est recoupé chaque
  seconde avec l’inventaire local tant que le tunnel reste actif, y compris
  sans Flutter. Une entrée périmée ne peut plus maintenir « Connecté » après
  une coupure complète ; une commande de préparation ne suspend plus cette
  observation.
- Le retour du réseau exige toujours une nouvelle preuve du pair avant
  « Connecté ». Les moteurs natifs, les traductions et les corrections
  d’interface/favoris de 74013 sont conservés.

## English

- WireGuard physical network observation includes other UID networks on
  Android 12 and later. While a tunnel remains active, the event cache is
  reconciled with Android’s local inventory every second, including without
  Flutter. Stale entries cannot retain Connected after a complete outage;
  preparation commands no longer suspend observation.
- Network return still requires fresh peer evidence before Connected. Native
  engines, translations and the 74013 interface/favorites corrections are retained.

## Qualification / Validation

Le retest utilisateur de 74013 confirme les corrections du formulaire, des titres
et des favoris, ainsi que la coupure WireGuard sur Android 15/16 ; il constate
encore « Connecté » hors réseau sur Android 14/17. Les régressions 74014 portent
sur l’observation native. Les tests isolés injectent un tunnel synthétique sans
compte ni backend ; ils ne qualifient pas une connexion VPN réelle du nouvel APK.
Les crashes de traduction ARM Android 12/13 restent ouverts. Un APK universel
ARM32/ARM64 est construit et signé localement ; aucun AAB ni publication.

---

# Android 0.2.7+74013 — 2026-10-13

## Français

- WireGuard affiche l'attente de réseau après une coupure complète et confirme
  la reprise avec une nouvelle preuve du pair, en conservant le tunnel local.
  La notification et la tuile Android suivent l'état ; l'arrêt reste accessible.
- Les champs de connexion restent renseignés après une erreur et sa fermeture,
  y compris dans la fenêtre de connexion depuis les réglages invités.
- Les titres s'adaptent aux mots sur les écrans étroits avec du texte agrandi,
  sans limiter l'agrandissement d'accessibilité ni tronquer les libellés.
- Le chargement lent ou échoué des favoris possède un état distinct de la
  sauvegarde. Une lecture tardive peut aboutir et une erreur peut être retentée
  sans écraser les favoris enregistrés avant leur chargement.

## English

- WireGuard shows network waiting after complete network loss and requires
  fresh peer evidence before reporting recovery, retaining the local tunnel.
  Android notifications and the quick tile follow the state; stopping stays available.
- Login fields survive an error and its dismissal, including guest settings login.
- Headings fit whole words on narrow screens with enlarged text while retaining
  the user's accessibility scale and complete labels.
- Slow or failed favorites loading is separate from saving. Late reads can
  complete, and retry never overwrites saved favorites before they are loaded.

## Qualification / Validation

Local source corrections and regression checks; one signed ARM32/ARM64 release
APK is prepared separately. No App Bundle, Play publication, backend change or
new real VPN campaign is part of this update. Test counts and binary fingerprints
belong to the local delivery report. Android 12/13 ARM translation failures in
x86_64 emulators remain a qualification limitation for physical ARM devices.

---

# Android 0.2.6+74012 — 2026-10-11

## Français

- L’écran Fuze Premium présente les avantages, les formules et les conditions
  de renouvellement dans une nouvelle composition adaptée aux différentes tailles
  d’écran, aux thèmes et au texte agrandi.
- L’offre Google Play `freetest` est prise en charge sur `monthly` et `yearly`.
  L’essai de deux semaines apparaît seulement lorsque Google le propose au compte
  Play éligible. Le forfait normal reste disponible sinon.
- Le tarif récurrent exact reste affiché avec sa périodicité ; il n’est pas remplacé
  par le prix nul de l’essai. La date du premier débit est une prévision si l’essai
  commence aujourd’hui, avec confirmation finale dans Google Play.
- Une offre modifiée avant validation bloque le lancement avec les anciennes
  conditions et demande une nouvelle sélection. Aucun forfait n’est présélectionné.
- Les nouveaux textes sont disponibles dans les trente langues. Les reçus et
  droits restent vérifiés par le serveur, y compris pendant l’essai.

## English

- The Fuze Premium screen presents benefits, plans and renewal terms in a new
  layout that adapts to screen size, themes and large text.
- The Google Play `freetest` offer is supported on `monthly` and `yearly`.
  The two-week trial is shown only when Google returns it for the eligible
  Play account. Otherwise the regular base plan remains available.
- The exact recurring price and period remain visible alongside the free trial.
  The first charge date is estimated for a trial starting today and the final
  terms are confirmed by Google Play.
- Changed offer terms invalidate the old selection instead of silently replacing
  it. No plan is preselected.
- New copy is available in all thirty languages. Receipt and access verification
  remain server-controlled, including during the trial.

## Qualification / Validation

See [free trial integration](FREE_TRIAL.md) for Google configuration, client
behavior and backend requirements. The source changes and automated regression
checks do not establish that the live backend grants trial access correctly,
that Play Console offers are active in every region, or that a new real purchase
has been completed. No live backend inspection or change was performed for this
integration. APKs, bundles and signing credentials remain outside this repository.

---

# Android 0.2.5+74011 — 2026-10-11

## Français

- Une mention VPN dédiée explique le tunnel et les données nécessaires à la
  connexion, avec un accord explicite avant la permission Android et une
  possibilité de refuser. Elle est disponible dans les trente langues.
- Un paiement Google Play annulé puis un retour ramènent l’invité non activé à
  l’accueil. **Démarrer** conserve son libellé après l’ouverture de la connexion
  ou des formules. La session invitée reste disponible pour reprendre l’achat.
- L’affichage de bord à bord gère les barres système, le clavier et les fenêtres
  d’identification, notamment sous Android 15 et versions ultérieures.
- Une indisponibilité `node_unavailable` affiche le message traduit de serveur
  indisponible (`target_unavailable`) et propose d’actualiser les emplacements ou
  d’en choisir un autre. La reprise reste manuelle, sans recréer l’appareil.
- La référence de diagnostic d’une erreur peut être sélectionnée ou copiée.
- La navigation s’adapte mieux au texte agrandi ; les traductions de la limite
  d’appareils sont corrigées.

## English

- A dedicated VPN disclosure explains the tunnel and the data needed for the
  connection, with explicit consent before Android permission and an option
  to decline. It is available in all thirty languages.
- Cancelling Google Play checkout and going back returns a guest without a
  confirmed activation to the welcome screen. **Get started** keeps its label
  after opening sign-in or plans. The guest session is retained for a retry.
- Edge-to-edge layouts handle system bars, the keyboard and sign-in dialogs,
  including on Android 15 and later.
- A `node_unavailable` error shows the translated server-unavailable message
  (`target_unavailable`) and offers location refresh or selection of another
  location. Recovery remains manual and does not recreate the device.
- Error diagnostic references can be selected or copied.
- Navigation better accommodates large text; device-limit translations are
  corrected.

## Qualification / Validation

This is a source update and a new local Android delivery. It does not establish
which version is distributed by Google Play. APKs, App Bundles and signing
credentials are kept outside the public repository.

Regression coverage is maintained in the repository, including
[onboarding returns](../test/widget/onboarding_return_test.dart),
[edge-to-edge layouts](../test/widget/edge_to_edge_layout_test.dart),
[UI errors and diagnostics](../test/widget/app_ui_test.dart), and
[account-scoped onboarding storage](../test/native_guest_onboarding_storage_test.dart).
No current test counts or live service qualification are asserted here.

The real Google Play test purchases and VPN checks recorded for **74008** on
2026-10-04 are historical evidence for that version. They do not qualify this
new delivery. Real native Google sign-in, a real pending payment, guest purchase
restoration on another device, account creation while OpenVPN is already
connected, and complete revocation remain unconfirmed for **74011**.
