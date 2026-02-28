import 'package:flutter/foundation.dart';

/// Global singleton notifier for real-time synchronization across the app.
/// 
/// Usage:
/// - Call `GlobalRefreshNotifier.instance.notifyRefresh()` after data changes
/// - Listen with `GlobalRefreshNotifier.instance.addListener(callback)`
/// 
/// This ensures instant UI updates across all pages when:
/// - Edit Flag is triggered
/// - Excel data is imported
/// - Transactions are added/modified/deleted
class GlobalRefreshNotifier extends ChangeNotifier {
  // Singleton instance
  static final GlobalRefreshNotifier instance = GlobalRefreshNotifier._();
  
  // Private constructor
  GlobalRefreshNotifier._();
  
  /// Notify all listeners that data has changed and UI should refresh
  void notifyRefresh() {
    notifyListeners();
  }
  
  /// Notify with a specific context (optional, for debugging)
  void notifyRefreshWithContext(String context) {
    debugPrint('GlobalRefresh triggered by: $context');
    notifyListeners();
  }
}
