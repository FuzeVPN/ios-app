import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../core/security_challenge.dart';
import '../l10n/app_copy.dart';

/// Bound to the submitting route. Neither the address nor the password
/// crosses the native challenge channel. Only a separate, explicit tap
/// releases the one-use proof to the request that prompted the challenge.
Future<String> Function() emailChallengePrompt(
  BuildContext context, {
  required bool login,
}) => () async {
  void checkForm() {
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
      throw SecurityChallengeException('interrupted');
    }
  }

  checkForm();
  FocusScope.of(context).unfocus();
  final title = context.copy('google.challengeTitle');
  final cancel = context.copy('action.cancel');
  final submit = context.copy(login ? 'action.login' : 'passwordReset.send');
  final gateway = NativeSecurityChallengeGateway(
    action: login
        ? EmailChallengeAction.login
        : EmailChallengeAction.passwordReset,
  );
  final random = Random.secure();
  final requestId = base64UrlEncode(
    List<int>.generate(24, (_) => random.nextInt(256)),
  );
  final elapsed = Stopwatch()..start();
  final proof = await gateway.solve(
    requestId: requestId,
    title: title,
    cancelLabel: cancel,
  );
  if (!context.mounted) throw SecurityChallengeException('interrupted');
  checkForm();
  const validity = Duration(minutes: 4);
  if (elapsed.elapsed >= validity) throw SecurityChallengeException('expired');
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.verified_outlined),
      title: Text(title),
      content: Text(
        context.copy(
          'diagnostics.checkResult',
          arguments: {'result': 'passed'},
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancel),
        ),
        FilledButton(
          key: const ValueKey('email-challenge-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(submit),
        ),
      ],
    ),
  );
  bool expired = false;
  final timer = Timer(validity - elapsed.elapsed, () {
    expired = true;
    if (route.isActive) navigator.removeRoute(route);
  });
  try {
    final confirmed = await navigator.push(route);
    if (expired || elapsed.elapsed >= validity) {
      throw SecurityChallengeException('expired');
    }
    if (confirmed != true) throw SecurityChallengeException('cancelled');
    checkForm();
    return proof.token;
  } finally {
    timer.cancel();
  }
};
