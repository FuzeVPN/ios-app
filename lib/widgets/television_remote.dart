import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// What a TV remote needs beyond a phone's keyboard support.
///
/// - The focus shows from the first screen: a remote has no touch to fall
///   back on.
/// - Up and down leave a text field, which would otherwise keep them to move
///   its cursor and trap the remote once the keyboard is closed.
/// - OK on a text field opens the keyboard again.
/// - While a text field has the focus, the lower half of the screen is left to
///   the keyboard. TV keyboards float over the app without reporting the space
///   they cover, which would hide the field being typed in.
class TelevisionRemote extends StatefulWidget {
  const TelevisionRemote({super.key, required this.child});

  final Widget child;

  /// Share of the height, from the bottom, kept free for the keyboard.
  static const double keyboardShare = 0.5;

  static const Map<ShortcutActivator, Intent> shortcuts =
      <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
          TraversalDirection.up,
          ignoreTextFields: false,
        ),
        SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
          TraversalDirection.down,
          ignoreTextFields: false,
        ),
      };

  @override
  State<TelevisionRemote> createState() => _TelevisionRemoteState();
}

class _TelevisionRemoteState extends State<TelevisionRemote> {
  late final FocusHighlightStrategy _previousStrategy;
  final Map<Type, Action<Intent>> _actions = <Type, Action<Intent>>{
    ActivateIntent: _OpenKeyboardAction(),
  };
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _previousStrategy = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    FocusManager.instance.addListener(_focusChanged);
    _editing = _focusedField() != null;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    FocusManager.instance.highlightStrategy = _previousStrategy;
    super.dispose();
  }

  void _focusChanged() {
    final bool editing = _focusedField() != null;
    if (mounted && editing != _editing) setState(() => _editing = editing);
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData media = MediaQuery.of(context);
    final double keyboard = _editing
        ? media.size.height * TelevisionRemote.keyboardShare
        : 0;
    // The same tree whether or not a field is edited: the pages keep their
    // state when the keyboard space comes and goes.
    return MediaQuery(
      data: media.copyWith(
        viewInsets: media.viewInsets.copyWith(
          bottom: math.max(media.viewInsets.bottom, keyboard),
        ),
      ),
      child: Shortcuts(
        shortcuts: TelevisionRemote.shortcuts,
        child: Actions(actions: _actions, child: widget.child),
      ),
    );
  }
}

/// The text field that holds the focus, if any.
EditableTextState? _focusedField([BuildContext? context]) {
  final BuildContext? focused =
      context ?? FocusManager.instance.primaryFocus?.context;
  if (focused == null || !focused.mounted) return null;
  return focused.findAncestorStateOfType<EditableTextState>();
}

/// OK on a text field: buttons answer it themselves, a field does not.
class _OpenKeyboardAction extends ContextAction<ActivateIntent> {
  @override
  bool isEnabled(ActivateIntent intent, [BuildContext? context]) =>
      _focusedField(context) != null;

  @override
  Object? invoke(ActivateIntent intent, [BuildContext? context]) {
    _focusedField(context)?.requestKeyboard();
    return null;
  }
}
