import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationHelper {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    tz.initializeTimeZones();
    // This app is intended for Indian court workflows; schedule in IST.
    tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidSettings);
    await _plugin.initialize(settings);
  }

  static Future<bool> requestNotificationPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;
    return await android.requestNotificationsPermission() ??
        await android.areNotificationsEnabled() ?? true;
  }

  /// सुबह तय समय पर दैनिक पैरवी रिमाइंडर शेड्यूल करता है
  static Future<bool> scheduleDailyMorningReminder({
    required int hour,
    required int minute,
    required int todayCaseCount,
  }) async {
    if (!await requestNotificationPermission()) return false;
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_daily_channel',
        'दैनिक कोर्ट पैरवी अलर्ट',
        channelDescription: 'सुबह की नियत तारीख़ व Operation Conviction अलर्ट',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );

    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    await _plugin.zonedSchedule(
      1001,
      'कोर्ट पैरवी दैनिक अलर्ट',
      'आज की नियत तारीख़ व Operation Conviction केस देखने के लिए ऐप खोलें ($todayCaseCount केस)।',
      scheduled,
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.time,
    );
    return true;
  }

  static Future<void> showInstantTestAlert(int todayCount) async {
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_daily_channel',
        'दैनिक कोर्ट पैरवी अलर्ट',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    await _plugin.show(
      1002,
      'कोर्ट पैरवी रिमाइंडर',
      'आज की नियत तारीख़ में $todayCount लंबित मुकदमे हैं।',
      details,
    );
  }
}
