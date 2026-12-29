// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Bengali Bangla (`bn`).
class AppLocalizationsBn extends AppLocalizations {
  AppLocalizationsBn([String locale = 'bn']) : super(locale);

  @override
  String get vpnDisclosure_title => 'আপনার সংযোগ সুরক্ষিত রাখুন';

  @override
  String get vpnDisclosure_body =>
      'FuzeVPN এই ডিভাইস এবং FuzeVPN সার্ভারের মধ্যে একটি এনক্রিপ্টেড টানেল তৈরি করতে Android-এর VPN পরিষেবা (VpnService) ব্যবহার করে।';

  @override
  String get vpnDisclosure_dataBody =>
      'VPN সক্রিয় থাকলে, এমনকি FuzeVPN ব্যাকগ্রাউন্ডে থাকলেও, আপনার সংযোগ রুট করার জন্য আপনার অ্যাপগুলোর ইন্টারনেট ট্রাফিক, গন্তব্যের ঠিকানা এবং DNS অনুরোধ এই টানেলের মধ্য দিয়ে যায়।';

  @override
  String get vpnDisclosure_statusBody =>
      'আপনার VPN সংযোগ দেখানোর জন্য অ্যাপটি সংযোগের অবস্থা, এর সময়কাল এবং স্থানান্তরিত ডেটার পরিমাণ ব্যবহার করে। আপনি যেকোনো সময় এটি বন্ধ করতে পারবেন।';

  @override
  String get vpnDisclosure_privacy => 'গোপনীয়তা';

  @override
  String get vpnDisclosure_accept => 'সম্মত হয়ে চালিয়ে যান';

  @override
  String get vpnDisclosure_decline => 'এখন নয়';

  @override
  String get accountRestoration_title => 'অ্যাকাউন্ট সাময়িকভাবে উপলব্ধ নেই';

  @override
  String get accountRestoration_message =>
      'আপনার সেশন সংরক্ষিত আছে। অ্যাকাউন্ট ফিরে পেতে আবার চেষ্টা করুন। এখানে আপনি এখনও VPN সংযোগ পরিচালনা করতে পারবেন।';

  @override
  String get action_retry => 'আবার চেষ্টা করুন';

  @override
  String get session_endingTitle => 'সেশন শেষ করা হচ্ছে';

  @override
  String get session_ending =>
      'সেশন শেষ করা হচ্ছে: VPN বন্ধ করা হচ্ছে এবং পরিষ্কার করা হচ্ছে…';

  @override
  String get session_stopFailed =>
      'VPN বন্ধ হওয়া নিশ্চিত করা যায়নি। পুনরায় সাইন ইন করার আগে আবার চেষ্টা করুন।';

  @override
  String get session_cleanupFailed =>
      'VPN বন্ধ হয়েছে, তবে সেশন মুছে ফেলা নিশ্চিত হয়নি। পরিষ্কারের কাজটি আবার চেষ্টা করুন।';

  @override
  String get session_retryStop => 'আবার বন্ধ করার চেষ্টা করুন';

  @override
  String get session_retryCleanup => 'আবার পরিষ্কার করুন';

  @override
  String get session_resetStorage => 'স্থানীয় ডেটা রিসেট করুন';

  @override
  String get session_resetStorageWarning =>
      'স্টোরেজের ডেটা পড়া যাচ্ছে না। এই কাজটি করলে এই ডিভাইসে থাকা অ্যাপের সব ডেটা স্থায়ীভাবে মুছে যাবে, যার মধ্যে VPN কী এবং অতিথি হিসেবে অ্যাক্সেসও রয়েছে। এতে আপনার অ্যাকাউন্ট মুছে যাবে না এবং আপনার সাবস্ক্রিপশনও বাতিল হবে না।';

  @override
  String get appTitle => 'FuzeVPN';

  @override
  String get startup => 'FuzeVPN নিরাপদে প্রস্তুত করা হচ্ছে…';

  @override
  String get nav_connection => 'সংযোগ';

  @override
  String get nav_locations => 'অবস্থান';

  @override
  String get nav_account => 'অ্যাকাউন্ট';

  @override
  String get nav_devices => 'ডিভাইস';

  @override
  String get nav_settings => 'সেটিংস';

  @override
  String get action_refresh => 'রিফ্রেশ করুন';

  @override
  String get auth_tab_login => 'সাইন ইন করুন';

  @override
  String get auth_tab_register => 'সাইন আপ করুন';

  @override
  String get auth_stepAccount => 'অ্যাকাউন্ট';

  @override
  String get auth_stepIdentity => 'পরিচয়';

  @override
  String get auth_stepAddress => 'ঠিকানা ও সম্মতি';

  @override
  String auth_stepProgress(Object current, Object total) {
    return 'ধাপ $current / $total';
  }

  @override
  String get auth_tagline => 'আপনার VPN, সহজভাবে।';

  @override
  String get auth_keysLocal => 'আপনার ব্যক্তিগত VPN কী এই ডিভাইসেই থাকে।';

  @override
  String get form_email => 'ইমেল ঠিকানা';

  @override
  String get form_password => 'পাসওয়ার্ড';

  @override
  String get form_showPassword => 'পাসওয়ার্ড দেখান';

  @override
  String get form_hidePassword => 'পাসওয়ার্ড লুকান';

  @override
  String get form_passwordMin =>
      '8–72 UTF-8 বাইট। কিছু অক্ষর একাধিক বাইট নেয়।';

  @override
  String get form_firstName => 'প্রথম নাম';

  @override
  String get form_lastName => 'শেষ নাম';

  @override
  String get form_phone => 'ফোন (+33612345678)';

  @override
  String get form_address => 'ঠিকানা';

  @override
  String get form_address2 => 'ঠিকানার দ্বিতীয় লাইন (ঐচ্ছিক)';

  @override
  String get form_postalCode => 'পোস্টাল কোড';

  @override
  String get form_city => 'শহর';

  @override
  String get form_country => 'দেশের কোড (যেমন FR)';

  @override
  String get action_login => 'সাইন ইন করুন';

  @override
  String get action_createAccount => 'অ্যাকাউন্ট তৈরি করুন';

  @override
  String get action_createMyAccount => 'আমার অ্যাকাউন্ট তৈরি করুন';

  @override
  String get action_next => 'চালিয়ে যান';

  @override
  String get action_previous => 'পিছনে';

  @override
  String get action_forgotPassword => 'পাসওয়ার্ড ভুলে গেছেন?';

  @override
  String get auth_noAccount => 'এখনও কোনো অ্যাকাউন্ট নেই?';

  @override
  String get auth_requiredInformation =>
      'তিনটি ধাপে আপনার অ্যাকাউন্ট তৈরি করুন।';

  @override
  String get auth_termsPrefix => 'আমি সম্মত হচ্ছি: ';

  @override
  String get auth_termsLink => 'ব্যবহারের শর্তাবলি';

  @override
  String get auth_privacyPrefix => 'আমি সম্মত হচ্ছি: ';

  @override
  String get auth_privacyLink => 'গোপনীয়তা নীতি';

  @override
  String get auth_consentRequired =>
      'অ্যাকাউন্ট তৈরি করতে আপনার সম্মতি প্রয়োজন।';

  @override
  String get validation_required => 'এই ক্ষেত্রটি আবশ্যক।';

  @override
  String get validation_email => 'একটি বৈধ ইমেল ঠিকানা লিখুন।';

  @override
  String get validation_password =>
      'পাসওয়ার্ড খুব ছোট: কমপক্ষে 8 UTF-8 বাইট হতে হবে।';

  @override
  String get validation_passwordTooLong =>
      'পাসওয়ার্ড খুব দীর্ঘ: সর্বোচ্চ 72 UTF-8 বাইট হতে পারে।';

  @override
  String get validation_phone =>
      'আন্তর্জাতিক ফরম্যাট ব্যবহার করুন, যেমন +33612345678।';

  @override
  String get validation_country =>
      'দুই অক্ষরের দেশের কোড ব্যবহার করুন, যেমন FR।';

  @override
  String get passwordReset_title => 'পাসওয়ার্ড রিসেট করুন';

  @override
  String get passwordReset_description =>
      'পাসওয়ার্ড রিসেটের লিংকের অনুরোধ করতে আপনার অ্যাকাউন্টের ইমেল ঠিকানা লিখুন।';

  @override
  String get passwordReset_send => 'লিংক পাঠান';

  @override
  String get connection_title => 'আপনার সংযোগ';

  @override
  String get connection_subtitle =>
      'একটি অবস্থান বেছে নিন, তারপর আপনার VPN চালু করুন।';

  @override
  String get connection_prepare => 'সংযুক্ত হতে প্রস্তুত?';

  @override
  String get connection_advancedOptions => 'উন্নত বিকল্পসমূহ';

  @override
  String get splitTunnel_title => 'VPN-এর বাইরের অ্যাপ';

  @override
  String get splitTunnel_allInVpn => 'সব অ্যাপ VPN ব্যবহার করে।';

  @override
  String get splitTunnel_intro =>
      'চিহ্নিত অ্যাপগুলো VPN ব্যবহার করে না: সেগুলো আপনার সাধারণ নেটওয়ার্কের মাধ্যমে, আপনার আসল IP ঠিকানা দিয়ে সংযুক্ত হয়। FuzeVPN সবসময় VPN-এর মধ্যেই থাকে।';

  @override
  String get splitTunnel_search => 'অ্যাপ অনুসন্ধান করুন';

  @override
  String get splitTunnel_loading => 'অ্যাপগুলো লোড হচ্ছে…';

  @override
  String get splitTunnel_loadFailed =>
      'অ্যাপের তালিকা লোড করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get splitTunnel_saveFailed =>
      'এই পছন্দটি সংরক্ষণ করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get splitTunnel_noApps => 'কোনো অ্যাপ পাওয়া যায়নি।';

  @override
  String get splitTunnel_reconnectMessage =>
      'বর্তমান সংযোগটি যে তালিকা নিয়ে শুরু হয়েছিল, সেটিই রাখে। নতুন তালিকা পরবর্তী সংযোগ থেকে প্রযোজ্য হবে, অথবা আবার সংযুক্ত হলে এখনই।';

  @override
  String get splitTunnel_reconnect => 'আবার সংযুক্ত করুন';

  @override
  String get splitTunnel_lockdownActive =>
      'Android-এ “VPN বিহীন সংযোগগুলি ব্লক করুন” চালু আছে: চিহ্নিত অ্যাপগুলোর কোনো ইন্টারনেট অ্যাক্সেস নেই।';

  @override
  String get splitTunnel_lockdownNote =>
      'Android-এ “VPN বিহীন সংযোগগুলি ব্লক করুন” চালু থাকলে চিহ্নিত অ্যাপগুলোর কোনো ইন্টারনেট অ্যাক্সেস থাকে না।';

  @override
  String get connection_location => 'অবস্থান';

  @override
  String get connection_chooseLocation => 'একটি অবস্থান বেছে নিন';

  @override
  String get connection_protocol => 'প্রোটোকল';

  @override
  String get connection_protocolAutomatic => 'স্বয়ংক্রিয়';

  @override
  String get connection_protocolAutomaticHint =>
      'প্রস্তাবিত। সংযোগ স্থাপন করা না গেলে বা সংযোগ থেকে আর সাড়া না পেলে FuzeVPN অন্য প্রোটোকল চেষ্টা করতে পারে। আপনাকে কিছুই সেট করতে হবে না।';

  @override
  String get connection_protocolWireGuardHint =>
      'সবচেয়ে দ্রুত। আধুনিক এনক্রিপশনসহ প্রায় তাৎক্ষণিক সংযোগ ও উচ্চ গতি: প্রতিদিনের ব্যবহার, স্ট্রিমিং ও গেমিংয়ের জন্য সঠিক পছন্দ।';

  @override
  String get connection_protocolOpenVpnHint =>
      'নির্ভরযোগ্য পছন্দ। বিশ বছরেরও বেশি সময় ধরে পরীক্ষিত একটি প্রোটোকল, একাধিকবার অডিট করা এবং নির্ভরযোগ্যতার জন্য সুপরিচিত।';

  @override
  String get connection_protocolStealth => 'Stealth';

  @override
  String get connection_protocolStealthHint =>
      'শেষ উপায় হিসেবে, যেসব নেটওয়ার্ক সব VPN ব্লক করে সেগুলোর জন্য। অন্যান্য প্রোটোকলের চেয়ে ধীর: অন্য কোনো প্রোটোকল সংযুক্ত না হলে তবেই এটি ব্যবহার করুন।';

  @override
  String get connection_protocolAmneziaWgHint =>
      'যেসব নেটওয়ার্ক WireGuard ব্লক করে সেগুলোর জন্য। অন্যভাবে সংযোগ ব্যর্থ হলে তবেই এটি বেছে নিন।';

  @override
  String get connection_renewAmneziaTitle =>
      'AmneziaWG পরিচয় নবায়ন করতে চান?';

  @override
  String get connection_renewAmneziaBody =>
      'AmneziaWG ব্যবহারের অনুমতি প্রত্যাহার করা হয়েছে। আবার সংযোগ করতে FuzeVPN এই ডিভাইসে এক জোড়া নতুন কী তৈরি করবে।';

  @override
  String get connection_amneziaActivating =>
      'আপনার AmneziaWG প্রোফাইল সক্রিয় করা হচ্ছে। একটু পরে আবার চেষ্টা করুন।';

  @override
  String get connection_amneziaConflict =>
      'এই ডিভাইসের সঙ্গে অন্য একটি AmneziaWG প্রোফাইল যুক্ত আছে। নতুন প্রোফাইল তৈরি করার আগে পুরোনোটি সরান।';

  @override
  String get connection_amneziaTimeout =>
      'AmneziaWG সংযোগ স্থাপন করতে পারেনি। অন্য প্রোটোকল বা নেটওয়ার্ক ব্যবহার করে দেখুন।';

  @override
  String get connection_amneziaRemoved =>
      'AmneziaWG প্রোফাইলটি সরানো হয়েছে এবং এই ডিভাইস থেকে সেটির কী মুছে ফেলা হয়েছে।';

  @override
  String get connection_connect => 'সংযুক্ত করুন';

  @override
  String get connection_connecting => 'সংযুক্ত হচ্ছে…';

  @override
  String get connection_disconnect => 'সংযোগ বিচ্ছিন্ন করুন';

  @override
  String get connection_disconnecting => 'সংযোগ বিচ্ছিন্ন হচ্ছে';

  @override
  String get connection_locationChange => 'অবস্থান পরিবর্তন করা হচ্ছে…';

  @override
  String connection_unavailable(Object protocol) {
    return '$protocol উপলব্ধ নেই';
  }

  @override
  String get connection_activeLocation => 'সক্রিয় অবস্থান';

  @override
  String get connection_duration => 'সময়কাল';

  @override
  String get connection_received => 'প্রাপ্ত';

  @override
  String get connection_sent => 'প্রেরিত';

  @override
  String get connection_lastHandshake => 'সর্বশেষ নিরাপদ বিনিময়';

  @override
  String connection_handshakeAgo(Object duration) {
    return '$duration আগে';
  }

  @override
  String get verification_title => 'আপনার ইমেল ঠিকানা নিশ্চিত করুন';

  @override
  String get verification_message =>
      'এই ডিভাইসে VPN ব্যবহার করতে আপনার ইমেল ঠিকানা নিশ্চিত করুন।';

  @override
  String get verification_resend => 'ইমেল আবার পাঠান';

  @override
  String get verification_requestReceived => 'আপনার অনুরোধ পাওয়া গেছে।';

  @override
  String get migration_title => 'অবস্থান পরিবর্তন';

  @override
  String get migration_draining => 'অবস্থান পরিবর্তনের প্রস্তুতি নেওয়া হচ্ছে…';

  @override
  String get migration_activating => 'নতুন সার্ভার সক্রিয় করা হচ্ছে…';

  @override
  String get migration_ready => 'অবস্থান আপডেট করা হয়েছে।';

  @override
  String get migration_blocked =>
      'অবস্থান পরিবর্তনের জন্য সার্ভারের হস্তক্ষেপ প্রয়োজন। পরে আবার চেষ্টা করুন বা সহায়তা টিমের সঙ্গে যোগাযোগ করুন।';

  @override
  String get migration_progress => 'অবস্থান পরিবর্তনের অগ্রগতি';

  @override
  String migration_retryDelay(Object seconds) {
    return 'যাচাইয়ের মধ্যে বিরতি: $seconds সেকেন্ড।';
  }

  @override
  String get migration_resume => 'অবস্থান পরিবর্তন আবার শুরু করুন';

  @override
  String get status_authorizing => 'অনুমতি প্রয়োজন';

  @override
  String get status_authorizingDetail =>
      'VPN-কে অনুমতি দিতে Android-এর অনুরোধটি গ্রহণ করুন।';

  @override
  String get status_preparing => 'প্রস্তুত হচ্ছে';

  @override
  String get status_preparingDetail => 'আপনার নিরাপদ সংযোগ প্রস্তুত করা হচ্ছে।';

  @override
  String get status_reconnecting => 'পুনরায় সংযুক্ত হচ্ছে…';

  @override
  String get status_reconnectingDetail =>
      'সংযোগ বিঘ্নিত হয়েছে। VPN আবার সংযুক্ত না হওয়া পর্যন্ত ট্রাফিক অবরুদ্ধ থাকবে।';

  @override
  String get status_connecting => 'সংযুক্ত হচ্ছে';

  @override
  String get status_connectingDetail => 'VPN সার্ভারে সংযুক্ত হচ্ছে…';

  @override
  String get status_connected => 'সংযুক্ত';

  @override
  String get status_connectedDetail => 'আপনার VPN সংযোগ সক্রিয়।';

  @override
  String get status_disconnecting => 'সংযোগ বিচ্ছিন্ন হচ্ছে';

  @override
  String get status_disconnectingDetail => 'আপনার VPN সংযোগ বন্ধ হচ্ছে।';

  @override
  String get status_error => 'সংযোগ উপলব্ধ নেই';

  @override
  String get status_errorDetail => 'VPN সংযোগ নিশ্চিত হয়নি। আবার চেষ্টা করুন।';

  @override
  String get status_vpnRevokedDetail =>
      'অন্য একটি VPN জায়গা নিয়েছে, অথবা Android সেটিংসে VPN বন্ধ করা হয়েছে। আবার চালু করতে সংযুক্ত করুন-এ ট্যাপ করুন।';

  @override
  String get status_otherVpnDetail =>
      'অন্য একটি VPN সক্রিয় আছে। সেটি সর্বদা-চালু VPN হিসেবে সেট করা থাকলে Android-এর VPN সেটিংসে তা বন্ধ করুন।';

  @override
  String get status_unprotectedDetail =>
      'VPN সংযুক্ত নেই: আপনার ট্রাফিক সুরক্ষিত নয়।';

  @override
  String get status_idle => 'সংযোগ বিচ্ছিন্ন';

  @override
  String get status_idleDetail =>
      'আপনার সংযোগ সুরক্ষিত রাখতে VPN সংযুক্ত করুন।';

  @override
  String get trust_note =>
      'অ্যাপ বন্ধ করলে VPN বন্ধ হয় না। এটি বন্ধ করতে “সংযোগ বিচ্ছিন্ন করুন” ব্যবহার করুন।';

  @override
  String get locations_none => 'এই মুহূর্তে কোনো অবস্থান উপলব্ধ নেই।';

  @override
  String get locations_available => 'আপনার পরবর্তী অবস্থান বেছে নিন।';

  @override
  String get locations_selected => 'নির্বাচিত অবস্থান';

  @override
  String get locations_select => 'এই অবস্থান বেছে নিন';

  @override
  String get locations_lockedTunnel =>
      'অবস্থান পরিবর্তন করতে VPN-এর সংযোগ বিচ্ছিন্ন করুন।';

  @override
  String get locations_lockedMigration =>
      'অবস্থান পরিবর্তন শেষ হওয়া পর্যন্ত অপেক্ষা করুন।';

  @override
  String get devices_title => 'আপনার ডিভাইসসমূহ';

  @override
  String devices_used(Object count, Object limit) {
    return '$count / $limit ডিভাইস';
  }

  @override
  String get devices_refresh => 'ডিভাইস রিফ্রেশ করুন';

  @override
  String get devices_empty => 'এখনও কোনো VPN ডিভাইস নিবন্ধিত হয়নি।';

  @override
  String get devices_firstConnection =>
      'প্রথম সংযোগের সময় এই ডিভাইসটি যোগ করা হবে।';

  @override
  String get devices_thisDevice => 'এই ডিভাইস';

  @override
  String devices_added(Object date) {
    return '$date তারিখে যোগ করা হয়েছে';
  }

  @override
  String get devices_unnamed => 'নামবিহীন ডিভাইস';

  @override
  String get action_remove => 'সরান';

  @override
  String get settings_title => 'সেটিংস';

  @override
  String get settings_subtitle =>
      'আপনার পছন্দ ও অ্যাকাউন্ট, সবকিছু এক জায়গায়।';

  @override
  String get settings_appearance => 'থিম';

  @override
  String get settings_language => 'ভাষা';

  @override
  String get settings_languageDescription =>
      'আপনার নির্বাচিত ভাষা VPN বিজ্ঞপ্তিতেও প্রযোজ্য হবে।';

  @override
  String get settings_account => 'অ্যাকাউন্ট';

  @override
  String get settings_signOut => 'সাইন আউট করুন';

  @override
  String get settings_privacy => 'গোপনীয়তা নীতি';

  @override
  String get settings_terms => 'ব্যবহারের শর্তাবলি';

  @override
  String get settings_security => 'নিরাপত্তা ও স্বচ্ছতা';

  @override
  String get settings_licenses => 'উপাদানের লাইসেন্স';

  @override
  String get settings_licensesDetail => 'অ্যাপে ব্যবহৃত সফটওয়্যার';

  @override
  String settings_licensesLegalese(String url) {
    return 'অ্যাপের সোর্স কোড এবং এর MPL-2.0 উপাদানসমূহ: $url';
  }

  @override
  String get settings_background =>
      'VPN ব্যাকগ্রাউন্ডে চলতে পারে। OpenVPN সার্টিফিকেট নবায়নের সময় সংযোগ বিচ্ছিন্ন হতে পারে এবং আবার সংযোগ করতে দেরি হতে পারে। এটি বন্ধ করতে, সংযোগ ট্যাবের “সংযোগ বিচ্ছিন্ন করুন” ব্যবহার করুন।';

  @override
  String get theme_system => 'সিস্টেম';

  @override
  String get theme_light => 'লাইট';

  @override
  String get theme_dark => 'ডার্ক';

  @override
  String get language_system => 'ডিভাইসের ভাষা';

  @override
  String get language_fr => 'Français';

  @override
  String get language_en => 'English';

  @override
  String get language_es => 'Español';

  @override
  String get language_de => 'Deutsch';

  @override
  String get dialog_removeDevice => 'এই ডিভাইসটি সরাতে চান?';

  @override
  String get dialog_removeCurrent =>
      'এই ডিভাইসটি VPN থেকে সংযোগ বিচ্ছিন্ন হবে এবং অ্যাক্সেস হারাবে। সার্ভার নিশ্চিত করার পর এর VPN সংযোগের ডেটা মুছে ফেলা হবে।';

  @override
  String dialog_removeOther(Object name) {
    return '“$name”-এর VPN অ্যাক্সেস প্রত্যাহার করা হবে। এটি পূর্বাবস্থায় ফেরানো যাবে না।';
  }

  @override
  String get dialog_signOut => 'সাইন আউট করবেন?';

  @override
  String get dialog_signOutMessage =>
      'VPN বন্ধ হয়ে যাবে এবং আপনাকে আবার সাইন ইন করতে হবে। আপনার পরবর্তী সংযোগের জন্য এনক্রিপ্টেড VPN কী এই ডিভাইসেই থাকবে।';

  @override
  String get action_cancel => 'বাতিল';

  @override
  String get action_close => 'বন্ধ করুন';

  @override
  String get action_copy => 'কপি করুন';

  @override
  String get action_copied => 'কপি হয়েছে';

  @override
  String get action_copyFailed => 'কপি করা যায়নি';

  @override
  String get action_update => 'আপডেট করুন';

  @override
  String get action_signOut => 'সাইন আউট করুন';

  @override
  String get notice_close => 'বার্তাটি বন্ধ করুন';

  @override
  String get notice_sessionExpired_title => 'সেশনের মেয়াদ শেষ হয়েছে';

  @override
  String get notice_sessionExpired_message =>
      'আপনার সেশনের মেয়াদ শেষ হয়েছে। আবার সাইন ইন করুন।';

  @override
  String get notice_connectionFailed_title => 'সংযোগ ব্যর্থ হয়েছে';

  @override
  String get notice_invalidCredentials_message =>
      'ইমেল ঠিকানা বা পাসওয়ার্ড ভুল।';

  @override
  String get notice_emailVerification_title => 'ইমেল নিশ্চিত করা প্রয়োজন';

  @override
  String get notice_emailVerification_message =>
      'VPN ডিভাইস যোগ করার আগে আপনার ইমেল ঠিকানা নিশ্চিত করুন।';

  @override
  String get notice_rateLimited_title => 'অনেকবার চেষ্টা করা হয়েছে';

  @override
  String get notice_deviceLimit_title => 'ডিভাইসের সীমা পূর্ণ হয়েছে';

  @override
  String get notice_deviceLimit_message =>
      'অন্য একটি ডিভাইস যোগ করার আগে বিদ্যমান একটি ডিভাইস সরান।';

  @override
  String get notice_identityRenewal_title => 'VPN পরিচয় নবায়ন করতে হবে';

  @override
  String get notice_identityRenewal_message =>
      'এই পরিচয়টি সরানো হয়েছে। একটি নতুন স্থানীয় পরিচয় তৈরি করুন।';

  @override
  String get notice_migrationPending_title => 'অবস্থান পরিবর্তন চলছে';

  @override
  String get notice_migrationPending_message =>
      'একটি অবস্থান পরিবর্তন ইতিমধ্যে চলছে।';

  @override
  String get notice_migrationBlocked_title => 'অবস্থান পরিবর্তন আটকে গেছে';

  @override
  String get notice_migrationBlocked_message =>
      'অবস্থান পরিবর্তনের জন্য সার্ভারের হস্তক্ষেপ প্রয়োজন। পরে আবার চেষ্টা করুন বা সহায়তা টিমের সঙ্গে যোগাযোগ করুন।';

  @override
  String get notice_targetUnavailable_title => 'সার্ভার সাময়িকভাবে উপলব্ধ নেই';

  @override
  String get notice_targetUnavailable_message =>
      'এই সার্ভারটি সাময়িকভাবে উপলব্ধ নেই।';

  @override
  String get notice_networkUnavailable_title => 'ইন্টারনেট সংযোগ নেই';

  @override
  String get notice_networkUnavailable_message =>
      'আপনার সংযোগ পরীক্ষা করে আবার চেষ্টা করুন।';

  @override
  String get notice_permissionDenied_title =>
      'VPN-এর অনুমতি প্রত্যাখ্যান করা হয়েছে';

  @override
  String get notice_permissionDenied_message =>
      'আবার সংযোগ শুরু করুন এবং Android-এর অনুমতির অনুরোধটি গ্রহণ করুন।';

  @override
  String get notice_wireguardTimeout_title => 'সার্ভার সাড়া দিচ্ছে না';

  @override
  String get notice_wireguardTimeout_message =>
      'WireGuard সংযোগে অনেক সময় লেগেছে। আবার চেষ্টা করুন বা অন্য একটি অবস্থান বেছে নিন।';

  @override
  String get notice_tlsFailed_title => 'নিরাপদ সংযোগ প্রত্যাখ্যান করা হয়েছে';

  @override
  String get notice_tlsFailed_message =>
      'সার্ভার OpenVPN সংযোগ গ্রহণ করেনি। আবার চেষ্টা করুন। সমস্যা চলতে থাকলে ডায়াগনস্টিকস চালান।';

  @override
  String get notice_tunRejected_title =>
      'Android VPN ইন্টারফেস প্রত্যাখ্যান করেছে';

  @override
  String get notice_tunRejected_message =>
      'OpenVPN-এর অনুরোধ করা নেটওয়ার্ক কনফিগারেশন Android প্রত্যাখ্যান করেছে।';

  @override
  String get notice_openvpnStart_title => 'OpenVPN শুরু করা যায়নি';

  @override
  String get notice_openvpnStart_message =>
      'OpenVPN ইঞ্জিন চালু হওয়া শেষ করতে পারেনি। আবার চেষ্টা করুন। সমস্যা চলতে থাকলে সহায়তা টিমের সঙ্গে যোগাযোগ করুন।';

  @override
  String notice_diagnosticCode(Object code) {
    return 'ডায়াগনস্টিক কোড: $code';
  }

  @override
  String get notice_generic_title => 'VPN সংযোগ ব্যর্থ হয়েছে';

  @override
  String get notice_generic_message =>
      'একটি ত্রুটি ঘটেছে। পরে আবার চেষ্টা করুন।';

  @override
  String notice_controller_title(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'account_created_email_unavailable': 'অ্যাকাউন্ট তৈরি হয়েছে',
      'password_reset_sent': 'পাসওয়ার্ড রিসেটের অনুরোধ পাওয়া গেছে',
      'verification_email_sent': 'যাচাইকরণ ইমেল পাঠানো হয়েছে',
      'location_migration_pending': 'অবস্থান পরিবর্তন চলছে',
      'vpn_sign_in_required': 'সাইন ইন প্রয়োজন',
      'protocol_unavailable_at_location': 'প্রোটোকল উপলব্ধ নেই',
      'vpn_permission_denied': 'VPN-এর অনুমতি প্রত্যাখ্যান করা হয়েছে',
      'vpn_permission_other_vpn': 'অন্য একটি VPN সক্রিয় আছে',
      'revoked_identity_device_limit': 'ডিভাইসের সীমা পূর্ণ হয়েছে',
      'tunnel_start_unexpected': 'VPN শুরু করা যায়নি',
      'flutter_disconnect_timeout': 'সংযোগ বিচ্ছিন্ন হওয়া নিশ্চিত হয়নি',
      'flutter_disconnect_unexpected': 'সংযোগ বিচ্ছিন্ন করা যায়নি',
      'device_revoked': 'ডিভাইস সরানো হয়েছে',
      'revoke_unexpected': 'ডিভাইস সরানো যায়নি',
      'identity_renewal_unexpected': 'পরিচয় নবায়ন করা যায়নি',
      'openvpn_renewal_unexpected': 'OpenVPN নবায়ন করা যায়নি',
      'location_migration_blocked': 'অবস্থান পরিবর্তন আটকে গেছে',
      'location_migration_slow': 'অবস্থান পরিবর্তন এখনও চলছে',
      'location_migration_conflict': 'অবস্থান পরিবর্তন রিফ্রেশ করতে হবে',
      'location_migration_verification_failed':
          'অবস্থান পরিবর্তন নিশ্চিত হয়নি',
      'location_migration_device_changed':
          'অবস্থান পরিবর্তনের সময় ডিভাইস বদলেছে',
      'tunnel_stop_failed': 'অবস্থান পরিবর্তন উপলব্ধ নেই',
      'device_clock_ahead': 'ডিভাইসের ঘড়ি এগিয়ে আছে',
      'stealth_preference_unavailable': 'Stealth উপলভ্য নয়',
      'stealth_update_required': 'Stealth-এর জন্য আপডেট প্রয়োজন',
      'other': 'কাজটি সম্পন্ন করা যায়নি',
    });
    return '$_temp0';
  }

  @override
  String notice_controller_message(String code, String target) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'account_created_email_unavailable':
          'অ্যাকাউন্ট তৈরি হয়েছে, কিন্তু যাচাইকরণ ইমেল পাঠানো যায়নি। অ্যাপ থেকে ইমেলটি আবার পাঠান।',
      'password_reset_sent':
          'আপনার অনুরোধ পাওয়া গেছে। এই ঠিকানার সঙ্গে কোনো অ্যাকাউন্ট মিললে আপনি একটি ইমেল পেতে পারেন। অনুগ্রহ করে স্প্যাম ফোল্ডারটিও দেখুন।',
      'verification_email_sent':
          'একটি নতুন যাচাইকরণ ইমেল এইমাত্র পাঠানো হয়েছে।',
      'location_migration_pending':
          'অবস্থান পরিবর্তনের প্রস্তুতি এখনও চলছে (গন্তব্য: $target)। ডিভাইস নতুন করে তৈরি না করেই আপনি এটি আবার শুরু করতে পারেন।',
      'vpn_sign_in_required':
          'VPN শুরু করার আগে আপনার অ্যাকাউন্টে সাইন ইন করুন।',
      'protocol_unavailable_at_location':
          'নির্বাচিত প্রোটোকলটি এই অবস্থানে পাওয়া যাচ্ছে না। অবস্থানগুলো রিফ্রেশ করুন অথবা অন্য একটি প্রোটোকল বেছে নিন।',
      'vpn_permission_denied':
          'Android VPN-এর অনুমতি প্রত্যাখ্যান করেছে। আবার সংযোগ শুরু করুন এবং সিস্টেমের অনুরোধটি গ্রহণ করুন।',
      'vpn_permission_other_vpn':
          'অন্য একটি VPN অ্যাপ সক্রিয় থাকায় Android FuzeVPN-কে VPN-এর অনুমতি দেয়নি। সেটি সর্বদা-চালু VPN হিসেবে সেট করা থাকলে Android-এর VPN সেটিংসে তা বন্ধ করুন, তারপর আবার চেষ্টা করুন।',
      'revoked_identity_device_limit':
          'এই ডিভাইসের VPN অ্যাক্সেস সরানো হয়েছে এবং ডিভাইসের সীমা পূর্ণ হয়েছে। অ্যাকাউন্ট → আমার ডিভাইস পরিচালনা করুন থেকে একটি ডিভাইস সরান।',
      'tunnel_start_unexpected':
          'একটি অপ্রত্যাশিত ত্রুটির কারণে টানেল প্রস্তুতি বাধাগ্রস্ত হয়েছে। ডায়াগনস্টিক কোড দেখুন এবং আবার চেষ্টা করুন।',
      'flutter_disconnect_timeout':
          'Android নির্ধারিত সময়ে VPN বন্ধ হওয়া নিশ্চিত করেনি। আবার বন্ধ করার চেষ্টা করুন।',
      'flutter_disconnect_unexpected':
          'একটি অপ্রত্যাশিত ত্রুটির কারণে টানেল বন্ধ হওয়া নিশ্চিত করা যায়নি।',
      'device_revoked': 'ডিভাইসের VPN অ্যাক্সেস প্রত্যাহার করা হয়েছে।',
      'revoke_unexpected':
          'ডিভাইসটি সরানো যায়নি। তালিকা রিফ্রেশ করে আবার চেষ্টা করুন।',
      'identity_renewal_unexpected':
          'নতুন VPN পরিচয় তৈরি করা যায়নি। ডিভাইস রিফ্রেশ করে আবার চেষ্টা করুন।',
      'openvpn_renewal_unexpected':
          'OpenVPN প্রোফাইল নবায়ন করা যায়নি। আবার চেষ্টা করুন অথবা ডায়াগনস্টিক কোড দেখুন।',
      'location_migration_blocked':
          'সার্ভার এখন এই পরিবর্তনটি সম্পন্ন করতে পারছে না। ডিভাইস এবং এর স্থানীয় পরিচয় সংরক্ষিত রাখা হয়েছে।',
      'location_migration_slow':
          'সার্ভার এখনও অবস্থান পরিবর্তনের প্রস্তুতি নিচ্ছে (গন্তব্য: $target)। কিছুক্ষণ পর “আবার শুরু করুন” ব্যবহার করুন।',
      'location_migration_conflict':
          'ডিভাইসগুলো রিফ্রেশ করুন, তারপর আবার অবস্থান পরিবর্তনের চেষ্টা করুন।',
      'location_migration_verification_failed':
          'সার্ভার নতুন অবস্থানটি নিশ্চিত করেনি। আগের স্থানীয় পরিচয় সংরক্ষিত রাখা হয়েছে।',
      'location_migration_device_changed':
          'সার্ভার যে ডিভাইসটি ফেরত দিয়েছে, সেটি আর পরিবর্তনাধীন ডিভাইসের সঙ্গে মেলে না। আবার চেষ্টা করার আগে ডিভাইস রিফ্রেশ করুন।',
      'tunnel_stop_failed':
          'নতুন সংযোগের আগে পূর্ববর্তী টানেলটি সম্পূর্ণভাবে বন্ধ করা প্রয়োজন।',
      'device_clock_ahead':
          'এই ডিভাইসের ঘড়ি সম্ভবত এগিয়ে আছে। সাইন ইন অবস্থায় থাকতে স্বয়ংক্রিয় তারিখ ও সময় চালু করুন।',
      'stealth_preference_unavailable':
          'Stealth এখন উপলভ্য নেই। আবার চেষ্টা করুন বা অন্য প্রোটোকল বেছে নিন।',
      'stealth_update_required':
          'Stealth-এর জন্য FuzeVPN-এর নতুন সংস্করণ দরকার। Google Play থেকে অ্যাপটি আপডেট করুন।',
      'other':
          'কাজটি সম্পন্ন করা যায়নি। আবার চেষ্টা করুন অথবা ডায়াগনস্টিক কোডটি সহায়তা টিমকে পাঠান।',
    });
    return '$_temp0';
  }

  @override
  String notice_api_title(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'unauthorized': 'সেশনের মেয়াদ শেষ হয়েছে',
      'invalid_credentials': 'সাইন ইন ব্যর্থ হয়েছে',
      'email_verification_required': 'ইমেল নিশ্চিত করা প্রয়োজন',
      'verification_email_cooldown': 'ইমেল ইতিমধ্যে পাঠানো হয়েছে',
      'rate_limited': 'অনেকবার চেষ্টা করা হয়েছে',
      'invalid_registration': 'তথ্য সংশোধন করতে হবে',
      'email_exists': 'অ্যাকাউন্ট ইতিমধ্যে আছে',
      'invalid_profile': 'প্রোফাইল অবৈধ',
      'invalid_device': 'ডিভাইস অবৈধ',
      'invalid_location': 'অবস্থান উপলব্ধ নেই',
      'device_limit': 'ডিভাইসের সীমা পূর্ণ হয়েছে',
      'device_exists': 'VPN পরিচয় ইতিমধ্যে ব্যবহৃত হচ্ছে',
      'device_identity_revoked': 'VPN পরিচয় নবায়ন করতে হবে',
      'device_location_locked': 'অবস্থান পরিবর্তন রিফ্রেশ করতে হবে',
      'location_migration_pending': 'অবস্থান পরিবর্তন চলছে',
      'location_migration_blocked': 'অবস্থান পরিবর্তন আটকে গেছে',
      'target_ca_mismatch': 'অসামঞ্জস্যপূর্ণ OpenVPN সার্ভার',
      'location_migration_conflict': 'অবস্থান পরিবর্তন রিফ্রেশ করতে হবে',
      'server_full': 'সার্ভার পূর্ণ',
      'capacity_unavailable': 'অবস্থান সাময়িকভাবে উপলব্ধ নেই',
      'target_unavailable': 'সার্ভার সাময়িকভাবে উপলব্ধ নেই',
      'not_found': 'আইটেম পাওয়া যায়নি',
      'invalid_openvpn_csr': 'OpenVPN পরিচয় অবৈধ',
      'openvpn_profile_exists': 'OpenVPN প্রোফাইল ইতিমধ্যে আছে',
      'openvpn_profile_revoked': 'OpenVPN প্রোফাইল প্রত্যাহার করা হয়েছে',
      'openvpn_operation_pending': 'OpenVPN অপারেশন চলছে',
      'openvpn_operation_terminal': 'OpenVPN অপারেশন বাধাগ্রস্ত হয়েছে',
      'openvpn_address_unavailable': 'OpenVPN ঠিকানা উপলব্ধ নেই',
      'openvpn_profile_conflict': 'OpenVPN কনফ্লিক্ট',
      'openvpn_signer_unavailable': 'OpenVPN উপলব্ধ নেই',
      'email_delivery_unavailable': 'ইমেল পরিষেবা উপলব্ধ নেই',
      'invalid_token': 'অবৈধ লিংক',
      'network_unavailable': 'ইন্টারনেট সংযোগ নেই',
      'invalid_json': 'অবৈধ অনুরোধ',
      'invalid_api_response': 'অবৈধ সার্ভার প্রতিক্রিয়া',
      'ipv6_unavailable': 'IPv6 উপলব্ধ নেই',
      'invalid_ip_families': 'নেটওয়ার্ক কনফিগারেশন প্রত্যাখ্যাত হয়েছে',
      'openvpn_renewal_expired': 'OpenVPN সার্টিফিকেটের মেয়াদ শেষ হয়েছে',
      'network_offline': 'ইন্টারনেট সংযোগ নেই',
      'network_captive_portal': 'নেটওয়ার্কে সাইন ইন প্রয়োজন',
      'network_unvalidated': 'ইন্টারনেটবিহীন নেটওয়ার্ক',
      'api_unreachable': 'FuzeVPN সাড়া দিচ্ছে না',
      'guest_checkout_pending': 'পেমেন্ট প্রক্রিয়া চলছে',
      'guest_claim_pending': 'কেনাকাটা সম্পূর্ণ করা বাকি',
      'other': 'পরিষেবা উপলব্ধ নেই',
    });
    return '$_temp0';
  }

  @override
  String notice_api_message(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'unauthorized': 'আপনার সেশনের মেয়াদ শেষ হয়েছে। আবার সাইন ইন করুন।',
      'invalid_credentials': 'ইমেল ঠিকানা বা পাসওয়ার্ড ভুল।',
      'email_verification_required':
          'VPN ডিভাইস যোগ করার আগে আপনার ইমেল ঠিকানা নিশ্চিত করুন।',
      'invalid_registration': 'অনুরোধ করা তথ্য ও সম্মতিগুলো পরীক্ষা করুন।',
      'email_exists': 'এই ইমেল ঠিকানা দিয়ে ইতিমধ্যে একটি অ্যাকাউন্ট আছে।',
      'invalid_profile': 'আপনার প্রোফাইলের তথ্য পরীক্ষা করুন।',
      'invalid_device': 'এই ডিভাইসের নাম বা স্থানীয় পরিচয় অবৈধ।',
      'invalid_location': 'অবস্থানের তালিকা রিফ্রেশ করে আবার চেষ্টা করুন।',
      'device_limit':
          'অন্য একটি ডিভাইস যোগ করার আগে বিদ্যমান একটি ডিভাইস সরান।',
      'device_exists':
          'এই VPN পরিচয় ইতিমধ্যে অন্য একটি অ্যাকাউন্টের সঙ্গে যুক্ত।',
      'device_identity_revoked':
          'এই পরিচয়টি সরিয়ে দেওয়া হয়েছে। একটি নতুন স্থানীয় পরিচয় তৈরি করতে হবে।',
      'device_location_locked':
          'এই ডিভাইসের অবস্থান সম্প্রতি বদলেছে। অ্যাপটি চলমান পরিবর্তনটি আবার শুরু করবে।',
      'location_migration_pending': 'একটি অবস্থান পরিবর্তন ইতিমধ্যে চলছে।',
      'location_migration_blocked':
          'অবস্থান পরিবর্তনের জন্য সার্ভারের হস্তক্ষেপ প্রয়োজন। পরে আবার চেষ্টা করুন বা সহায়তা টিমের সঙ্গে যোগাযোগ করুন।',
      'target_ca_mismatch':
          'এই সার্ভারটি এখনও বর্তমান OpenVPN প্রোফাইলের সঙ্গে সামঞ্জস্যপূর্ণ নয়।',
      'location_migration_conflict':
          'ডিভাইসগুলো রিফ্রেশ করুন, তারপর আবার অবস্থান পরিবর্তনের চেষ্টা করুন।',
      'server_full':
          'এই অবস্থানে সংযোগের সীমা পূর্ণ হয়েছে। অন্য একটি অবস্থান বেছে নিন বা পরে আবার চেষ্টা করুন।',
      'capacity_unavailable':
          'এই মুহূর্তে এই অবস্থান উপলব্ধ কি না তা নিশ্চিত করা যাচ্ছে না। অন্য একটি অবস্থান বেছে নিন বা পরে আবার চেষ্টা করুন।',
      'target_unavailable': 'এই সার্ভারটি সাময়িকভাবে উপলব্ধ নেই।',
      'not_found': 'এই আইটেমটি আর আপনার অ্যাকাউন্টে উপলব্ধ নেই।',
      'invalid_openvpn_csr': 'স্বয়ংক্রিয় বা WireGuard বেছে নিন।',
      'openvpn_profile_exists':
          'এই ডিভাইসের জন্য ইতিমধ্যে একটি OpenVPN প্রোফাইল আছে।',
      'openvpn_profile_revoked': 'চালিয়ে যেতে OpenVPN প্রোফাইল নবায়ন করুন।',
      'openvpn_operation_pending':
          'পরিবর্তনটি এখনও কার্যকর হচ্ছে। পরে আবার চেষ্টা করুন।',
      'openvpn_operation_terminal': 'স্বয়ংক্রিয় বা WireGuard বেছে নিন।',
      'openvpn_address_unavailable':
          'এই মুহূর্তে কোনো OpenVPN ঠিকানা উপলব্ধ নেই।',
      'openvpn_profile_conflict':
          'প্রোফাইলটি বদলে গেছে। ডিভাইসগুলো রিফ্রেশ করে আবার চেষ্টা করুন।',
      'openvpn_signer_unavailable': 'OpenVPN পরিষেবাটি সাময়িকভাবে উপলব্ধ নেই।',
      'email_delivery_unavailable':
          'ইমেলটি পাঠানো যায়নি। পরে আবার চেষ্টা করুন।',
      'invalid_token':
          'এই লিংকটি অবৈধ বা এর মেয়াদ শেষ হয়ে গেছে। একটি নতুন লিংকের অনুরোধ করুন।',
      'network_unavailable':
          'আপনার ইন্টারনেট সংযোগ পরীক্ষা করে আবার চেষ্টা করুন।',
      'invalid_json': 'আপনার দেওয়া তথ্য পরীক্ষা করে আবার চেষ্টা করুন।',
      'invalid_api_response':
          'সার্ভার একটি অপ্রত্যাশিত প্রতিক্রিয়া দিয়েছে। পরে আবার চেষ্টা করুন।',
      'ipv6_unavailable':
          'এই মুহূর্তে সার্ভার IPv6 সক্রিয় করতে পারছে না। পরে আবার চেষ্টা করুন।',
      'invalid_ip_families':
          'টানেল কনফিগারেশন অসম্পূর্ণ বা অনুমোদিত ঠিকানার সঙ্গে মেলে না। অ্যাপ থেকে আবার চেষ্টা করুন।',
      'openvpn_renewal_expired':
          'OpenVPN সার্টিফিকেটের মেয়াদ শেষ হয়ে গেছে। এটি নবায়ন করতে অ্যাপে নতুন সংযোগ শুরু করুন।',
      'network_offline': 'Wi-Fi বা মোবাইল ডেটা পরীক্ষা করে আবার চেষ্টা করুন।',
      'network_captive_portal':
          'এই নেটওয়ার্ক তার ওয়েব পেজে সাইন ইন করতে বলছে। সাইন ইন করে আবার চেষ্টা করুন।',
      'network_unvalidated':
          'মনে হচ্ছে এই নেটওয়ার্ক ইন্টারনেটে অ্যাক্সেস দেয় না। অন্য নেটওয়ার্ক চেষ্টা করুন।',
      'api_unreachable':
          'এই নেটওয়ার্ক থেকে FuzeVPN সাড়া দিচ্ছে না। পরে আবার চেষ্টা করুন বা অন্য নেটওয়ার্ক ব্যবহার করুন।',
      'guest_checkout_pending':
          'এই ঠিকানার জন্য ওয়েবসাইটে একটি পেমেন্ট প্রক্রিয়া চলছে। সেটি শেষ হলে আবার চেষ্টা করুন।',
      'guest_claim_pending':
          'ওয়েবসাইটে করা একটি কেনাকাটা এই ঠিকানার জন্য সম্পূর্ণ হওয়ার অপেক্ষায় আছে। ইমেলে পাওয়া লিঙ্কটি খুলুন অথবা সহায়তা দলের সঙ্গে যোগাযোগ করুন।',
      'other': 'একটি সার্ভার ত্রুটি ঘটেছে। পরে আবার চেষ্টা করুন।',
    });
    return '$_temp0';
  }

  @override
  String get notice_apiUnreachable_stealth =>
      'এই নেটওয়ার্ক থেকে FuzeVPN সাড়া দিচ্ছে না। তবুও সংযোগ করতে স্বয়ংক্রিয় বা Stealth প্রোটোকল বেছে নিন।';

  @override
  String get notice_retryLater => 'কিছুক্ষণ পরে আবার চেষ্টা করুন।';

  @override
  String notice_retryAfter(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds সেকেন্ড পরে আবার চেষ্টা করুন।',
      one: '$seconds সেকেন্ড পরে আবার চেষ্টা করুন।',
    );
    return '$_temp0';
  }

  @override
  String notice_retryAfterMinutes(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes মিনিট পরে আবার চেষ্টা করুন।',
      one: '$minutes মিনিট পরে আবার চেষ্টা করুন।',
    );
    return '$_temp0';
  }

  @override
  String notice_retryAfterHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours ঘণ্টা পরে আবার চেষ্টা করুন।',
      one: '$hours ঘণ্টা পরে আবার চেষ্টা করুন।',
    );
    return '$_temp0';
  }

  @override
  String notice_native_title(String code, String protocol) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'system_vpn_resume_unavailable': 'সিস্টেম VPN পুনরায় শুরু করা যাচ্ছে না',
      'system_vpn_resume_corrupt': 'সিস্টেম VPN পুনরায় শুরুর তথ্য অবৈধ',
      'system_vpn_resume_session_invalid': 'VPN পুনরায় শুরুর সেশন অবৈধ',
      'system_vpn_resume_identity_changed': 'VPN পরিচয় পরিবর্তিত হয়েছে',
      'system_vpn_resume_identity_invalid': 'VPN পুনরায় শুরুর পরিচয় অবৈধ',
      'system_vpn_resume_storage_failed':
          'VPN পুনরায় শুরুর স্টোরেজ উপলব্ধ নেই',
      'system_vpn_resume_network_timeout':
          'VPN পুনরায় শুরু করার জন্য নেটওয়ার্ক নেই',
      'system_vpn_resume_blocked': 'VPN পুনরায় শুরু ব্লক করা হয়েছে',
      'system_vpn_resume_failed': 'VPN পুনরায় শুরু ব্যর্থ হয়েছে',
      'system_vpn_resume_error_invalid': 'VPN পুনরায় শুরুর ত্রুটি অবৈধ',
      'wireguard_identity_store_failed': 'WireGuard পরিচয় সংরক্ষণ করা যায়নি',
      'wireguard_identity_unavailable': 'WireGuard পরিচয় উপলব্ধ নেই',
      'vpn_host_destroyed': 'Android VPN হোস্ট বন্ধ হয়েছে',
      'vpn_host_unavailable': 'Android VPN হোস্ট উপলব্ধ নেই',
      'vpn_permission_required': 'VPN-এর অনুমতি প্রয়োজন',
      'vpn_permission_denied': 'VPN-এর অনুমতি প্রত্যাখ্যান করা হয়েছে',
      'vpn_permission_other_vpn': 'অন্য একটি VPN সক্রিয় আছে',
      'vpn_permission_request_failed': 'অনুমতির অনুরোধ করা যায়নি',
      'wireguard_foreground_service_unavailable':
          'WireGuard পরিষেবা উপলব্ধ নেই',
      'wireguard_identity_invalid': 'স্থানীয় WireGuard কী অবৈধ',
      'wireguard_identity_in_use': 'WireGuard পরিচয় ইতিমধ্যে ব্যবহৃত হচ্ছে',
      'wireguard_configuration_invalid': 'WireGuard কনফিগারেশন অবৈধ',
      'wireguard_operation_pending': 'WireGuard অপারেশন এখনও সক্রিয়',
      'wireguard_start_failed': '$protocol শুরু প্রত্যাখ্যাত',
      'wireguard_stop_timeout': 'WireGuard বন্ধ নিশ্চিত হয়নি',
      'wireguard_handshake_timeout': '$protocol সাড়া দেয়নি',
      'openvpn_connection_timeout': 'OpenVPN সাড়া দেয়নি',
      'openvpn_core_unavailable': 'OpenVPN ইঞ্জিন উপলব্ধ নেই',
      'openvpn_operation_pending': 'OpenVPN সেশন এখনও সক্রিয়',
      'openvpn_stop_timeout': 'OpenVPN বন্ধ নিশ্চিত হয়নি',
      'openvpn_profile_unavailable': 'স্থানীয় OpenVPN প্রোফাইল অনুপস্থিত',
      'openvpn_native_failed': 'নেটিভ OpenVPN কল বাধাগ্রস্ত হয়েছে',
      'openvpn_key_generation_failed': 'OpenVPN P-256 কী তৈরি করা যায়নি',
      'openvpn_csr_generation_failed': 'OpenVPN CSR তৈরি করা যায়নি',
      'openvpn_identity_store_failed': 'OpenVPN পরিচয় সংরক্ষণ করা যায়নি',
      'openvpn_identity_clear_failed': 'OpenVPN অপসারণ অসম্পূর্ণ',
      'openvpn_identity_in_use': 'OpenVPN পরিচয় এখনও ব্যবহৃত হচ্ছে',
      'openvpn_tls_verification_required': 'OpenVPN TLS যাচাইকরণ অনুপস্থিত',
      'openvpn_cipher_invalid': 'OpenVPN সাইফার অবৈধ',
      'openvpn_profile_rejected': 'OpenVPN প্রোফাইল প্রত্যাখ্যাত',
      'openvpn_identity_inconsistent': 'OpenVPN পরিচয় অসামঞ্জস্যপূর্ণ',
      'tls_handshake_failed': 'OpenVPN নেগোসিয়েশন প্রত্যাখ্যাত',
      'tls_alert_unknown_ca': 'OpenVPN ক্লায়েন্ট সার্টিফিকেট চেনা যায়নি',
      'tls_alert_bad_certificate':
          'OpenVPN ক্লায়েন্ট সার্টিফিকেট প্রত্যাখ্যাত',
      'tls_alert_unsupported_certificate':
          'সমর্থিত নয় এমন OpenVPN সার্টিফিকেট',
      'tls_client_certificate_required':
          'OpenVPN ক্লায়েন্ট সার্টিফিকেট প্রয়োজন',
      'tls_alert_misc': 'OpenVPN TLS সতর্কবার্তা',
      'tls_signature_algorithm_rejected': 'সমর্থিত নয় এমন OpenVPN স্বাক্ষর',
      'tls_handshake_rejected': 'OpenVPN TLS নেগোসিয়েশন প্রত্যাখ্যাত',
      'tls_version_rejected': 'অসামঞ্জস্যপূর্ণ OpenVPN TLS সংস্করণ',
      'tls_certificate_expired': 'TLS সার্টিফিকেটের মেয়াদ শেষ হয়েছে',
      'tls_certificate_revoked': 'TLS সার্টিফিকেট প্রত্যাহার করা হয়েছে',
      'transport_failed': 'OpenVPN সার্ভারে পৌঁছানো যাচ্ছে না',
      'tun_configuration_rejected': 'OpenVPN ইন্টারফেস তৈরি করা যায়নি',
      'tun_setup_failed': 'OpenVPN TUN সেটআপ ব্যর্থ হয়েছে',
      'tun_interface_create_failed': 'OpenVPN ইন্টারফেস তৈরি ব্যর্থ হয়েছে',
      'tun_interface_disabled': 'OpenVPN ইন্টারফেস নিষ্ক্রিয় করা হয়েছে',
      'tun_halted': 'OpenVPN ইন্টারফেস বাধাগ্রস্ত হয়েছে',
      'tun_already_established': 'OpenVPN ইন্টারফেস ইতিমধ্যে খোলা আছে',
      'tun_addresses_missing': 'OpenVPN ঠিকানা অনুপস্থিত',
      'tun_routes_missing': 'OpenVPN রুট অনুপস্থিত',
      'tun_dns_missing': 'OpenVPN DNS অনুপস্থিত',
      'tun_permission_revoked': 'VPN-এর অনুমতি প্রত্যাহার করা হয়েছে',
      'tun_establish_returned_null': 'Android VPN ইন্টারফেস প্রত্যাখ্যান করেছে',
      'openvpn_service_start_failed': 'OpenVPN পরিষেবা উপলব্ধ নেই',
      'openvpn_operation_timeout': 'OpenVPN কলের সময়সীমা শেষ',
      'openvpn_start_failed': 'OpenVPN শুরু প্রত্যাখ্যাত',
      'openvpn_connection_failed': 'OpenVPN সংযোগ বাধাগ্রস্ত হয়েছে',
      'openvpn_core_status_error': 'OpenVPN ইঞ্জিন ত্রুটিসহ শেষ হয়েছে',
      'openvpn_stopped_before_connected':
          'সংযুক্ত হওয়ার আগেই OpenVPN বন্ধ হয়েছে',
      'openvpn_auth_failed': 'OpenVPN প্রমাণীকরণ প্রত্যাখ্যাত',
      'openvpn_client_setup_failed': 'OpenVPN ক্লায়েন্ট সেটআপ ব্যর্থ হয়েছে',
      'openvpn_client_halted': 'OpenVPN ক্লায়েন্ট বাধাগ্রস্ত হয়েছে',
      'openvpn_client_restart': 'OpenVPN পুনরায় শুরুর অনুরোধ করা হয়েছে',
      'openvpn_inactive_timeout': 'OpenVPN দীর্ঘ সময় নিষ্ক্রিয় ছিল',
      'openvpn_session_expired': 'OpenVPN সেশনের মেয়াদ শেষ হয়েছে',
      'openvpn_credentials_required': 'সমর্থিত নয় এমন OpenVPN প্রমাণীকরণ',
      'openvpn_proxy_failed': 'OpenVPN মধ্যবর্তী ট্রান্সপোর্ট ব্যর্থ হয়েছে',
      'openvpn_compression_failed': 'OpenVPN কম্প্রেশন প্রত্যাখ্যাত',
      'openvpn_ntlm_crypto_unavailable': 'OpenVPN NTLM এনক্রিপশন উপলব্ধ নেই',
      'openvpn_feature_unsupported': 'সমর্থিত নয় এমন OpenVPN ফিচার',
      'network_unavailable': 'ইন্টারনেট সংযোগ নেই',
      'network_lost': 'নেটওয়ার্ক উপলব্ধ নেই',
      'certificate_validation_failed': 'সার্ভার সার্টিফিকেট প্রত্যাখ্যাত',
      'openvpn_certificate_expired': 'OpenVPN সার্টিফিকেটের মেয়াদ শেষ হয়েছে',
      'tunnel_active_for_another_account':
          'অন্য অ্যাকাউন্টের টানেল এখনও সক্রিয়',
      'tunnel_already_active': 'নেটিভ টানেল ইতিমধ্যে সক্রিয়',
      'tunnel_stop_timeout': '$protocol বন্ধ নিশ্চিত হয়নি',
      'tunnel_stop_failed': 'VPN সেশন এখনও সক্রিয়',
      'tunnel_disconnected': '$protocol বাধাগ্রস্ত হয়েছে',
      'native_bridge_unavailable': 'Android ব্রিজ উপলব্ধ নেই',
      'native_operation_failed': 'Android অপারেশন বাধাগ্রস্ত হয়েছে',
      'invalid_arguments': 'VPN প্যারামিটার অসম্পূর্ণ',
      'invalid_account_id': 'VPN অ্যাকাউন্ট অবৈধ',
      'invalid_device_id': 'ডিভাইস শনাক্তকারী অবৈধ',
      'storage_key_not_allowed': 'স্টোরেজ কী প্রত্যাখ্যাত',
      'secure_storage_read_failed': 'নিরাপদ স্টোরেজ থেকে পড়া যায়নি',
      'secure_storage_write_failed': 'নিরাপদ স্টোরেজে লেখা যায়নি',
      'key_generation_failed': 'WireGuard কী তৈরি করা যায়নি',
      'csr_generation_failed': 'OpenVPN CSR তৈরি করা যায়নি',
      'openvpn_recovery_exhausted':
          'OpenVPN পুনরুদ্ধার ইতিমধ্যে ব্যবহৃত হয়েছে',
      'openvpn_recovery_failed': 'OpenVPN পুনরুদ্ধার ব্যর্থ হয়েছে',
      'openvpn_renewal_required': 'OpenVPN সার্টিফিকেট নবায়ন প্রয়োজন',
      'openvpn_renewal_rate_limited': 'অনেকবার চেষ্টা করা হয়েছে',
      'stealth_entries_unavailable': 'Stealth প্রস্তুত নয়',
      'stealth_engine_unavailable': 'Stealth উপলভ্য নয়',
      'stealth_handshake_timeout': 'Stealth সাড়া দেয়নি',
      'cached_profile_unavailable': 'কোনো সংরক্ষিত সংযোগ নেই',
      'start_requires_app': 'অ্যাপ থেকে সংযোগ শুরু করুন',
      'other': 'শ্রেণিবদ্ধ নয় এমন নেটিভ VPN ত্রুটি',
    });
    return '$_temp0';
  }

  @override
  String notice_native_message(String code, String protocol) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'system_vpn_resume_unavailable':
          'Android পুনরায় শুরু করা যায় এমন কোনো VPN সেশন খুঁজে পাচ্ছে না। অ্যাপে নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_corrupt':
          'সংরক্ষিত VPN পুনরায় শুরুর ডেটা অবৈধ, তাই এটি ব্যবহার করা হবে না। নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_session_invalid':
          'সংরক্ষিত সেশন দিয়ে আর VPN পুনরায় শুরু করা যাবে না। অ্যাপে আবার সাইন ইন করুন।',
      'system_vpn_resume_identity_changed':
          'স্থানীয় VPN পরিচয় পরিবর্তিত হয়েছে। পুনরায় শুরু বন্ধ করা হয়েছে; নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_identity_invalid':
          'পুনরায় শুরুর জন্য পরিচয় অবৈধ। নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_storage_failed':
          'Android এনক্রিপ্টেড পুনরায় শুরুর ডেটা পড়তে বা আপডেট করতে পারেনি। নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_network_timeout':
          'VPN পুনরায় শুরু করার জন্য Android সময়মতো নেটওয়ার্ক খুঁজে পায়নি। নেটওয়ার্ক পাওয়া গেলে আবার চেষ্টা করুন।',
      'system_vpn_resume_blocked':
          'VPN পুনরায় শুরু করা ব্লক করা হয়েছে। Android সেটিংস দেখুন, তারপর নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_failed':
          'Android VPN পুনরায় শুরু ব্যর্থ হয়েছে। অ্যাপে নতুন সংযোগ শুরু করুন।',
      'system_vpn_resume_error_invalid':
          'Android পুনরায় শুরু সংক্রান্ত এমন একটি ত্রুটি ফেরত দিয়েছে যা কাজে লাগানো যায় না। নতুন সংযোগ শুরু করুন।',
      'wireguard_identity_store_failed':
          'Android এই অ্যাকাউন্টের এনক্রিপ্টেড WireGuard পরিচয় সংরক্ষণ করতে পারেনি।',
      'wireguard_identity_unavailable':
          'এই সংযোগের জন্য ব্যবহারযোগ্য কোনো WireGuard পরিচয় পাওয়া যাচ্ছে না।',
      'vpn_host_destroyed':
          'VPN চালানো Android উপাদানটি বন্ধ হয়েছে। নতুন সংযোগ শুরু করুন।',
      'vpn_host_unavailable':
          'Android VPN চালানো উপাদানটি তৈরি করতে পারছে না। VPN সেটিংস দেখে আবার চেষ্টা করুন।',
      'openvpn_renewal_required':
          'OpenVPN সার্টিফিকেট স্বয়ংক্রিয়ভাবে নবায়ন করা যায়নি। অ্যাপে নতুন সংযোগ শুরু করুন।',
      'openvpn_recovery_failed':
          'স্বয়ংক্রিয় পুনরুদ্ধার ব্যর্থ হয়েছে। অ্যাপে নতুন সংযোগ শুরু করুন।',
      'openvpn_recovery_exhausted':
          'স্বয়ংক্রিয় পুনরুদ্ধার ইতিমধ্যে ব্যবহার করা হয়েছে। অ্যাপে নতুন সংযোগ শুরু করুন।',
      'vpn_permission_required':
          'টানেল শুরু করার আগে Android-এর নতুন VPN অনুমতি প্রয়োজন।',
      'vpn_permission_denied':
          'চালিয়ে যেতে Android-এর অনুরোধে FuzeVPN-কে অনুমতি দিন।',
      'vpn_permission_other_vpn':
          'অন্য একটি VPN অ্যাপ সক্রিয় থাকায় Android FuzeVPN-কে VPN-এর অনুমতি দেয়নি। সেটি সর্বদা-চালু VPN হিসেবে সেট করা থাকলে Android-এর VPN সেটিংসে তা বন্ধ করুন, তারপর আবার চেষ্টা করুন।',
      'vpn_permission_request_failed':
          'Android VPN অনুমতির স্ক্রিন খুলতে পারেনি।',
      'wireguard_foreground_service_unavailable':
          'Android WireGuard পরিষেবাটিকে ফোরগ্রাউন্ডে চালিয়ে রাখতে পারেনি।',
      'wireguard_identity_invalid':
          'এই অ্যাকাউন্টের এনক্রিপ্টেড WireGuard কী পড়া যাচ্ছে না বা এটি অবৈধ।',
      'wireguard_identity_in_use':
          'অন্য একটি অপারেশন এখনও এই অ্যাকাউন্টের WireGuard কী ব্যবহার করছে।',
      'wireguard_configuration_invalid':
          'প্রাপ্ত WireGuard ঠিকানা, DNS, সার্ভার কী বা রুট অবৈধ।',
      'wireguard_operation_pending':
          'আগের WireGuard অপারেশন এখনও তার নেটিভ পরিষেবা মুক্ত করেনি।',
      'wireguard_start_failed':
          '$protocol ইঞ্জিন কনফিগারেশন সক্রিয় করা প্রত্যাখ্যান করেছে।',
      'wireguard_stop_timeout':
          'নির্ধারিত সময়ের মধ্যে WireGuard পরিষেবা VPN ইন্টারফেস মুক্ত করার বিষয়টি নিশ্চিত করেনি।',
      'wireguard_handshake_timeout':
          'সার্ভার সময়মতো সাড়া দেয়নি। অন্য প্রোটোকল বা অবস্থান ব্যবহার করে দেখুন।',
      'openvpn_connection_timeout':
          'নির্ধারিত সময়ের মধ্যে OpenVPN সার্ভারের সঙ্গে সংযোগ নিশ্চিত করেনি।',
      'openvpn_core_unavailable':
          'এই অ্যাপ সংস্করণে ব্যবহারযোগ্য কোনো OpenVPN ইঞ্জিন নেই।',
      'openvpn_operation_pending':
          'নেটিভ ইঞ্জিন এখনও আগের OpenVPN সেশন ধরে রেখেছে এবং দ্বিতীয় একটি সেশন তৈরি করতে অস্বীকার করছে।',
      'openvpn_stop_timeout':
          'নির্ধারিত সময়ের মধ্যে OpenVPN ইঞ্জিন নিশ্চিত করেনি যে এর নেটিভ সেশন বন্ধ হয়ে মুছে গেছে।',
      'openvpn_profile_unavailable':
          'এই সংযোগের জন্য যাচাইকৃত কোনো OpenVPN প্রোফাইল পড়া যাচ্ছে না।',
      'openvpn_native_failed':
          'একটি অ্যাপ ত্রুটির কারণে OpenVPN বাধাগ্রস্ত হয়েছে। আবার সংযুক্ত হওয়ার চেষ্টা করুন। সমস্যা চলতে থাকলে ডায়াগনস্টিকস চালান।',
      'openvpn_key_generation_failed':
          'Android Keystore এক্সপোর্ট করা যায় না এমন P-256 প্রাইভেট কী তৈরি বা পড়তে পারেনি।',
      'openvpn_csr_generation_failed':
          'Android Keystore কী OpenVPN সার্টিফিকেট অনুরোধে স্বাক্ষর করতে পারেনি।',
      'openvpn_identity_store_failed':
          'OpenVPN সার্টিফিকেট বা প্রোফাইল এনক্রিপ্টেড স্টোরেজে সংরক্ষণ করা যায়নি।',
      'openvpn_identity_clear_failed':
          'Android এই অ্যাকাউন্টের সম্পূর্ণ স্থানীয় OpenVPN পরিচয় মুছতে পারেনি।',
      'openvpn_identity_in_use':
          'একটি নেটিভ OpenVPN সেশন এখনও এই ডিভাইসের কী বা সার্টিফিকেট ব্যবহার করছে।',
      'openvpn_tls_verification_required':
          'প্রোফাইলে সার্ভার সার্টিফিকেট যাচাইকরণ স্পষ্টভাবে প্রয়োজন হিসেবে উল্লেখ নেই।',
      'openvpn_cipher_invalid':
          'সার্ভার এমন একটি এনক্রিপশন অ্যালগরিদম দিয়েছে যা অনুমোদিত তালিকায় নেই।',
      'openvpn_profile_rejected':
          'সার্ভার থেকে পাওয়া প্রোফাইলটি অসামঞ্জস্যপূর্ণ। এই ডিভাইসটি আবার তৈরি করে চেষ্টা করুন।',
      'openvpn_identity_inconsistent':
          'সার্টিফিকেটটি এই ডিভাইসের নিরাপদ পরিচয়ের সঙ্গে মেলে না। কোনো স্থানীয় প্রোফাইল প্রতিস্থাপন করা হয়নি।',
      'tls_handshake_failed':
          'সার্ভার TLS নেগোসিয়েশন প্রত্যাখ্যান করেছে। সমস্যা চলতে থাকলে প্রোফাইল আবার তৈরি করুন।',
      'tls_alert_unknown_ca':
          'সার্ভার এই ডিভাইস সার্টিফিকেটের কর্তৃপক্ষ চিনতে পারছে না। OpenVPN সার্ভার যাচাই করা প্রয়োজন।',
      'tls_alert_bad_certificate':
          'সার্ভার এই ডিভাইস সার্টিফিকেট প্রত্যাখ্যান করেছে। পুনরায় চেষ্টা করার আগে ডিভাইসটি আবার তৈরি করুন।',
      'tls_alert_unsupported_certificate':
          'Android-এর ব্যবহৃত নিরাপদ সার্টিফিকেট ধরনটি সার্ভার সমর্থন করে না।',
      'tls_client_certificate_required':
          'সার্ভারের একটি ক্লায়েন্ট সার্টিফিকেট প্রয়োজন, কিন্তু OpenVPN ইঞ্জিন একটি উপস্থাপন করতে পারেনি।',
      'tls_alert_misc':
          'সার্ভার সার্টিফিকেট ও সংস্করণ বিভাগের বাইরের একটি TLS সতর্কবার্তা পাঠিয়েছে।',
      'tls_signature_algorithm_rejected':
          'সার্ভার Android Keystore কী-এর ECDSA P-256 অ্যালগরিদম প্রত্যাখ্যান করেছে।',
      'tls_handshake_rejected':
          'সংযোগের আগেই সার্ভার TLS নেগোসিয়েশন বাধাগ্রস্ত করেছে।',
      'tls_version_rejected':
          'ক্লায়েন্ট ও সার্ভার কোনো অভিন্ন TLS সংস্করণ খুঁজে পায়নি।',
      'tls_certificate_expired':
          'সংযোগের সময় উপস্থাপিত সার্টিফিকেটের মেয়াদ শেষ হয়ে গেছে।',
      'tls_certificate_revoked':
          'সংযোগের সময় উপস্থাপিত সার্টিফিকেট প্রত্যাহার করা হয়েছে।',
      'transport_failed':
          'বর্তমান নেটওয়ার্কে OpenVPN সার্ভার সাড়া দিচ্ছে না। একটু পরে আবার চেষ্টা করুন।',
      'tun_configuration_rejected':
          'OpenVPN-এর অনুরোধ করা নেটওয়ার্ক কনফিগারেশন Android প্রত্যাখ্যান করেছে।',
      'tun_setup_failed':
          'Android ইন্টারফেস তৈরির আগে OpenVPN ইঞ্জিন নেটওয়ার্ক পরিকল্পনা প্রত্যাখ্যান করেছে।',
      'tun_interface_create_failed':
          'OpenVPN ইঞ্জিন Android VpnService থেকে TUN ইন্টারফেস পেতে পারেনি।',
      'tun_interface_disabled':
          'সংযোগের সময় Android বা OpenVPN ইঞ্জিন TUN ইন্টারফেস নিষ্ক্রিয় করেছে।',
      'tun_halted': 'OpenVPN ইঞ্জিন TUN ইন্টারফেস বন্ধ করার অনুরোধ পেয়েছে।',
      'tun_already_established':
          'একই সংযোগে OpenVPN দ্বিতীয় একটি ইন্টারফেসের অনুরোধ করেছে। নিরাপত্তার জন্য টানেলটি বন্ধ করা হয়েছে।',
      'tun_addresses_missing': 'সার্ভার ব্যবহারযোগ্য কোনো টানেল ঠিকানা দেয়নি।',
      'tun_routes_missing': 'সার্ভার ব্যবহারযোগ্য কোনো টানেল রুট দেয়নি।',
      'tun_dns_missing': 'সার্ভার ব্যবহারযোগ্য কোনো DNS সার্ভার দেয়নি।',
      'tun_permission_revoked':
          'সংযোগের সময় Android VPN অনুমতি প্রত্যাহার করেছে।',
      'tun_establish_returned_null':
          'Android ইন্টারফেস তৈরি করেনি; সাধারণত এর কারণ হলো অন্য একটি VPN এখনও সক্রিয় আছে।',
      'openvpn_service_start_failed':
          'Android OpenVPN ফোরগ্রাউন্ড পরিষেবা শুরু করতে পারেনি।',
      'openvpn_operation_timeout':
          'OpenVPN ইঞ্জিনের JNI কল সর্বোচ্চ সময়সীমা অতিক্রম করেছে।',
      'openvpn_start_failed':
          'Android পরিষেবা প্রস্তুত, কিন্তু OpenVPN ইঞ্জিন প্রোফাইল শুরু করা গ্রহণ করেনি।',
      'openvpn_connection_failed': 'অ্যাপে নতুন সংযোগ শুরু করুন।',
      'openvpn_core_status_error':
          'নেটিভ OpenVPN লুপ একটি ত্রুটি নিয়ে শেষ হয়েছে, এবং আরও নির্দিষ্ট কোনো সমাপ্তি ইভেন্ট পাওয়া যায়নি।',
      'openvpn_stopped_before_connected':
          'ইঞ্জিনের স্পষ্ট কোনো ত্রুটি ছাড়াই CONNECTED-এর আগে নেটিভ OpenVPN লুপ বন্ধ হয়ে গেছে।',
      'openvpn_auth_failed':
          'OpenVPN সার্ভার প্রোফাইলের প্রমাণীকরণ প্রত্যাখ্যান করেছে।',
      'openvpn_client_setup_failed':
          'নেটওয়ার্ক সংযোগের আগে OpenVPN ইঞ্জিন ক্লায়েন্ট চালু করতে পারেনি।',
      'openvpn_client_halted':
          'OpenVPN ইঞ্জিন ক্লায়েন্ট বন্ধের একটি চূড়ান্ত অনুরোধ পেয়েছে।',
      'openvpn_client_restart':
          'OpenVPN ইঞ্জিন তার ট্রান্সপোর্ট সেশন পুনরায় শুরু করার অনুরোধ করেছে।',
      'openvpn_inactive_timeout':
          'নিষ্ক্রিয়তার সময়সীমা শেষ হওয়ার পর OpenVPN ইঞ্জিন সেশনটি বন্ধ করে দিয়েছে।',
      'openvpn_session_expired':
          'সার্ভার জানিয়েছে যে OpenVPN সেশনের মেয়াদ শেষ হয়েছে।',
      'openvpn_credentials_required':
          'সার্ভার বা প্রক্সি এমন ইন্টারঅ্যাক্টিভ পরিচয়পত্র চাইছে যা এই সার্টিফিকেট প্রোফাইলের অংশ নয়।',
      'openvpn_proxy_failed':
          'OpenVPN ইঞ্জিন কনফিগার করা প্রক্সি বা রিলেতে ব্যর্থতার কথা জানিয়েছে।',
      'openvpn_compression_failed':
          'প্রোফাইল বা সার্ভার যে কম্প্রেশন মোড ঘোষণা করেছে, OpenVPN ইঞ্জিন তা প্রত্যাখ্যান করেছে।',
      'openvpn_ntlm_crypto_unavailable':
          'প্রোফাইল এমন NTLM এনক্রিপশন চাইছে যা এই সংস্করণে উপলব্ধ নেই।',
      'openvpn_feature_unsupported':
          'প্রোফাইল বা সার্ভারের জন্য এমন একটি ফিচার প্রয়োজন যা এই Android ক্লায়েন্টে নেই।',
      'network_unavailable':
          'কোনো ব্যবহারযোগ্য ফিজিক্যাল নেটওয়ার্ক উপলব্ধ নেই।',
      'network_lost': 'নেটওয়ার্ক হারিয়ে যাওয়ার পর টানেলটি বন্ধ করা হয়েছে।',
      'certificate_validation_failed':
          'OpenVPN সার্ভারের পরিচয় যাচাই করা যায়নি।',
      'openvpn_certificate_expired':
          'OpenVPN সার্টিফিকেটের মেয়াদ শেষ হয়ে গেছে। এটি নবায়ন করতে অ্যাপে নতুন সংযোগ শুরু করুন।',
      'tunnel_active_for_another_account':
          'এই সংযোগের আগে অন্য অ্যাকাউন্টের একটি টানেল বন্ধ হওয়া প্রয়োজন।',
      'tunnel_already_active':
          'Android জানাচ্ছে যে একটি আগের VPN সেশন এখনও ইন্টারফেসটি ব্যবহার করছে।',
      'tunnel_stop_timeout':
          'নির্ধারিত সময়ের মধ্যে $protocol ইঞ্জিন VPN ইন্টারফেস মুক্ত করার বিষয়টি নিশ্চিত করেনি।',
      'tunnel_stop_failed':
          'নতুন সংযোগের আগে পূর্ববর্তী টানেলটি সম্পূর্ণভাবে বন্ধ করা প্রয়োজন।',
      'tunnel_disconnected':
          'শুরু হওয়ার পর টানেল অপ্রত্যাশিতভাবে শেষ হয়ে গেছে বলে নেটিভ ইঞ্জিন জানিয়েছে।',
      'native_bridge_unavailable':
          'অ্যাপ Android VPN পরিষেবা অ্যাক্সেস করতে পারছে না। অ্যাপটি বন্ধ করে আবার খুলুন, তারপর আবার চেষ্টা করুন।',
      'native_operation_failed':
          'একটি অ্যাপ ত্রুটির কারণে VPN অপারেশন বাধাগ্রস্ত হয়েছে। আবার চেষ্টা করুন। সমস্যা চলতে থাকলে ডায়াগনস্টিকস চালান।',
      'invalid_arguments':
          'এই VPN অপারেশনের জন্য প্রয়োজনীয় তথ্য অসম্পূর্ণ। আবার চেষ্টা করুন। সমস্যা চলতে থাকলে ডায়াগনস্টিকস চালান।',
      'invalid_account_id':
          'নেটিভ অপারেশনটি একটি বৈধ অ্যাকাউন্ট শনাক্তকারীর সঙ্গে যুক্ত নয়।',
      'invalid_device_id':
          'নেটিভ ইঞ্জিনে পাঠানো ডিভাইস শনাক্তকারী অনুপস্থিত বা অবৈধ।',
      'storage_key_not_allowed':
          'Android ব্রিজ অনুমোদিত স্টোরেজ তালিকার বাইরের একটি কী ব্লক করেছে।',
      'secure_storage_read_failed':
          'Android Keystore এই অ্যাকাউন্টের স্থানীয় ডেটা ডিক্রিপ্ট করতে পারেনি।',
      'secure_storage_write_failed':
          'Android Keystore স্থানীয় ডেটা এনক্রিপ্ট বা সংরক্ষণ করতে পারেনি।',
      'key_generation_failed':
          'Android নিরাপদ স্টোরেজে WireGuard কী তৈরি বা পড়তে পারেনি।',
      'csr_generation_failed':
          'Android Keystore OpenVPN P-256 CSR তৈরি বা স্বাক্ষর করতে পারেনি।',
      'openvpn_renewal_rate_limited': 'আবার চেষ্টা করার আগে একটু অপেক্ষা করুন।',
      'stealth_entries_unavailable':
          'Stealth ব্যবহারের জন্য একটি সক্রিয় WireGuard প্রোফাইল প্রয়োজন। FuzeVPN-এর সঙ্গে যোগাযোগ করা গেলে আবার চেষ্টা করুন বা অন্য প্রোটোকল বেছে নিন।',
      'stealth_engine_unavailable':
          'এই ডিভাইসে Stealth চালু হতে পারছে না। স্বয়ংক্রিয় বা WireGuard বেছে নিন।',
      'stealth_handshake_timeout':
          'টানেল Stealth-এর মাধ্যমে সাড়া দেয়নি। পরে আবার চেষ্টা করুন বা অন্য লোকেশন বেছে নিন।',
      'cached_profile_unavailable':
          'FuzeVPN-এ পৌঁছানো যাচ্ছে না এবং কোনো সংরক্ষিত সংযোগ এই লোকেশনের সঙ্গে মেলে না। পরে আবার চেষ্টা করুন।',
      'start_requires_app':
          'সেটিংস থেকে VPN শুরু করা যায় না। FuzeVPN থেকে সংযোগ শুরু করুন।',
      'other':
          'একটি অনথিভুক্ত নেটিভ শাখা ব্যর্থ হয়েছে। নিচে দেখানো ডায়াগনস্টিক কোডটি সহায়তা টিমকে পাঠান।',
    });
    return '$_temp0';
  }

  @override
  String get notice_permissionRequestInProgress_title =>
      'অনুমতির অনুরোধ ইতিমধ্যে খোলা আছে';

  @override
  String get notice_permissionRequestInProgress_message =>
      'Android VPN অনুমতির অনুরোধটি ইতিমধ্যে দেখানো হচ্ছে। আবার চেষ্টা করার আগে এটি সম্পন্ন করুন।';

  @override
  String get notice_permissionRequestInterrupted_title =>
      'VPN অনুমতির অনুরোধ বাধাগ্রস্ত হয়েছে';

  @override
  String get notice_permissionRequestInterrupted_message =>
      'অ্যাপ উত্তর পাওয়ার আগেই VPN অনুমতির স্ক্রিনটি বন্ধ হয়ে গেছে।';

  @override
  String get notice_openvpnProofMissing_title =>
      'OpenVPN সংযোগ নিশ্চিত করা যায়নি';

  @override
  String get notice_openvpnProofMissing_message =>
      'OpenVPN সংযোগ নিশ্চিত করা যায়নি। নিরাপত্তার জন্য এটি বন্ধ করা হয়েছে। আবার চেষ্টা করুন।';

  @override
  String get openvpnCleanup_title => 'OpenVPN প্রোফাইল প্রত্যাহার করা হয়েছে';

  @override
  String get openvpnCleanup_working =>
      'প্রত্যাহার করা OpenVPN প্রোফাইল বন্ধ ও সরানো হচ্ছে…';

  @override
  String get openvpnCleanup_stopFailed =>
      'OpenVPN বন্ধ হওয়া নিশ্চিত করা যায়নি। নতুন প্রোফাইল তৈরির আগে আবার চেষ্টা করুন।';

  @override
  String get openvpnCleanup_cleanupFailed =>
      'প্রত্যাহার করা OpenVPN প্রোফাইল পুরোপুরি সরানো যায়নি। পরিষ্কার করার কাজটি আবার চেষ্টা করুন।';

  @override
  String get openvpnCleanup_complete =>
      'প্রত্যাহার করা OpenVPN প্রোফাইল সরানো হয়েছে। নতুন একটি তৈরি করতে “সংযুক্ত করুন”-এ ট্যাপ করুন।';

  @override
  String get network_title => 'নেটওয়ার্ক কনফিগারেশন';

  @override
  String get network_ipv4Fallback =>
      'IPv6 সাময়িকভাবে উপলব্ধ নেই। IPv4 দিয়ে প্রস্তুতি চলতে থাকবে।';

  @override
  String get network_rejectedTitle =>
      'নেটওয়ার্ক কনফিগারেশন প্রত্যাখ্যাত হয়েছে';

  @override
  String get network_rejectedMessage =>
      'টানেল কনফিগারেশন অসম্পূর্ণ বা অনুমোদিত ঠিকানার সঙ্গে মেলে না। অ্যাপ থেকে আবার চেষ্টা করুন।';

  @override
  String get network_unreadableTitle => 'স্থানীয় কনফিগারেশন পড়া যাচ্ছে না';

  @override
  String get network_unreadableMessage =>
      'সংরক্ষিত OpenVPN নেটওয়ার্ক কনফিগারেশনটি ব্যবহার করা যাবে না। এটি আপডেট করতে অ্যাপ থেকে আবার সংযুক্ত হন।';

  @override
  String get network_ipv4 => 'IPv4';

  @override
  String get network_dualStack => 'IPv4 + IPv6';

  @override
  String get protection_title => 'নেটওয়ার্ক সুরক্ষা';

  @override
  String get protection_subtitle =>
      'VPN বিচ্ছিন্ন হলে সরাসরি ইন্টারনেট অ্যাক্সেস ব্লক করুন।';

  @override
  String get protection_active => 'সিস্টেম সুরক্ষা সক্রিয়';

  @override
  String get protection_alwaysOnOnly =>
      'সর্বদা-চালু VPN সক্রিয়; VPN-এর বাইরের সংযোগ ব্লক করা চালু করুন';

  @override
  String get protection_inactive => 'সিস্টেম সুরক্ষা নিষ্ক্রিয়';

  @override
  String get protection_unknown => 'সিস্টেম সুরক্ষা পরীক্ষা করুন';

  @override
  String get protection_openSettings => 'Android সেটিংস খুলুন';

  @override
  String get protection_dialogTitle => 'নেটওয়ার্ক সুরক্ষা সেট আপ করুন';

  @override
  String get protection_dialogMessage =>
      'Android সর্বদা-চালু VPN এবং VPN-এর বাইরের সংযোগ ব্লক করা পরিচালনা করে। FuzeVPN নির্বাচিত আছে কি না তা পরীক্ষা করুন এবং সিস্টেম সেটিংসে ব্লক করা চালু করুন।';

  @override
  String get protection_dialogOpen => 'সেটিংস খুলুন';

  @override
  String get session_systemProtectionNote =>
      'Android এখনও VPN-এর বাইরের ট্রাফিক ব্লক করলে, এই সুরক্ষা পরীক্ষা বা পরিবর্তন করতে সিস্টেম সেটিংস খুলুন।';

  @override
  String get diagnostics_title => 'ডায়াগনস্টিকস';

  @override
  String get diagnostics_settingsTitle => 'অ্যাপের ডায়াগনস্টিকস';

  @override
  String get diagnostics_automaticTitle => 'গুরুত্বপূর্ণ ত্রুটি পাঠান';

  @override
  String get diagnostics_automaticDescription =>
      'গুরুত্বপূর্ণ কোনো ত্রুটি ঘটলে একটি ছোট প্রযুক্তিগত প্রতিবেদন শেয়ার করুন।';

  @override
  String get diagnostics_privacy =>
      'পাঠানো প্রতিবেদনগুলো সাইন ইন করা অ্যাকাউন্টের সঙ্গে যুক্ত থাকে এবং 30 দিন পর্যন্ত সংরক্ষিত থাকে। এগুলোতে কোনো ব্রাউজিং ইতিহাস, পাসওয়ার্ড বা VPN কী থাকে না।';

  @override
  String get diagnostics_manualOpen => 'ডায়াগনস্টিকস চালান';

  @override
  String get diagnostics_localDescription =>
      'অ্যাপ ও VPN-এর অবস্থার একটি প্রতিবেদন তৈরি করুন। আপনার সংযোগ অপরিবর্তিত থাকবে।';

  @override
  String get diagnostics_sendReport => 'প্রতিবেদন পাঠান';

  @override
  String get diagnostics_sendHint =>
      'প্রতিবেদনটি এই ডিভাইসে রাখতে এই চেকবক্সটি অচিহ্নিত রাখুন।';

  @override
  String get diagnostics_signedOut =>
      'প্রতিবেদন পাঠাতে আপনার অ্যাকাউন্টে সাইন ইন করুন।';

  @override
  String get diagnostics_localLifetime =>
      'অ্যাপ বন্ধ করার পরও এটি রাখতে এই প্রতিবেদনটি এই ডিভাইসে সংরক্ষণ করুন।';

  @override
  String get diagnostics_run => 'ডায়াগনস্টিকস চালান';

  @override
  String get diagnostics_rerun => 'ডায়াগনস্টিকস আবার চালান';

  @override
  String get diagnostics_running => 'পরীক্ষা চলছে…';

  @override
  String get diagnostics_sending => 'প্রতিবেদন পাঠানো হচ্ছে…';

  @override
  String get diagnostics_prepared => 'প্রতিবেদন এই ডিভাইসে প্রস্তুত';

  @override
  String get diagnostics_queued => 'প্রতিবেদন পাঠানোর অপেক্ষায়';

  @override
  String get diagnostics_sent => 'প্রতিবেদন গৃহীত হয়েছে';

  @override
  String get diagnostics_failed =>
      'পাঠাতে ব্যর্থ হয়েছে। আপনার স্থানীয় প্রতিবেদন এখনও উপলব্ধ আছে।';

  @override
  String get diagnostics_preparationFailed =>
      'ডায়াগনস্টিক প্রতিবেদন প্রস্তুত করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get diagnostics_authenticationRequired =>
      'প্রতিবেদনটি পাঠাতে আবার সাইন ইন করুন।';

  @override
  String get diagnostics_retry => 'আবার পাঠানোর চেষ্টা করুন';

  @override
  String get diagnostics_export => 'প্রতিবেদন সংরক্ষণ করুন';

  @override
  String get diagnostics_exportFailed =>
      'সংরক্ষণ করা যায়নি। স্থানীয় প্রতিবেদন থেকে আবার চেষ্টা করুন।';

  @override
  String get diagnostics_preferenceFailed =>
      'এই সেটিংটি সংরক্ষণ করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String diagnostics_receipt(Object id) {
    return 'রেফারেন্স: $id';
  }

  @override
  String diagnostics_received(Object date) {
    return '$date তারিখে গৃহীত হয়েছে';
  }

  @override
  String diagnostics_expires(Object date) {
    return '$date পর্যন্ত সংরক্ষিত থাকবে';
  }

  @override
  String get diagnostics_duplicate => 'এই প্রতিবেদনটি আগেই গৃহীত হয়েছিল।';

  @override
  String get diagnostics_preview => 'প্রতিবেদনের পূর্বরূপ';

  @override
  String diagnostics_eventCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি প্রযুক্তিগত ইভেন্ট যুক্ত আছে',
      one: '1টি প্রযুক্তিগত ইভেন্ট যুক্ত আছে',
      zero: 'কোনো প্রযুক্তিগত ইভেন্ট যুক্ত নেই',
    );
    return '$_temp0';
  }

  @override
  String get diagnostics_technical => 'প্রযুক্তিগত বিবরণ';

  @override
  String get diagnostics_empty =>
      'এখনও কোনো ডায়াগনস্টিক প্রতিবেদন প্রস্তুত করা হয়নি।';

  @override
  String diagnostics_checkName(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'tunnel_connection': 'টানেলের অবস্থা',
      'handshake': 'সংযোগ নিশ্চিতকরণ',
      'certificate': 'VPN সার্টিফিকেট',
      'kill_switch': 'Android সুরক্ষা',
      'connectivity': 'উপলব্ধ নেটওয়ার্ক',
      'api_reachability': 'পরিষেবা অ্যাক্সেস',
      'secure_storage': 'নিরাপদ স্টোরেজ',
      'other': 'স্থানীয় যাচাই',
    });
    return '$_temp0';
  }

  @override
  String diagnostics_checkResult(String result) {
    String _temp0 = intl.Intl.selectLogic(result, {
      'passed': 'যাচাই করা হয়েছে',
      'failed': 'মনোযোগ প্রয়োজন',
      'skipped': 'পরীক্ষা করা হয়নি — কোনো সক্রিয় প্রোব নেই',
      'unknown': 'তথ্য উপলব্ধ নেই',
      'other': 'তথ্য উপলব্ধ নেই',
    });
    return '$_temp0';
  }

  @override
  String get auth_welcome => 'FuzeVPN-এ স্বাগতম';

  @override
  String get connection_changeLocation => 'অবস্থান পরিবর্তন করুন';

  @override
  String get connection_details => 'সংযোগের বিবরণ';

  @override
  String get locations_searchLabel => 'শহর বা দেশ অনুসন্ধান করুন';

  @override
  String get locations_clearSearch => 'অনুসন্ধান মুছুন';

  @override
  String get locations_filterAll => 'সব';

  @override
  String get locations_filterFavorites => 'প্রিয়';

  @override
  String get locations_filterP2p => 'P2P';

  @override
  String get locations_p2pBadge => 'P2P অনুমোদিত';

  @override
  String get locations_noP2p => 'এখনো কোনো P2P অবস্থান নেই';

  @override
  String get locations_noP2pHint =>
      'এই মুহূর্তে কোনো সার্ভারে P2P অনুমোদিত নয়।';

  @override
  String locations_results(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি অবস্থান',
      one: '$countটি অবস্থান',
    );
    return '$_temp0';
  }

  @override
  String get locations_noResults => 'কোনো অবস্থান পাওয়া যায়নি';

  @override
  String get locations_noResultsHint => 'অন্য একটি শহর বা দেশ চেষ্টা করুন।';

  @override
  String get locations_noFavorites => 'আপনার প্রিয় অবস্থানগুলো হাতের কাছেই';

  @override
  String get locations_noFavoritesHint =>
      'এখানে সংরক্ষণ করতে কোনো অবস্থানের পাশের তারকা চিহ্নে ট্যাপ করুন।';

  @override
  String get locations_showAll => 'সব অবস্থান দেখুন';

  @override
  String locations_addFavorite(String name) {
    return 'প্রিয় তালিকায় $name যোগ করুন';
  }

  @override
  String locations_removeFavorite(String name) {
    return 'প্রিয় তালিকা থেকে $name সরান';
  }

  @override
  String get locations_favoriteSaveFailed =>
      'প্রিয় অবস্থানটি সংরক্ষণ করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get locations_emptyTitle => 'কোনো অবস্থান উপলব্ধ নেই';

  @override
  String get locations_emptyHint => 'আবার চেষ্টা করতে তালিকা রিফ্রেশ করুন।';

  @override
  String get devices_manage => 'আমার ডিভাইস পরিচালনা করুন';

  @override
  String get settings_personalization => 'আপনার মতো করে সাজান';

  @override
  String get settings_safety => 'সুরক্ষা';

  @override
  String get settings_help => 'সাহায্য প্রয়োজন?';

  @override
  String get settings_about => 'FuzeVPN সম্পর্কে';

  @override
  String get diagnostics_heading => 'সংযোগের সমস্যা বুঝুন';

  @override
  String devices_profileStatus(String status) {
    String _temp0 = intl.Intl.selectLogic(status, {
      'active': 'উপলব্ধ',
      'pending': 'প্রস্তুত হচ্ছে',
      'revoked': 'সরানো হয়েছে',
      'expired': 'মেয়াদ শেষ',
      'other': 'অবস্থা উপলব্ধ নেই',
    });
    return '$_temp0';
  }

  @override
  String get notice_preferenceSave_title => 'পছন্দ সংরক্ষিত হয়নি';

  @override
  String get notice_preferenceSave_message =>
      'আপাতত আপনার পছন্দ প্রয়োগ করা হয়েছে, তবে এটি সংরক্ষণ করা যায়নি। অ্যাপ বন্ধ করার পরও এটি রাখতে আবার চেষ্টা করুন।';

  @override
  String get connection_androidDisconnectHint =>
      'Android যদি VPN সক্রিয় রাখে, তাহলে যে সেটিংস খুলবে সেখানে সর্বদা-চালু VPN বন্ধ করুন।';

  @override
  String get protection_learnMore => 'Android সুরক্ষা সম্পর্কে জানুন';

  @override
  String get protection_guideWhy =>
      'VPN সংযোগ বিচ্ছিন্ন হলে এই সুরক্ষা অ্যাপগুলোকে সরাসরি ইন্টারনেট ব্যবহার করতে বাধা দেয়। এটি Android-এ সেট করা হয়।';

  @override
  String get protection_guideAlwaysOnTitle => 'সর্বদা-চালু VPN';

  @override
  String get protection_guideAlwaysOn =>
      'Android VPN পরিষেবা চালু রাখে এবং ফোন রিস্টার্ট হওয়ার পর সেটি আবার চালু করতে পারে।';

  @override
  String get protection_guideBlockTitle => 'VPN বিহীন সংযোগগুলি ব্লক করুন';

  @override
  String get protection_guideBlock =>
      'এই সেটিং VPN এড়িয়ে ট্রাফিক যাওয়া ঠেকায়, এমনকি সংযোগ বিঘ্নিত থাকলেও।';

  @override
  String get protection_guideWarning =>
      'এই ব্লক চালু থাকলে VPN সংযুক্ত না হওয়া পর্যন্ত ইন্টারনেট ব্যবহার বন্ধ থাকবে।';

  @override
  String get protection_guideStepsTitle => 'সুরক্ষা চালু করুন';

  @override
  String get protection_guideStep1 =>
      'নিচের বোতামটি দিয়ে Android VPN সেটিংস খুলুন।';

  @override
  String get protection_guideStep2 =>
      'FuzeVPN-এর পাশের গিয়ার আইকন দিয়ে বিকল্পগুলো খুলুন।';

  @override
  String get protection_guideStep3 =>
      'উপলব্ধ থাকলে প্রথমে “সর্বদা-চালু VPN” এবং তারপর “VPN বিহীন সংযোগগুলি ব্লক করুন” চালু করুন।';

  @override
  String get protection_guideManufacturers =>
      'ফোনভেদে নাম আলাদা হতে পারে। প্রয়োজন হলে সেটিংসে VPN খুঁজুন; প্রায়শই এটি “নেটওয়ার্ক ও ইন্টারনেট”-এর অধীনে থাকে।';

  @override
  String get protection_guideDisableTitle => 'এই সুরক্ষা বন্ধ করুন';

  @override
  String get protection_guideDisable =>
      'একই সেটিংসে “VPN বিহীন সংযোগগুলি ব্লক করুন” বন্ধ করলে VPN ছাড়াই ইন্টারনেট ব্যবহারের অনুমতি মিলবে। Android যাতে আর VPN চালু না করে, তা চাইলে “সর্বদা-চালু VPN”-ও বন্ধ করুন।';

  @override
  String get protection_guideManual =>
      'এই সেটিংসগুলো আপনি Android-এ বেছে নেন। FuzeVPN আপনার পক্ষ থেকে এগুলো পরিবর্তন করে না।';

  @override
  String get adBlocker_title => 'বিজ্ঞাপন ব্লকার';

  @override
  String get adBlocker_description =>
      'আপনার VPN সংযোগে পরিচিত বিজ্ঞাপন ও ট্র্যাকার ব্লক করে।';

  @override
  String get adBlocker_unavailable =>
      'সাময়িকভাবে উপলব্ধ নেই। আপনার পছন্দ সংরক্ষিত থাকবে।';

  @override
  String get adBlocker_loadFailed =>
      'এই সেটিংটি লোড করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get adBlocker_saveFailed =>
      'এই পছন্দটি সংরক্ষণ করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get smartDns_title => 'SmartDNS';

  @override
  String get smartDns_description =>
      'আপনার বাড়ির নেটওয়ার্ক থেকে, VPN চালাতে পারে না এমন টিভি বা কনসোলে আপনার স্ট্রিমিং পরিষেবাগুলো দেখুন।';

  @override
  String get smartDns_authorized => 'অনুমোদিত ঠিকানা';

  @override
  String get smartDns_noIp => 'এখনও কোনো ঠিকানা অনুমোদন করা হয়নি।';

  @override
  String get smartDns_current => 'এই নেটওয়ার্কের ঠিকানা';

  @override
  String get smartDns_matches => 'এই নেটওয়ার্কটি অনুমোদিত।';

  @override
  String get smartDns_allow => 'এই ঠিকানা অনুমোদন করুন';

  @override
  String get smartDns_replace => 'এই ঠিকানা দিয়ে বদলান';

  @override
  String get smartDns_homeHint =>
      'এটি আপনার বাড়ির Wi-Fi-তে করুন। মোবাইল ডেটায় ঠিকানাটি আপনার বাড়ির নয়, আপনার মোবাইল অপারেটরের হবে।';

  @override
  String get smartDns_removeConfirm =>
      'অনুমোদিত ঠিকানাটি সরাতে চান? আপনার বাড়ির ডিভাইসগুলোতে SmartDNS আর কাজ করবে না।';

  @override
  String get smartDns_vpnOn =>
      'আপনার নেটওয়ার্কের ঠিকানা দেখতে ও অনুমোদন করতে VPN-এর সংযোগ বিচ্ছিন্ন করুন।';

  @override
  String get smartDns_ipv4Required =>
      'SmartDNS-এর জন্য একটি IPv4 ঠিকানা প্রয়োজন, আর এই নেটওয়ার্ক তা দেয় না।';

  @override
  String get smartDns_notPublic =>
      'এই নেটওয়ার্কের নিজস্ব কোনো পাবলিক ঠিকানা নেই, তাই এটি অনুমোদন করা যাবে না।';

  @override
  String get smartDns_taken =>
      'এই ঠিকানাটি ইতিমধ্যে অন্য একটি অ্যাকাউন্ট অনুমোদন করেছে।';

  @override
  String get smartDns_changeLimited =>
      'আপনি ঠিকানা পরিবর্তনের সীমায় পৌঁছে গেছেন। পরে আবার চেষ্টা করুন।';

  @override
  String get smartDns_setup =>
      'আপনার ঠিকানা অনুমোদিত হলে আপনার টিভি, কনসোল বা রাউটারের নেটওয়ার্ক সেটিংসে এই DNS ঠিকানাগুলো লিখুন।';

  @override
  String get smartDns_fallback =>
      'নির্বাচিত সার্ভারটি উপলব্ধ নেই। আপাতত অন্য একটি সার্ভার সাড়া দিচ্ছে।';

  @override
  String get smartDns_nodeUnavailable =>
      'এই সার্ভারে আর SmartDNS পাওয়া যায় না। অন্য একটি বেছে নিন।';

  @override
  String get smartDns_services => 'সমর্থিত পরিষেবা';

  @override
  String get locations_changeTitle => 'অবস্থান পরিবর্তন করবেন?';

  @override
  String locations_changeActive(String name) {
    return 'VPN সংযোগ বিচ্ছিন্ন হবে, তারপর এখানে সংযুক্ত হওয়ার চেষ্টা করবে: $name।';
  }

  @override
  String locations_changeIdle(String name) {
    return 'VPN এখানে সংযুক্ত হওয়ার চেষ্টা করবে: $name।';
  }

  @override
  String get locations_confirmChange => 'পরিবর্তন করে সংযুক্ত করুন';

  @override
  String get locations_changeBusy =>
      'একটি পরিবর্তন চলছে। অন্য অবস্থান বেছে নেওয়ার আগে অপেক্ষা করুন।';

  @override
  String get locations_automaticSelection => 'স্বয়ংক্রিয় নির্বাচন';

  @override
  String get locations_cities => 'শহর';

  @override
  String get locations_servers => 'সার্ভার';

  @override
  String locations_viewCities(String name) {
    return 'শহরগুলো দেখুন: $name';
  }

  @override
  String locations_viewServers(String name) {
    return 'সার্ভারগুলো দেখুন: $name';
  }

  @override
  String locations_countryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি দেশ',
      one: '$countটি দেশ',
    );
    return '$_temp0';
  }

  @override
  String locations_cityCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি শহর',
      one: '$countটি শহর',
    );
    return '$_temp0';
  }

  @override
  String locations_serverCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি সার্ভার',
      one: '$countটি সার্ভার',
    );
    return '$_temp0';
  }

  @override
  String get locations_allCountries => 'সব দেশ';

  @override
  String get locations_backToCountries => 'দেশের তালিকায় ফিরে যান';

  @override
  String locations_backToCities(String name) {
    return 'শহরের তালিকায় ফিরে যান: $name';
  }

  @override
  String locations_chooseCountry(String name) {
    return '$name বেছে নিন';
  }

  @override
  String locations_chooseCity(String name) {
    return '$name বেছে নিন';
  }

  @override
  String get locations_noCompatibleServer =>
      'এখন কোনো সামঞ্জস্যপূর্ণ সার্ভার উপলব্ধ নেই।';

  @override
  String get externalLink_failed =>
      'এই লিংকটি খোলা যায়নি। আপনি লিংকটি কপি করে ব্রাউজারে খুলতে পারেন।';

  @override
  String get externalLink_elsewhere =>
      'এই লিঙ্কটি আপনার ফোন বা কম্পিউটারে খুলুন।';

  @override
  String get externalLink_copy => 'লিংক কপি করুন';

  @override
  String get externalLink_copied => 'লিংক কপি হয়েছে';

  @override
  String get externalLink_copyFailed =>
      'লিংকটি কপি করা যায়নি। নিচের ঠিকানাটি নির্বাচন করুন।';

  @override
  String get externalLink_scan =>
      'অথবা লিংকটি খুলতে আপনার ফোন দিয়ে এই কোডটি স্ক্যান করুন।';

  @override
  String get settings_deleteAccount => 'আমার অ্যাকাউন্ট মুছুন';

  @override
  String get settings_deleteAccountDetail =>
      'অ্যাকাউন্ট মুছে ফেলার অনুরোধের পদ্ধতি দেখুন';

  @override
  String get billing_title => 'Fuze Premium';

  @override
  String get billing_subtitle => 'আপনার VPN সাবস্ক্রিপশন বেছে নিন।';

  @override
  String get billing_subscribe => 'সাবস্ক্রাইব করুন';

  @override
  String get billing_choosePlan => 'চালিয়ে যেতে একটি প্ল্যান বেছে নিন।';

  @override
  String get billing_monthly => 'মাসিক';

  @override
  String get billing_yearly => 'বার্ষিক';

  @override
  String get billing_continue => 'Google Play দিয়ে চালিয়ে যান';

  @override
  String get billing_restore => 'কেনাকাটা পুনরুদ্ধার করুন';

  @override
  String get billing_manage => 'সাবস্ক্রিপশন পরিচালনা করুন';

  @override
  String get billing_deleteAccountWarning =>
      'আপনার Google Play সাবস্ক্রিপশন থাকলে FuzeVPN অ্যাকাউন্ট মুছলেও সেই সাবস্ক্রিপশনের নবায়ন বাতিল হয় না। Google Play-তে নবায়ন আলাদাভাবে পরিচালনা বা বাতিল করুন।';

  @override
  String get billing_deleteAccountContinue =>
      'অ্যাকাউন্ট মুছে ফেলার অনুরোধে যান';

  @override
  String get account_deletionConfirm =>
      'আপনি কি আপনার অ্যাকাউন্ট এবং সেটির ডেটা স্থায়ীভাবে মুছে ফেলার অনুরোধ করতে চান? অনুরোধ গৃহীত হলে আপনি সাইন আউট হয়ে যাবেন।';

  @override
  String get account_deletionFailed =>
      'অ্যাকাউন্ট মুছে ফেলার বিষয়টি নিশ্চিত করা যায়নি। পরে আবার চেষ্টা করুন।';

  @override
  String get account_deletionAccepted =>
      'আপনার অ্যাকাউন্ট মুছে ফেলার অনুরোধ গৃহীত হয়েছে।';

  @override
  String get account_deletionProbablyProcessed =>
      'আপনার অ্যাকাউন্ট মুছে ফেলার অনুরোধটি সম্ভবত ইতিমধ্যে প্রক্রিয়া করা হয়েছে। এই ডিভাইসে আপনাকে সাইন আউট করা হয়েছে।';

  @override
  String get billing_externalDeletionWarning =>
      'অ্যাকাউন্ট মুছে ফেললে সাবস্ক্রিপশন শেষ হয় না। আপনার পরিষেবা প্রদানকারীর মাধ্যমে আলাদাভাবে সাবস্ক্রিপশনের নবীকরণ বাতিল করুন।';

  @override
  String get billing_refresh => 'অ্যাক্সেস রিফ্রেশ করুন';

  @override
  String get billing_loadingPlans => 'প্ল্যান লোড হচ্ছে…';

  @override
  String get billing_unavailable =>
      'এখন কোনো প্ল্যান পাওয়া যাচ্ছে না। পরে আবার চেষ্টা করুন।';

  @override
  String get billing_comingSoon => 'সাবস্ক্রিপশন শীঘ্রই আসছে।';

  @override
  String get billing_priceDisclosure =>
      'মূল্য Google Play প্রদান করেছে। আপনি নিশ্চিত করার আগে চূড়ান্ত পরিমাণ ও প্রযোজ্য কর নিশ্চিত করা হবে।';

  @override
  String get billing_renewalMonthly =>
      'বাতিল না করলে প্রতি মাসে স্বয়ংক্রিয়ভাবে নবায়ন হবে। যেকোনো সময় Google Play-এর সাবস্ক্রিপশন থেকে বাতিল করতে পারবেন।';

  @override
  String get billing_renewalYearly =>
      'বাতিল না করলে প্রতি বছর স্বয়ংক্রিয়ভাবে নবায়ন হবে। যেকোনো সময় Google Play-এর সাবস্ক্রিপশন থেকে বাতিল করতে পারবেন।';

  @override
  String get billing_iosRenewalMonthly =>
      'বর্তমান মেয়াদ শেষ হওয়ার অন্তত 24 ঘণ্টা আগে বাতিল না করলে প্রতি মাসে স্বয়ংক্রিয়ভাবে নবায়ন হবে। যেকোনো সময় App Store-এর সাবস্ক্রিপশন থেকে বাতিল করতে পারবেন।';

  @override
  String get billing_iosRenewalYearly =>
      'বর্তমান মেয়াদ শেষ হওয়ার অন্তত 24 ঘণ্টা আগে বাতিল না করলে প্রতি বছর স্বয়ংক্রিয়ভাবে নবায়ন হবে। যেকোনো সময় App Store-এর সাবস্ক্রিপশন থেকে বাতিল করতে পারবেন।';

  @override
  String get billing_active => 'আপনার Premium অ্যাক্সেস সক্রিয় আছে';

  @override
  String billing_accessUntil(String date) {
    return '$date পর্যন্ত অ্যাক্সেস।';
  }

  @override
  String get billing_webManaged =>
      'আপনার সাবস্ক্রিপশন FuzeVPN ওয়েবসাইটে পরিচালিত হয়।';

  @override
  String get billing_playManaged =>
      'আপনার সাবস্ক্রিপশন Google Play দ্বারা পরিচালিত হয়।';

  @override
  String get billing_playOnHold =>
      'আপনার Google Play সাবস্ক্রিপশন স্থগিত আছে বা পেমেন্টের অপেক্ষায় আছে। Google Play-তে এটি ঠিক করতে “সাবস্ক্রিপশন পরিচালনা করুন” খুলুন।';

  @override
  String get billing_playReceiptUnlinked =>
      'এই Google Play অ্যাকাউন্টে ইতিমধ্যে একটি Fuze Premium সাবস্ক্রিপশন আছে, যা এই FuzeVPN অ্যাকাউন্টের জন্য সক্রিয় নয়। Google Play-তে এটি দেখতে “সাবস্ক্রিপশন পরিচালনা করুন” খুলুন।';

  @override
  String get billing_inactive => 'কোনো সক্রিয় সাবস্ক্রিপশন নেই।';

  @override
  String get billing_checkingAccess => 'আপনার অ্যাক্সেস যাচাই করা হচ্ছে…';

  @override
  String get billing_restoring => 'কেনাকাটা পুনরুদ্ধার করা হচ্ছে…';

  @override
  String get billing_pending =>
      'পেমেন্ট অপেক্ষমাণ। নিশ্চিত হওয়ার পর আপনার অ্যাক্সেস সক্রিয় হবে।';

  @override
  String get billing_cancelled =>
      'কেনাকাটা বাতিল হয়েছে। নতুন কোনো সাবস্ক্রিপশন সক্রিয় হয়নি।';

  @override
  String get billing_verifying => 'কেনাকাটা যাচাই করা হচ্ছে…';

  @override
  String get billing_success =>
      'সাবস্ক্রিপশন সক্রিয় হয়েছে। আপনার Premium অ্যাক্সেস প্রস্তুত।';

  @override
  String get billing_restored => 'আপনার কেনাকাটা পুনরুদ্ধার করা হয়েছে।';

  @override
  String get billing_restoreEmpty =>
      'এই Google Play অ্যাকাউন্টের জন্য পুনরুদ্ধার করার মতো কোনো কেনাকাটা নেই।';

  @override
  String get billing_catalogError =>
      'প্ল্যান লোড করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get billing_purchaseError =>
      'কেনাকাটা শুরু করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get billing_verificationError =>
      'কেনাকাটা যাচাইকরণ সাময়িকভাবে উপলব্ধ নেই। আবার চেষ্টা করতে কেনাকাটা পুনরুদ্ধার করুন।';

  @override
  String get billing_testPurchaseRejected =>
      'FuzeVPN এই টেস্ট কেনাকাটা গ্রহণ করে না, এবং এটি Premium অ্যাক্সেস দেয় না।';

  @override
  String get billing_restoreError =>
      'কেনাকাটা পুনরুদ্ধার করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get billing_managementError =>
      'সাবস্ক্রিপশন পরিচালনার পেজ খোলা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get billing_storeUnavailable => 'এই ডিভাইসে Google Play উপলব্ধ নেই।';

  @override
  String get billing_otherStore =>
      'এই ডিভাইসে সাবস্ক্রিপশন কেনা যায় না। একটি Android ফোনে FuzeVPN অ্যাপে সাবস্ক্রাইব করুন, তারপর একই অ্যাকাউন্ট দিয়ে এখানে সাইন ইন করুন।';

  @override
  String get welcome_title => 'আপনার VPN, সহজভাবে।';

  @override
  String get welcome_description =>
      'আপনার সংযোগ সুরক্ষিত রাখুন। নিজের গোপনীয়তা নিয়ন্ত্রণে রাখুন।';

  @override
  String get welcome_start => 'শুরু করুন';

  @override
  String get welcome_alreadyPurchased => 'আগে কিনেছেন?';

  @override
  String get welcome_noAccountRequired =>
      'শুরু করতে কোনো অ্যাকাউন্টের প্রয়োজন নেই।';

  @override
  String get guest_accountTitle => 'অ্যাকাউন্ট যুক্ত নয়';

  @override
  String get guest_accountDescription =>
      'একই Google Play অ্যাকাউন্ট দিয়ে কেনাকাটা পুনরুদ্ধার করে অন্য ডিভাইসে আপনার সাবস্ক্রিপশন ব্যবহার করুন।';

  @override
  String get guest_existingSubscriberSignIn =>
      'আগেই সাবস্ক্রাইব করেছেন? সাইন ইন করুন';

  @override
  String get guest_claimTitle => 'সব জায়গায় FuzeVPN ব্যবহার করুন';

  @override
  String get guest_claimDescription =>
      'আপনার অন্য ডিভাইসগুলোতেও সাবস্ক্রিপশন ব্যবহার করতে একটি অ্যাকাউন্ট তৈরি করুন। এই ধাপটি ঐচ্ছিক।';

  @override
  String get guest_skip => 'পরে করব';

  @override
  String get guest_activationTitle => 'Fuze Premium সক্রিয় হয়েছে';

  @override
  String get guest_activationDescription =>
      'আপনার সাবস্ক্রিপশন প্রস্তুত। আপনার VPN ব্যবহার করুন এবং যখন খুশি অ্যাকাউন্ট তৈরি করুন।';

  @override
  String get guest_useVpn => 'আমার VPN ব্যবহার করুন';

  @override
  String get guest_loginRequired =>
      'এই কেনাকাটা ইতিমধ্যে একটি FuzeVPN অ্যাকাউন্টের সঙ্গে যুক্ত। সাবস্ক্রিপশন ব্যবহার করতে সেই অ্যাকাউন্টে সাইন ইন করুন।';

  @override
  String get guest_signOutWarning =>
      'একই Google Play অ্যাকাউন্ট দিয়ে কেনাকাটা পুনরুদ্ধার করে আপনি আপনার সাবস্ক্রিপশন ফিরে পেতে পারবেন।';

  @override
  String get guest_profileUnavailable =>
      'আপনার অ্যাকাউন্ট ইতিমধ্যে যুক্ত। বিবরণ দেখতে ও পরিচালনা করতে সাইন ইন করুন।';

  @override
  String get billing_acceptance =>
      'চালিয়ে গেলে আপনি ব্যবহারের শর্তাবলি ও গোপনীয়তা নীতি মেনে নিচ্ছেন।';

  @override
  String get guest_verifyEmailReminder =>
      'আপনার অ্যাকাউন্ট সুরক্ষিত করতে ইমেল ঠিকানা নিশ্চিত করুন। আপনি VPN ব্যবহার চালিয়ে যেতে পারেন।';

  @override
  String get guest_serviceUnavailable =>
      'পরিষেবাটি সাময়িকভাবে উপলব্ধ নেই। একটু পরে আবার চেষ্টা করুন।';

  @override
  String get guest_networkOffline =>
      'ইন্টারনেট সংযোগ নেই। Wi-Fi বা মোবাইল ডেটা পরীক্ষা করে আবার চেষ্টা করুন।';

  @override
  String get guest_apiUnreachable =>
      'এই নেটওয়ার্ক থেকে FuzeVPN সাড়া দিচ্ছে না। পরে আবার চেষ্টা করুন বা অন্য নেটওয়ার্ক ব্যবহার করুন।';

  @override
  String get guest_restoreError =>
      'আপনার কেনাকাটা পুনরুদ্ধার করা যায়নি। কেনাকাটার সময় ব্যবহৃত Google Play অ্যাকাউন্ট দিয়ে আবার চেষ্টা করুন।';

  @override
  String get guest_claimSuccess =>
      'আপনার অ্যাকাউন্ট তৈরি হয়েছে। আপনার সাবস্ক্রিপশন ও VPN অ্যাক্সেস বজায় আছে।';

  @override
  String get guest_claimRecovered =>
      'আগে তৈরি করা অ্যাকাউন্টটি ফিরে পেয়েছেন। এইমাত্র দেওয়া ইমেল ও পাসওয়ার্ড সংরক্ষণ করা হয়নি।';

  @override
  String get guest_emailExists =>
      'এই ইমেল ঠিকানা ইতিমধ্যে ব্যবহৃত হচ্ছে। অন্য ঠিকানা বেছে নিন, অথবা আপনার বিদ্যমান অ্যাকাউন্টে সাইন ইন করুন। আপনার কেনাকাটা Google Play-তে উপলব্ধ থাকবে।';

  @override
  String get guest_claimError =>
      'আপনার অ্যাকাউন্ট তৈরি করা যায়নি। আপনি VPN ব্যবহার চালিয়ে যেতে পারেন এবং পরে আবার চেষ্টা করতে পারেন।';

  @override
  String get guest_secureStorageError =>
      'এই ডিভাইসে আপনার সেশন সুরক্ষিত করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get guest_premiumRequired =>
      'আপনার VPN সক্রিয় করতে একটি সাবস্ক্রিপশন বেছে নিন।';

  @override
  String get welcome_viewPlans => 'প্ল্যান দেখুন';

  @override
  String get google_continue => 'Google দিয়ে চালিয়ে যান';

  @override
  String get google_or => 'অথবা';

  @override
  String get google_title => 'আপনার FuzeVPN অ্যাকাউন্ট';

  @override
  String get google_settingUp => 'আপনার অ্যাকাউন্ট তৈরি শেষ করুন';

  @override
  String get google_country => 'বসবাসের দেশ';

  @override
  String get google_profileDescription =>
      'আপনার FuzeVPN অ্যাকাউন্ট তৈরি করতে দেশ বেছে নিন এবং দুটি নথি পর্যালোচনা করুন।';

  @override
  String get google_claimDescription =>
      'আপনার অতিথি অ্যাকাউন্টটি Google-এর সঙ্গে যুক্ত করুন। আপনার সাবস্ক্রিপশন ও ডিভাইস এই অ্যাকাউন্টের সঙ্গেই যুক্ত থাকবে।';

  @override
  String get google_linkTitle => 'FuzeVPN-এর সঙ্গে Google যুক্ত করুন';

  @override
  String get google_linkDescription =>
      'আপনার বিদ্যমান FuzeVPN অ্যাকাউন্টে অ্যাক্সেস নিশ্চিত করুন। এই ধাপে আপনার Google পাসওয়ার্ড চাওয়া হবে না।';

  @override
  String get google_password => 'FuzeVPN পাসওয়ার্ড';

  @override
  String get google_linkAccount => 'যুক্ত করা নিশ্চিত করুন';

  @override
  String get google_requestEmail => 'আমাকে নিশ্চিতকরণ ইমেল পাঠান';

  @override
  String get google_emailInstructions =>
      'FuzeVPN-এর ইমেলটি খুলুন এবং নিশ্চিতকরণ কোড লিখুন।';

  @override
  String get google_emailCode => 'ইমেল নিশ্চিতকরণ কোড';

  @override
  String get google_confirmEmail => 'কোড নিশ্চিত করুন';

  @override
  String get google_restart => 'অন্য Google অ্যাকাউন্ট বেছে নিন';

  @override
  String get google_resume => 'এই চেষ্টা যাচাই করুন';

  @override
  String get google_unavailable =>
      'Google দিয়ে সাইন ইন এখন উপলব্ধ নেই। আপনি ইমেল ও পাসওয়ার্ড ব্যবহার করতে পারেন।';

  @override
  String get google_expired =>
      'এই চেষ্টার মেয়াদ শেষ হয়েছে। এটি বাতিল করে আবার শুরু করুন।';

  @override
  String get google_conflict =>
      'এই Google অ্যাকাউন্ট ইতিমধ্যে অন্য জায়গায় যুক্ত আছে। আপনার বর্তমান অ্যাকাউন্ট ও সাবস্ক্রিপশন বজায় থাকবে।';

  @override
  String get google_error =>
      'Google সাইন ইন ব্যর্থ হয়েছে। আবার চেষ্টা করুন; আপনার বর্তমান অ্যাক্সেস বজায় থাকবে।';

  @override
  String get google_uncertain =>
      'ফলাফল নিশ্চিত করা যায়নি। আবার শুরু করার আগে এই চেষ্টাটি যাচাই করুন বা বাতিল করুন।';

  @override
  String get google_cancelFailed =>
      'বাতিল করা নিশ্চিত করা যায়নি। এই স্ক্রিন ছাড়ার আগে আবার বাতিল করার চেষ্টা করুন।';

  @override
  String get google_cancelled => 'Google সাইন ইন বাতিল হয়েছে।';

  @override
  String get google_selecting => 'আপনার Google অ্যাকাউন্ট বেছে নিন…';

  @override
  String get google_verifying => 'আপনার অ্যাকাউন্ট যাচাই করা হচ্ছে…';

  @override
  String get google_emailUnavailable =>
      'নিশ্চিতকরণ ইমেল পাঠানো যায়নি। পরে আবার চেষ্টা করুন।';

  @override
  String get google_emailSent =>
      'নিশ্চিতকরণ ইমেল পাঠানো হয়েছে। আপনার ইনবক্স দেখুন।';

  @override
  String get google_rateLimited => 'আবার চেষ্টা করার আগে একটু অপেক্ষা করুন।';

  @override
  String get google_busy =>
      'অন্য একটি চলমান কার্যক্রমের (VPN সংযোগ, অ্যাকাউন্ট বা অতিথি) সময় Google উপলব্ধ নেই। কার্যক্রম শেষ হলে আবার চেষ্টা করুন; আপনার বর্তমান অ্যাক্সেস বজায় থাকবে।';

  @override
  String get google_invalidPassword =>
      'FuzeVPN পাসওয়ার্ড ভুল। আপনার বর্তমান অ্যাকাউন্ট বজায় থাকবে।';

  @override
  String get google_invalidCode =>
      'নিশ্চিতকরণ কোডটি ভুল বা এর মেয়াদ শেষ হয়েছে।';

  @override
  String get google_accountChanged =>
      'আপনার সেশন পরিবর্তিত হয়েছে। আবার শুরু করার আগে এই চেষ্টা বাতিল করুন।';

  @override
  String get google_invalidResponse =>
      'উত্তরটি যাচাই করা যায়নি। আপনার বর্তমান অ্যাক্সেস বজায় থাকবে।';

  @override
  String get google_invalidRegistration => 'দেশ ও দুটি সম্মতি যাচাই করুন।';

  @override
  String get google_consentRequired =>
      'চালিয়ে যেতে আপনার দেশ বেছে নিন এবং দুটি নথিতে সম্মতি দিন।';

  @override
  String get google_challengeRequired =>
      'একটি অতিরিক্ত নিরাপত্তা যাচাই প্রয়োজন। আপনার বর্তমান অ্যাক্সেস বজায় থাকবে।';

  @override
  String get google_challengeUnavailable =>
      'নিরাপত্তা যাচাই উপলব্ধ নেই। পরে আবার চেষ্টা করুন।';

  @override
  String get google_intentMismatch =>
      'একটি আগের Google সাইন ইন চেষ্টা এখনও অপেক্ষমাণ। এই কার্যক্রম শুরু করার আগে সেটি বাতিল করুন।';

  @override
  String get google_challengeBlocked =>
      'এই অ্যাপে প্রয়োজনীয় নিরাপত্তা যাচাই উপলব্ধ নেই। এই মুহূর্তে কার্যক্রমটি সম্পন্ন করা যাবে না।';

  @override
  String get google_solveChallenge => 'নিরাপত্তা যাচাই সম্পন্ন করুন';

  @override
  String get google_challengeTitle => 'নিরাপত্তা যাচাই';

  @override
  String get google_challengeReady =>
      'যাচাই সম্পন্ন হয়েছে। এখন আপনি অ্যাকাউন্ট তৈরি নিশ্চিত করতে পারেন।';

  @override
  String get google_challengeExpired =>
      'যাচাইয়ের মেয়াদ শেষ হয়েছে। নিশ্চিত করার আগে আবার সম্পন্ন করুন।';

  @override
  String get google_challengeCancelled =>
      'যাচাই বাতিল হয়েছে। আপনি আবার চেষ্টা করতে পারেন।';

  @override
  String get google_challengeFailed =>
      'নিরাপত্তা যাচাই ব্যর্থ হয়েছে। আবার চেষ্টা করুন।';

  @override
  String get billing_trialTitle => 'Fuze Premium বিনামূল্যে ব্যবহার করে দেখুন';

  @override
  String get billing_trialSubtitle => 'আজ থেকেই আপনার সংযোগ সুরক্ষিত রাখুন।';

  @override
  String get billing_trialWeeks => '2 সপ্তাহের বিনামূল্যে ট্রায়াল';

  @override
  String billing_trialDays(String days) {
    return '$days দিনের বিনামূল্যে ট্রায়াল';
  }

  @override
  String get billing_trialStart => 'আমার বিনামূল্যে ট্রায়াল শুরু করুন';

  @override
  String billing_trialFirstCharge(String date) {
    return 'আজ শুরু করলে আপনার প্রথম চার্জ $date তারিখে হওয়ার কথা।';
  }

  @override
  String get billing_trialTerms =>
      'উল্লিখিত মূল্যে স্বয়ংক্রিয়ভাবে নবায়ন হবে। চার্জ এড়াতে ট্রায়াল শেষ হওয়ার আগে Google Play-তে বাতিল করুন।';

  @override
  String get billing_iosTrialTerms =>
      'দেখানো মূল্যে স্বয়ংক্রিয়ভাবে নবীকরণ হবে। চার্জ এড়াতে ট্রায়াল শেষ হওয়ার অন্তত 24 ঘণ্টা আগে App Store থেকে সাবস্ক্রিপশন বাতিল করুন।';

  @override
  String billing_trialThenMonthly(String price) {
    return 'এরপর প্রতি মাসে $price';
  }

  @override
  String billing_trialThenYearly(String price) {
    return 'এরপর প্রতি বছরে $price';
  }

  @override
  String get billing_choosePeriod => 'আপনার প্ল্যান বেছে নিন';

  @override
  String get billing_selectionHint =>
      'চালিয়ে যেতে একটি প্ল্যান নির্বাচন করুন।';

  @override
  String get billing_benefitConnection => 'এনক্রিপ্টেড সংযোগ';

  @override
  String get billing_benefitPrivacy => 'অনলাইন গোপনীয়তা';

  @override
  String get billing_benefitNoAccount => 'নিবন্ধনের প্রয়োজন নেই';

  @override
  String get billing_cancellation => 'Google Play-তে বাতিল করুন';

  @override
  String get billing_premiumTitle => 'আপনার সংযোগ, আরও সুরক্ষিত।';

  @override
  String get billing_premiumSubtitle => 'নিজের গতিতে সংযোগ সুরক্ষিত রাখুন।';

  @override
  String get billing_priceMonthly => 'প্রতি মাসে';

  @override
  String get billing_priceYearly => 'প্রতি বছরে';

  @override
  String get billing_trialToday => 'আজ কিছু পরিশোধ করতে হবে না';

  @override
  String get billing_trialConfirmation =>
      'আপনি নিশ্চিত করার আগে Google Play তারিখ, চূড়ান্ত পরিমাণ ও প্রযোজ্য কর নিশ্চিত করবে।';

  @override
  String get billing_offerChanged =>
      'এই অফারের শর্ত বদলে গেছে। প্ল্যানগুলো রিফ্রেশ করে আবার বেছে নিন।';

  @override
  String get status_waitingNetwork => 'নেটওয়ার্কের অপেক্ষায়';

  @override
  String get status_waitingNetworkDetail =>
      'কোনো নেটওয়ার্ক উপলব্ধ নেই। নেটওয়ার্ক ফিরে এলে VPN সংযোগ যাচাই করবে।';

  @override
  String get locations_favoriteLoadFailed =>
      'প্রিয়গুলো লোড করা যায়নি। আবার চেষ্টা করুন।';

  @override
  String get locations_favoritesLoading => 'প্রিয়গুলো লোড হচ্ছে…';

  @override
  String get devices_outdated => 'এই তালিকাটি আপ-টু-ডেট নাও হতে পারে।';

  @override
  String get devices_removed =>
      'এই ডিভাইসটি আপনার অ্যাকাউন্ট থেকে সরানো হয়েছে। এটি আবার নিবন্ধন করতে VPN সংযুক্ত করুন।';

  @override
  String get devices_removedVpnOn =>
      'এই ডিভাইসটি আপনার অ্যাকাউন্ট থেকে সরানো হয়েছে, তাই এর VPN আর কাজ করতে পারবে না। VPN বন্ধ করুন, তারপর ডিভাইসটি পুনরায় নিবন্ধন করতে আবার সংযুক্ত করুন।';

  @override
  String smartDns_nextChange(Object date) {
    return 'পরবর্তী পরিবর্তন সম্ভব: $date';
  }

  @override
  String get connection_protocolLocked =>
      'প্রোটোকল পরিবর্তন করতে VPN-এর সংযোগ বিচ্ছিন্ন করুন।';

  @override
  String connection_locationUnavailable(Object name) {
    return '$name অবস্থানটি এই মুহূর্তে উপলব্ধ নেই। অন্য একটি অবস্থান বেছে নিন বা পরে আবার চেষ্টা করুন।';
  }

  @override
  String get settings_contactSupport => 'সহায়তা টিমের সঙ্গে যোগাযোগ করুন';

  @override
  String guest_deviceLimit(Object limit) {
    return 'এই সাবস্ক্রিপশনটি ইতিমধ্যে $limitটি ডিভাইসে ব্যবহৃত হচ্ছে। সেগুলো দেখতে এবং একটি সরাতে আপনার অ্যাকাউন্ট তৈরি করুন।';
  }

  @override
  String get guest_removeDeviceWarning =>
      'অ্যাকাউন্ট না থাকলে, সরানোর পর এই ডিভাইসটি আর নিবন্ধন করা যাবে না। আপনার VPN অ্যাক্সেস বজায় রাখতে আগে আপনার অ্যাকাউন্ট তৈরি করুন।';

  @override
  String get guest_deviceRemoved =>
      'এই ডিভাইসটি আপনার সাবস্ক্রিপশন থেকে সরানো হয়েছে। এটি আবার নিবন্ধন করতে আপনার অ্যাকাউন্ট তৈরি করুন।';

  @override
  String get notice_tryAgainLater => 'পরে আবার চেষ্টা করুন।';

  @override
  String get billing_purchaseRefused =>
      'এই অ্যাকাউন্ট দিয়ে এখন সাবস্ক্রিপশন নেওয়া যাচ্ছে না। পরে আবার চেষ্টা করুন।';

  @override
  String get billing_otherPaymentDue =>
      'আপনার বর্তমান সাবস্ক্রিপশনের একটি পেমেন্ট বকেয়া আছে। নতুন সাবস্ক্রিপশন নেওয়ার আগে সেটি পরিশোধ করুন।';

  @override
  String get guest_purchaseUnclaimed =>
      'এই কেনাকাটা আপনার অ্যাকাউন্টের সঙ্গে যুক্ত করতে সাইন ইন করুন অথবা অতিথি হিসেবে চালিয়ে যান।';

  @override
  String get guest_credentialRejected =>
      'এই অতিথি অ্যাকাউন্টটি আর ব্যবহার করা যাবে না। সাইন ইন করুন বা নতুন অতিথি অ্যাকাউন্ট তৈরি করুন।';

  @override
  String get guest_continueAsGuest => 'অতিথি হিসেবে চালিয়ে যান';

  @override
  String get billing_appleAccountMismatch =>
      'এই কেনাকাটা অন্য একটি FuzeVPN অ্যাকাউন্টের। সেই অ্যাকাউন্টে সাইন ইন করুন অথবা অতিথি অ্যাকাউন্ট ফিরে পেতে কেনাকাটা পুনরুদ্ধার করুন।';

  @override
  String get apple_emailRequired =>
      'আপনার অ্যাকাউন্ট তৈরি করতে Apple-কে একটি ইমেল ঠিকানা দিতে হবে।';

  @override
  String get account_deletionPassword =>
      'আপনার অ্যাকাউন্ট মুছে ফেলা নিশ্চিত করতে আপনার পাসওয়ার্ড লিখুন।';

  @override
  String get account_deletionWrongPassword =>
      'পাসওয়ার্ড ভুল। আপনার অ্যাকাউন্ট মুছে ফেলা হয়নি।';

  @override
  String get account_deletionPaymentPending =>
      'এই অ্যাকাউন্টে একটি পেমেন্ট প্রক্রিয়া চলছে। সেটি শেষ হলে আবার চেষ্টা করুন।';

  @override
  String get account_deletionUnavailable =>
      'এই অ্যাকাউন্টটি এখনও অ্যাপে মুছে ফেলা যায় না। এর অনুরোধ করতে সহায়তা টিমের সঙ্গে যোগাযোগ করুন।';
}
