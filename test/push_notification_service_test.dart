import 'package:firepath/services/notification_preferences_store.dart';
import 'package:firepath/services/push_notification_service.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'iPhone alerts wait for consent and do not replay on partial sync',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      IOSFlutterLocalNotificationsPlugin.registerWith();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      var allow = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'initialize') return true;
        if (call.method == 'requestPermissions') return allow;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      SharedPreferences.setMockInitialValues({});
      final prefs = NotificationPreferencesStore();
      await prefs.save((await prefs.load()).copyWith(assignmentAlerts: true));
      const inbox = DepartmentInbox(
        unreadCount: 0,
        serverTime: null,
        items: [],
        needsAction: [],
      );
      DepartmentTaskBookAssignment assignment(String id) =>
          DepartmentTaskBookAssignment.fromJson({
            'id': id,
            'taskBookTitle': id,
            'assignmentKind': 'TRAINING_TASK',
          });

      await PushNotificationService.processDepartmentUpdates(
        inbox: inbox,
        assignments: [assignment('existing')],
      );
      expect(calls.map((c) => c.method), ['initialize']);
      final initialize = calls.single.arguments as Map;
      expect(initialize['requestAlertPermission'], isFalse);
      expect(initialize['requestBadgePermission'], isFalse);
      expect(initialize['requestSoundPermission'], isFalse);

      expect(await PushNotificationService.showTestNotification(), isFalse);
      expect(calls.last.method, 'requestPermissions');
      expect(calls.where((c) => c.method == 'show'), isEmpty);

      allow = true;
      expect(await PushNotificationService.showTestNotification(), isTrue);
      final testAlert = calls.last.arguments as Map;
      expect(testAlert['title'], 'Responder Roadmap test');
      final settings = testAlert['platformSpecifics'] as Map;
      expect(settings['presentBanner'], isTrue);
      expect(settings['presentList'], isTrue);

      await PushNotificationService.processDepartmentUpdates(
        inbox: inbox,
        assignments: null,
      );
      for (var i = 0; i < 2; i++) {
        await PushNotificationService.processDepartmentUpdates(
          inbox: inbox,
          assignments: [assignment('existing'), assignment('new')],
        );
      }
      final shown = calls.where((c) => c.method == 'show').toList();
      expect(shown, hasLength(2));
      expect((shown.last.arguments as Map)['body'], 'new');
    },
  );
}
