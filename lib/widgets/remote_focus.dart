import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Outlines the focused control while a remote or a keyboard drives the app.
///
/// Material's own focus overlays are too faint to be seen from a sofa. This
/// ring follows the primary focus across pages, dialogs and scrolling, and
/// disappears as soon as the screen is touched again.
class RemoteFocusHighlight extends StatefulWidget {
  const RemoteFocusHighlight({super.key, required this.child});

  final Widget child;

  /// Space between the control and the ring.
  static const double gap = 3;

  /// Thickness of the ring.
  static const double stroke = 3;

  @override
  State<RemoteFocusHighlight> createState() => _RemoteFocusHighlightState();
}

class _RemoteFocusHighlightState extends State<RemoteFocusHighlight> {
  final GlobalKey _area = GlobalKey(debugLabel: 'remote-focus-area');
  Rect? _ring;
  bool _watching = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
    FocusManager.instance.addHighlightModeListener(_modeChanged);
    _watch(requestFrame: true);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    FocusManager.instance.removeHighlightModeListener(_modeChanged);
    super.dispose();
  }

  void _focusChanged() => _watch(requestFrame: true);

  void _modeChanged(FocusHighlightMode mode) => _watch(requestFrame: true);

  /// Rereads the ring after each frame while a remote drives the app, so it
  /// follows scrolling and route transitions. Only a focus change and a moved
  /// ring ask for a frame: an idle screen stays idle.
  void _watch({bool requestFrame = false}) {
    if (!mounted) return;
    if (!_watching) {
      _watching = true;
      SchedulerBinding.instance.addPostFrameCallback(_afterFrame);
    }
    if (requestFrame) SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _afterFrame(Duration _) {
    _watching = false;
    if (!mounted) return;
    final Rect? ring = _focusedRing();
    if (ring != _ring) setState(() => _ring = ring);
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      _watch();
    }
  }

  Rect? _focusedRing() {
    if (FocusManager.instance.highlightMode != FocusHighlightMode.traditional) {
      return null;
    }
    final FocusNode? node = FocusManager.instance.primaryFocus;
    final BuildContext? focused = node?.context;
    if (node == null ||
        node is FocusScopeNode ||
        focused == null ||
        !focused.mounted) {
      return null;
    }
    // A text field draws its own focused border, around the whole field.
    if (focused.findAncestorWidgetOfExactType<EditableText>() != null) {
      return null;
    }
    final RenderObject? area = _area.currentContext?.findRenderObject();
    final RenderObject? target = focused.findRenderObject();
    if (area is! RenderBox ||
        target is! RenderBox ||
        !area.hasSize ||
        !target.attached ||
        !target.hasSize) {
      return null;
    }
    Rect rect = MatrixUtils.transformRect(
      target.getTransformTo(area),
      Offset.zero & target.size,
    );
    // Inside a list, keep the ring within what the list shows.
    ScrollableState? scrollable = Scrollable.maybeOf(focused);
    while (scrollable != null) {
      final RenderObject? viewport = scrollable.context.findRenderObject();
      if (viewport is RenderBox && viewport.hasSize && viewport.attached) {
        final Rect visible = MatrixUtils.transformRect(
          viewport.getTransformTo(area),
          Offset.zero & viewport.size,
        );
        rect = rect.intersect(visible);
      }
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    if (rect.isEmpty || rect.width < 1 || rect.height < 1) return null;
    // A focus node around a whole page is not a control to outline.
    final Size size = area.size;
    if (rect.width >= size.width * 0.9 && rect.height >= size.height * 0.9) {
      return null;
    }
    return rect;
  }

  @override
  Widget build(BuildContext context) {
    final Color color = Theme.of(context).colorScheme.secondary;
    return Stack(
      key: _area,
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        if (_ring case final Rect ring)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey('remote-focus-ring'),
                painter: _RingPainter(ring: ring, color: color),
              ),
            ),
          ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.ring, required this.color});

  final Rect ring;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double outset =
        RemoteFocusHighlight.gap + RemoteFocusHighlight.stroke / 2;
    final double radius = (ring.shortestSide / 2).clamp(0, 10) + outset;
    canvas.drawRRect(
      RRect.fromRectAndRadius(ring.inflate(outset), Radius.circular(radius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = RemoteFocusHighlight.stroke
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.ring != ring || oldDelegate.color != color;
}
