import 'package:flutter/material.dart';

/// Both pickers use the sheet's live locale. A null language is a valid
/// selection (system), distinct from dismissing without selecting a row.
Future<void> showPreferenceSheet<T>(
  BuildContext context, {
  required ValueChanged<T> onChanged,
  required List<Widget> Function(BuildContext, ValueChanged<T>) children,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheet) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheet).height * .8,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children(sheet, (choice) {
            if (!sheet.mounted || ModalRoute.isCurrentOf(sheet) != true) return;
            Navigator.of(sheet).pop();
            onChanged(choice);
          }),
        ),
      ),
    ),
  ),
);
