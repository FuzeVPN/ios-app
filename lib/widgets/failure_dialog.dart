import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../l10n/app_copy.dart';
import 'notice_card.dart';
import 'whole_words.dart';

/// Shows [notice] over the page whose control failed: the shared notice may
/// be a long scroll away from it. True when the user takes the way out it
/// offers, [actionKey]: to try again unless another one is given.
Future<bool> showFailureDialog(
  BuildContext context, {
  required Key key,
  required AppNotice notice,
  String actionKey = 'action.retry',
  Widget? retryDetails,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        key: key,
        scrollable: true,
        icon: Icon(
          Icons.error_outline,
          color: Theme.of(context).colorScheme.error,
        ),
        title: WholeWords(
          child: Text(
            context.copy(notice.titleKey, arguments: notice.arguments),
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            WholeWords(
              child: Text(
                context.copy(notice.messageKey, arguments: notice.arguments),
              ),
            ),
            if (retryDetails != null) ...[
              const SizedBox(height: 10),
              retryDetails,
            ],
            if (notice.supportReference case final String reference) ...[
              const SizedBox(height: 10),
              SupportReference(reference: reference),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: WholeWords(child: Text(context.copy('action.close'))),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: WholeWords(child: Text(context.copy(actionKey))),
          ),
        ],
      ),
    ) ??
    false;
