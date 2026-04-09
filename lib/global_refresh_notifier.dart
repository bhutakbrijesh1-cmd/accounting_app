import 'package:flutter/foundation.dart';
import 'dart:async';

class GlobalRefreshNotifier extends ChangeNotifier {
  static final GlobalRefreshNotifier instance = GlobalRefreshNotifier._();
  GlobalRefreshNotifier._();

  bool forceLogout = false;
  String? newRoleMessage;
  Timer? _debounceTimer;

  void notifyLogout() {
    forceLogout = true;
    notifyListeners();
  }

  void notifyRoleChange(String role) {
    newRoleMessage = role;
    notifyListeners();
  }

  void clearRoleMessage() {
    newRoleMessage = null;
  }

  /// Debounced Refresh: Prevents UI flickering during bulk background sync
  void notifyRefresh() {
    if (_debounceTimer?.isActive ?? false) _debounceTimer!.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }
}
