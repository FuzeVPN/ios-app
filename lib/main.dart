import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'core/api_origin.dart';
import 'core/device_profile.dart';
import 'widgets/third_party_notices.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Flutter handles the Android window; explicitly request edge-to-edge on
  // supported versions (API 29+). SafeAreas protect bars/cutouts on 15/16 too.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  registerThirdPartyNotices();
  final DeviceProfile device = await DeviceProfile.load();
  final debugApi = await debugApiOrigin();
  runApp(FuzeVpnApp(device: device, debugApi: debugApi));
}
