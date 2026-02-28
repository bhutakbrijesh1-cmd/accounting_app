import 'dart:async';
import 'package:flutter/foundation.dart';

class StreamDebouncer {
  final int milliseconds;
  Timer? _timer;

  StreamDebouncer({required this.milliseconds});

  void run(VoidCallback action) {
    if (_timer != null) {
      _timer!.cancel();
    }
    _timer = Timer(Duration(milliseconds: milliseconds), action);
  }

  void dispose() {
    _timer?.cancel();
  }
}
