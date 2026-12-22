import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_copy.dart';

/// Puts [text] in the clipboard; false when it could not.
Future<bool> copyToClipboard(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}

/// Says what became of a copy, on screen and to a screen reader. Nothing
/// before the first one ([copied] null). A key of its own for each copy: a
/// screen reader announces a new node, not the same text again.
class CopyOutcome extends StatelessWidget {
  const CopyOutcome({super.key, required this.copied, required this.color});

  final bool? copied;
  final Color color;

  @override
  Widget build(BuildContext context) => switch (copied) {
    null => const SizedBox.shrink(),
    final bool copied => Semantics(
      container: true,
      liveRegion: true,
      child: Text(
        context.copy(copied ? 'action.copied' : 'action.copyFailed'),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
      ),
    ),
  };
}
