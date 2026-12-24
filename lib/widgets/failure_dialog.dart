import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../l10n/app_copy.dart';
import 'whole_words.dart';

/// Shows [notice] over the page whose control failed: the shared notice may
/// be a long scroll away from it. True when the user takes the way out it
/// offers, [actionKey]: to try again unless another one is given.
Future<bool> showFailureDialog(
  BuildContext context, {
  required Key key,
  required AppNotice notice,
  String actionKey = 'action.retry',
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
        content: WholeWords(
          child: Text(
            context.copy(notice.messageKey, arguments: notice.arguments),
          ),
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
