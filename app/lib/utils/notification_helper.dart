import '../services/reminder_reconciler.dart';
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
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const settings = InitializationSettings(android: androidSettings);
    await _plugin.initialize(settings);
  }

  static Future<bool> requestNotificationPermission() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return true;
    final requested = await android.requestNotificationsPermission();
    if (requested != null) return requested;
    // A missing platform result is not proof of consent. Fail closed so
    // reminder scheduling stays optional and core case/backup data is unaffected.
    return await android.areNotificationsEnabled() ?? false;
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
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    await _plugin.zonedSchedule(
      1001,
      'कोर्ट पैरवी दैनिक अलर्ट',
      'आज की नियत तारीख़ व Operation Conviction केस देखने के लिए ऐप खोलें।',
      scheduled,
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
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
    bool requestPermission = true,
  }) async {
    final id = _taskNotificationId(taskId);
    final allowed = requestPermission ? await requestNotificationPermission()
        : await witnessNotificationsEnabled();
    if (!allowed) { await _plugin.cancel(id); return false; }
    final scheduled = tz.TZDateTime.from(reminderAtUtc.toUtc(), tz.local);
    if (!scheduled.isAfter(tz.TZDateTime.now(tz.local))) {
      await _plugin.cancel(id);
      return false;
    }

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_task_channel',
        'कार्य रिमाइंडर',
        channelDescription:
            'नियत कार्य के लिए उपयोगकर्ता द्वारा तय किया गया अलर्ट',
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
      payload: 'task-reminder-v1',
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
    return true;
  }

  static Future<void> cancelTaskReminder(int taskId) async {
    await _plugin.cancel(_taskNotificationId(taskId));
  }

  static Future<void> reconcileTaskReminders(
      Map<int, ({DateTime time, String title})> tasks) async {
    final pending = await _plugin.pendingNotificationRequests();
    final byId = {for (final entry in tasks.entries) _taskNotificationId(entry.key): entry.value};
    final success = await ReminderReconciler.reconcile(
      desired: {for (final e in byId.entries) e.key: e.value.time},
      pendingIds: pending.where((r) => r.id >= 1000000001 && r.id <= 2000000000)
          .map((r) => r.id),
      enabled: await witnessNotificationsEnabled(),
      cancel: _plugin.cancel,
      schedule: (id, time) async {
        if (!await scheduleTaskReminder(taskId: id - 1000000000,
            taskTitle: byId[id]!.title, reminderAtUtc: time, requestPermission: false)) {
          throw StateError('Task reminder could not be scheduled');
        }
      },
    );
    if (!success) throw StateError('Task reminder reconciliation is incomplete');
  }

  /// Separate from fixed, witness (<= 600010002) and task (>= 1000000001) IDs.
  static int dakReminderId(int dakId) {
    if (dakId <= 0 || dakId > 100000000) {
      throw RangeError.range(dakId, 1, 100000000, 'dakId');
    }
    return 700000000 + dakId;
  }

  /// Only explicitly enabled reminders are passed here. Rebuilding does not
  /// request permission and never includes names, case numbers or document text.
  static Future<void> reconcileDakReminders(Map<int, DateTime> desired) async {
    final pending = await _plugin.pendingNotificationRequests();
    final enabled = await witnessNotificationsEnabled();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_dak_channel',
        'डाक रिमाइंडर',
        channelDescription: 'उपयोगकर्ता द्वारा तय डाक कार्य की याद दिलाएँ',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    final success = await ReminderReconciler.reconcile(
      desired: desired,
      pendingIds: pending.where((r) => r.payload == 'dak-reminder-v1').map((r) => r.id),
      enabled: enabled,
      cancel: _plugin.cancel,
      schedule: (id, time) async {
        final scheduled = tz.TZDateTime.from(time, tz.local);
      await _plugin.zonedSchedule(
        id,
        'कोर्ट पैरवी डाक रिमाइंडर',
        'निर्धारित डाक कार्य देखने के लिए ऐप खोलें।',
        scheduled,
        details,
        payload: 'dak-reminder-v1',
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      },
    );
    if (!success) throw StateError('Reminder reconciliation is incomplete');
  }

  /// Reserved namespace below task notifications; fixed IDs permit replacement.
  static int witnessReminderId(int witnessId, int slot) {
    if (witnessId <= 0 || witnessId > 200000000 || slot < 0 || slot > 2) {
      throw RangeError('Invalid witness reminder ID');
    }
    return 10000 + witnessId * 3 + slot;
  }

  static Future<bool> witnessNotificationsEnabled() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.areNotificationsEnabled() ?? false;
  }

  static Future<void> reconcileWitnessReminders(
    Map<int, DateTime> desired,
  ) async {
    final pending = await _plugin.pendingNotificationRequests();
    final enabled = await witnessNotificationsEnabled();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'pairvi_witness_channel',
        'साक्षी रिमाइंडर',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    final success = await ReminderReconciler.reconcile(
      desired: desired,
      pendingIds: pending.where((r) => r.payload == 'witness-reminder-v1').map((r) => r.id),
      enabled: enabled,
      cancel: _plugin.cancel,
      schedule: (id, time) async {
        final scheduled = tz.TZDateTime.from(time, tz.local);
      await _plugin.zonedSchedule(
        id,
        'कोर्ट पैरवी रिमाइंडर',
        'निर्धारित साक्षी कार्य देखने के लिए ऐप खोलें।',
        scheduled,
        details,
        payload: 'witness-reminder-v1',
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      },
    );
    if (!success) throw StateError('Reminder reconciliation is incomplete');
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
