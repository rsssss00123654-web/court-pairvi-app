import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/notification_helper.dart';

void main() {
  group('Notification privacy', () {
    test('uses private visibility on Android lock screens', () {
      final details = NotificationHelper.privacySafeNotificationDetails();

      expect(details.android, isNotNull);
      expect(details.android!.visibility, NotificationVisibility.private);
      expect(details.android!.channelId, 'pairvi_daily_channel');
    });
  });
}
