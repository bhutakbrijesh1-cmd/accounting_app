import 'package:flutter/material.dart';
import 'supabase_signaling_service.dart';
import '../calling_page.dart';
import '../main.dart'; // import navigator key

class CallProvider with ChangeNotifier {
  final SupabaseSignalingService signaling = SupabaseSignalingService();
  bool _isInit = false;

  void init(BuildContext context, String userId, {String? userName}) {
    if (_isInit) return;
    _isInit = true;
    signaling.connect(userId, userName: userName);

    signaling.onOfferReceived = (from, sdp, callerName, uuid) {
      if (navigatorKey.currentState != null) {
        navigatorKey.currentState!.push(
          MaterialPageRoute(
            builder: (context) => CallingPage(
              otherUserName: callerName ?? 'Customer calling...',
              otherUserId: from,
              isIncoming: true,
              signaling: signaling as dynamic,
              incomingOffer: {'sdp': sdp, 'type': 'offer'},
            ),
          ),
        );
      }
    };
  }
}
