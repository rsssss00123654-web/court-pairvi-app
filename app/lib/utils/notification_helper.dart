import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationHelper {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    tz.initializeTimeZones();
    // This app is intended for Indian court workflows; schedule in IST.
    tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidSettings);
    await _plugin.initialize(settings);
  }

  static Future<bool> requestNotificationPermission() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;
    return await android.requestNotificationsPermission() ??
        await android.areNotificationsEnabled() ??
        true;
  }

  /// Android marks reminder content as private so secure lock screens conceal
  /// it. Titles, bodies and ticker text remain generic even on devices whose
  /// lock-screen settings allow notification details to be shown.
  @visibleForTesting
  static NotificationDetails privacySafeNotificationDetails() {
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_daily_channel',
        'दैनिक कोर्ट पैरवी अलर्ट',
        channelDescription: 'कोर्ट पैरवी रजिस्टर के सामान्य रिमाइंडर',
        importance: Importance.high,
        priority: Priority.high,
        visibility: NotificationVisibility.private,
        ticker: 'कोर्ट पैरवी रजिस्टर में नई सूचना है।',
      ),
    );
  }

  /// सुबह तय समय पर दैनिक पैरवी रिमाइंडर शेड्यूल करता है।
  static Future<bool> scheduleDailyMorningReminder({
    required int hour,
    required int minute,
    required int todayCaseCount,
  }) async {
    if (!await requestNotificationPermission()) return false;

    final now = tz.TZDateTime.now(tz.local);
    var scheduled =
        tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    // Keep the count argument for existing callers, but never place case
    // counts or case-related details in notification previews.
    await _plugin.zonedSchedule(
      1001,
      'कोर्ट पैरवी रजिस्टर',
      'नई पैरवी सूचना उपलब्ध है। ऐप खोलें।',
      scheduled,
      privacySafeNotificationDetails(),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.time,
    );
    return true;
  }

  static Future<void> showInstantTestAlert(int todayCount) async {
    // The notification is intentionally generic; never expose live case data.
    await _plugin.show(
      1002,
      'कोर्ट पैरवी रजिस्टर',
      'यह परीक्षण रिमाइंडर है। ऐप खोलें।',
      privacySafeNotificationDetails(),
    );
  }
}
