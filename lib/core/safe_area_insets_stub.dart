import 'package:flutter/widgets.dart';

/// No-op nativo: MediaQuery è già corretto sulle piattaforme non-web.
/// Vedi safe_area_insets.dart per il perché la versione web esiste.
class SafeAreaInsetsNotifier extends ChangeNotifier {
  EdgeInsets get value => EdgeInsets.zero;

  /// Su nativo non c'è niente da osservare.
  void start() {}
}
