/// Production switches for services whose server-side rollout is pending.
/// The public OAuth client ID and the StoreKit catalogue do not enable them.
abstract final class IosServices {
  static const bool googleSignIn = false;
  static const bool appleSignIn = false;
  static const bool appStore = false;
}
