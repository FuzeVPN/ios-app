import 'package:flutter/material.dart';

/// A submission can start between two gestures in the same frame. Update
/// the route's veto synchronously, without waiting for the next build.
class FormPopScope extends StatefulWidget {
  const FormPopScope({
    super.key,
    required this.changes,
    required this.canPop,
    required this.child,
    this.onPopInvokedWithResult,
  });

  final Listenable changes;
  final bool Function() canPop;
  final PopInvokedWithResultCallback<Object?>? onPopInvokedWithResult;
  final Widget child;

  /// An iOS back swipe that already started can finish without another veto.
  static bool canSubmit(BuildContext context) {
    final route = ModalRoute.of(context);
    return route != null && route.isCurrent && !route.popGestureInProgress;
  }

  @override
  State<FormPopScope> createState() => _FormPopScopeState();
}

class _FormPopScopeState extends State<FormPopScope>
    implements PopEntry<Object?> {
  ModalRoute<Object?>? _route;

  @override
  late final ValueNotifier<bool> canPopNotifier = ValueNotifier(
    widget.canPop(),
  );

  void _update() => canPopNotifier.value = widget.canPop();

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_update);
  }

  @override
  void didUpdateWidget(FormPopScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.changes != oldWidget.changes) {
      oldWidget.changes.removeListener(_update);
      widget.changes.addListener(_update);
    }
    _update();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ModalRoute.of(context);
    if (next == _route) return;
    _route?.unregisterPopEntry(this);
    _route = next;
    _route?.registerPopEntry(this);
  }

  @override
  void onPopInvoked(bool didPop) => onPopInvokedWithResult(didPop, null);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) =>
      widget.onPopInvokedWithResult?.call(didPop, result);

  @override
  void dispose() {
    widget.changes.removeListener(_update);
    _route?.unregisterPopEntry(this);
    canPopNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
