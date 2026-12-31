import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the font of the Google button from the sources: the app does not
/// bundle it while `IosServices.googleSignIn` is off.
Future<void> loadGoogleSans() {
  final file = File('assets/fonts/GoogleSans-Variable.ttf');
  final bytes = file.readAsBytes().then(ByteData.sublistView);
  return (FontLoader('Google Sans')..addFont(bytes)).load();
}
