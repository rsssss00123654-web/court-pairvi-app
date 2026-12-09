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

  /// Resolves the final OS notification state. An unknown state is denied
  /// rather than silently claiming that a reminder can be delivered.
  static bool resolvePermissionStatus({
    required bool? notificationsEnabled,
    required bool? permissionRequested,
  }) {
    return notificationsEnabled ?? permissionRequested ?? false;
  }

  static Future<bool> requestNotificationPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;

    // Do not show a runtime prompt when notifications are already enabled.
    if (await android.areNotificationsEnabled() == true) return true;

    final requested = await android.requestNotificationsPermission();
    final enabled = await android.areNotificationsEnabled();
    return resolvePermissionStatus(
      notificationsEnabled: enabled,
      permissionRequested: requested,
    );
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

  static int _taskNotificationId(int taskId) {
    if (taskId <= 0 || taskId > 1000000000) {
      throw RangeError.range(taskId, 1, 1000000000, 'taskId');
    }
    // Reserved namespace; daily and test reminders use IDs 1001 and 1002.
    return 1000000000 + taskId;
  }

  static Future<bool> scheduleTaskReminder({
    required int taskId,
    required String taskTitle,
    required DateTime reminderAtUtc,
  }) async {
    final id = _taskNotificationId(taskId);
    // Remove the previous schedule first, even when permission was revoked.
    await _plugin.cancel(id);
    if (!await requestNotificationPermission()) return false;
    final scheduled = tz.TZDateTime.from(reminderAtUtc.toUtc(), tz.local);
    if (!scheduled.isAfter(tz.TZDateTime.now(tz.local))) {
      await _plugin.cancel(id);
      return false;
    }

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_task_channel',
        'कार्य रिमाइंडर',
        channelDescription: 'नियत कार्य के लिए उपयोगकर्ता द्वारा तय किया गया अलर्ट',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    // Stable ID guarantees this task has at most one scheduled notification.
    await _plugin.zonedSchedule(
      id,
      'कोर्ट पैरवी कार्य रिमाइंडर',
      taskTitle,
      scheduled,
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
    );
    return true;
  }

  static Future<void> cancelTaskReminder(int taskId) async {
    await _plugin.cancel(_taskNotificationId(taskId));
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
