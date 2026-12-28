import 'package:flutter/material.dart';

/// Validators return translated strings which FormField retains across locale
/// changes. Refresh only existing errors, without submitting again or making
/// Form announce the first error a second time.
mixin LocalizedFormValidation<T extends StatefulWidget> on State<T> {
  Locale? _validationLocale;
  final _invalidFields = <FormFieldState<Object?>>{};

  bool validateForm(GlobalKey<FormState> key) {
    final errors = key.currentState?.validateGranularly();
    if (errors == null) return false;
    _invalidFields.removeWhere((field) => !field.mounted || !field.hasError);
    _invalidFields.addAll(errors);
    if (errors.isEmpty) return true;
    // Let the first field and its correction lay out together. Align their
    // start so large instructions stay readable as the keyboard retreats.
    final first = errors.first;
    FocusScope.of(context).unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !first.mounted || !first.hasError) return;
      if (ModalRoute.of(first.context)?.isCurrent == false) return;
      await Scrollable.ensureVisible(first.context);
    });
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    if (_validationLocale == locale) return;
    _validationLocale = locale;
    if (_invalidFields.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _validationLocale != locale) return;
      _invalidFields.removeWhere(
        (field) => !field.mounted || !field.hasError || field.validate(),
      );
    });
  }
}

/// Keep the full correction instructions visible at the user's text scale.
Widget buildValidationError(BuildContext context, String message) => Text(
  message,
  style: Theme.of(
    context,
  ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
);
