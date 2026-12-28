import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../app_theme.dart';
import 'notice_card.dart';

class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.children,
    this.onRefresh,
    this.pinnedNotice,
    this.feedback,
    this.feedbackFirst = false,
    this.controller,
    this.primary,
  });

  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final NoticeCard? pinnedNotice;
  final Widget? feedback;
  final bool feedbackFirst;
  final ScrollController? controller;

  /// False: a tap on the iOS status bar does not scroll this page to its top.
  final bool? primary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) {
      final double horizontal = constraints.maxWidth > 768
          ? (constraints.maxWidth - 720) / 2
          : constraints.maxWidth < 360
          ? 16
          : 24;
      final Widget list = ListView(
        controller: controller,
        primary: primary,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 32),
        children: children,
      );
      // These tabs have long, lazy lists. A failed action must be visible
      // even when its row (e.g. a removed favorite) has left the tree.
      // Keep the list and its scroll position as the last child.
      final tallNotice =
          pinnedNotice != null &&
          MediaQuery.textScalerOf(context).scale(14) > 28;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pinnedNotice != null || feedback != null)
            ConstrainedBox(
              // At the largest text sizes the close button and two lines
              // of title exceed half the height of a small phone.
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * (tallNotice ? 2 / 3 : .5),
              ),
              child: SingleChildScrollView(
                // A replacement starts at its title and close button even
                // when the previous notice was scrolled to its reference.
                key: ValueKey((pinnedNotice?.notice, feedback?.key)),
                primary: false,
                padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: feedbackFirst
                      ? [?feedback, ?pinnedNotice]
                      : [?pinnedNotice, ?feedback],
                ),
              ),
            ),
          Expanded(
            child: onRefresh == null
                ? list
                : RefreshIndicator(onRefresh: onRefresh!, child: list),
          ),
        ],
      );
    },
  );
}

/// Scrolls the page just enough to show [child] when [value] becomes another
/// one: a message set after the control that caused it may be off screen.
/// Stays in place without a value, so that the first one also counts.
class RevealOnChange extends StatefulWidget {
  const RevealOnChange({super.key, required this.value, required this.child});

  final Object? value;
  final Widget child;

  @override
  State<RevealOnChange> createState() => _RevealOnChangeState();
}

class _RevealOnChangeState extends State<RevealOnChange> {
  @override
  void didUpdateWidget(RevealOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != null && widget.value != oldWidget.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  void _reveal() {
    if (!mounted) return;
    final RenderObject target = context.findRenderObject()!;
    final RenderAbstractViewport? viewport = RenderAbstractViewport.maybeOf(
      target,
    );
    final ScrollPosition? position = Scrollable.maybeOf(context)?.position;
    if (viewport == null || position == null) return;
    // The offsets that put it at the top and at the bottom of the page: in
    // full between them, from its start when it is taller than the page.
    final double top = viewport.getOffsetToReveal(target, 0).offset;
    final double bottom = viewport.getOffsetToReveal(target, 1).offset;
    final double offset =
        (bottom > top ? top : position.pixels.clamp(bottom, top)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    if (offset == position.pixels) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(offset);
      return;
    }
    unawaited(
      position.animateTo(
        offset,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class AccountIcon extends StatelessWidget {
  const AccountIcon({super.key, required this.icon, this.size = 40});
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: FuzeVpnTheme.signal,
        borderRadius: BorderRadius.circular(size * .2),
      ),
      child: Icon(icon, size: size * .5, color: FuzeVpnTheme.ink),
    ),
  );
}
