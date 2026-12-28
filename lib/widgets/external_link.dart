import 'package:flutter/material.dart';
import 'package:qr/qr.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_theme.dart';
import '../core/device_profile.dart';
import '../l10n/app_copy.dart';
import 'copy_outcome.dart';
import 'fuze_design.dart';
import 'whole_words.dart';

// A route owns its launch until the fallback dialog has also been closed.
final _pendingLinks = Expando<Set<Uri>>();

/// Offers a usable address when Android cannot open the public page: to copy,
/// or to scan with a phone, the only way out on a TV without a browser.
///
/// A TV goes straight to the address and its QR code. Android TV answers
/// links with a stub that shows nothing, so a launch there seems to succeed
/// while no page opens; and a page is not read from a sofa anyway.
///
/// A `mailto:` link opens the mail app. Without one, the bare address is
/// offered to copy: it is written to, not opened in a browser.
Future<void> openExternalLink(
  BuildContext context,
  Uri url, {
  bool Function()? stillVisiting,
}) async {
  final route = ModalRoute.of(context);
  if (route?.isCurrent == false) return;
  final pending = _pendingLinks[route ?? context] ??= <Uri>{};
  if (!pending.add(url)) return;
  try {
    final bool television = DeviceProfile.of(context).television;
    bool opened = false;
    if (!television) {
      try {
        opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      } on Exception {
        // A missing browser and a platform launch refusal use the same fallback.
      }
    }
    if (opened ||
        !context.mounted ||
        route?.isCurrent == false ||
        stillVisiting?.call() == false) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _ExternalLinkFailureDialog(
        url: url,
        titleKey: url.isScheme('mailto')
            ? 'settings.contactSupport'
            : television
            ? 'externalLink.elsewhere'
            : 'externalLink.failed',
      ),
    );
  } finally {
    pending.remove(url);
  }
}

class _ExternalLinkFailureDialog extends StatefulWidget {
  const _ExternalLinkFailureDialog({required this.url, required this.titleKey});
  final Uri url;
  final String titleKey;

  @override
  State<_ExternalLinkFailureDialog> createState() =>
      _ExternalLinkFailureDialogState();
}

/// The outcome of a copy. It stays displayed while the next copy runs.
enum _CopyResult {
  copied('externalLink.copied', mailKey: 'action.copied'),
  failed('externalLink.copyFailed', mailKey: 'action.copyFailed');

  const _CopyResult(this.messageKey, {required this.mailKey});

  final String messageKey;
  final String mailKey;
}

class _ExternalLinkFailureDialogState
    extends State<_ExternalLinkFailureDialog> {
  bool _copying = false;
  ({GlobalKey key, _CopyResult result})? _copyResult;

  bool get _mail => widget.url.isScheme('mailto');
  String get _address => _mail ? widget.url.path : widget.url.toString();

  Future<void> _copy() async {
    if (_copying || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() => _copying = true);
    final copied = await copyToClipboard(_address);
    if (!mounted) return;
    // Reveal a fresh live region even for two identical results. A small
    // screen can be scrolled to either the title or the QR code.
    final key = GlobalKey();
    setState(() {
      _copying = false;
      _copyResult = (
        key: key,
        result: copied ? _CopyResult.copied : _CopyResult.failed,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final result = key.currentContext;
      if (result != null) await Scrollable.ensureVisible(result);
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    // A remote cannot scroll text: on a TV the room goes to the code and its
    // explanation, not to the icon.
    icon: DeviceProfile.of(context).television
        ? null
        : Center(
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                Icons.open_in_new,
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
            ),
          ),
    title: WholeWords(
      child: Text(
        context.copy(widget.titleKey),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // The failure message directs the reader to the address below.
        if (_copyResult case final copy?) ...<Widget>[
          Semantics(
            key: copy.key,
            container: true,
            liveRegion: true,
            child: Text(
              context.copy(
                _mail ? copy.result.mailKey : copy.result.messageKey,
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: copy.result == _CopyResult.failed
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        FuzePanel(
          tone: FuzePanelTone.wash,
          padding: const EdgeInsets.all(14),
          child: SelectableText(
            _address,
            textDirection: TextDirection.ltr,
            style: FuzeVpnTheme.mono(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        if (!_mail) ...<Widget>[
          const SizedBox(height: 16),
          Center(
            child: LinkQrCode(
              url: widget.url,
              size: DeviceProfile.of(context).television ? 144 : 168,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            context.copy('externalLink.scan'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () {
          if (ModalRoute.of(context)?.isCurrent == true) {
            Navigator.of(context).pop();
          }
        },
        child: WholeWords(child: Text(context.copy('action.close'))),
      ),
      FilledButton.icon(
        key: const ValueKey('copy-external-link'),
        onPressed: _copying ? null : _copy,
        icon: const Icon(Icons.copy_outlined),
        label: WholeWords(
          child: Text(
            context.copy(_mail ? 'action.copy' : 'externalLink.copy'),
          ),
        ),
      ),
    ],
  );
}

/// [url] as a QR code, dark on white whatever the theme, with the quiet zone
/// scanners need. Nothing at all when the address does not fit in one.
class LinkQrCode extends StatelessWidget {
  const LinkQrCode({super.key, required this.url, this.size = 168});

  final Uri url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final QrImage image;
    try {
      image = QrImage(
        QrCode(
          payload: QrPayload.fromString(url.toString()),
          errorCorrectLevel: QrErrorCorrectLevel.medium,
        ),
      );
    } on InputTooLongException {
      return const SizedBox.shrink();
    }
    return ExcludeSemantics(
      child: CustomPaint(
        key: const ValueKey('external-link-qr'),
        size: Size.square(size),
        painter: _QrPainter(image),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.image);

  final QrImage image;

  /// The margin of light modules around the code that scanners require.
  static const int quietZone = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final int modules = image.moduleCount + 2 * quietZone;
    // Whole pixels per module keep every edge sharp.
    final double module = (size.shortestSide / modules).floorToDouble();
    if (module < 1) return;
    final double side = module * modules;
    final Offset origin = Offset(
      (size.width - side) / 2,
      (size.height - side) / 2,
    );
    canvas.drawRect(origin & Size.square(side), Paint()..color = Colors.white);
    final Path dark = Path();
    for (int row = 0; row < image.moduleCount; row++) {
      for (int column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        dark.addRect(
          Rect.fromLTWH(
            origin.dx + (column + quietZone) * module,
            origin.dy + (row + quietZone) * module,
            module,
            module,
          ),
        );
      }
    }
    canvas.drawPath(dark, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.image != image;
}
