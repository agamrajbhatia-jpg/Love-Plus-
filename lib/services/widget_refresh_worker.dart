import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../firebase_options.dart';
import 'home_widget_service.dart';
import 'partner_notification_watcher.dart';

/// Background refresh of the home screen widgets on Android.
///
/// Partner status and scribbles reach the widget straight away while the app
/// is running (Firestore listener). When it isn't, there is no server push
/// (that would need Cloud Functions on the paid Firebase plan), so Android's
/// WorkManager wakes the app every 15 minutes (the shortest period Android
/// allows) to fetch the couple document and redraw the widgets.
class WidgetRefreshWorker {
  WidgetRefreshWorker._();

  static const String _uniqueName = 'loveplus_widget_refresh';
  static const String _taskName = 'refreshHomeWidgets';

  static Future<void> schedule() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await Workmanager().initialize(widgetRefreshDispatcher);
      await Workmanager().registerPeriodicTask(
        _uniqueName,
        _taskName,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.keep,
        backoffPolicy: BackoffPolicy.linear,
        backoffPolicyDelay: const Duration(minutes: 1),
      );
    } catch (e) {
      debugPrint('WidgetRefreshWorker.schedule error: $e');
    }
  }
}

@pragma('vm:entry-point')
void widgetRefreshDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
      }
      await HomeWidgetService.init();
      await HomeWidgetService.syncFromFirestoreInBackground();
    } catch (e) {
      debugPrint('widgetRefreshDispatcher widget error: $e');
    }
    try {
      // Same wake-up also posts any partner notifications that arrived while
      // the app was closed (there is no server push without Cloud Functions).
      await PartnerNotificationWatcher.checkInBackground();
    } catch (e) {
      debugPrint('widgetRefreshDispatcher notification error: $e');
    }
    // Always report success: a failed fetch just waits for the next period
    // instead of piling up retries.
    return true;
  });
}
