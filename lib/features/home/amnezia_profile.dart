part of 'home_shell.dart';

/// The API revoked this device's AmneziaWG key: connecting again creates a
/// new pair. Consent applies only to the account, device and destination
/// shown when opening the dialog.
Future<void> _confirmAmneziaRenewal(
  BuildContext context,
  VpnAppController controller,
) async {
  final session = controller.sessionIdentity;
  final operation = controller.locationChangeSessionIdentity;
  final account = controller.profile?.userId;
  final device = controller.currentDeviceId;
  final location = controller.selectedLocation?.id;
  if (session == null || account == null) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      void answer(bool confirmed) {
        if (ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop(confirmed);
        }
      }

      return AlertDialog(
        scrollable: true,
        icon: Icon(Icons.key, color: Theme.of(context).colorScheme.secondary),
        title: WholeWords(
          child: Text(context.copy('connection.renewAmneziaTitle')),
        ),
        content: WholeWords(
          child: Text(context.copy('connection.renewAmneziaBody')),
        ),
        actions: [
          TextButton(
            key: const ValueKey('amnezia-change-cancel'),
            autofocus: true,
            onPressed: () => answer(false),
            child: WholeWords(child: Text(context.copy('action.cancel'))),
          ),
          FilledButton(
            key: const ValueKey('amnezia-change-confirm'),
            onPressed: () => answer(true),
            child: WholeWords(child: Text(context.copy('connection.connect'))),
          ),
        ],
      );
    },
  );
  if (!context.mounted ||
      confirmed != true ||
      !identical(session, controller.sessionIdentity) ||
      !identical(operation, controller.locationChangeSessionIdentity) ||
      account != controller.profile?.userId ||
      device != controller.currentDeviceId ||
      location != controller.selectedLocation?.id) {
    return;
  }
  if (controller.selectedProtocol == VpnProtocol.amneziaWg &&
      controller.amneziaRenewalRequired &&
      controller.amneziaProposable &&
      controller.canSelectProtocol) {
    await controller.confirmAmneziaRenewal();
  }
}
