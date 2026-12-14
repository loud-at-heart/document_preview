/// Web registration. Nothing to register: on web the bundled page runs in an iframe
/// (lib/src/platform_web.dart) and nothing goes through the method channel.
library;

class DocumentPreviewWeb {
  // ponytail: Object, not flutter_web_plugins' Registrar: nothing is registered.
  static void registerWith(Object registrar) {}
}
