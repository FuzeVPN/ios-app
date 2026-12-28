import 'package:flutter/material.dart';

import '../core/platform_features.dart';
import '../l10n/app_copy.dart';
import '../l10n/app_languages.dart';
import 'country_flag.dart';
import 'fuze_design.dart';
import 'preference_sheet.dart';

/// The same language choices are available before and after authentication.
class LanguageSettings extends StatelessWidget {
  const LanguageSettings({
    super.key,
    required this.locale,
    required this.onChanged,
    this.compact = false,
  });

  final Locale? locale;
  final ValueChanged<Locale?> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return TextButton.icon(
        style: TextButton.styleFrom(
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        onPressed: () => _showPicker(context),
        icon: const Icon(Icons.language),
        label: Text(
          _languageLabel(context, locale ?? Localizations.localeOf(context)),
        ),
      );
    }
    return ListTile(
      minVerticalPadding: 16,
      leading: _LanguageFlag(locale: locale),
      title: Text(context.copy('settings.language')),
      subtitle: Text(_languageLabel(context, locale)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _showPicker(context),
    );
  }

  Future<void> _showPicker(
    BuildContext context,
  ) => showPreferenceSheet<Locale?>(
    context,
    onChanged: onChanged,
    children: (sheet, choose) => [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: FuzePageHeader(
          title: sheet.copy('settings.language'),
          compact: true,
        ),
      ),
      for (final choice in <Locale?>[
        null,
        ...AppLanguages.sorted.map((language) => language.locale),
      ])
        Semantics(
          localeForSubtree: choice,
          child: ListTile(
            key: ValueKey('language-${choice?.toLanguageTag() ?? 'system'}'),
            minVerticalPadding: 14,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            leading: _LanguageFlag(locale: choice),
            title: Text(_languageLabel(sheet, choice)),
            trailing: locale == choice ? const Icon(Icons.check_circle) : null,
            selected: locale == choice,
            onTap: () => choose(choice),
          ),
        ),
      if (PlatformFeatures.supportsVpnNotifications)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
            sheet.copy('settings.languageDescription'),
            style: Theme.of(sheet).textTheme.bodySmall?.copyWith(
              color: Theme.of(sheet).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
    ],
  );
}

String _languageLabel(BuildContext context, Locale? locale) =>
    AppLanguages.find(locale)?.name ?? context.copy('language.system');

class _LanguageFlag extends StatelessWidget {
  const _LanguageFlag({required this.locale});
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    final country = AppLanguages.find(locale)?.flag;
    return SizedBox(
      width: 28,
      child: country == null
          ? const Icon(Icons.language)
          : CountryFlag(countryCode: country, width: 28, height: 21),
    );
  }
}
