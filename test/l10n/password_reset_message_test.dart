import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

void main() {
  test('web checkout, paid purchase and resend have separate guidance', () {
    for (final language in AppLanguages.all) {
      final local = lookupAppLocalizations(language.locale);
      final pending = local.notice_api_message('guest_claim_pending');
      expect(pending, isNot(local.notice_api_message('other')));
      expect(
        AppCopy.resolve(local, 'guest.webClaimPending'),
        pending,
        reason: language.tag,
      );
      final checkout = local.notice_api_message('guest_checkout_pending');
      expect(checkout, isNot(pending), reason: language.tag);
      expect(checkout, isNot(local.notice_api_message('other')));
      expect(checkout, isNot(local.account_deletionPaymentPending));
      expect(
        local.notice_api_title('guest_checkout_pending'),
        isNot(local.notice_api_title('other')),
        reason: language.tag,
      );
      expect(
        AppCopy.resolve(local, 'guest.webCheckoutPending'),
        checkout,
        reason: language.tag,
      );
      final received = AppCopy.resolve(local, 'verification.requestReceived');
      expect(
        received,
        local.verification_requestReceived,
        reason: language.tag,
      );
      expect(
        received,
        isNot(local.notice_controller_message('verification_email_sent', '')),
        reason: language.tag,
      );
    }
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(
      fr.notice_api_message('guest_claim_pending'),
      'Un achat fait sur le site attend d’être finalisé pour cette adresse. '
      'Consultez le lien reçu par e-mail ou contactez le support.',
    );
    expect(fr.verification_requestReceived, 'Votre demande a bien été reçue.');
    expect(fr.notice_api_title('guest_checkout_pending'), 'Paiement en cours');
    expect(
      fr.notice_api_message('guest_checkout_pending'),
      'Un paiement est en cours sur le site pour cette adresse. '
      'Réessayez une fois le paiement terminé.',
    );
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      en.notice_api_message('guest_claim_pending'),
      endsWith('Open the link in your email or contact support.'),
    );
    expect(en.verification_requestReceived, 'Your request was received.');
  });

  final cases = <(String, String, String, String)>[
    ('fr', 'reçue', 'pourra', 'vient d’être envoyé'),
    ('en', 'received', 'may', 'has just been sent'),
    ('de', 'erhalten', 'möglicherweise', 'wurde soeben'),
    ('es', 'recibida', 'es posible', 'se acaba de enviar'),
  ];
  for (final (language, received, conditional, oldPromise) in cases) {
    test(
      '$language reset notice acknowledges the request without promising an email',
      () async {
        final copy = await AppLocalizations.delegate.load(Locale(language));
        final title = copy.notice_controller_title('password_reset_sent');
        final message = copy.notice_controller_message(
          'password_reset_sent',
          '',
        );
        expect(title, contains(received));
        expect(message, contains(conditional));
        expect(message, isNot(contains(oldPromise)));
      },
    );
  }
}
