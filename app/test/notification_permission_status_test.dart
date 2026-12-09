import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/notification_helper.dart';

void main() {
  group('Notification permission resolution', () {
    test('uses the final OS notification state when available', () {
      expect(
        NotificationHelper.resolvePermissionStatus(
          notificationsEnabled: true,
          permissionRequested: false,
        ),
        isTrue,
      );
      expect(
        NotificationHelper.resolvePermissionStatus(
          notificationsEnabled: false,
          permissionRequested: true,
        ),
        isFalse,
      );
    });

    test('falls back to the permission result only when OS state is unknown', () {
      expect(
        NotificationHelper.resolvePermissionStatus(
          notificationsEnabled: null,
          permissionRequested: true,
        ),
        isTrue,
      );
      expect(
        NotificationHelper.resolvePermissionStatus(
          notificationsEnabled: null,
          permissionRequested: false,
        ),
        isFalse,
      );
    });

    test('fails closed when both permission signals are unknown', () {
      expect(
        NotificationHelper.resolvePermissionStatus(
          notificationsEnabled: null,
          permissionRequested: null,
        ),
        isFalse,
      );
    });
  });
}
