import 'package:supabase_flutter/supabase_flutter.dart';
import 'notification_service.dart';
import 'package:uuid/uuid.dart';

class SupabaseSignalingService {
  final _supabase = Supabase.instance.client;
  String? currentUserId;
  Function(String from, dynamic sdp, String? callerName, String? uuid)?
  onOfferReceived;
  Function(String from, dynamic sdp)? onAnswerReceived;
  Function(String from, dynamic candidate)? onIceCandidateReceived;
  Function(String from)? onIncomingCall;
  String? currentUserName;
  Function()? onCallEnded;
  String? activeCallUuid;
  String? activeRecipientId;

  Future<void> connect(String userId, {String? userName}) async {
    currentUserId = userId;
    currentUserName = userName;

    // Listen for incoming signals for ME
    _supabase
        .from('signals')
        .stream(primaryKey: ['id'])
        .eq('to_id', currentUserId!)
        .listen((data) async {
          for (var signal in data) {
            final String from = signal['from_id'] ?? '';
            final String type = signal['type'] ?? '';
            final Map<String, dynamic> payload = signal['data'] ?? {};
            final String? callerName = payload['callerName'];

            switch (type) {
              case 'offer':
                onOfferReceived?.call(
                  from,
                  payload['sdp'],
                  callerName,
                  payload['uuid'],
                );
                break;
              case 'answer':
                onAnswerReceived?.call(from, payload['sdp']);
                break;
              case 'ice-candidate':
                onIceCandidateReceived?.call(from, payload['candidate']);
                break;
              case 'end-call':
                onCallEnded?.call();
                break;
            }

            // Delete the signal after processing to keep the table clean
            await _supabase.from('signals').delete().eq('id', signal['id']);
          }
        });
  }

  Future<void> sendOffer(String to, dynamic sdp, {String? callerName}) async {
    final uuid = const Uuid().v4();
    activeCallUuid = uuid;
    activeRecipientId = to;

    await _addSignal(
      to,
      'offer',
      data: {
        'sdp': sdp,
        'callerName': callerName ?? currentUserName,
        'uuid': uuid,
      },
    );

    NotificationService.triggerNotification(
      recipientId: to,
      title: 'Incoming Call',
      body: '${callerName ?? currentUserName ?? "Someone"} is calling you',
      type: 'call',
      extraData: {
        'callerName': callerName ?? currentUserName ?? 'Someone',
        'callerId': currentUserId,
        'type': 'call',
        'uuid': uuid,
      },
    );
  }

  Future<void> sendAnswer(String to, dynamic sdp) async =>
      _addSignal(to, 'answer', data: {'sdp': sdp});
  Future<void> sendIceCandidate(String to, dynamic candidate) async =>
      _addSignal(to, 'ice-candidate', data: {'candidate': candidate});

  Future<void> endCall(String to) async {
    await _addSignal(to, 'end-call');
    if (activeCallUuid != null) {
      NotificationService.triggerNotification(
        recipientId: to,
        title: 'Call Cancelled',
        body: 'The caller ended the call',
        type: 'call_cancelled',
        extraData: {'type': 'call_cancelled', 'uuid': activeCallUuid!},
      );
      activeCallUuid = null;
    }
  }

  Future<void> _addSignal(
    String to,
    String type, {
    Map<String, dynamic>? data,
  }) async {
    await _supabase.from('signals').insert({
      'from_id': currentUserId,
      'to_id': to,
      'type': type,
      'data': data ?? {},
    });
  }
}
