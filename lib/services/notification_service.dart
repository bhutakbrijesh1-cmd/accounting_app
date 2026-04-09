import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:googleapis_auth/auth_io.dart' as auth;

// Service Account JSON for FCM V1 (Direct REST API)
const Map<String, dynamic> _serviceAccountJson = {
  'type': 'service_account',
  'project_id': 'digital-accounts-f1504',
  'private_key_id': 'ca816d5e12439b18a7428cb016eaff220e3fa621',
  'private_key':
      '-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQCmznhLnp00MNqL\nGOe9E5oi0UWUNi94pvOmznxtRjfuR8UiLKyWNwZ4NgUzzLVHbAQw3rXnuGzRisDr\nhCYdo+DteACAPDE5v+GjBUpsIwrmRihnoXpFwXD3Ubk5dFK5kiColQIhsLZoMHqM\nATdd4OW3WmOmBFDvTofxWT3rshN/D0n1FKZP4FLBf4xGq3Z9LXQNaQgoULYyBQrd\nDFryIEqlDXuJ0O3ZJ2pKS98VCobUzPsJvdUtlmSWVXnGSi72feYKeXXyv5jPYZGQ\nJ5wh2MVp6jLd+XpMI6DBYTfCrYqy65Yw3npS9o6e6+8P7IcilYPfoAXfMVZZmwGw\nxWZ2oy6fAgMBAAECggEARV9pOEnnJ2WJ/n+FIWWdnQ1b2qAObidA/gaySOADMt42\nZlgeDvsjfas5zqk8W0/ZDloRXSWeXCdQxKJZF8qoKRrXWn2uG05qENqKcR7B0bMr\n6q2FpK0mxjT+y55NKVBUtMgD8u8DbaF71e5LkIeQAgldmBYDcwM+Fmn/Dp8o7JZL\nOnXW4JRlwpkRLNajLpMwwVPKJpKku4COCD9FG9EbfuUPiQezdyUcj5Gj4Ro/HhFe\nbBS1X+FPn2jxUW4qcp5BREfSRz2jArmBaVIrkobmT7OT36R/JipeyFTaa3JSput4\nJqJVFdwm7/2bXskQp+uJ9zLaRBAPusjxQjsdaqXmgQKBgQDVZmhS1hUcAlJIaiOY\nFe7uKw2ndriFPV5QhpZiz+c+Ipc3N8PyzRiZgn2ZnkkX9oEV+MIH1iTZRQNrMo0z\n/bLQoi3xh85bm69lPjvcAnik5xZLmwSJWQzWoF1dpbCf6ndE7zFinQ936hjJZsRgSu/GMtz4O7x8k5B0TgBZAdjj5wKBgQDIGvLLVoXM9b0yX6aZwIZwDSTLOB/JblPV\rlL6qNB2FJpZOind+p6/dFe+fNwHxiwRkqUT2rl1EdKJ280/ys0mqmhPJxedOgpZ\nE5jAJ1Eql8YeiK7FuCpavzl5yBxrHAbsUxXNUhsdgU/Fl2HdMk0iQsUkt2vy1+sH\n6I1Na74IiQKBgAnJvrM9+o3kVV3Y8HUDXIg0FVY/Dcueuvq6kZ9KpfKlp4Xy2twC\nKESyRYyMRBIDTnxxgoTVf68viS6bjPp7gn4rUiwn7IErLOpZ5mj6/AmkR9OD8rtS\nCFK33FB1TxqmqH3S8tLxHUqExEpImm1IQqM2pggExWp5YkDTaxSqDwa1AoGAdlTR\nTQNeXkTXXAmKOJPMLEjpgC8xROm0M8FBmq7nj1xBphAqH/WLmMYQ+TlW2FYNS1r/\nuYz3bM5cRV+wsU+ZH4tX4a7JXRWsdt6Kzt6xNdHIu9eyGoP8r+sy7twySfip82hy\nlRc/p6QHa15I5ghP6rm3YS4CbPnYJ7YSkTzshJkCgYEAvpDNu/Dbf1lhnq3I8A4/\niKRyR4W8T7j7Qodemr7PjYoUA9cCRX1FX3oaGFW5pVdyC2sJAwD5aQr9JDN6HkhQ\n0BpTqd48meppZAhpLTZxknnw/LHVHrRxOEusVldarXaaVE5k3Uh3SgdglyvezGHz\nN/YMW19NwIs5Dx9ypaWoIcY=\n-----END PRIVATE KEY-----\n',
  'client_email':
      'firebase-adminsdk-fbsvc@digital-accounts-f1504.iam.gserviceaccount.com',
  'client_id': '114927148316110672594',
  'auth_uri': 'https://accounts.google.com/o/oauth2/auth',
  'token_uri': 'https://oauth2.googleapis.com/token',
  'auth_provider_x509_cert_url': 'https://www.googleapis.com/oauth2/v1/certs',
  'client_x509_cert_url':
      'https://www.googleapis.com/robot/v1/metadata/x509/firebase-adminsdk-fbsvc%40digital-accounts-f1504.iam.gserviceaccount.com',
  'universe_domain': 'googleapis.com',
};

class NotificationService {
  static final _supabase = Supabase.instance.client;

  static Future<void> initialize() async {
    // Mobile-specific local notification setup removed to fix multi-platform build.
    // Cloud messaging is now handled via direct REST API triggers.
  }

  static Future<void> updateToken(String userId) async {
    // Token updates via Firebase SDK disabled to support Supabase-first multi-platform build.
  }

  static Future<void> showLocalNotification(
    String title,
    String body, {
    Map<String, dynamic>? data,
  }) async {
    debugPrint('🔔 [Local Notification] $title: $body');
  }

  static Future<String?> _getAccessToken() async {
    try {
      final accountCredentials = auth.ServiceAccountCredentials.fromJson(
        _serviceAccountJson,
      );
      final scopes = ['https://www.googleapis.com/auth/cloud-platform'];
      final client = await auth.clientViaServiceAccount(
        accountCredentials,
        scopes,
      );
      final accessToken = client.credentials.accessToken.data;
      client.close();
      return accessToken;
    } catch (e) {
      debugPrint('❌ Error getting access token: $e');
      return null;
    }
  }

  static Future<bool> triggerNotification({
    required String recipientId,
    required String title,
    required String body,
    String type = 'message',
    Map<String, dynamic>? extraData,
  }) async {
    try {
      debugPrint('🚀 [FCM REST] Triggering to: $recipientId');

      final accessToken = await _getAccessToken();
      if (accessToken == null) return false;

      final String cleanRecipientId = recipientId.trim().toLowerCase();

      final data = await _supabase
          .from('fcm_tokens')
          .select('token')
          .eq('user_id', cleanRecipientId)
          .maybeSingle();

      if (data == null) {
        debugPrint('❌ [FCM REST] No token for user: "$cleanRecipientId"');
        return false;
      }
      final String fcmToken = data['token'];

      final payload = {
        'message': {
          'token': fcmToken,
          'notification': {'title': title, 'body': body},
          'data': {
            'type': type,
            'title': title,
            'body': body,
            'click_action': 'FLUTTER_NOTIFICATION_CLICK',
            'status': 'done',
            ...?extraData?.map((key, value) => MapEntry(key, value.toString())),
          },
          'android': {
            'priority': 'high',
            'notification': {
              'channel_id': 'high_importance_channel',
              'sound': 'default',
              'notification_priority': 'PRIORITY_MAX',
            },
          },
        },
      };

      final String projectId = _serviceAccountJson['project_id'];
      final response = await http.post(
        Uri.parse(
          'https://fcm.googleapis.com/v1/projects/$projectId/messages:send',
        ),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $accessToken',
        },
        body: jsonEncode(payload),
      );

      return response.statusCode == 200;
    } catch (e) {
      debugPrint('❌ [FCM REST] Trigger Error: $e');
      return false;
    }
  }
}
