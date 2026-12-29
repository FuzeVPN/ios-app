// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Finnish (`fi`).
class AppLocalizationsFi extends AppLocalizations {
  AppLocalizationsFi([String locale = 'fi']) : super(locale);

  @override
  String get vpnDisclosure_title => 'Suojaa yhteytesi';

  @override
  String get vpnDisclosure_body =>
      'FuzeVPN käyttää Androidin VPN-palvelua (VpnService) salatun tunnelin luomiseen tämän laitteen ja FuzeVPN-palvelimien välille.';

  @override
  String get vpnDisclosure_dataBody =>
      'Kun VPN on käytössä, sovellustesi internetliikenne, kohdeosoitteet ja DNS-pyynnöt kulkevat tämän tunnelin kautta yhteytesi reitittämiseksi, myös silloin, kun FuzeVPN on taustalla.';

  @override
  String get vpnDisclosure_statusBody =>
      'Sovellus käyttää yhteyden tilaa, kestoa ja siirrettyjen tietojen määrää VPN-yhteytesi näyttämiseen. Voit pysäyttää VPN-yhteyden milloin tahansa.';

  @override
  String get vpnDisclosure_privacy => 'Tietosuoja';

  @override
  String get vpnDisclosure_accept => 'Hyväksy ja jatka';

  @override
  String get vpnDisclosure_decline => 'Ei nyt';

  @override
  String get accountRestoration_title =>
      'Tili ei ole tilapäisesti käytettävissä';

  @override
  String get accountRestoration_message =>
      'Istuntosi on säilytetty. Palauta tilisi yrittämällä uudelleen. Voit silti hallita VPN-yhteyttä täällä.';

  @override
  String get action_retry => 'Yritä uudelleen';

  @override
  String get session_endingTitle => 'Istunnon päättäminen';

  @override
  String get session_ending =>
      'Istuntoa päätetään: VPN pysäytetään ja tiedot puhdistetaan…';

  @override
  String get session_stopFailed =>
      'VPN:n pysäytystä ei ole vahvistettu. Yritä uudelleen, ennen kuin kirjaudut takaisin sisään.';

  @override
  String get session_cleanupFailed =>
      'VPN on pysäytetty, mutta istunnon poistoa ei ole vahvistettu. Yritä puhdistusta uudelleen.';

  @override
  String get session_retryStop => 'Yritä pysäytystä uudelleen';

  @override
  String get session_retryCleanup => 'Yritä puhdistusta uudelleen';

  @override
  String get session_resetStorage => 'Nollaa paikalliset tiedot';

  @override
  String get session_resetStorageWarning =>
      'Tallennettuja tietoja ei voi lukea. Tämä toiminto poistaa sovelluksen tiedot tältä laitteelta pysyvästi, mukaan lukien VPN-avaimet ja vieraskäyttöoikeuden. Tiliäsi ei poisteta eikä tilaustasi peruuteta.';

  @override
  String get appTitle => 'FuzeVPN';

  @override
  String get startup => 'FuzeVPN valmistellaan turvallisesti…';

  @override
  String get nav_connection => 'Yhteys';

  @override
  String get nav_locations => 'Sijainnit';

  @override
  String get nav_account => 'Tili';

  @override
  String get nav_devices => 'Laitteet';

  @override
  String get nav_settings => 'Asetukset';

  @override
  String get action_refresh => 'Päivitä';

  @override
  String get auth_tab_login => 'Kirjaudu sisään';

  @override
  String get auth_tab_register => 'Rekisteröidy';

  @override
  String get auth_stepAccount => 'Tili';

  @override
  String get auth_stepIdentity => 'Henkilötiedot';

  @override
  String get auth_stepAddress => 'Osoite ja hyväksynnät';

  @override
  String auth_stepProgress(Object current, Object total) {
    return 'Vaihe $current / $total';
  }

  @override
  String get auth_tagline => 'VPN-palvelusi, yksinkertaisesti.';

  @override
  String get auth_keysLocal =>
      'Yksityiset VPN-avaimesi pysyvät tällä laitteella.';

  @override
  String get form_email => 'Sähköpostiosoite';

  @override
  String get form_password => 'Salasana';

  @override
  String get form_showPassword => 'Näytä salasana';

  @override
  String get form_hidePassword => 'Piilota salasana';

  @override
  String get form_passwordMin =>
      '8–72 tavua UTF-8-koodauksella. Osa merkeistä vie useamman kuin yhden tavun.';

  @override
  String get form_firstName => 'Etunimi';

  @override
  String get form_lastName => 'Sukunimi';

  @override
  String get form_phone => 'Puhelinnumero (+33612345678)';

  @override
  String get form_address => 'Osoite';

  @override
  String get form_address2 => 'Osoitteen lisärivi (valinnainen)';

  @override
  String get form_postalCode => 'Postinumero';

  @override
  String get form_city => 'Kaupunki';

  @override
  String get form_country => 'Maakoodi (esim. FR)';

  @override
  String get action_login => 'Kirjaudu sisään';

  @override
  String get action_createAccount => 'Luo tili';

  @override
  String get action_createMyAccount => 'Luo tilini';

  @override
  String get action_next => 'Jatka';

  @override
  String get action_previous => 'Takaisin';

  @override
  String get action_forgotPassword => 'Unohditko salasanasi?';

  @override
  String get auth_noAccount => 'Eikö sinulla ole vielä tiliä?';

  @override
  String get auth_requiredInformation => 'Luo tilisi kolmessa vaiheessa.';

  @override
  String get auth_termsPrefix => 'Hyväksyn ';

  @override
  String get auth_termsLink => 'käyttöehdot';

  @override
  String get auth_privacyPrefix => 'Hyväksyn ';

  @override
  String get auth_privacyLink => 'tietosuojakäytännön';

  @override
  String get auth_consentRequired => 'Tilin luomiseen tarvitaan suostumuksesi.';

  @override
  String get validation_required => 'Tämä kenttä on pakollinen.';

  @override
  String get validation_email => 'Anna kelvollinen sähköpostiosoite.';

  @override
  String get validation_password =>
      'Salasana on liian lyhyt: vähintään 8 tavua UTF-8-koodauksella.';

  @override
  String get validation_passwordTooLong =>
      'Salasana on liian pitkä: enintään 72 tavua UTF-8-koodauksella.';

  @override
  String get validation_phone =>
      'Käytä kansainvälistä muotoa, esimerkiksi +33612345678.';

  @override
  String get validation_country =>
      'Käytä kaksikirjaimista maakoodia, esimerkiksi FR.';

  @override
  String get passwordReset_title => 'Nollaa salasana';

  @override
  String get passwordReset_description =>
      'Anna tilisi sähköpostiosoite, jotta voit pyytää salasanan nollauslinkin.';

  @override
  String get passwordReset_send => 'Lähetä linkki';

  @override
  String get connection_title => 'Yhteytesi';

  @override
  String get connection_subtitle =>
      'Valitse sijainti ja ota sitten VPN käyttöön.';

  @override
  String get connection_prepare => 'Valmis yhdistämään?';

  @override
  String get connection_advancedOptions => 'Lisäasetukset';

  @override
  String get splitTunnel_title => 'VPN:n ulkopuoliset sovellukset';

  @override
  String get splitTunnel_allInVpn => 'Kaikki sovellukset käyttävät VPN:ää.';

  @override
  String get splitTunnel_intro =>
      'Valitut sovellukset eivät käytä VPN:ää: ne muodostavat yhteyden tavallisen verkkosi kautta todellisella IP-osoitteellasi. FuzeVPN pysyy aina VPN:ssä.';

  @override
  String get splitTunnel_search => 'Hae sovellusta';

  @override
  String get splitTunnel_loading => 'Ladataan sovelluksia…';

  @override
  String get splitTunnel_loadFailed =>
      'Sovellusluetteloa ei voitu ladata. Yritä uudelleen.';

  @override
  String get splitTunnel_saveFailed =>
      'Tätä valintaa ei voitu tallentaa. Yritä uudelleen.';

  @override
  String get splitTunnel_noApps => 'Sovelluksia ei löytynyt.';

  @override
  String get splitTunnel_reconnectMessage =>
      'Nykyinen yhteys käyttää edelleen listaa, jolla se aloitettiin. Uusi lista on käytössä seuraavasta yhteydestä alkaen tai heti, jos yhdistät uudelleen.';

  @override
  String get splitTunnel_reconnect => 'Yhdistä uudelleen';

  @override
  String get splitTunnel_lockdownActive =>
      '”Estä yhteydet, jotka eivät käytä VPN:ää” on käytössä Androidissa: valituilla sovelluksilla ei ole lainkaan internetyhteyttä.';

  @override
  String get splitTunnel_lockdownNote =>
      'Jos ”Estä yhteydet, jotka eivät käytä VPN:ää” on käytössä Androidissa, valituilla sovelluksilla ei ole lainkaan internetyhteyttä.';

  @override
  String get connection_location => 'Sijainti';

  @override
  String get connection_chooseLocation => 'Valitse sijainti';

  @override
  String get connection_protocol => 'Protokolla';

  @override
  String get connection_protocolAutomatic => 'Automaattinen';

  @override
  String get connection_protocolAutomaticHint =>
      'Suositeltu. Jos yhteys epäonnistuu tai lakkaa vastaamasta, FuzeVPN voi kokeilla toista protokollaa. Sinun ei tarvitse säätää mitään.';

  @override
  String get connection_protocolWireGuardHint =>
      'Nopein. Lähes välitön yhteys ja suuret nopeudet sekä moderni salaus: hyvä valinta arkikäyttöön, suoratoistoon ja pelaamiseen.';

  @override
  String get connection_protocolOpenVpnHint =>
      'Varma valinta. Yli kaksikymmentä vuotta koeteltu protokolla, joka on auditoitu useaan kertaan ja joka tunnetaan luotettavuudestaan.';

  @override
  String get connection_protocolStealth => 'Stealth';

  @override
  String get connection_protocolStealthHint =>
      'Viimeisenä keinona verkkoihin, jotka estävät kaikki VPN:t. Hitaampi kuin muut protokollat: käytä tätä vain, jos mikään muu protokolla ei saa yhteyttä.';

  @override
  String get connection_protocolAmneziaWgHint =>
      'Verkkoihin, jotka estävät WireGuardin. Valitse tämä vain, jos yhteys ei muuten onnistu.';

  @override
  String get connection_renewAmneziaTitle =>
      'Uusitaanko AmneziaWG-identiteetti?';

  @override
  String get connection_renewAmneziaBody =>
      'AmneziaWG:n käyttöoikeus on peruttu. FuzeVPN luo laitteelle uuden avainparin, jotta voit muodostaa yhteyden uudelleen.';

  @override
  String get connection_amneziaActivating =>
      'AmneziaWG-profiilia aktivoidaan. Yritä hetken kuluttua uudelleen.';

  @override
  String get connection_amneziaConflict =>
      'Tähän laitteeseen on liitetty toinen AmneziaWG-profiili. Poista vanha profiili ennen uuden luomista.';

  @override
  String get connection_amneziaTimeout =>
      'AmneziaWG-yhteyttä ei voitu muodostaa. Kokeile toista protokollaa tai verkkoa.';

  @override
  String get connection_amneziaRemoved =>
      'AmneziaWG-profiili ja sen avain on poistettu tältä laitteelta.';

  @override
  String get connection_connect => 'Yhdistä';

  @override
  String get connection_connecting => 'Yhdistetään…';

  @override
  String get connection_disconnect => 'Katkaise yhteys';

  @override
  String get connection_disconnecting => 'Katkaistaan yhteyttä';

  @override
  String get connection_locationChange => 'Vaihdetaan sijaintia…';

  @override
  String connection_unavailable(Object protocol) {
    return '$protocol ei ole käytettävissä';
  }

  @override
  String get connection_activeLocation => 'Aktiivinen sijainti';

  @override
  String get connection_duration => 'Kesto';

  @override
  String get connection_received => 'Vastaanotettu';

  @override
  String get connection_sent => 'Lähetetty';

  @override
  String get connection_lastHandshake => 'Viimeisin suojattu tiedonvaihto';

  @override
  String connection_handshakeAgo(Object duration) {
    return '$duration sitten';
  }

  @override
  String get verification_title => 'Vahvista sähköpostiosoitteesi';

  @override
  String get verification_message =>
      'Vahvista sähköpostiosoitteesi, jotta voit käyttää VPN:ää tällä laitteella.';

  @override
  String get verification_resend => 'Lähetä sähköposti uudelleen';

  @override
  String get verification_requestReceived => 'Pyyntösi on vastaanotettu.';

  @override
  String get migration_title => 'Sijainnin vaihto';

  @override
  String get migration_draining => 'Valmistellaan sijainnin vaihtoa…';

  @override
  String get migration_activating => 'Otetaan uusi palvelin käyttöön…';

  @override
  String get migration_ready => 'Sijainti päivitetty.';

  @override
  String get migration_blocked =>
      'Sijainnin vaihto vaatii palvelinpuolen toimenpiteitä. Yritä myöhemmin uudelleen tai ota yhteyttä tukeen.';

  @override
  String get migration_progress => 'Sijainnin vaihdon eteneminen';

  @override
  String migration_retryDelay(Object seconds) {
    return 'Tarkistusten väli: $seconds s.';
  }

  @override
  String get migration_resume => 'Jatka sijainnin vaihtoa';

  @override
  String get status_authorizing => 'Lupa vaaditaan';

  @override
  String get status_authorizingDetail =>
      'Hyväksy Androidin pyyntö VPN:n sallimiseksi.';

  @override
  String get status_preparing => 'Valmistellaan';

  @override
  String get status_preparingDetail => 'Valmistellaan suojattua yhteyttäsi.';

  @override
  String get status_reconnecting => 'Yhdistetään uudelleen…';

  @override
  String get status_reconnectingDetail =>
      'Yhteys keskeytyi. Liikenne pysyy estettynä, kunnes VPN muodostaa yhteyden uudelleen.';

  @override
  String get status_connecting => 'Yhdistetään';

  @override
  String get status_connectingDetail => 'Yhdistetään VPN-palvelimeen…';

  @override
  String get status_connected => 'Yhdistetty';

  @override
  String get status_connectedDetail => 'VPN-yhteytesi on aktiivinen.';

  @override
  String get status_disconnecting => 'Katkaistaan yhteyttä';

  @override
  String get status_disconnectingDetail => 'VPN-yhteytesi katkaistaan.';

  @override
  String get status_error => 'Yhteys ei ole käytettävissä';

  @override
  String get status_errorDetail =>
      'VPN-yhteyttä ei ole vahvistettu. Yritä uudelleen.';

  @override
  String get status_vpnRevokedDetail =>
      'Toinen VPN otti paikan tai VPN pysäytettiin Androidin asetuksista. Jatka napauttamalla Yhdistä.';

  @override
  String get status_otherVpnDetail =>
      'Toinen VPN on käytössä. Jos sille on otettu käyttöön ”Aina käytössä oleva VPN”, poista asetus käytöstä Androidin VPN-asetuksista.';

  @override
  String get status_unprotectedDetail =>
      'VPN ei ole yhdistetty: liikennettäsi ei suojata.';

  @override
  String get status_idle => 'Yhteys katkaistu';

  @override
  String get status_idleDetail => 'Yhdistä VPN suojataksesi yhteytesi.';

  @override
  String get trust_note =>
      'Sovelluksen sulkeminen ei katkaise VPN-yhteyttä. Voit katkaista yhteyden painikkeesta ”Katkaise yhteys”.';

  @override
  String get locations_none => 'Sijainteja ei ole tällä hetkellä saatavilla.';

  @override
  String get locations_available => 'Valitse seuraava sijainti.';

  @override
  String get locations_selected => 'Valittu sijainti';

  @override
  String get locations_select => 'Valitse tämä sijainti';

  @override
  String get locations_lockedTunnel =>
      'Katkaise VPN-yhteys vaihtaaksesi sijaintia.';

  @override
  String get locations_lockedMigration =>
      'Odota, kunnes sijainnin vaihto on valmis.';

  @override
  String get devices_title => 'Laitteesi';

  @override
  String devices_used(Object count, Object limit) {
    return '$count / $limit laitetta';
  }

  @override
  String get devices_refresh => 'Päivitä laitteet';

  @override
  String get devices_empty => 'VPN-laitteita ei ole vielä rekisteröity.';

  @override
  String get devices_firstConnection =>
      'Tämä laite lisätään, kun yhdistät ensimmäisen kerran.';

  @override
  String get devices_thisDevice => 'Tämä laite';

  @override
  String devices_added(Object date) {
    return 'Lisätty $date';
  }

  @override
  String get devices_unnamed => 'Nimetön laite';

  @override
  String get action_remove => 'Poista';

  @override
  String get settings_title => 'Asetukset';

  @override
  String get settings_subtitle => 'Asetuksesi ja tilisi yhdessä paikassa.';

  @override
  String get settings_appearance => 'Ulkoasu';

  @override
  String get settings_language => 'Kieli';

  @override
  String get settings_languageDescription =>
      'Valitsemasi kieli koskee myös VPN-ilmoituksia.';

  @override
  String get settings_account => 'Tili';

  @override
  String get settings_signOut => 'Kirjaudu ulos';

  @override
  String get settings_privacy => 'Tietosuojakäytäntö';

  @override
  String get settings_terms => 'Käyttöehdot';

  @override
  String get settings_security => 'Turvallisuus ja läpinäkyvyys';

  @override
  String get settings_licenses => 'Komponenttien lisenssit';

  @override
  String get settings_licensesDetail => 'Sovelluksessa käytetyt ohjelmistot';

  @override
  String settings_licensesLegalese(String url) {
    return 'Sovelluksen ja sen MPL-2.0-komponenttien lähdekoodi: $url';
  }

  @override
  String get settings_background =>
      'VPN voi toimia taustalla. OpenVPN-varmenteen uusiminen voi katkaista yhteyden ja viivästyttää sen palautumista. Voit katkaista yhteyden Yhteys-välilehden painikkeesta ”Katkaise yhteys”.';

  @override
  String get theme_system => 'Järjestelmä';

  @override
  String get theme_light => 'Vaalea';

  @override
  String get theme_dark => 'Tumma';

  @override
  String get language_system => 'Laitteen kieli';

  @override
  String get language_fr => 'Français';

  @override
  String get language_en => 'English';

  @override
  String get language_es => 'Español';

  @override
  String get language_de => 'Deutsch';

  @override
  String get dialog_removeDevice => 'Poistetaanko tämä laite?';

  @override
  String get dialog_removeCurrent =>
      'Tämän laitteen VPN-yhteys katkaistaan, ja laite menettää käyttöoikeutensa. VPN-yhteyden tiedot poistetaan, kun palvelin on vahvistanut poiston.';

  @override
  String dialog_removeOther(Object name) {
    return 'Laitteen ”$name” VPN-käyttöoikeus peruutetaan. Tätä ei voi kumota.';
  }

  @override
  String get dialog_signOut => 'Kirjaudu ulos?';

  @override
  String get dialog_signOutMessage =>
      'VPN pysäytetään, ja sinun on kirjauduttava sisään uudelleen. Salatut VPN-avaimesi pysyvät tällä laitteella seuraavaa yhteyttä varten.';

  @override
  String get action_cancel => 'Peruuta';

  @override
  String get action_close => 'Sulje';

  @override
  String get action_copy => 'Kopioi';

  @override
  String get action_copied => 'Kopioitu';

  @override
  String get action_copyFailed => 'Kopiointi ei onnistunut';

  @override
  String get action_update => 'Päivitä';

  @override
  String get action_signOut => 'Kirjaudu ulos';

  @override
  String get notice_close => 'Sulje viesti';

  @override
  String get notice_sessionExpired_title => 'Istunto vanhentui';

  @override
  String get notice_sessionExpired_message =>
      'Istuntosi on vanhentunut. Kirjaudu sisään uudelleen.';

  @override
  String get notice_connectionFailed_title => 'Yhdistäminen epäonnistui';

  @override
  String get notice_invalidCredentials_message =>
      'Sähköpostiosoite tai salasana on virheellinen.';

  @override
  String get notice_emailVerification_title =>
      'Sähköpostiosoitteen vahvistus vaaditaan';

  @override
  String get notice_emailVerification_message =>
      'Vahvista sähköpostiosoitteesi ennen VPN-laitteen lisäämistä.';

  @override
  String get notice_rateLimited_title => 'Liian monta yritystä';

  @override
  String get notice_deviceLimit_title => 'Laitteiden enimmäismäärä saavutettu';

  @override
  String get notice_deviceLimit_message =>
      'Poista jokin nykyinen laite ennen uuden lisäämistä.';

  @override
  String get notice_identityRenewal_title => 'VPN-identiteetti on uusittava';

  @override
  String get notice_identityRenewal_message =>
      'Tämä identiteetti poistettiin. Luo uusi paikallinen identiteetti.';

  @override
  String get notice_migrationPending_title => 'Sijainnin vaihto on käynnissä';

  @override
  String get notice_migrationPending_message =>
      'Sijainnin vaihto on jo käynnissä.';

  @override
  String get notice_migrationBlocked_title => 'Sijainnin vaihto estetty';

  @override
  String get notice_migrationBlocked_message =>
      'Sijainnin vaihto vaatii palvelinpuolen toimenpiteitä. Yritä myöhemmin uudelleen tai ota yhteyttä tukeen.';

  @override
  String get notice_targetUnavailable_title =>
      'Palvelin ei ole tilapäisesti käytettävissä';

  @override
  String get notice_targetUnavailable_message =>
      'Tämä palvelin ei ole tilapäisesti käytettävissä.';

  @override
  String get notice_networkUnavailable_title =>
      'Internetyhteys ei ole käytettävissä';

  @override
  String get notice_networkUnavailable_message =>
      'Tarkista yhteytesi ja yritä uudelleen.';

  @override
  String get notice_permissionDenied_title => 'VPN-lupa evätty';

  @override
  String get notice_permissionDenied_message =>
      'Aloita yhteys uudelleen ja hyväksy Androidin lupapyyntö.';

  @override
  String get notice_wireguardTimeout_title => 'Palvelin ei vastaa';

  @override
  String get notice_wireguardTimeout_message =>
      'WireGuard-yhteyden muodostaminen kesti liian kauan. Yritä uudelleen tai valitse toinen sijainti.';

  @override
  String get notice_tlsFailed_title => 'Suojattu yhteys hylättiin';

  @override
  String get notice_tlsFailed_message =>
      'Palvelin ei hyväksynyt OpenVPN-yhteyttä. Yritä uudelleen. Jos ongelma jatkuu, suorita diagnostiikka.';

  @override
  String get notice_tunRejected_title => 'Android hylkäsi VPN-verkkoliitännän';

  @override
  String get notice_tunRejected_message =>
      'Android hylkäsi OpenVPN:n pyytämät verkkoasetukset.';

  @override
  String get notice_openvpnStart_title => 'OpenVPN ei voinut käynnistyä';

  @override
  String get notice_openvpnStart_message =>
      'OpenVPN-moottorin käynnistystä ei saatu päätökseen. Yritä uudelleen. Jos ongelma jatkuu, ota yhteyttä tukeen.';

  @override
  String notice_diagnosticCode(Object code) {
    return 'Diagnostiikkakoodi: $code';
  }

  @override
  String get notice_generic_title => 'VPN-yhteys epäonnistui';

  @override
  String get notice_generic_message =>
      'Tapahtui virhe. Yritä myöhemmin uudelleen.';

  @override
  String notice_controller_title(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'account_created_email_unavailable': 'Tili luotiin',
      'password_reset_sent': 'Salasanan nollauspyyntö vastaanotettu',
      'verification_email_sent': 'Vahvistussähköposti lähetetty',
      'location_migration_pending': 'Sijainnin vaihto on käynnissä',
      'vpn_sign_in_required': 'Kirjautuminen vaaditaan',
      'protocol_unavailable_at_location': 'Protokolla ei ole käytettävissä',
      'vpn_permission_denied': 'VPN-lupa evätty',
      'vpn_permission_other_vpn': 'Toinen VPN on käytössä',
      'revoked_identity_device_limit': 'Laitteiden enimmäismäärä saavutettu',
      'tunnel_start_unexpected': 'VPN ei voinut käynnistyä',
      'flutter_disconnect_timeout': 'Yhteyden katkaisua ei ole vahvistettu',
      'flutter_disconnect_unexpected': 'Yhteyden katkaiseminen epäonnistui',
      'device_revoked': 'Laite poistettu',
      'revoke_unexpected': 'Laitteen poistaminen epäonnistui',
      'identity_renewal_unexpected': 'Identiteetin uusiminen epäonnistui',
      'openvpn_renewal_unexpected': 'OpenVPN-profiilin uusiminen epäonnistui',
      'location_migration_blocked': 'Sijainnin vaihto estetty',
      'location_migration_slow': 'Sijainnin vaihto on yhä käynnissä',
      'location_migration_conflict': 'Sijainnin vaihto vaatii päivityksen',
      'location_migration_verification_failed':
          'Sijainnin vaihtoa ei ole vahvistettu',
      'location_migration_device_changed':
          'Laite muuttui sijainnin vaihdon aikana',
      'tunnel_stop_failed': 'Sijainnin vaihto ei ole käytettävissä',
      'device_clock_ahead': 'Laitteen kello on edellä',
      'stealth_preference_unavailable': 'Stealth ei ole käytettävissä',
      'stealth_update_required': 'Stealth vaatii päivityksen',
      'other': 'Toimintoa ei voitu suorittaa',
    });
    return '$_temp0';
  }

  @override
  String notice_controller_message(String code, String target) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'account_created_email_unavailable':
          'Tili luotiin, mutta vahvistussähköpostia ei voitu lähettää. Lähetä se uudelleen sovelluksesta.',
      'password_reset_sent':
          'Pyyntösi on vastaanotettu. Jos tähän osoitteeseen liittyy tili, saatat saada sähköpostiviestin. Tarkista myös roskapostikansio.',
      'verification_email_sent': 'Uusi vahvistussähköposti on juuri lähetetty.',
      'location_migration_pending':
          'Sijainnin vaihtoa ($target) valmistellaan yhä. Voit jatkaa sitä luomatta laitetta uudelleen.',
      'vpn_sign_in_required': 'Kirjaudu tiliisi ennen VPN:n käynnistämistä.',
      'protocol_unavailable_at_location':
          'Tämä sijainti ei tarjoa valittua protokollaa. Päivitä sijainnit tai valitse toinen protokolla.',
      'vpn_permission_denied':
          'Android eväsi VPN-luvan. Aloita yhteys uudelleen ja hyväksy järjestelmän pyyntö.',
      'vpn_permission_other_vpn':
          'Android ei antanut FuzeVPN:lle VPN-lupaa, koska toinen VPN-sovellus on käytössä. Jos sille on otettu käyttöön ”Aina käytössä oleva VPN”, poista asetus käytöstä Androidin VPN-asetuksista ja yritä uudelleen.',
      'revoked_identity_device_limit':
          'Tämän laitteen VPN-käyttöoikeus poistettiin, ja laitteiden enimmäismäärä on saavutettu. Poista laite kohdassa Tili → Hallitse laitteitani.',
      'tunnel_start_unexpected':
          'Odottamaton virhe keskeytti tunnelin valmistelun. Tarkista diagnostiikkakoodi ja yritä uudelleen.',
      'flutter_disconnect_timeout':
          'Android ei vahvistanut VPN:n pysähtymistä ajoissa. Yritä pysäyttää se uudelleen.',
      'flutter_disconnect_unexpected':
          'Odottamaton virhe esti tunnelin pysähtymisen vahvistamisen.',
      'device_revoked': 'Laitteen VPN-käyttöoikeus peruutettiin.',
      'revoke_unexpected':
          'Laitetta ei voitu poistaa. Päivitä luettelo ja yritä uudelleen.',
      'identity_renewal_unexpected':
          'Uutta VPN-identiteettiä ei voitu luoda. Päivitä laitteet ja yritä uudelleen.',
      'openvpn_renewal_unexpected':
          'OpenVPN-profiilia ei voitu uusia. Yritä uudelleen tai tarkista diagnostiikkakoodi.',
      'location_migration_blocked':
          'Palvelin ei voi suorittaa tätä muutosta juuri nyt. Laite ja sen paikallinen identiteetti säilytettiin.',
      'location_migration_slow':
          'Palvelin valmistelee yhä sijainnin vaihtoa ($target). Jatka vaihtoa hetken kuluttua.',
      'location_migration_conflict':
          'Päivitä laitteet ja yritä sijainnin vaihtoa uudelleen.',
      'location_migration_verification_failed':
          'Palvelin ei vahvistanut uutta sijaintia. Edellinen paikallinen identiteetti säilytettiin.',
      'location_migration_device_changed':
          'Palvelimen palauttama laite ei vastaa enää muutettavana olevaa laitetta. Päivitä laitteet ennen uutta yritystä.',
      'tunnel_stop_failed':
          'Edellinen tunneli on pysäytettävä kokonaan ennen uuden yhteyden muodostamista.',
      'device_clock_ahead':
          'Tämän laitteen kello näyttää olevan edellä. Ota automaattinen päivämäärä ja kellonaika käyttöön, jotta pysyt kirjautuneena.',
      'stealth_preference_unavailable':
          'Stealth ei ole juuri nyt käytettävissä. Yritä uudelleen tai valitse toinen protokolla.',
      'stealth_update_required':
          'Stealth vaatii uudemman FuzeVPN-version. Päivitä sovellus Google Playsta.',
      'other':
          'Toimintoa ei voitu suorittaa loppuun. Yritä uudelleen tai lähetä diagnostiikkakoodi tukeen.',
    });
    return '$_temp0';
  }

  @override
  String notice_api_title(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'unauthorized': 'Istunto vanhentui',
      'invalid_credentials': 'Kirjautuminen epäonnistui',
      'email_verification_required': 'Sähköpostiosoitteen vahvistus vaaditaan',
      'verification_email_cooldown': 'Sähköposti on jo lähetetty',
      'rate_limited': 'Liian monta yritystä',
      'invalid_registration': 'Tiedot on korjattava',
      'email_exists': 'Tili on jo olemassa',
      'invalid_profile': 'Virheellinen profiili',
      'invalid_device': 'Virheellinen laite',
      'invalid_location': 'Sijainti ei ole käytettävissä',
      'device_limit': 'Laitteiden enimmäismäärä saavutettu',
      'device_exists': 'VPN-identiteetti on jo käytössä',
      'device_identity_revoked': 'VPN-identiteetti on uusittava',
      'device_location_locked': 'Sijainnin vaihto vaatii päivityksen',
      'location_migration_pending': 'Sijainnin vaihto on käynnissä',
      'location_migration_blocked': 'Sijainnin vaihto estetty',
      'target_ca_mismatch': 'Yhteensopimaton OpenVPN-palvelin',
      'location_migration_conflict': 'Sijainnin vaihto vaatii päivityksen',
      'server_full': 'Palvelin on täynnä',
      'capacity_unavailable': 'Sijainti ei ole tilapäisesti käytettävissä',
      'target_unavailable': 'Palvelin ei ole tilapäisesti käytettävissä',
      'not_found': 'Kohdetta ei löytynyt',
      'invalid_openvpn_csr': 'Virheellinen OpenVPN-identiteetti',
      'openvpn_profile_exists': 'OpenVPN-profiili on jo olemassa',
      'openvpn_profile_revoked': 'OpenVPN-profiili peruutettu',
      'openvpn_operation_pending': 'OpenVPN-toiminto on käynnissä',
      'openvpn_operation_terminal': 'OpenVPN-toiminto keskeytyi',
      'openvpn_address_unavailable': 'OpenVPN-osoite ei ole käytettävissä',
      'openvpn_profile_conflict': 'OpenVPN-ristiriita',
      'openvpn_signer_unavailable': 'OpenVPN ei ole käytettävissä',
      'email_delivery_unavailable': 'Sähköpostin lähetys ei ole käytettävissä',
      'invalid_token': 'Virheellinen linkki',
      'network_unavailable': 'Internetyhteys ei ole käytettävissä',
      'invalid_json': 'Virheellinen pyyntö',
      'invalid_api_response': 'Virheellinen palvelimen vastaus',
      'ipv6_unavailable': 'IPv6 ei ole käytettävissä',
      'invalid_ip_families': 'Verkkoasetukset hylättiin',
      'openvpn_renewal_expired': 'OpenVPN-varmenne on vanhentunut',
      'network_offline': 'Ei internetyhteyttä',
      'network_captive_portal': 'Verkkoon kirjautuminen vaaditaan',
      'network_unvalidated': 'Verkko ilman internetiä',
      'api_unreachable': 'FuzeVPN ei vastaa',
      'guest_checkout_pending': 'Maksu kesken',
      'guest_claim_pending': 'Viimeistelyä odottava ostos',
      'other': 'Palvelu ei ole käytettävissä',
    });
    return '$_temp0';
  }

  @override
  String notice_api_message(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'unauthorized': 'Istuntosi on vanhentunut. Kirjaudu sisään uudelleen.',
      'invalid_credentials': 'Sähköpostiosoite tai salasana on virheellinen.',
      'email_verification_required':
          'Vahvista sähköpostiosoitteesi ennen VPN-laitteen lisäämistä.',
      'invalid_registration': 'Tarkista pyydetyt tiedot ja suostumukset.',
      'email_exists': 'Tällä sähköpostiosoitteella on jo tili.',
      'invalid_profile': 'Tarkista profiilisi tiedot.',
      'invalid_device':
          'Laitteen nimi tai paikallinen identiteetti on virheellinen.',
      'invalid_location': 'Päivitä sijaintiluettelo ja yritä uudelleen.',
      'device_limit': 'Poista jokin nykyinen laite ennen uuden lisäämistä.',
      'device_exists': 'Tämä VPN-identiteetti on jo liitetty toiseen tiliin.',
      'device_identity_revoked':
          'Tämä identiteetti on poistettu. Uusi paikallinen identiteetti on luotava.',
      'device_location_locked':
          'Tämän laitteen sijainti on juuri muuttunut. Sovellus jatkaa käynnissä olevaa muutosta.',
      'location_migration_pending': 'Sijainnin vaihto on jo käynnissä.',
      'location_migration_blocked':
          'Sijainnin vaihto vaatii palvelinpuolen toimenpiteitä. Yritä myöhemmin uudelleen tai ota yhteyttä tukeen.',
      'target_ca_mismatch':
          'Tämä palvelin ei ole vielä yhteensopiva nykyisen OpenVPN-profiilin kanssa.',
      'location_migration_conflict':
          'Päivitä laitteet ja yritä sijainnin vaihtoa uudelleen.',
      'server_full':
          'Tämä sijainti on saavuttanut yhteysrajansa. Valitse toinen sijainti tai yritä myöhemmin uudelleen.',
      'capacity_unavailable':
          'Emme voi vahvistaa, onko tämä sijainti käytettävissä juuri nyt. Valitse toinen sijainti tai yritä myöhemmin uudelleen.',
      'target_unavailable': 'Tämä palvelin ei ole tilapäisesti käytettävissä.',
      'not_found': 'Tämä kohde ei ole enää käytettävissä tililläsi.',
      'invalid_openvpn_csr': 'Valitse Automaattinen tai WireGuard.',
      'openvpn_profile_exists': 'Tälle laitteelle on jo OpenVPN-profiili.',
      'openvpn_profile_revoked': 'Uudista OpenVPN-profiili jatkaaksesi.',
      'openvpn_operation_pending':
          'Muutos ei ole vielä tullut voimaan. Yritä myöhemmin uudelleen.',
      'openvpn_operation_terminal': 'Valitse Automaattinen tai WireGuard.',
      'openvpn_address_unavailable':
          'OpenVPN-osoitetta ei ole tällä hetkellä saatavilla.',
      'openvpn_profile_conflict':
          'Profiili on muuttunut. Päivitä laitteet ja yritä uudelleen.',
      'openvpn_signer_unavailable':
          'OpenVPN-palvelu ei ole tilapäisesti käytettävissä.',
      'email_delivery_unavailable':
          'Sähköpostia ei voitu lähettää. Yritä myöhemmin uudelleen.',
      'invalid_token':
          'Tämä linkki on virheellinen tai vanhentunut. Pyydä uusi linkki.',
      'network_unavailable': 'Tarkista internetyhteytesi ja yritä uudelleen.',
      'invalid_json': 'Tarkista annetut tiedot ja yritä uudelleen.',
      'invalid_api_response':
          'Palvelin palautti odottamattoman vastauksen. Yritä myöhemmin uudelleen.',
      'ipv6_unavailable':
          'Palvelin ei voi ottaa IPv6:ta käyttöön tällä hetkellä. Yritä myöhemmin uudelleen.',
      'invalid_ip_families':
          'Tunnelin asetukset ovat puutteelliset tai eivät vastaa valtuutettuja osoitteita. Yritä uudelleen sovelluksesta.',
      'openvpn_renewal_expired':
          'OpenVPN-varmenne on vanhentunut. Aloita uusi yhteys sovelluksessa, niin varmenne uusitaan.',
      'network_offline': 'Tarkista Wi-Fi tai mobiilidata ja yritä uudelleen.',
      'network_captive_portal':
          'Tämä verkko pyytää kirjautumaan verkkosivullaan. Kirjaudu ja yritä uudelleen.',
      'network_unvalidated':
          'Tämä verkko ei näytä tarjoavan internetyhteyttä. Kokeile toista verkkoa.',
      'api_unreachable':
          'FuzeVPN ei vastaa tästä verkosta. Yritä myöhemmin uudelleen tai käytä toista verkkoa.',
      'guest_checkout_pending':
          'Tähän osoitteeseen liittyvä maksu on kesken verkkosivustolla. Yritä uudelleen, kun se on valmis.',
      'guest_claim_pending':
          'Verkkosivustolla tehty ostos odottaa viimeistelyä tälle osoitteelle. Avaa sähköpostitse saamasi linkki tai ota yhteyttä tukeen.',
      'other': 'Palvelimessa tapahtui virhe. Yritä myöhemmin uudelleen.',
    });
    return '$_temp0';
  }

  @override
  String get notice_apiUnreachable_stealth =>
      'FuzeVPN ei vastaa tästä verkosta. Valitse protokollaksi Automaattinen tai Stealth, niin voit silti muodostaa yhteyden.';

  @override
  String get notice_retryLater => 'Yritä uudelleen hetken kuluttua.';

  @override
  String notice_retryAfter(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Yritä uudelleen $seconds sekunnin kuluttua.',
      one: 'Yritä uudelleen $seconds sekunnin kuluttua.',
    );
    return '$_temp0';
  }

  @override
  String notice_retryAfterMinutes(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: 'Yritä uudelleen $minutes minuutin kuluttua.',
      one: 'Yritä uudelleen $minutes minuutin kuluttua.',
    );
    return '$_temp0';
  }

  @override
  String notice_retryAfterHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Yritä uudelleen $hours tunnin kuluttua.',
      one: 'Yritä uudelleen $hours tunnin kuluttua.',
    );
    return '$_temp0';
  }

  @override
  String notice_native_title(String code, String protocol) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'system_vpn_resume_unavailable':
          'VPN-yhteyden jatkaminen ei ole käytettävissä',
      'system_vpn_resume_corrupt': 'Virheelliset VPN-jatkamistiedot',
      'system_vpn_resume_session_invalid':
          'Virheellinen VPN-istunto jatkamiseen',
      'system_vpn_resume_identity_changed': 'VPN-identiteetti on muuttunut',
      'system_vpn_resume_identity_invalid':
          'Virheellinen VPN-identiteetti jatkamiseen',
      'system_vpn_resume_storage_failed':
          'VPN-jatkamistietojen tallennus ei ole käytettävissä',
      'system_vpn_resume_network_timeout':
          'Ei verkkoa VPN-yhteyden jatkamiseen',
      'system_vpn_resume_blocked': 'VPN-yhteyden jatkaminen on estetty',
      'system_vpn_resume_failed': 'VPN-yhteyden jatkaminen epäonnistui',
      'system_vpn_resume_error_invalid': 'Virheellinen VPN-jatkamisvirhe',
      'wireguard_identity_store_failed':
          'WireGuard-identiteettiä ei voitu tallentaa',
      'wireguard_identity_unavailable':
          'WireGuard-identiteetti ei ole käytettävissä',
      'vpn_host_destroyed': 'Androidin VPN-isäntä pysähtyi',
      'vpn_host_unavailable': 'Androidin VPN-isäntä ei ole käytettävissä',
      'openvpn_renewal_required': 'OpenVPN-varmenne on uusittava',
      'openvpn_recovery_failed': 'OpenVPN:n palautus epäonnistui',
      'openvpn_recovery_exhausted': 'OpenVPN:n palautus on jo käytetty',
      'vpn_permission_required': 'VPN-lupa vaaditaan',
      'vpn_permission_denied': 'VPN-lupa evätty',
      'vpn_permission_other_vpn': 'Toinen VPN on käytössä',
      'vpn_permission_request_failed': 'Lupaa ei voitu pyytää',
      'wireguard_foreground_service_unavailable':
          'WireGuard-palvelu ei ole käytettävissä',
      'wireguard_identity_invalid': 'Virheellinen paikallinen WireGuard-avain',
      'wireguard_identity_in_use': 'WireGuard-identiteetti on jo käytössä',
      'wireguard_configuration_invalid':
          'WireGuard-asetukset ovat virheelliset',
      'wireguard_operation_pending': 'WireGuard-toiminto on yhä käynnissä',
      'wireguard_start_failed': '${protocol}in käynnistys hylättiin',
      'wireguard_stop_timeout': 'WireGuardin pysäytystä ei vahvistettu',
      'wireguard_handshake_timeout': '$protocol ei vastannut',
      'openvpn_connection_timeout': 'OpenVPN ei vastannut',
      'openvpn_core_unavailable': 'OpenVPN-moottori ei ole käytettävissä',
      'openvpn_operation_pending': 'OpenVPN-istunto on yhä aktiivinen',
      'openvpn_stop_timeout': 'OpenVPN:n pysäytystä ei vahvistettu',
      'openvpn_profile_unavailable': 'Paikallinen OpenVPN-profiili puuttuu',
      'openvpn_native_failed': 'Natiivi OpenVPN-kutsu keskeytyi',
      'openvpn_key_generation_failed': 'OpenVPN P-256 -avainta ei voitu luoda',
      'openvpn_csr_generation_failed': 'OpenVPN-varmennepyyntöä ei voitu luoda',
      'openvpn_identity_store_failed':
          'OpenVPN-identiteettiä ei voitu tallentaa',
      'openvpn_identity_clear_failed': 'OpenVPN-identiteetin poisto jäi kesken',
      'openvpn_identity_in_use': 'OpenVPN-identiteetti on yhä käytössä',
      'openvpn_tls_verification_required': 'OpenVPN:n TLS-vahvistus puuttuu',
      'openvpn_cipher_invalid': 'Virheellinen OpenVPN-salausalgoritmi',
      'openvpn_profile_rejected': 'OpenVPN-profiili hylättiin',
      'openvpn_identity_inconsistent': 'Ristiriitainen OpenVPN-identiteetti',
      'tls_handshake_failed': 'OpenVPN-neuvottelu hylättiin',
      'tls_alert_unknown_ca': 'OpenVPN-asiakasvarmennetta ei tunnistettu',
      'tls_alert_bad_certificate': 'OpenVPN-asiakasvarmenne hylättiin',
      'tls_alert_unsupported_certificate': 'OpenVPN-varmennetta ei tueta',
      'tls_client_certificate_required': 'OpenVPN-asiakasvarmenne vaaditaan',
      'tls_alert_misc': 'OpenVPN:n TLS-hälytys',
      'tls_signature_algorithm_rejected': 'OpenVPN-allekirjoitusta ei tueta',
      'tls_handshake_rejected': 'OpenVPN:n TLS-neuvottelu hylättiin',
      'tls_version_rejected': 'OpenVPN:n TLS-versio ei ole yhteensopiva',
      'tls_certificate_expired': 'TLS-varmenne on vanhentunut',
      'tls_certificate_revoked': 'TLS-varmenne on peruutettu',
      'transport_failed': 'OpenVPN-palvelin ei ole tavoitettavissa',
      'tun_configuration_rejected': 'OpenVPN-verkkoliitäntää ei voitu luoda',
      'tun_setup_failed': 'OpenVPN:n TUN-liitännän määritys epäonnistui',
      'tun_interface_create_failed':
          'OpenVPN-verkkoliitännän luominen epäonnistui',
      'tun_interface_disabled': 'OpenVPN-verkkoliitäntä on poistettu käytöstä',
      'tun_halted': 'OpenVPN-verkkoliitännän toiminta keskeytyi',
      'tun_already_established': 'OpenVPN-verkkoliitäntä on jo avoinna',
      'tun_addresses_missing': 'OpenVPN-osoite puuttuu',
      'tun_routes_missing': 'OpenVPN-reitit puuttuvat',
      'tun_dns_missing': 'OpenVPN-DNS puuttuu',
      'tun_permission_revoked': 'VPN-lupa peruutettiin',
      'tun_establish_returned_null': 'Android hylkäsi VPN-verkkoliitännän',
      'openvpn_service_start_failed': 'OpenVPN-palvelu ei ole käytettävissä',
      'openvpn_operation_timeout': 'OpenVPN-kutsu aikakatkaistiin',
      'openvpn_start_failed': 'OpenVPN:n käynnistys hylättiin',
      'openvpn_connection_failed': 'OpenVPN-yhteys keskeytyi',
      'openvpn_core_status_error': 'OpenVPN Core päättyi virheeseen',
      'openvpn_stopped_before_connected': 'OpenVPN pysähtyi ennen yhdistämistä',
      'openvpn_auth_failed': 'OpenVPN-todennus hylättiin',
      'openvpn_client_setup_failed': 'OpenVPN-asiakkaan määritys epäonnistui',
      'openvpn_client_halted': 'OpenVPN-asiakkaan toiminta keskeytyi',
      'openvpn_client_restart': 'OpenVPN:n uudelleenkäynnistys pyydetty',
      'openvpn_inactive_timeout': 'OpenVPN on ollut toimettomana liian kauan',
      'openvpn_session_expired': 'OpenVPN-istunto on vanhentunut',
      'openvpn_credentials_required': 'OpenVPN-todennusta ei tueta',
      'openvpn_proxy_failed': 'OpenVPN-välitysyhteys epäonnistui',
      'openvpn_compression_failed': 'OpenVPN-pakkaus hylättiin',
      'openvpn_ntlm_crypto_unavailable':
          'OpenVPN:n NTLM-salaus ei ole käytettävissä',
      'openvpn_feature_unsupported': 'OpenVPN-ominaisuutta ei tueta',
      'network_unavailable': 'Internetyhteys ei ole käytettävissä',
      'network_lost': 'Verkko ei ole käytettävissä',
      'certificate_validation_failed': 'Palvelimen varmenne hylättiin',
      'openvpn_certificate_expired': 'OpenVPN-varmenne on vanhentunut',
      'tunnel_active_for_another_account':
          'Toisen tilin tunneli on yhä aktiivinen',
      'tunnel_already_active': 'Natiivitunneli on jo aktiivinen',
      'tunnel_stop_timeout': '$protocol-pysäytystä ei vahvistettu',
      'tunnel_stop_failed': 'VPN-istunto on yhä aktiivinen',
      'tunnel_disconnected': '$protocol-yhteys keskeytyi',
      'native_bridge_unavailable': 'Android-silta ei ole käytettävissä',
      'native_operation_failed': 'Android-toiminto keskeytyi',
      'invalid_arguments': 'VPN-parametrit ovat puutteelliset',
      'invalid_account_id': 'Virheellinen VPN-tili',
      'invalid_device_id': 'Virheellinen laitetunniste',
      'storage_key_not_allowed': 'Tallennusavain hylättiin',
      'secure_storage_read_failed':
          'Suojatun tallennuksen lukeminen epäonnistui',
      'secure_storage_write_failed':
          'Suojattuun tallennukseen kirjoittaminen epäonnistui',
      'key_generation_failed': 'WireGuard-avainta ei voitu luoda',
      'csr_generation_failed': 'OpenVPN-varmennepyyntöä ei voitu luoda',
      'openvpn_renewal_rate_limited': 'Liian monta yritystä',
      'stealth_entries_unavailable': 'Stealth ei ole valmis',
      'stealth_engine_unavailable': 'Stealth ei ole käytettävissä',
      'stealth_handshake_timeout': 'Stealth ei vastannut',
      'cached_profile_unavailable': 'Ei tallennettua yhteyttä',
      'start_requires_app': 'Aloita yhteys sovelluksesta',
      'other': 'Luokittelematon natiivi VPN-virhe',
    });
    return '$_temp0';
  }

  @override
  String notice_native_message(String code, String protocol) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'system_vpn_resume_unavailable':
          'Android ei löydä jatkettavissa olevaa VPN-istuntoa. Aloita uusi yhteys sovelluksessa.',
      'system_vpn_resume_corrupt':
          'Tallennetut VPN-jatkamistiedot ovat virheellisiä, eikä niitä käytetä. Aloita uusi yhteys.',
      'system_vpn_resume_session_invalid':
          'Tallennettu istunto ei enää voi jatkaa VPN-yhteyttä. Kirjaudu sisään uudelleen sovelluksessa.',
      'system_vpn_resume_identity_changed':
          'Paikallinen VPN-identiteetti on muuttunut. Jatkaminen pysäytettiin. Aloita uusi yhteys.',
      'system_vpn_resume_identity_invalid':
          'Jatkamiseen tarkoitettu identiteetti on virheellinen. Aloita uusi yhteys.',
      'system_vpn_resume_storage_failed':
          'Android ei voinut lukea tai päivittää salattuja jatkamistietoja. Aloita uusi yhteys.',
      'system_vpn_resume_network_timeout':
          'Android ei löytänyt verkkoa ajoissa VPN-yhteyden jatkamiseen. Yritä uudelleen, kun verkko on käytettävissä.',
      'system_vpn_resume_blocked':
          'VPN-yhteyden jatkaminen on estetty. Tarkista Android-asetukset ja aloita sitten uusi yhteys.',
      'system_vpn_resume_failed':
          'Android ei voinut jatkaa VPN-yhteyttä. Aloita uusi yhteys sovelluksessa.',
      'system_vpn_resume_error_invalid':
          'Android palautti virheen, jota ei voi käyttää jatkamiseen. Aloita uusi yhteys.',
      'wireguard_identity_store_failed':
          'Android ei voinut tallentaa tämän tilin salattua WireGuard-identiteettiä.',
      'wireguard_identity_unavailable':
          'Tähän yhteyteen ei ole käytettävissä kelvollista WireGuard-identiteettiä.',
      'vpn_host_destroyed':
          'VPN:ää isännöivä Android-komponentti pysäytettiin. Aloita uusi yhteys.',
      'vpn_host_unavailable':
          'Android ei voi luoda VPN:ää isännöivää komponenttia. Yritä uudelleen, kun olet tarkistanut VPN-asetukset.',
      'openvpn_renewal_required':
          'OpenVPN-varmennetta ei voitu uusia automaattisesti. Aloita uusi yhteys sovelluksessa.',
      'openvpn_recovery_failed':
          'Automaattinen palautus epäonnistui. Aloita uusi yhteys sovelluksessa.',
      'openvpn_recovery_exhausted':
          'Automaattinen palautus on jo käytetty. Aloita uusi yhteys sovelluksessa.',
      'vpn_permission_required':
          'Android vaatii uuden VPN-luvan ennen tunnelin käynnistämistä.',
      'vpn_permission_denied':
          'Salli FuzeVPN Androidin pyynnössä, jotta voit jatkaa.',
      'vpn_permission_other_vpn':
          'Android ei antanut FuzeVPN:lle VPN-lupaa, koska toinen VPN-sovellus on käytössä. Jos sille on otettu käyttöön ”Aina käytössä oleva VPN”, poista asetus käytöstä Androidin VPN-asetuksista ja yritä uudelleen.',
      'vpn_permission_request_failed':
          'Android ei voinut avata VPN-luvan näyttöä.',
      'wireguard_foreground_service_unavailable':
          'Android ei voinut pitää WireGuard-palvelua etualalla.',
      'wireguard_identity_invalid':
          'Tämän tilin salattu WireGuard-avain on lukukelvoton tai virheellinen.',
      'wireguard_identity_in_use':
          'Toinen toiminto käyttää yhä tämän tilin WireGuard-avainta.',
      'wireguard_configuration_invalid':
          'Vastaanotettu WireGuard-osoite, DNS, palvelinavain tai reitit ovat virheellisiä.',
      'wireguard_operation_pending':
          'Edellinen WireGuard-toiminto ei ole vielä vapauttanut natiivipalveluaan.',
      'wireguard_start_failed':
          '$protocol-moottori hylkäsi asetusten aktivoinnin.',
      'wireguard_stop_timeout':
          'WireGuard-palvelu ei vahvistanut VPN-verkkoliitännän vapautumista määräajassa.',
      'wireguard_handshake_timeout':
          'Palvelin ei vastannut ajoissa. Kokeile toista protokollaa tai sijaintia.',
      'openvpn_connection_timeout':
          'OpenVPN ei vahvistanut yhteyttä palvelimeen ajoissa.',
      'openvpn_core_unavailable':
          'Tämä sovellusversio ei sisällä käyttökelpoista OpenVPN-moottoria.',
      'openvpn_operation_pending':
          'Natiivimoottori käyttää yhä edellistä OpenVPN-istuntoa eikä luo toista.',
      'openvpn_stop_timeout':
          'OpenVPN Core ei vahvistanut, että sen natiivi-istunto pysähtyi ja tuhoutui määräajassa.',
      'openvpn_profile_unavailable':
          'Tälle yhteydelle ei voida lukea vahvistettua OpenVPN-profiilia.',
      'openvpn_native_failed':
          'Sovellusvirhe keskeytti OpenVPN:n. Yritä yhdistää uudelleen. Jos ongelma jatkuu, suorita diagnostiikka.',
      'openvpn_key_generation_failed':
          'Android Keystore ei voinut luoda tai lukea yksityistä P-256 -avainta, jota ei voi viedä.',
      'openvpn_csr_generation_failed':
          'Android Keystore -avain ei voinut allekirjoittaa OpenVPN-varmennepyyntöä.',
      'openvpn_identity_store_failed':
          'OpenVPN-varmennetta tai -profiilia ei voitu tallentaa salattuun tallennustilaan.',
      'openvpn_identity_clear_failed':
          'Android ei voinut poistaa kokonaan tämän tilin paikallista OpenVPN-identiteettiä.',
      'openvpn_identity_in_use':
          'Natiivi OpenVPN-istunto käyttää yhä tämän laitteen avainta tai varmennetta.',
      'openvpn_tls_verification_required':
          'Profiili ei vaadi nimenomaisesti palvelinvarmenteen vahvistusta.',
      'openvpn_cipher_invalid':
          'Palvelin antoi salausalgoritmin, joka ei kuulu sallittuihin.',
      'openvpn_profile_rejected':
          'Palvelimelta saatu profiili ei ole yhteensopiva. Luo laite uudelleen ja yritä sitten uudestaan.',
      'openvpn_identity_inconsistent':
          'Varmenne ei vastaa tämän laitteen suojattua identiteettiä. Paikallista profiilia ei korvattu.',
      'tls_handshake_failed':
          'Palvelin hylkäsi TLS-neuvottelun. Luo profiili uudelleen, jos ongelma jatkuu.',
      'tls_alert_unknown_ca':
          'Palvelin ei tunnista tämän laitteen varmenteen myöntäjää. OpenVPN-palvelin on tarkistettava.',
      'tls_alert_bad_certificate':
          'Palvelin hylkäsi tämän laitteen varmenteen. Luo laite uudelleen ennen uutta yritystä.',
      'tls_alert_unsupported_certificate':
          'Palvelin ei tue Androidin käyttämää suojattua varmennetyyppiä.',
      'tls_client_certificate_required':
          'Palvelin vaatii asiakasvarmenteen, mutta OpenVPN Core ei voinut esittää sitä.',
      'tls_alert_misc':
          'Palvelin lähetti TLS-hälytyksen, joka ei kuulu varmenne- eikä versioluokkaan.',
      'tls_signature_algorithm_rejected':
          'Palvelin hylkäsi Android Keystore -avaimen ECDSA P-256 -algoritmin.',
      'tls_handshake_rejected':
          'Palvelin keskeytti TLS-neuvottelun ennen yhdistämistä.',
      'tls_version_rejected':
          'Asiakas ja palvelin eivät löytäneet yhteistä TLS-versiota.',
      'tls_certificate_expired':
          'Yhteyden aikana esitetty varmenne on vanhentunut.',
      'tls_certificate_revoked':
          'Yhteyden aikana esitetty varmenne on peruutettu.',
      'transport_failed':
          'OpenVPN-palvelin ei vastaa nykyisessä verkossa. Yritä hetken kuluttua uudelleen.',
      'tun_configuration_rejected':
          'Android hylkäsi OpenVPN:n pyytämät verkkoasetukset.',
      'tun_setup_failed':
          'OpenVPN Core hylkäsi verkkosuunnitelman ennen Android-liitännän luomista.',
      'tun_interface_create_failed':
          'OpenVPN Core ei saanut TUN-liitäntää Android VpnService -palvelulta.',
      'tun_interface_disabled':
          'Android tai OpenVPN Core poisti TUN-liitännän käytöstä yhteyden aikana.',
      'tun_halted': 'OpenVPN Core sai pyynnön pysäyttää TUN-liitännän.',
      'tun_already_established':
          'OpenVPN pyysi toista liitäntää samassa yhteydessä. Tunneli pysäytettiin turvallisuussyistä.',
      'tun_addresses_missing':
          'Palvelin ei antanut käyttökelpoista tunnelin osoitetta.',
      'tun_routes_missing':
          'Palvelin ei antanut käyttökelpoisia tunnelin reittejä.',
      'tun_dns_missing': 'Palvelin ei antanut käyttökelpoista DNS-palvelinta.',
      'tun_permission_revoked': 'Android peruutti VPN-luvan yhteyden aikana.',
      'tun_establish_returned_null':
          'Android ei luonut liitäntää, yleensä koska toinen VPN on yhä aktiivinen.',
      'openvpn_service_start_failed':
          'Android ei voinut käynnistää OpenVPN-palvelua etualalla.',
      'openvpn_operation_timeout':
          'JNI-kutsu OpenVPN Coreen ylitti enimmäiskestonsa.',
      'openvpn_start_failed':
          'Android-palvelu on valmis, mutta OpenVPN Core ei hyväksynyt profiilin käynnistystä.',
      'openvpn_connection_failed': 'Aloita uusi yhteys sovelluksessa.',
      'openvpn_core_status_error':
          'Natiivi OpenVPN-silmukka päättyi virheeseen ilman tarkempaa lopputapahtumaa.',
      'openvpn_stopped_before_connected':
          'Natiivi OpenVPN-silmukka pysähtyi ennen CONNECTED-tilaa ilman selvää Core-virhettä.',
      'openvpn_auth_failed': 'OpenVPN-palvelin hylkäsi profiilin todennuksen.',
      'openvpn_client_setup_failed':
          'OpenVPN Core ei voinut alustaa asiakasta ennen verkkoyhteyttä.',
      'openvpn_client_halted':
          'OpenVPN Core sai asiakkaan lopullisen pysäytyspyynnön.',
      'openvpn_client_restart':
          'OpenVPN Core pyysi kuljetusistuntonsa uudelleenkäynnistystä.',
      'openvpn_inactive_timeout':
          'OpenVPN Core sulki istunnon toimettomuusajan jälkeen.',
      'openvpn_session_expired':
          'Palvelin ilmoitti, että OpenVPN-istunto on vanhentunut.',
      'openvpn_credentials_required':
          'Palvelin tai välityspalvelin pyytää interaktiivisia kirjautumistietoja, jotka eivät kuulu tähän varmenneprofiiliin.',
      'openvpn_proxy_failed':
          'OpenVPN Core ilmoitti määritetyn välityspalvelimen tai releen virheestä.',
      'openvpn_compression_failed':
          'OpenVPN Core hylkäsi profiilin tai palvelimen ilmoittaman pakkaustilan.',
      'openvpn_ntlm_crypto_unavailable':
          'Profiili pyytää NTLM-salausta, joka ei ole käytettävissä tässä versiossa.',
      'openvpn_feature_unsupported':
          'Profiili tai palvelin vaatii ominaisuuden, jota tästä Android-asiakkaasta puuttuu.',
      'network_unavailable':
          'Käyttökelpoista fyysistä verkkoa ei ole käytettävissä.',
      'network_lost': 'Tunneli pysäytettiin verkkoyhteyden katkettua.',
      'certificate_validation_failed':
          'OpenVPN-palvelimen identiteettiä ei voitu vahvistaa.',
      'openvpn_certificate_expired':
          'OpenVPN-varmenne on vanhentunut. Aloita uusi yhteys sovelluksessa, niin varmenne uusitaan.',
      'tunnel_active_for_another_account':
          'Toisen tilin tunnelin on pysähdyttävä ennen tätä yhteyttä.',
      'tunnel_already_active':
          'Android ilmoittaa, että edellinen VPN-istunto käyttää yhä verkkoliitäntää.',
      'tunnel_stop_timeout':
          '$protocol-moottori ei vahvistanut VPN-verkkoliitännän vapautumista määräajassa.',
      'tunnel_stop_failed':
          'Edellinen tunneli on pysäytettävä kokonaan ennen uuden yhteyden muodostamista.',
      'tunnel_disconnected':
          'Natiivimoottori ilmoitti, että tunneli päättyi odottamatta käynnistyksen jälkeen.',
      'native_bridge_unavailable':
          'Sovellus ei pääse Android VPN -palveluun. Sulje sovellus, avaa se uudelleen ja yritä uudelleen.',
      'native_operation_failed':
          'Sovellusvirhe keskeytti VPN-toiminnon. Yritä uudelleen. Jos ongelma jatkuu, suorita diagnostiikka.',
      'invalid_arguments':
          'Tämän VPN-toiminnon tarvitsemat tiedot ovat puutteelliset. Yritä uudelleen. Jos ongelma jatkuu, suorita diagnostiikka.',
      'invalid_account_id':
          'Natiivitoiminto ei liity kelvolliseen tilitunnisteeseen.',
      'invalid_device_id':
          'Natiivimoottorille lähetetty laitetunniste puuttuu tai on virheellinen.',
      'storage_key_not_allowed':
          'Android-silta esti avaimen, joka ei kuulu sallittuun tallennusluetteloon.',
      'secure_storage_read_failed':
          'Android Keystore ei voinut purkaa tämän tilin paikallisten tietojen salausta.',
      'secure_storage_write_failed':
          'Android Keystore ei voinut salata tai tallentaa paikallisia tietoja.',
      'key_generation_failed':
          'Android ei voinut luoda tai lukea WireGuard-avainta suojatusta tallennustilasta.',
      'csr_generation_failed':
          'Android Keystore ei voinut luoda tai allekirjoittaa OpenVPN P-256 -varmennepyyntöä.',
      'openvpn_renewal_rate_limited': 'Odota hetki ennen uutta yritystä.',
      'stealth_entries_unavailable':
          'Stealth edellyttää aktiivista WireGuard-profiilia. Yritä uudelleen, kun FuzeVPN on tavoitettavissa, tai valitse toinen protokolla.',
      'stealth_engine_unavailable':
          'Stealthia ei voi käynnistää tällä laitteella. Valitse Automaattinen tai WireGuard.',
      'stealth_handshake_timeout':
          'Tunneli ei vastannut Stealthin kautta. Yritä myöhemmin uudelleen tai valitse toinen sijainti.',
      'cached_profile_unavailable':
          'FuzeVPN:ää ei tavoiteta, eikä mikään tallennettu yhteys vastaa tätä sijaintia. Yritä myöhemmin uudelleen.',
      'start_requires_app':
          'VPN ei voi käynnistyä asetuksista. Aloita yhteys FuzeVPN:stä.',
      'other':
          'Dokumentoimaton natiivihaara epäonnistui. Lähetä alla näkyvä diagnostiikkakoodi tukeen.',
    });
    return '$_temp0';
  }

  @override
  String get notice_permissionRequestInProgress_title =>
      'Lupapyyntö on jo auki';

  @override
  String get notice_permissionRequestInProgress_message =>
      'Androidin VPN-lupapyyntö on jo näkyvissä. Vastaa siihen, ennen kuin yrität uudelleen.';

  @override
  String get notice_permissionRequestInterrupted_title =>
      'VPN-lupapyyntö keskeytyi';

  @override
  String get notice_permissionRequestInterrupted_message =>
      'VPN-lupanäyttö suljettiin, ennen kuin sovellus sai vastauksen.';

  @override
  String get notice_openvpnProofMissing_title =>
      'OpenVPN-yhteyttä ei vahvistettu';

  @override
  String get notice_openvpnProofMissing_message =>
      'OpenVPN-yhteyttä ei voitu vahvistaa. Se pysäytettiin turvallisuussyistä. Yritä uudelleen.';

  @override
  String get openvpnCleanup_title => 'OpenVPN-profiili peruutettu';

  @override
  String get openvpnCleanup_working =>
      'OpenVPN pysäytetään ja peruutettu profiili poistetaan…';

  @override
  String get openvpnCleanup_stopFailed =>
      'OpenVPN:n pysäytystä ei ole vahvistettu. Yritä uudelleen ennen uuden profiilin luomista.';

  @override
  String get openvpnCleanup_cleanupFailed =>
      'Peruutettua OpenVPN-profiilia ei voitu poistaa kokonaan. Yritä puhdistusta uudelleen.';

  @override
  String get openvpnCleanup_complete =>
      'Peruutettu OpenVPN-profiili on poistettu. Luo uusi napauttamalla Yhdistä.';

  @override
  String get network_title => 'Verkkoasetukset';

  @override
  String get network_ipv4Fallback =>
      'IPv6 ei ole tilapäisesti käytettävissä. Valmistelu jatkuu IPv4:llä.';

  @override
  String get network_rejectedTitle => 'Verkkoasetukset hylättiin';

  @override
  String get network_rejectedMessage =>
      'Tunnelin asetukset ovat puutteelliset tai eivät vastaa valtuutettuja osoitteita. Yritä uudelleen sovelluksesta.';

  @override
  String get network_unreadableTitle => 'Paikallisia asetuksia ei voi lukea';

  @override
  String get network_unreadableMessage =>
      'Tallennettuja OpenVPN-verkkoasetuksia ei voi käyttää. Yhdistä uudelleen sovelluksesta, niin asetukset päivittyvät.';

  @override
  String get network_ipv4 => 'IPv4';

  @override
  String get network_dualStack => 'IPv4 + IPv6';

  @override
  String get protection_title => 'Verkkosuojaus';

  @override
  String get protection_subtitle =>
      'Estä suora pääsy internetiin, jos VPN-yhteys katkeaa.';

  @override
  String get protection_active => 'Järjestelmäsuojaus käytössä';

  @override
  String get protection_alwaysOnOnly =>
      'Aina päällä oleva VPN on käytössä. Ota käyttöön VPN:n ulkopuolisten yhteyksien esto.';

  @override
  String get protection_inactive => 'Järjestelmäsuojaus ei ole käytössä';

  @override
  String get protection_unknown => 'Tarkista järjestelmäsuojaus';

  @override
  String get protection_openSettings => 'Avaa Android-asetukset';

  @override
  String get protection_dialogTitle => 'Määritä verkkosuojaus';

  @override
  String get protection_dialogMessage =>
      'Android hallitsee aina päällä olevaa VPN:ää ja VPN:n ulkopuolisten yhteyksien estoa. Tarkista, että FuzeVPN on valittuna, ja ota esto käyttöön järjestelmäasetuksissa.';

  @override
  String get protection_dialogOpen => 'Avaa asetukset';

  @override
  String get session_systemProtectionNote =>
      'Jos Android estää yhä liikenteen VPN:n ulkopuolella, avaa järjestelmäasetukset tarkistaaksesi tai muuttaaksesi tätä suojausta.';

  @override
  String get diagnostics_title => 'Diagnostiikka';

  @override
  String get diagnostics_settingsTitle => 'Sovelluksen diagnostiikka';

  @override
  String get diagnostics_automaticTitle => 'Lähetä tärkeät virheet';

  @override
  String get diagnostics_automaticDescription =>
      'Lähetä pieni tekninen raportti, kun tapahtuu tärkeä virhe.';

  @override
  String get diagnostics_privacy =>
      'Lähetetyt raportit liitetään kirjautuneeseen tiliin ja säilytetään 30 päivää. Ne eivät sisällä selaushistoriaa, salasanoja tai VPN-avaimia.';

  @override
  String get diagnostics_manualOpen => 'Suorita diagnostiikka';

  @override
  String get diagnostics_localDescription =>
      'Luo raportti sovelluksen ja VPN:n tilasta. Yhteytesi pysyy ennallaan.';

  @override
  String get diagnostics_sendReport => 'Lähetä raportti';

  @override
  String get diagnostics_sendHint =>
      'Jätä tämä ruutu valitsematta, jos haluat pitää raportin tällä laitteella.';

  @override
  String get diagnostics_signedOut =>
      'Kirjaudu sisään tilillesi, jotta voit lähettää raportin.';

  @override
  String get diagnostics_localLifetime =>
      'Tallenna tämä raportti tälle laitteelle, jotta se säilyy sovelluksen sulkemisen jälkeen.';

  @override
  String get diagnostics_run => 'Suorita diagnostiikka';

  @override
  String get diagnostics_rerun => 'Suorita diagnostiikka uudelleen';

  @override
  String get diagnostics_running => 'Tarkistetaan…';

  @override
  String get diagnostics_sending => 'Lähetetään raporttia…';

  @override
  String get diagnostics_prepared => 'Raportti on valmis tällä laitteella';

  @override
  String get diagnostics_queued => 'Raportti odottaa lähetystä';

  @override
  String get diagnostics_sent => 'Raportti vastaanotettu';

  @override
  String get diagnostics_failed =>
      'Lähetys epäonnistui. Paikallinen raporttisi on yhä käytettävissä.';

  @override
  String get diagnostics_preparationFailed =>
      'Diagnostiikkaraporttia ei voitu valmistella. Yritä uudelleen.';

  @override
  String get diagnostics_authenticationRequired =>
      'Kirjaudu sisään uudelleen, jotta voit lähettää raportin.';

  @override
  String get diagnostics_retry => 'Yritä lähetystä uudelleen';

  @override
  String get diagnostics_export => 'Tallenna raportti';

  @override
  String get diagnostics_exportFailed =>
      'Tallennus epäonnistui. Yritä uudelleen paikallisesta raportista.';

  @override
  String get diagnostics_preferenceFailed =>
      'Tätä asetusta ei voitu tallentaa. Yritä uudelleen.';

  @override
  String diagnostics_receipt(Object id) {
    return 'Viite: $id';
  }

  @override
  String diagnostics_received(Object date) {
    return 'Vastaanotettu $date';
  }

  @override
  String diagnostics_expires(Object date) {
    return 'Säilytetään $date asti';
  }

  @override
  String get diagnostics_duplicate => 'Tämä raportti oli jo vastaanotettu.';

  @override
  String get diagnostics_preview => 'Raportin esikatselu';

  @override
  String diagnostics_eventCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count liitettyä teknistä tapahtumaa',
      one: '1 liitetty tekninen tapahtuma',
      zero: 'Ei liitettyjä teknisiä tapahtumia',
    );
    return '$_temp0';
  }

  @override
  String get diagnostics_technical => 'Tekniset tiedot';

  @override
  String get diagnostics_empty =>
      'Diagnostiikkaraporttia ei ole vielä valmisteltu.';

  @override
  String diagnostics_checkName(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'tunnel_connection': 'Tunnelin tila',
      'handshake': 'Yhteyden vahvistus',
      'certificate': 'VPN-varmenne',
      'kill_switch': 'Android-suojaus',
      'connectivity': 'Verkkoyhteys',
      'api_reachability': 'Palveluun pääsy',
      'secure_storage': 'Suojattu tallennus',
      'other': 'Paikallinen tarkistus',
    });
    return '$_temp0';
  }

  @override
  String diagnostics_checkResult(String result) {
    String _temp0 = intl.Intl.selectLogic(result, {
      'passed': 'Tarkistettu',
      'failed': 'Vaatii huomiota',
      'skipped': 'Ei testattu – aktiivista testausta ei tehty',
      'unknown': 'Tieto ei ole saatavilla',
      'other': 'Tieto ei ole saatavilla',
    });
    return '$_temp0';
  }

  @override
  String get auth_welcome => 'Tervetuloa FuzeVPN-palveluun';

  @override
  String get connection_changeLocation => 'Vaihda sijainti';

  @override
  String get connection_details => 'Yhteyden tiedot';

  @override
  String get locations_searchLabel => 'Hae kaupunkia tai maata';

  @override
  String get locations_clearSearch => 'Tyhjennä haku';

  @override
  String get locations_filterAll => 'Kaikki';

  @override
  String get locations_filterFavorites => 'Suosikit';

  @override
  String get locations_filterP2p => 'P2P';

  @override
  String get locations_p2pBadge => 'P2P sallittu';

  @override
  String get locations_noP2p => 'P2P-sijainteja ei vielä ole';

  @override
  String get locations_noP2pHint =>
      'P2P ei ole tällä hetkellä sallittu millään palvelimella.';

  @override
  String locations_results(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sijaintia',
      one: '$count sijainti',
    );
    return '$_temp0';
  }

  @override
  String get locations_noResults => 'Sijainteja ei löytynyt';

  @override
  String get locations_noResultsHint => 'Kokeile toista kaupunkia tai maata.';

  @override
  String get locations_noFavorites => 'Suosikkisi käden ulottuvilla';

  @override
  String get locations_noFavoritesHint =>
      'Napauta sijainnin vieressä olevaa tähteä tallentaaksesi sen tähän.';

  @override
  String get locations_showAll => 'Näytä kaikki sijainnit';

  @override
  String locations_addFavorite(String name) {
    return 'Lisää $name suosikkeihin';
  }

  @override
  String locations_removeFavorite(String name) {
    return 'Poista $name suosikeista';
  }

  @override
  String get locations_favoriteSaveFailed =>
      'Suosikkia ei voitu tallentaa. Yritä uudelleen.';

  @override
  String get locations_emptyTitle => 'Sijainteja ei ole saatavilla';

  @override
  String get locations_emptyHint => 'Päivitä luettelo ja yritä uudelleen.';

  @override
  String get devices_manage => 'Hallitse laitteitani';

  @override
  String get settings_personalization => 'Mukauta omaksesi';

  @override
  String get settings_safety => 'Suojaus';

  @override
  String get settings_help => 'Tarvitsetko apua?';

  @override
  String get settings_about => 'Tietoja FuzeVPN:stä';

  @override
  String get diagnostics_heading => 'Yhteysongelman selvittäminen';

  @override
  String devices_profileStatus(String status) {
    String _temp0 = intl.Intl.selectLogic(status, {
      'active': 'Käytettävissä',
      'pending': 'Valmistellaan',
      'revoked': 'Poistettu',
      'expired': 'Vanhentunut',
      'other': 'Tila ei ole saatavilla',
    });
    return '$_temp0';
  }

  @override
  String get notice_preferenceSave_title => 'Asetusta ei tallennettu';

  @override
  String get notice_preferenceSave_message =>
      'Valintasi on käytössä toistaiseksi, mutta sitä ei voitu tallentaa. Yritä uudelleen, jotta se säilyy sovelluksen sulkemisen jälkeen.';

  @override
  String get connection_androidDisconnectHint =>
      'Jos Android pitää VPN-yhteyden aktiivisena, poista avautuvissa asetuksissa käytöstä ”Aina käytössä oleva VPN”.';

  @override
  String get protection_learnMore => 'Lue lisää Android-suojauksesta';

  @override
  String get protection_guideWhy =>
      'Tämä suojaus estää sovelluksia käyttämästä internetiä suoraan, jos VPN-yhteys katkeaa. Se määritetään Androidissa.';

  @override
  String get protection_guideAlwaysOnTitle => 'Aina käytössä oleva VPN';

  @override
  String get protection_guideAlwaysOn =>
      'Android pitää VPN-palvelun käynnissä ja voi käynnistää sen automaattisesti puhelimen uudelleenkäynnistyksen jälkeen.';

  @override
  String get protection_guideBlockTitle =>
      'Estä yhteydet, jotka eivät käytä VPN:ää';

  @override
  String get protection_guideBlock =>
      'Tämä asetus estää liikennettä ohittamasta VPN-yhteyttä, myös yhteyden katkeamisen aikana.';

  @override
  String get protection_guideWarning =>
      'Kun tämä esto on käytössä, internetyhteys on pois käytöstä, kunnes VPN-yhteys on muodostettu.';

  @override
  String get protection_guideStepsTitle => 'Ota suojaus käyttöön';

  @override
  String get protection_guideStep1 =>
      'Avaa alla olevalla painikkeella Androidin VPN-asetukset.';

  @override
  String get protection_guideStep2 =>
      'Avaa asetukset FuzeVPN-kohdan vieressä olevasta rataskuvakkeesta.';

  @override
  String get protection_guideStep3 =>
      'Ota käyttöön ”Aina käytössä oleva VPN” ja sen jälkeen ”Estä yhteydet, jotka eivät käytä VPN:ää”, jos nämä vaihtoehdot ovat saatavilla.';

  @override
  String get protection_guideManufacturers =>
      'Nimet vaihtelevat puhelimen mukaan. Tarvittaessa hae asetuksista VPN, usein kohdasta Verkko ja internet.';

  @override
  String get protection_guideDisableTitle => 'Poista tämä suojaus käytöstä';

  @override
  String get protection_guideDisable =>
      'Poista samoissa asetuksissa käytöstä ”Estä yhteydet, jotka eivät käytä VPN:ää”, jotta internet toimii ilman VPN-yhteyttä. Poista myös käytöstä ”Aina käytössä oleva VPN”, jos et enää halua, että Android käynnistää sen uudelleen.';

  @override
  String get protection_guideManual =>
      'Määrität nämä asetukset itse Androidissa. FuzeVPN ei muuta niitä puolestasi.';

  @override
  String get adBlocker_title => 'Mainosten esto';

  @override
  String get adBlocker_description =>
      'Estää tunnetut mainokset ja seurannan VPN-yhteyksissäsi.';

  @override
  String get adBlocker_unavailable =>
      'Tilapäisesti poissa käytöstä. Valintasi säilyy.';

  @override
  String get adBlocker_loadFailed =>
      'Tätä asetusta ei voitu ladata. Yritä uudelleen.';

  @override
  String get adBlocker_saveFailed =>
      'Tätä valintaa ei voitu tallentaa. Yritä uudelleen.';

  @override
  String get smartDns_title => 'SmartDNS';

  @override
  String get smartDns_description =>
      'Katso suoratoistopalveluitasi kotiverkostasi televisiolla tai konsolilla, jossa VPN:ää ei voi käyttää.';

  @override
  String get smartDns_authorized => 'Valtuutettu osoite';

  @override
  String get smartDns_noIp => 'Yhtään osoitetta ei ole vielä valtuutettu.';

  @override
  String get smartDns_current => 'Tämän verkon osoite';

  @override
  String get smartDns_matches => 'Tämä verkko on valtuutettu.';

  @override
  String get smartDns_allow => 'Valtuuta tämä osoite';

  @override
  String get smartDns_replace => 'Korvaa tällä osoitteella';

  @override
  String get smartDns_homeHint =>
      'Tee tämä kotisi Wi-Fi-verkossa. Mobiilidatalla osoite olisi operaattorisi eikä kotisi.';

  @override
  String get smartDns_removeConfirm =>
      'Poistetaanko valtuutettu osoite? SmartDNS lakkaa toimimasta kotisi laitteissa.';

  @override
  String get smartDns_vpnOn =>
      'Katkaise VPN-yhteys, jotta näet verkkosi osoitteen ja voit valtuuttaa sen.';

  @override
  String get smartDns_ipv4Required =>
      'SmartDNS tarvitsee IPv4-osoitteen, eikä tämä verkko tarjoa sellaista.';

  @override
  String get smartDns_notPublic =>
      'Tällä verkolla ei ole omaa julkista osoitetta, joten sitä ei voi valtuuttaa.';

  @override
  String get smartDns_taken =>
      'Toinen tili on jo valtuuttanut tämän osoitteen.';

  @override
  String get smartDns_changeLimited =>
      'Olet saavuttanut osoitteenvaihtojen enimmäismäärän. Yritä myöhemmin uudelleen.';

  @override
  String get smartDns_setup =>
      'Kun osoitteesi on valtuutettu, anna nämä DNS-osoitteet televisiosi, konsolisi tai reitittimesi verkkoasetuksiin.';

  @override
  String get smartDns_fallback =>
      'Valittu palvelin ei ole käytettävissä. Toinen palvelin vastaa toistaiseksi.';

  @override
  String get smartDns_nodeUnavailable =>
      'Tämä palvelin ei enää tarjoa SmartDNS:ää. Valitse toinen.';

  @override
  String get smartDns_services => 'Tuetut palvelut';

  @override
  String get locations_changeTitle => 'Vaihdetaanko sijaintia?';

  @override
  String locations_changeActive(String name) {
    return 'VPN-yhteys katkaistaan, minkä jälkeen yritetään yhdistää uuteen sijaintiin: $name.';
  }

  @override
  String locations_changeIdle(String name) {
    return 'VPN yrittää yhdistää sijaintiin: $name.';
  }

  @override
  String get locations_confirmChange => 'Vaihda ja yhdistä';

  @override
  String get locations_changeBusy =>
      'Sijaintia vaihdetaan parhaillaan. Odota, ennen kuin valitset toisen sijainnin.';

  @override
  String get locations_automaticSelection => 'Automaattinen valinta';

  @override
  String get locations_cities => 'Kaupungit';

  @override
  String get locations_servers => 'Palvelimet';

  @override
  String locations_viewCities(String name) {
    return 'Näytä kaupungit: $name';
  }

  @override
  String locations_viewServers(String name) {
    return 'Näytä palvelimet: $name';
  }

  @override
  String locations_countryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count maata',
      one: '$count maa',
    );
    return '$_temp0';
  }

  @override
  String locations_cityCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count kaupunkia',
      one: '$count kaupunki',
    );
    return '$_temp0';
  }

  @override
  String locations_serverCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count palvelinta',
      one: '$count palvelin',
    );
    return '$_temp0';
  }

  @override
  String get locations_allCountries => 'Kaikki maat';

  @override
  String get locations_backToCountries => 'Takaisin maihin';

  @override
  String locations_backToCities(String name) {
    return 'Takaisin kaupunkeihin: $name';
  }

  @override
  String locations_chooseCountry(String name) {
    return 'Valitse $name';
  }

  @override
  String locations_chooseCity(String name) {
    return 'Valitse $name';
  }

  @override
  String get locations_noCompatibleServer =>
      'Yhteensopivaa palvelinta ei ole saatavilla.';

  @override
  String get externalLink_failed =>
      'Linkkiä ei voi avata. Voit kopioida linkin ja avata sen selaimessa.';

  @override
  String get externalLink_elsewhere =>
      'Avaa tämä linkki puhelimella tai tietokoneella.';

  @override
  String get externalLink_copy => 'Kopioi linkki';

  @override
  String get externalLink_copied => 'Linkki kopioitu';

  @override
  String get externalLink_copyFailed =>
      'Linkkiä ei voitu kopioida. Valitse alla oleva osoite.';

  @override
  String get externalLink_scan =>
      'Tai skannaa tämä koodi puhelimella avataksesi linkin.';

  @override
  String get settings_deleteAccount => 'Poista tilini';

  @override
  String get settings_deleteAccountDetail => 'Katso tilin poistopyynnön ohjeet';

  @override
  String get billing_title => 'Fuze Premium';

  @override
  String get billing_subtitle => 'Valitse VPN-tilauksesi.';

  @override
  String get billing_subscribe => 'Tilaa';

  @override
  String get billing_choosePlan => 'Valitse tilausvaihtoehto jatkaaksesi.';

  @override
  String get billing_monthly => 'Kuukausittain';

  @override
  String get billing_yearly => 'Vuosittain';

  @override
  String get billing_continue => 'Jatka Google Playn kautta';

  @override
  String get billing_restore => 'Palauta ostokset';

  @override
  String get billing_manage => 'Hallitse tilausta';

  @override
  String get billing_deleteAccountWarning =>
      'Jos sinulla on Google Play -tilaus, FuzeVPN-tilin poistaminen ei peruuta sen uusiutumista. Hallitse uusiutumista tai peruuta se erikseen Google Playssa.';

  @override
  String get billing_deleteAccountContinue => 'Jatka tilin poistopyyntöön';

  @override
  String get account_deletionConfirm =>
      'Haluatko pyytää tilisi ja siihen liittyvien tietojen pysyvää poistamista? Sinut kirjataan ulos, kun pyyntösi on hyväksytty.';

  @override
  String get account_deletionFailed =>
      'Tilisi poistamista ei ole vahvistettu. Yritä myöhemmin uudelleen.';

  @override
  String get account_deletionAccepted => 'Pyyntösi poistaa tili on hyväksytty.';

  @override
  String get account_deletionProbablyProcessed =>
      'Pyyntösi poistaa tili on luultavasti jo käsitelty. Sinut on kirjattu ulos tällä laitteella.';

  @override
  String get billing_externalDeletionWarning =>
      'Tilin poistaminen ei päätä tilausta. Peruuta tilauksen uusiutuminen erikseen palveluntarjoajasi kautta.';

  @override
  String get billing_refresh => 'Päivitä käyttöoikeus';

  @override
  String get billing_loadingPlans => 'Ladataan tilausvaihtoehtoja…';

  @override
  String get billing_unavailable =>
      'Tilausvaihtoehtoja ei ole saatavilla juuri nyt. Yritä myöhemmin uudelleen.';

  @override
  String get billing_comingSoon => 'Tilaukset tulevat pian saataville.';

  @override
  String get billing_priceDisclosure =>
      'Hinnan ilmoittaa Google Play. Lopullinen summa ja sovellettavat verot esitetään, ennen kuin vahvistat ostoksen.';

  @override
  String get billing_renewalMonthly =>
      'Uusiutuu automaattisesti joka kuukausi, ellei sitä peruuteta. Voit peruuttaa milloin tahansa Google Play -tilauksissa.';

  @override
  String get billing_renewalYearly =>
      'Uusiutuu automaattisesti joka vuosi, ellei sitä peruuteta. Voit peruuttaa milloin tahansa Google Play -tilauksissa.';

  @override
  String get billing_iosRenewalMonthly =>
      'Uusiutuu automaattisesti joka kuukausi, ellei sitä peruuteta vähintään 24 tuntia ennen nykyisen jakson päättymistä. Voit peruuttaa milloin tahansa App Store -tilauksissa.';

  @override
  String get billing_iosRenewalYearly =>
      'Uusiutuu automaattisesti joka vuosi, ellei sitä peruuteta vähintään 24 tuntia ennen nykyisen jakson päättymistä. Voit peruuttaa milloin tahansa App Store -tilauksissa.';

  @override
  String get billing_active => 'Premium-käyttöoikeutesi on aktiivinen';

  @override
  String billing_accessUntil(String date) {
    return 'Käyttöoikeus on voimassa $date asti.';
  }

  @override
  String get billing_webManaged =>
      'Tilaustasi hallitaan FuzeVPN-verkkosivustolla.';

  @override
  String get billing_playManaged => 'Tilaustasi hallitaan Google Playssa.';

  @override
  String get billing_playOnHold =>
      'Google Play -tilauksesi on keskeytetty tai odottaa maksua. Korjaa asia Google Playssa avaamalla ”Hallitse tilausta”.';

  @override
  String get billing_playReceiptUnlinked =>
      'Tällä Google Play -tilillä on jo Fuze Premium -tilaus, joka ei ole aktiivinen tällä FuzeVPN-tilillä. Tarkista se Google Playssa avaamalla ”Hallitse tilausta”.';

  @override
  String get billing_inactive => 'Ei aktiivista tilausta.';

  @override
  String get billing_checkingAccess => 'Tarkistetaan käyttöoikeuttasi…';

  @override
  String get billing_restoring => 'Palautetaan ostoksia…';

  @override
  String get billing_pending =>
      'Maksu on vielä kesken. Käyttöoikeutesi aktivoituu, kun maksu on vahvistettu.';

  @override
  String get billing_cancelled =>
      'Osto peruutettiin. Uutta tilausta ei aktivoitu.';

  @override
  String get billing_verifying => 'Vahvistetaan ostosta…';

  @override
  String get billing_success =>
      'Tilaus aktivoitu. Premium-käyttöoikeutesi on valmis.';

  @override
  String get billing_restored => 'Ostokset on palautettu.';

  @override
  String get billing_restoreEmpty =>
      'Tälle Google Play -tilille ei ole palautettavia ostoksia.';

  @override
  String get billing_catalogError =>
      'Tilausvaihtoehtojen lataaminen ei onnistunut. Yritä uudelleen.';

  @override
  String get billing_purchaseError =>
      'Oston aloittaminen ei onnistunut. Yritä uudelleen.';

  @override
  String get billing_verificationError =>
      'Oston vahvistaminen ei ole tilapäisesti käytettävissä. Yritä uudelleen palauttamalla ostokset.';

  @override
  String get billing_testPurchaseRejected =>
      'FuzeVPN ei hyväksy tätä testiostoa, eikä se anna Premium-käyttöoikeutta.';

  @override
  String get billing_restoreError =>
      'Ostosten palauttaminen ei onnistunut. Yritä uudelleen.';

  @override
  String get billing_managementError =>
      'Tilauksen hallinnan avaaminen ei onnistunut. Yritä uudelleen.';

  @override
  String get billing_storeUnavailable =>
      'Google Play ei ole käytettävissä tällä laitteella.';

  @override
  String get billing_otherStore =>
      'Tällä laitteella ei voi ostaa tilausta. Tilaa FuzeVPN-sovelluksessa Android-puhelimella ja kirjaudu sitten tähän samalla tilillä.';

  @override
  String get welcome_title => 'VPN-palvelusi, yksinkertaisesti.';

  @override
  String get welcome_description =>
      'Suojaa yhteytesi. Pidä yksityisyytesi hallinnassa.';

  @override
  String get welcome_start => 'Aloita';

  @override
  String get welcome_alreadyPurchased => 'Oletko jo ostanut?';

  @override
  String get welcome_noAccountRequired => 'Aloittaminen ei vaadi tiliä.';

  @override
  String get guest_accountTitle => 'Tiliä ei ole yhdistetty';

  @override
  String get guest_accountDescription =>
      'Palauta ostokset samalla Google Play -tilillä, jotta voit käyttää tilaustasi toisella laitteella.';

  @override
  String get guest_existingSubscriberSignIn =>
      'Oletko jo tilaaja? Kirjaudu sisään';

  @override
  String get guest_claimTitle => 'Ota FuzeVPN mukaasi';

  @override
  String get guest_claimDescription =>
      'Luo tili, jotta voit käyttää tilaustasi muilla laitteillasi. Tämä vaihe on valinnainen.';

  @override
  String get guest_skip => 'Ehkä myöhemmin';

  @override
  String get guest_activationTitle => 'Fuze Premium on aktiivinen';

  @override
  String get guest_activationDescription =>
      'Tilauksesi on valmis. Voit käyttää VPN-yhteyttä ja luoda tilin milloin haluat.';

  @override
  String get guest_useVpn => 'Käytä VPN-yhteyttä';

  @override
  String get guest_loginRequired =>
      'Tämä osto on jo yhdistetty FuzeVPN-tiliin. Kirjaudu sisään siihen tiliin, jotta pääset tilauksesi käyttöön.';

  @override
  String get guest_signOutWarning =>
      'Voit saada tilauksesi takaisin palauttamalla ostokset samalla Google Play -tilillä.';

  @override
  String get guest_profileUnavailable =>
      'Tilisi on jo yhdistetty. Kirjaudu sisään, jos haluat nähdä ja hallita tietojasi.';

  @override
  String get billing_acceptance =>
      'Jatkamalla hyväksyt käyttöehdot ja tietosuojakäytännön.';

  @override
  String get guest_verifyEmailReminder =>
      'Vahvista sähköpostiosoitteesi tilisi suojaamiseksi. Voit jatkaa VPN-yhteyden käyttöä.';

  @override
  String get guest_serviceUnavailable =>
      'Palvelu ei ole tilapäisesti käytettävissä. Yritä kohta uudelleen.';

  @override
  String get guest_networkOffline =>
      'Ei internetyhteyttä. Tarkista Wi-Fi tai mobiilidata ja yritä uudelleen.';

  @override
  String get guest_apiUnreachable =>
      'FuzeVPN ei vastaa tästä verkosta. Yritä myöhemmin uudelleen tai käytä toista verkkoa.';

  @override
  String get guest_restoreError =>
      'Ostoksia ei voitu palauttaa. Yritä uudelleen sillä Google Play -tilillä, jolla ostos tehtiin.';

  @override
  String get guest_claimSuccess =>
      'Tilisi on luotu. Tilauksesi ja VPN-käyttöoikeutesi säilyvät.';

  @override
  String get guest_claimRecovered =>
      'Aiemmin luomasi tili palautettiin. Juuri antamaasi sähköpostiosoitetta ja salasanaa ei otettu käyttöön.';

  @override
  String get guest_emailExists =>
      'Tämä sähköpostiosoite on jo käytössä. Valitse toinen osoite tai kirjaudu sisään olemassa olevalle tilillesi. Ostoksesi on edelleen saatavilla Google Playn kautta.';

  @override
  String get guest_claimError =>
      'Tiliä ei voitu luoda. Voit jatkaa VPN-yhteyden käyttöä ja yrittää myöhemmin uudelleen.';

  @override
  String get guest_secureStorageError =>
      'Istuntoa ei voitu suojata tällä laitteella. Yritä uudelleen.';

  @override
  String get guest_premiumRequired =>
      'Valitse tilaus, jotta voit aktivoida VPN-yhteyden.';

  @override
  String get welcome_viewPlans => 'Näytä tilausvaihtoehdot';

  @override
  String get google_continue => 'Jatka Googlella';

  @override
  String get google_or => 'tai';

  @override
  String get google_title => 'FuzeVPN-tilisi';

  @override
  String get google_settingUp => 'Viimeistele tilin luominen';

  @override
  String get google_country => 'Asuinmaa';

  @override
  String get google_profileDescription =>
      'Valitse asuinmaasi ja tutustu kahteen asiakirjaan, jotta voit luoda FuzeVPN-tilin.';

  @override
  String get google_claimDescription =>
      'Yhdistä vierastilisi Googleen. Tilauksesi ja laitteesi pysyvät liitettyinä tähän tiliin.';

  @override
  String get google_linkTitle => 'Yhdistä Google FuzeVPN-tiliin';

  @override
  String get google_linkDescription =>
      'Vahvista pääsy olemassa olevaan FuzeVPN-tiliisi. Tässä vaiheessa ei kysytä Google-salasanaasi.';

  @override
  String get google_password => 'FuzeVPN-salasana';

  @override
  String get google_linkAccount => 'Vahvista yhdistäminen';

  @override
  String get google_requestEmail => 'Lähetä vahvistussähköposti';

  @override
  String get google_emailInstructions =>
      'Avaa FuzeVPN-sähköposti ja anna vahvistuskoodi.';

  @override
  String get google_emailCode => 'Sähköpostin vahvistuskoodi';

  @override
  String get google_confirmEmail => 'Vahvista koodi';

  @override
  String get google_restart => 'Valitse toinen Google-tili';

  @override
  String get google_resume => 'Tarkista tämä yritys';

  @override
  String get google_unavailable =>
      'Google-kirjautuminen ei ole käytettävissä. Voit käyttää sähköpostiosoitetta ja salasanaa.';

  @override
  String get google_expired =>
      'Tämä yritys on vanhentunut. Peruuta se ja aloita uudelleen.';

  @override
  String get google_conflict =>
      'Tämä Google-tili on jo yhdistetty muualle. Nykyinen tilisi ja tilauksesi säilyvät.';

  @override
  String get google_error =>
      'Google-kirjautuminen epäonnistui. Yritä uudelleen. Nykyinen käyttöoikeutesi säilyy.';

  @override
  String get google_uncertain =>
      'Tulosta ei voitu vahvistaa. Tarkista tämä yritys tai peruuta se ennen uuden aloittamista.';

  @override
  String get google_cancelFailed =>
      'Peruutusta ei voitu vahvistaa. Yritä peruuttaa uudelleen ennen kuin poistut tältä näytöltä.';

  @override
  String get google_cancelled => 'Google-kirjautuminen peruutettiin.';

  @override
  String get google_selecting => 'Valitse Google-tilisi…';

  @override
  String get google_verifying => 'Tarkistetaan tiliäsi…';

  @override
  String get google_emailUnavailable =>
      'Vahvistussähköpostia ei voitu lähettää. Yritä myöhemmin uudelleen.';

  @override
  String get google_emailSent =>
      'Vahvistussähköposti lähetettiin. Tarkista saapuneet viestit.';

  @override
  String get google_rateLimited => 'Odota hetki ennen uutta yritystä.';

  @override
  String get google_busy =>
      'Google ei ole käytettävissä, kun toinen toiminto on käynnissä (VPN-yhteys, tili tai vierastila). Yritä uudelleen, kun toiminto on päättynyt. Nykyinen käyttöoikeutesi säilyy.';

  @override
  String get google_invalidPassword =>
      'FuzeVPN-salasana on virheellinen. Nykyinen tilisi säilyy.';

  @override
  String get google_invalidCode =>
      'Vahvistuskoodi on virheellinen tai vanhentunut.';

  @override
  String get google_accountChanged =>
      'Istuntosi on muuttunut. Peruuta tämä yritys ennen uuden aloittamista.';

  @override
  String get google_invalidResponse =>
      'Vastausta ei voitu vahvistaa. Nykyinen käyttöoikeutesi säilyy.';

  @override
  String get google_invalidRegistration =>
      'Tarkista maa ja molemmat suostumukset.';

  @override
  String get google_consentRequired =>
      'Valitse asuinmaasi ja hyväksy molemmat asiakirjat jatkaaksesi.';

  @override
  String get google_challengeRequired =>
      'Tarvitaan lisäturvatarkistus. Nykyinen käyttöoikeutesi säilyy.';

  @override
  String get google_challengeUnavailable =>
      'Turvatarkistus ei ole käytettävissä. Yritä myöhemmin uudelleen.';

  @override
  String get google_intentMismatch =>
      'Edellinen Google-kirjautumisyritys on yhä kesken. Peruuta se ennen tämän toiminnon aloittamista.';

  @override
  String get google_challengeBlocked =>
      'Vaadittu turvatarkistus ei ole käytettävissä tässä sovelluksessa. Tätä toimintoa ei voi suorittaa loppuun juuri nyt.';

  @override
  String get google_solveChallenge => 'Suorita turvatarkistus';

  @override
  String get google_challengeTitle => 'Turvatarkistus';

  @override
  String get google_challengeReady =>
      'Vahvistus on suoritettu. Voit nyt vahvistaa tilin luomisen.';

  @override
  String get google_challengeExpired =>
      'Vahvistus on vanhentunut. Suorita se uudelleen ennen vahvistamista.';

  @override
  String get google_challengeCancelled =>
      'Vahvistus peruutettiin. Voit yrittää uudelleen.';

  @override
  String get google_challengeFailed =>
      'Turvatarkistus epäonnistui. Yritä uudelleen.';

  @override
  String get billing_trialTitle => 'Kokeile Fuze Premium -palvelua ilmaiseksi';

  @override
  String get billing_trialSubtitle => 'Suojaa yhteytesi jo tänään.';

  @override
  String get billing_trialWeeks => '2 viikon ilmainen kokeilu';

  @override
  String billing_trialDays(String days) {
    return '$days päivän ilmainen kokeilu';
  }

  @override
  String get billing_trialStart => 'Aloita ilmainen kokeiluni';

  @override
  String billing_trialFirstCharge(String date) {
    return 'Jos aloitat tänään, ensimmäinen veloitus tapahtuu arviolta $date.';
  }

  @override
  String get billing_trialTerms =>
      'Uusiutuu automaattisesti ilmoitettuun hintaan. Jos haluat välttää veloituksen, peruuta tilaus Google Playssa ennen kokeilun päättymistä.';

  @override
  String get billing_iosTrialTerms =>
      'Uusiutuu automaattisesti ilmoitettuun hintaan. Jos haluat välttää veloituksen, peruuta tilaus App Storessa vähintään 24 tuntia ennen kokeilujakson päättymistä.';

  @override
  String billing_trialThenMonthly(String price) {
    return 'Sen jälkeen $price kuukaudessa';
  }

  @override
  String billing_trialThenYearly(String price) {
    return 'Sen jälkeen $price vuodessa';
  }

  @override
  String get billing_choosePeriod => 'Valitse tilausvaihtoehto';

  @override
  String get billing_selectionHint => 'Valitse tilausvaihtoehto jatkaaksesi.';

  @override
  String get billing_benefitConnection => 'Salattu yhteys';

  @override
  String get billing_benefitPrivacy => 'Yksityisyys verkossa';

  @override
  String get billing_benefitNoAccount => 'Ei vaadi rekisteröitymistä';

  @override
  String get billing_cancellation => 'Peruuta Google Playssa';

  @override
  String get billing_premiumTitle => 'Paremmin suojattu yhteys.';

  @override
  String get billing_premiumSubtitle => 'Suojaa yhteytesi omassa tahdissasi.';

  @override
  String get billing_priceMonthly => 'kuukaudessa';

  @override
  String get billing_priceYearly => 'vuodessa';

  @override
  String get billing_trialToday => 'Ei maksettavaa tänään';

  @override
  String get billing_trialConfirmation =>
      'Google Play vahvistaa päivämäärät, lopullisen summan ja sovellettavat verot, ennen kuin vahvistat ostoksen.';

  @override
  String get billing_offerChanged =>
      'Tarjouksen ehdot ovat muuttuneet. Päivitä tilausvaihtoehdot ja valitse uudelleen.';

  @override
  String get status_waitingNetwork => 'Odotetaan verkkoyhteyttä';

  @override
  String get status_waitingNetworkDetail =>
      'Verkkoa ei ole saatavilla. VPN tarkistaa yhteyden, kun verkko palaa.';

  @override
  String get locations_favoriteLoadFailed =>
      'Suosikkeja ei voitu ladata. Yritä uudelleen.';

  @override
  String get locations_favoritesLoading => 'Ladataan suosikkeja…';

  @override
  String get devices_outdated => 'Tämä luettelo ei ehkä ole ajan tasalla.';

  @override
  String get devices_removed =>
      'Tämä laite on poistettu tililtäsi. Yhdistä VPN, niin laite rekisteröidään uudelleen.';

  @override
  String get devices_removedVpnOn =>
      'Tämä laite on poistettu tililtäsi, joten sen VPN ei voi enää toimia. Pysäytä VPN ja yhdistä sitten uudelleen, niin laite rekisteröidään taas.';

  @override
  String smartDns_nextChange(Object date) {
    return 'Seuraava vaihto mahdollinen: $date';
  }

  @override
  String get connection_protocolLocked =>
      'Katkaise VPN-yhteys vaihtaaksesi protokollaa.';

  @override
  String connection_locationUnavailable(Object name) {
    return 'Sijainti $name ei ole juuri nyt käytettävissä. Valitse toinen sijainti tai yritä myöhemmin uudelleen.';
  }

  @override
  String get settings_contactSupport => 'Ota yhteyttä tukeen';

  @override
  String guest_deviceLimit(Object limit) {
    return 'Tämä tilaus on jo käytössä $limit laitteella. Luo tilisi, niin näet laitteet ja voit poistaa niistä yhden.';
  }

  @override
  String get guest_removeDeviceWarning =>
      'Ilman tiliä tätä laitetta ei voi rekisteröidä uudelleen poistamisen jälkeen. Luo ensin tilisi, niin VPN-käyttöoikeutesi säilyy.';

  @override
  String get guest_deviceRemoved =>
      'Tämä laite on poistettu tilauksestasi. Luo tilisi, niin voit rekisteröidä laitteen uudelleen.';

  @override
  String get notice_tryAgainLater => 'Yritä myöhemmin uudelleen.';

  @override
  String get billing_purchaseRefused =>
      'Tällä tilillä ei voi tehdä tilausta juuri nyt. Yritä myöhemmin uudelleen.';

  @override
  String get billing_otherPaymentDue =>
      'Nykyisestä tilauksestasi on maksu maksamatta. Hoida se ennen uuden tilauksen aloittamista.';

  @override
  String get guest_purchaseUnclaimed =>
      'Kirjaudu sisään liittääksesi tämän ostoksen tiliisi tai jatka vieraana.';

  @override
  String get guest_credentialRejected =>
      'Tämä vierastili ei ole enää käytettävissä. Kirjaudu sisään tai luo uusi vierastili.';

  @override
  String get guest_continueAsGuest => 'Jatka vieraana';

  @override
  String get billing_appleAccountMismatch =>
      'Tämä ostos kuuluu toiselle FuzeVPN-tilille. Kirjaudu kyseiselle tilille tai palauta ostokset saadaksesi vierastilin takaisin.';

  @override
  String get apple_emailRequired =>
      'Applen on toimitettava sähköpostiosoite tilisi luomista varten.';

  @override
  String get account_deletionPassword =>
      'Vahvista tilisi poistaminen antamalla salasanasi.';

  @override
  String get account_deletionWrongPassword =>
      'Virheellinen salasana. Tiliäsi ei poistettu.';

  @override
  String get account_deletionPaymentPending =>
      'Tällä tilillä on maksutapahtuma kesken. Yritä uudelleen, kun se on valmis.';

  @override
  String get account_deletionUnavailable =>
      'Tätä tiliä ei voi vielä poistaa sovelluksessa. Pyydä poistamista ottamalla yhteyttä tukeen.';
}
