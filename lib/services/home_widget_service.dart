import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_foundation/path_provider_foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'partner_notification_watcher.dart';
import '../utils/firestore_image.dart';
import '../widgets/keep_widgets_live_sheet.dart';

/// A scribble received from the partner (bytes already saved to disk).
class ReceivedScribble {
  final Uint8List bytes;
  final String senderName;
  final int timestamp;

  const ReceivedScribble({
    required this.bytes,
    required this.senderName,
    required this.timestamp,
  });
}

/// Service responsible for synchronizing Dual-Partner Status & Distance
/// and incoming Partner Scribble drawings with native OS Home Screen & Lock Screen widgets
/// using high-DPI offscreen Flutter widget rendering ([HomeWidget.renderFlutterWidget]).
class HomeWidgetService {
  HomeWidgetService._();

  static const String appGroupId = 'group.com.agam.loveplus';

  /// Clears a widget value. On iOS, home_widget 0.7.0 stores Dart null as NSNull
  /// in UserDefaults, which throws an uncatchable native exception and kills the
  /// app, so iOS gets an empty string instead. Android removes the key as before.
  static Future<bool?> _clearWidgetData(String key) {
    final clearValue = (!kIsWeb && Platform.isIOS) ? '' : null;
    return HomeWidget.saveWidgetData<String?>(key, clearValue);
  }

  /// Folder for scribble PNGs the native widget reads. On iOS the widget runs
  /// in a separate extension process that cannot see the app's own sandbox, so
  /// the file must live in the shared App Group container. Android keeps the
  /// app support directory, which its widget provider can already read.
  static Future<Directory> _scribbleDirectory() async {
    if (!kIsWeb && Platform.isIOS) {
      try {
        final path = await PathProviderFoundation()
            .getContainerPath(appGroupIdentifier: appGroupId);
        if (path != null && path.isNotEmpty) {
          final dir = Directory(path);
          if (await dir.exists()) return dir;
        }
      } catch (e) {
        debugPrint('HomeWidgetService._scribbleDirectory error: $e');
      }
    }
    return getApplicationSupportDirectory();
  }

  // Widget identifiers for Android & iOS
  static const String androidPackageName = 'com.agam.loveplus';
  static const String statusWidgetName = 'StatusWidgetProvider';
  static const String statusWidgetAndroid = 'StatusWidgetProvider';
  static const String statusWidgetQualifiedAndroid = 'com.agam.loveplus.StatusWidgetProvider';
  static const String statusWidgetIOS = 'StatusWidget';

  static const String scribbleWidgetName = 'ScribbleWidgetProvider';
  static const String scribbleWidgetAndroid = 'ScribbleWidgetProvider';
  static const String scribbleWidgetQualifiedAndroid = 'com.agam.loveplus.ScribbleWidgetProvider';
  static const String scribbleWidgetIOS = 'ScribbleWidget';

  // High-DPI Flutter-rendered bitmap keys
  static const String keyRenderedStatusWidget = 'rendered_status_widget';
  static const String keyRenderedScribbleWidget = 'rendered_scribble_widget';

  // Direct Native XML storage keys — User 1 ("You") & User 2 ("Partner")
  static const String keyUser1Name = 'user1_name';
  static const String keyUser1Initial = 'user1_initial';
  static const String keyUser1Status = 'user1_status';
  static const String keyUser1Emoji = 'user1_emoji';

  static const String keyUser2Name = 'user2_name';
  static const String keyUser2Initial = 'user2_initial';
  static const String keyUser2Status = 'user2_status';
  static const String keyUser2Emoji = 'user2_emoji';

  static const String keyDistanceText = 'distance_text';

  // Legacy/Compatible Native storage keys — Current User ("You")
  static const String keyMyName = 'my_name';
  static const String keyMyStatusText = 'my_status_text';
  static const String keyMyStatusEmoji = 'my_status_emoji';

  // Legacy/Compatible Native storage keys — Partner
  static const String keyPartnerName = 'partner_name';
  static const String keyPartnerStatusText = 'partner_status_text';
  static const String keyPartnerStatusEmoji = 'partner_status_emoji';

  // Native storage keys — Shared Distance & Scribble
  static const String keyLiveDistance = 'live_distance';
  static const String keyScribbleImagePath = 'scribble_image_path';
  static const String keyScribbleSenderName = 'scribble_sender_name';
  static const String keyScribbleTimestamp = 'scribble_timestamp';
  static const String keyScribbleSender = 'scribble_sender_text';

  // Cached SharedPreferences keys for background / global listener sync
  static const String _prefActiveCoupleId = 'hw_active_couple_id';
  static const String _prefActiveUserUid = 'hw_active_user_uid';
  static const String _prefLastAppliedScribbleTs = 'hw_last_applied_active_scribble_ts';
  static const String _prefScribbleCleanupDone = 'hw_scribble_v6_cleanup_done';

  /// Only files named exactly like this are ever handed to the native widget.
  static final RegExp _scribbleFileName = RegExp(r'^scribble_\d+\.png$');

  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _globalCoupleSub;
  static String? _listeningCoupleId;
  static String? _listeningUserUid;
  static String? _lastProcessedStatusSig;
  static int? _lastAppliedScribbleTimestamp;
  static int? _scribbleInFlightTs;

  /// Latest RAW scribble received FROM the partner (drives the in-app
  /// "On Your Home Screen" card). Never fed back into the drawing canvas.
  static final ValueNotifier<ReceivedScribble?> incomingScribble =
      ValueNotifier<ReceivedScribble?>(null);

  /// Normalizes status text so empty or legacy placeholder strings become `'No status'`.
  static String normalizeStatusText(String? raw) {
    if (raw == null) return 'No status';
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == 'Not updated' ||
        trimmed == 'Waiting for sync...' ||
        trimmed == 'No status') {
      return 'No status';
    }
    return trimmed;
  }

  /// Normalizes distance text so `'away'` becomes `'apart'` (e.g. `'3.1 km apart'`).
  static String normalizeDistanceText(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '-- km apart';
    return raw.trim().replaceAll('away', 'apart');
  }

  /// Initializes the HomeWidget plugin, sets iOS app group ID, runs a one-time
  /// purge of every legacy/nested scribble image, and restores the latest RAW
  /// partner scribble (if any) for the in-app preview.
  static Future<void> init() async {
    if (kIsWeb) return;
    try {
      if (!kIsWeb && Platform.isIOS) {
        await HomeWidget.setAppGroupId(appGroupId);
      }

      await _purgeLegacyScribbleArtifactsOnce();
      await _restoreIncomingScribbleFromDisk();

      final existingPartnerName = await HomeWidget.getWidgetData<String>(keyPartnerName);
      if (existingPartnerName == null) {
        await saveStatusData(
          myName: 'You',
          myStatusText: 'No status',
          myStatusEmoji: '💭',
          partnerName: 'Partner',
          partnerStatusText: 'No status',
          partnerStatusEmoji: '✨',
          liveDistance: '-- km apart',
        );
      }

      // Defer native widget broadcast by 800ms to prevent any frame drops on startup
      Future.delayed(const Duration(milliseconds: 800), () async {
        await HomeWidget.updateWidget(
          name: statusWidgetName,
          androidName: statusWidgetAndroid,
          qualifiedAndroidName: statusWidgetQualifiedAndroid,
          iOSName: statusWidgetIOS,
        );
        await HomeWidget.updateWidget(
          name: scribbleWidgetName,
          androidName: scribbleWidgetAndroid,
          qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
          iOSName: scribbleWidgetIOS,
        );
      });
    } catch (e) {
      debugPrint('HomeWidgetService.init error: $e');
    }
  }

  /// One-time cleanup of the "hall of mirrors": earlier builds rendered a full
  /// Flutter card (border + "♥ Sender" pill) into `scribble_image_path`, then fed
  /// that card back in as the next scribble — nesting one more frame each time.
  /// Wipe every such file and reset state so only fresh `activeScribbles` data
  /// (raw canvas PNGs) is ever shown again.
  static Future<void> _purgeLegacyScribbleArtifactsOnce() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefScribbleCleanupDone) == true) return;

      final supportDir = await getApplicationSupportDirectory();
      final tempDir = await getTemporaryDirectory();
      final scribbleDir = await _scribbleDirectory();
      for (final dir in [
        supportDir,
        if (scribbleDir.path != supportDir.path) scribbleDir,
        tempDir,
        Directory('${tempDir.path}/home_widget'),
      ]) {
        if (!await dir.exists()) continue;
        for (final entity in dir.listSync()) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
          if (name.contains('scribble') && name.endsWith('.png')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }

      final renderedPath = await HomeWidget.getWidgetData<String>(keyRenderedScribbleWidget);
      if (renderedPath != null && renderedPath.isNotEmpty) {
        try {
          final f = File(renderedPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }

      await _clearWidgetData(keyScribbleImagePath);
      await _clearWidgetData(keyRenderedScribbleWidget);
      await HomeWidget.saveWidgetData<String?>('scribble_sender_name', 'Partner');
      await HomeWidget.saveWidgetData<String?>('scribble_sender_text', 'Partner');
      await HomeWidget.saveWidgetData<int?>(keyScribbleTimestamp, 0);
      await HomeWidget.saveWidgetData<int?>('scribble_updated_at', 0);

      await HomeWidget.updateWidget(
        name: scribbleWidgetName,
        androidName: scribbleWidgetAndroid,
        qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
        iOSName: scribbleWidgetIOS,
      );

      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith('hw_last_scribble') ||
            key.startsWith('hw_last_partner_scribble') ||
            key.startsWith(_prefLastAppliedScribbleTs)) {
          await prefs.remove(key);
        }
      }
      await prefs.setBool(_prefScribbleCleanupDone, true);
      incomingScribble.value = null;
      _lastAppliedScribbleTimestamp = null;
    } catch (e) {
      debugPrint('HomeWidgetService._purgeLegacyScribbleArtifactsOnce error: $e');
    }
  }

  /// Attaches a global real-time Firestore `.snapshots()` listener to `couples/{coupleId}`
  /// so incoming partner scribbles (`activeScribbles.{currentUserUid}`) and partner
  /// status/distance updates sync to the OS home screen widgets regardless of
  /// which screen/tab the user is on.
  static Future<void> attachGlobalCoupleListener({
    required String coupleId,
    required String currentUserUid,
    String? currentUserName,
    String? fallbackPartnerName,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefActiveCoupleId, coupleId);
      await prefs.setString(_prefActiveUserUid, currentUserUid);
      // Free (no Cloud Functions) partner notifications for this couple.
      unawaited(PartnerNotificationWatcher.attach(coupleId: coupleId, uid: currentUserUid));
      _lastAppliedScribbleTimestamp ??=
          prefs.getInt('$_prefLastAppliedScribbleTs:$currentUserUid');

      if (_listeningCoupleId == coupleId &&
          _listeningUserUid == currentUserUid &&
          _globalCoupleSub != null) {
        return;
      }

      await _globalCoupleSub?.cancel();
      _listeningCoupleId = coupleId;
      _listeningUserUid = currentUserUid;

      _globalCoupleSub = FirebaseFirestore.instance
          .collection('couples')
          .doc(coupleId)
          .snapshots()
          .listen((snapshot) async {
        if (!snapshot.exists) return;
        final data = snapshot.data();
        if (data == null) return;
        await processCoupleDocumentSnapshot(
          data: data,
          coupleId: coupleId,
          currentUserUid: currentUserUid,
          currentUserName: currentUserName,
          fallbackPartnerName: fallbackPartnerName,
        );
      });
    } catch (e) {
      debugPrint('HomeWidgetService.attachGlobalCoupleListener error: $e');
    }
  }

  static _WidgetResumeObserver? _resumeObserver;

  /// Main isolate only: whenever the app comes back to the foreground, fetch
  /// the couple document once so the widgets catch up straight away, even if
  /// Android paused the live listener while the app was in the background.
  static void watchAppResume() {
    if (kIsWeb || _resumeObserver != null) return;
    _resumeObserver = _WidgetResumeObserver();
    WidgetsBinding.instance.addObserver(_resumeObserver!);
  }

  /// Background one-shot fetch of the latest `couples/{coupleId}` document
  /// (invoked from FCM background handler when the app is in background/closed).
  static Future<void> syncFromFirestoreInBackground() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final coupleId = prefs.getString(_prefActiveCoupleId);
      final currentUserUid = prefs.getString(_prefActiveUserUid);
      if (coupleId == null ||
          coupleId.isEmpty ||
          currentUserUid == null ||
          currentUserUid.isEmpty) {
        return;
      }
      // In a background isolate the signed-in user is restored asynchronously;
      // reading before that fails the Firestore rules, so wait briefly for it.
      if (FirebaseAuth.instance.currentUser == null) {
        try {
          await FirebaseAuth.instance
              .authStateChanges()
              .firstWhere((u) => u != null)
              .timeout(const Duration(seconds: 8));
        } catch (_) {
          return;
        }
      }
      final doc = await FirebaseFirestore.instance
          .collection('couples')
          .doc(coupleId)
          .get()
          .timeout(const Duration(seconds: 20));
      if (doc.exists && doc.data() != null) {
        await processCoupleDocumentSnapshot(
          data: doc.data()!,
          coupleId: coupleId,
          currentUserUid: currentUserUid,
        );
      }
    } catch (e) {
      debugPrint('HomeWidgetService.syncFromFirestoreInBackground error: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  SCRIBBLEPLUS SYNC — SINGLE SOURCE OF TRUTH
  //  Firestore: `couples/{coupleId}.activeScribbles.{receiverUid}` =
  //             { imageBase64, senderName, updatedAt }
  //  The image is the RAW canvas (solid background + strokes) — no frame and
  //  no "♥ Sender" pill. Native `scribble_widget_layout.xml` draws the ONE
  //  frame and the ONE pill. The sender never reads their own entry, so their
  //  own home-screen widget is never touched.
  // ═══════════════════════════════════════════════════════════════════════

  /// Same partner lookup OOTD uses: split the sorted `uidA_uidB` couple id.
  static String? partnerUidFromCoupleId(String coupleId, String myUid) {
    if (!coupleId.contains('_')) return null;
    final p = coupleId
        .split('_')
        .firstWhere((id) => id != myUid, orElse: () => '');
    return p.isEmpty ? null : p;
  }

  static Future<void> _restoreIncomingScribbleFromDisk() async {
    if (kIsWeb) return;
    try {
      if (incomingScribble.value != null) return;
      final path = await HomeWidget.getWidgetData<String>(keyScribbleImagePath);
      if (path == null || path.isEmpty) return;
      var file = File(path);
      final name = file.uri.pathSegments.isNotEmpty ? file.uri.pathSegments.last : '';
      if (!_scribbleFileName.hasMatch(name)) return;
      final scribbleDir = await _scribbleDirectory();
      if (!await file.exists()) {
        // iOS container paths can change between installs; look it up by name.
        final byName = File('${scribbleDir.path}/$name');
        if (!await byName.exists()) return;
        file = byName;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      if (Platform.isIOS && file.parent.path != scribbleDir.path) {
        // Older builds kept the scribble in the app sandbox, which the widget
        // extension cannot read. Move it into the shared App Group folder.
        final shared = File('${scribbleDir.path}/$name');
        await shared.writeAsBytes(bytes, flush: true);
        await HomeWidget.saveWidgetData<String>(keyScribbleImagePath, shared.path);
        try {
          await file.delete();
        } catch (_) {}
        await HomeWidget.updateWidget(
          name: scribbleWidgetName,
          androidName: scribbleWidgetAndroid,
          qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
          iOSName: scribbleWidgetIOS,
        );
      }
      final sender = await HomeWidget.getWidgetData<String>(keyScribbleSenderName) ?? 'Partner';
      final myName = await HomeWidget.getWidgetData<String>(keyUser1Name) ??
          await HomeWidget.getWidgetData<String>(keyMyName);
      if (myName != null &&
          myName.trim().isNotEmpty &&
          sender.trim().toLowerCase() == myName.trim().toLowerCase()) {
        await clearPartnerScribbleWidget(partnerName: 'Partner');
        return;
      }
      final ts = await HomeWidget.getWidgetData<int>(keyScribbleTimestamp) ?? 0;
      incomingScribble.value = ReceivedScribble(bytes: bytes, senderName: sender, timestamp: ts);
    } catch (_) {}
  }

  /// Reads `data['latestScribble']` (or fallback to `data['activeScribbles'][currentUserUid]`).
  /// Strict Self-Guard: If incoming == null OR incoming['senderUid'] == currentUserUid,
  /// immediately clears the physical home-screen widget to the clean empty state and resets in-app preview.
  static Future<void> _applyActiveScribbleFromCoupleDoc({
    required Map<String, dynamic> data,
    required String currentUserUid,
    required String fallbackSenderName,
  }) async {
    try {
      Map<String, dynamic>? incoming;

      // 1. Read latestScribble (new shared couple scribble model)
      if (data['latestScribble'] is Map) {
        incoming = Map<String, dynamic>.from(data['latestScribble'] as Map);
      }

      // 2. Fallback to activeScribbles[currentUserUid] (receiver-keyed model)
      if (incoming == null && data['activeScribbles'] is Map) {
        final userEntry = (data['activeScribbles'] as Map)[currentUserUid];
        if (userEntry is Map) {
          incoming = Map<String, dynamic>.from(userEntry);
        }
      }

      final activeEntry = incoming;
      if (activeEntry == null) {
        if (!kIsWeb) {
          await clearPartnerScribbleWidget(partnerName: fallbackSenderName);
        }
        incomingScribble.value = null;
        return;
      }

      // Strict Self-Guard: Check if senderUid == currentUserUid
      final senderUid = activeEntry['senderUid']?.toString();
      if (senderUid == null || senderUid == currentUserUid) {
        if (!kIsWeb) {
          await clearPartnerScribbleWidget(partnerName: fallbackSenderName);
        }
        incomingScribble.value = null;
        return;
      }

      final imageBase64 = activeEntry['imageBase64']?.toString();
      if (imageBase64 == null || imageBase64.isEmpty) {
        if (!kIsWeb) {
          await clearPartnerScribbleWidget(partnerName: fallbackSenderName);
        }
        incomingScribble.value = null;
        return;
      }

      final rawTs = activeEntry['updatedAt'];
      final int incomingTimestamp = rawTs is num
          ? rawTs.toInt()
          : (rawTs is Timestamp ? rawTs.millisecondsSinceEpoch : 0);
      if (incomingTimestamp <= 0) return;

      final rawName = activeEntry['senderName']?.toString().trim();
      final senderName =
          (rawName != null && rawName.isNotEmpty) ? rawName : fallbackSenderName;

      // Decode bytes for UI preview (and native widget on mobile)
      final Uint8List bytes = base64Decode(imageBase64);
      if (bytes.isEmpty) return;

      // Always update in-app ValueNotifier so preview cards update in real-time on all platforms!
      incomingScribble.value = ReceivedScribble(
        bytes: bytes,
        senderName: senderName,
        timestamp: incomingTimestamp,
      );

      // On Web, native OS HomeWidget is not available, so stop here
      if (kIsWeb) return;

      if (_scribbleInFlightTs == incomingTimestamp) return;

      // Already on the widget (e.g. a background refresh of an unchanged doc):
      // skip rewriting the file so the widget doesn't flicker.
      final storedTs = await HomeWidget.getWidgetData<int>(keyScribbleTimestamp);
      final storedPath = await HomeWidget.getWidgetData<String>(keyScribbleImagePath);
      if (storedTs == incomingTimestamp &&
          storedPath != null &&
          storedPath.isNotEmpty &&
          await File(storedPath).exists()) {
        _lastAppliedScribbleTimestamp = incomingTimestamp;
        return;
      }

      _scribbleInFlightTs = incomingTimestamp;

      final String? canvasColor = activeEntry['canvasColor']?.toString() ??
          activeEntry['bgColor']?.toString();
      final String? pencilColor = activeEntry['pencilColor']?.toString() ??
          activeEntry['strokeColor']?.toString();

      try {
        await _writeScribbleFileAndUpdateWidget(
          pngBytes: bytes,
          senderName: senderName,
          timestamp: incomingTimestamp,
          canvasColor: canvasColor,
          pencilColor: pencilColor,
        );
        _lastAppliedScribbleTimestamp = incomingTimestamp;
      } finally {
        if (_scribbleInFlightTs == incomingTimestamp) _scribbleInFlightTs = null;
      }
    } catch (e) {
      debugPrint('HomeWidgetService._applyActiveScribbleFromCoupleDoc error: $e');
    }
  }

  /// 1. Deletes ALL old `scribble_*.png` files.
  /// 2. Writes the raw bytes to `${supportDir}/scribble_{timestamp}.png` (unique,
  ///    cache-busting name so RemoteViews can never serve a stale bitmap).
  /// 3. Saves `scribble_image_path`, `scribble_sender_name`, and `scribble_updated_at`.
  /// 4. Refreshes `ScribbleWidgetProvider`.
  static Future<void> _writeScribbleFileAndUpdateWidget({
    required Uint8List pngBytes,
    required String senderName,
    required int timestamp,
    String? canvasColor,
    String? pencilColor,
  }) async {
    if (kIsWeb) return;
    final supportDir = await _scribbleDirectory();
    final uniqueFileName = 'scribble_$timestamp.png';

    try {
      for (final entity in supportDir.listSync()) {
        if (entity is File) {
          final base = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
          if (base.startsWith('scribble_') && base.endsWith('.png')) {
            await entity.delete();
          }
        }
      }
    } catch (_) {}

    final uniqueFile = File('${supportDir.path}/$uniqueFileName');
    await uniqueFile.writeAsBytes(pngBytes, flush: true);

    final cleanSender = senderName.trim().isNotEmpty ? senderName.trim() : 'Partner';
    await HomeWidget.saveWidgetData<String>('scribble_image_path', uniqueFile.path);
    await HomeWidget.saveWidgetData<String>(keyScribbleImagePath, uniqueFile.path);
    await HomeWidget.saveWidgetData<String>('scribble_sender_name', cleanSender);
    await HomeWidget.saveWidgetData<String>(keyScribbleSenderName, cleanSender);
    await HomeWidget.saveWidgetData<String>(keyScribbleSender, cleanSender);
    await HomeWidget.saveWidgetData<int>('scribble_updated_at', timestamp);
    await HomeWidget.saveWidgetData<int>(keyScribbleTimestamp, timestamp);

    if (canvasColor != null && canvasColor.trim().isNotEmpty) {
      await HomeWidget.saveWidgetData<String>('scribble_canvas_color', canvasColor.trim());
      await HomeWidget.saveWidgetData<String>('canvasColor', canvasColor.trim());
      await HomeWidget.saveWidgetData<String>('bgColor', canvasColor.trim());
    }
    if (pencilColor != null && pencilColor.trim().isNotEmpty) {
      await HomeWidget.saveWidgetData<String>('scribble_pencil_color', pencilColor.trim());
      await HomeWidget.saveWidgetData<String>('pencilColor', pencilColor.trim());
      await HomeWidget.saveWidgetData<String>('strokeColor', pencilColor.trim());
    }

    await HomeWidget.updateWidget(
      name: scribbleWidgetName,
      androidName: scribbleWidgetAndroid,
      qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
      iOSName: scribbleWidgetIOS,
    );
  }

  /// Processes a `couples/{coupleId}` document snapshot to sync:
  /// 1. Incoming partner scribble at `data['scribbles'][currentUserUid]` (where `senderUid != currentUserUid`)
  /// 2. Real-time Status & Distance for both partners
  static Future<void> processCoupleDocumentSnapshot({
    required Map<String, dynamic> data,
    required String coupleId,
    required String currentUserUid,
    String? currentUserName,
    String? fallbackPartnerName,
  }) async {
    try {
      // Determine partnerUid
      String? partnerUid = (currentUserUid == data['user1'])
          ? data['user2']?.toString()
          : data['user1']?.toString();
      if ((partnerUid == null || partnerUid.isEmpty) && coupleId.contains('_')) {
        partnerUid = coupleId
            .split('_')
            .firstWhere((id) => id != currentUserUid, orElse: () => '');
      }

      final existingPartnerName = kIsWeb
          ? 'Partner'
          : (await HomeWidget.getWidgetData<String>(keyPartnerName) ?? 'Partner');
      final effectivePartnerName =
          (fallbackPartnerName != null && fallbackPartnerName.trim().isNotEmpty)
              ? fallbackPartnerName.trim()
              : existingPartnerName;

      // ───────────────────────────────────────────────────────────────────
      // 1. Single Source of Truth Scribble Sync (`latestScribble` / `activeScribbles`)
      // ───────────────────────────────────────────────────────────────────
      await _applyActiveScribbleFromCoupleDoc(
        data: data,
        currentUserUid: currentUserUid,
        fallbackSenderName: effectivePartnerName,
      );

      // ───────────────────────────────────────────────────────────────────
      // 2. Real-Time Status & Distance Sync
      // ───────────────────────────────────────────────────────────────────
      final myName = (currentUserName != null && currentUserName.trim().isNotEmpty)
          ? currentUserName.trim()
          : (kIsWeb
              ? 'You'
              : (await HomeWidget.getWidgetData<String>(keyUser1Name) ??
                  await HomeWidget.getWidgetData<String>(keyMyName) ??
                  'You'));

      String myStatusText = 'Not updated';
      String myStatusEmoji = '💭';
      final statusesMap = data['statuses'];
      if (statusesMap is Map && statusesMap[currentUserUid] is Map) {
        final sMap = statusesMap[currentUserUid] as Map;
        myStatusText = normalizeStatusText(sMap['text']?.toString());
        myStatusEmoji = (sMap['emoji']?.toString().trim().isNotEmpty == true)
            ? sMap['emoji'].toString().trim()
            : '💭';
      } else if (data['status_$currentUserUid'] is Map) {
        final sMap = data['status_$currentUserUid'] as Map;
        myStatusText = normalizeStatusText(sMap['text']?.toString());
        myStatusEmoji = (sMap['emoji']?.toString().trim().isNotEmpty == true)
            ? sMap['emoji'].toString().trim()
            : '💭';
      }

      String partnerStatusText = 'Not updated';
      String partnerStatusEmoji = '✨';
      if (partnerUid != null && partnerUid.isNotEmpty) {
        if (statusesMap is Map && statusesMap[partnerUid] is Map) {
          final pMap = statusesMap[partnerUid] as Map;
          partnerStatusText = normalizeStatusText(pMap['text']?.toString());
          partnerStatusEmoji = (pMap['emoji']?.toString().trim().isNotEmpty == true)
              ? pMap['emoji'].toString().trim()
              : '✨';
        } else if (data['status_$partnerUid'] is Map) {
          final pMap = data['status_$partnerUid'] as Map;
          partnerStatusText = normalizeStatusText(pMap['text']?.toString());
          partnerStatusEmoji = (pMap['emoji']?.toString().trim().isNotEmpty == true)
              ? pMap['emoji'].toString().trim()
              : '✨';
        }
      }

      final liveDistance = _computeDistanceFromCoupleDoc(
        data,
        currentUserUid,
        partnerUid,
      );

      final statusSig =
          '$myName|$myStatusEmoji|$myStatusText|$effectivePartnerName|$partnerStatusEmoji|$partnerStatusText|$liveDistance';
      if (statusSig != _lastProcessedStatusSig) {
        _lastProcessedStatusSig = statusSig;
        await syncStatusWidget(
          myName: myName,
          myStatusText: myStatusText,
          myStatusEmoji: myStatusEmoji,
          partnerName: effectivePartnerName,
          partnerStatusText: partnerStatusText,
          partnerStatusEmoji: partnerStatusEmoji,
          liveDistance: liveDistance,
        );
      }
    } catch (e) {
      debugPrint('HomeWidgetService.processCoupleDocumentSnapshot error: $e');
    }
  }

  static String _computeDistanceFromCoupleDoc(
    Map<String, dynamic> data,
    String myUid,
    String? partnerUid,
  ) {
    try {
      if (data['distanceKm'] is num) {
        final km = (data['distanceKm'] as num).toDouble();
        if (km < 0.1) return 'Together now ✨';
        if (km < 1) return '${(km * 1000).round()} m apart';
        if (km < 100) return '${km.toStringAsFixed(1)} km apart';
        return '${km.round()} km apart';
      }
      if (partnerUid == null || partnerUid.isEmpty) return '-- km apart';
      final locations = data['locations'];
      if (locations is! Map) return '-- km apart';
      final myLoc = locations[myUid];
      final pLoc = locations[partnerUid];
      if (myLoc is! Map || pLoc is! Map) return '-- km apart';
      final lat1 = (myLoc['lat'] as num?)?.toDouble();
      final lng1 = (myLoc['lng'] as num?)?.toDouble();
      final lat2 = (pLoc['lat'] as num?)?.toDouble();
      final lng2 = (pLoc['lng'] as num?)?.toDouble();
      if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) {
        return '-- km apart';
      }
      const double p = 0.017453292519943295;
      final double a = 0.5 -
          math.cos((lat2 - lat1) * p) / 2 +
          math.cos(lat1 * p) *
              math.cos(lat2 * p) *
              (1 - math.cos((lng2 - lng1) * p)) /
              2;
      final double km = 12742 * math.asin(math.sqrt(a));
      if (km < 0.1) return 'Together now ✨';
      if (km < 1) return '${(km * 1000).round()} m apart';
      if (km < 100) return '${km.toStringAsFixed(1)} km apart';
      return '${km.round()} km apart';
    } catch (_) {
      return '-- km apart';
    }
  }

  /// Decodes an incoming `imageBase64` scribble addressed to `currentUserUid`,
  /// writes it to a uniquely named file (`${supportDir.path}/scribble_$timestamp.png`,
  /// deleting old `scribble_*.png` files so Android's RemoteViews cache never serves a stale image),
  /// saves `scribble_image_path` and `scribble_sender_name` via [HomeWidget.saveWidgetData],
  /// and immediately triggers `ScribbleWidgetProvider`.
  static Future<void> receiveAndRenderBase64Scribble({
    required String imageBase64,
    required String senderName,
    required String currentUserUid,
    int? updatedAt,
    Map<String, dynamic>? strokesPayload,
  }) async {
    if (kIsWeb) {
      try {
        final Uint8List pngBytes = base64Decode(imageBase64);
        incomingScribble.value = ReceivedScribble(
          bytes: pngBytes,
          senderName: senderName.trim().isNotEmpty ? senderName.trim() : 'Partner',
          timestamp: updatedAt ?? DateTime.now().millisecondsSinceEpoch,
        );
      } catch (_) {}
      return;
    }
    try {
      final Uint8List pngBytes = base64Decode(imageBase64);
      final supportDir = await _scribbleDirectory();
      final int timestamp = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
      final uniqueFileName = 'scribble_$timestamp.png';
      final uniqueFile = File('${supportDir.path}/$uniqueFileName');
      await uniqueFile.writeAsBytes(pngBytes, flush: true);

      // Delete old `scribble_*.png` files so disk stays clean and RemoteViews never caches stale paths
      try {
        final entities = supportDir.listSync();
        for (final entity in entities) {
          if (entity is File) {
            final base = entity.uri.pathSegments.isNotEmpty
                ? entity.uri.pathSegments.last
                : '';
            if (base.startsWith('scribble_') &&
                base.endsWith('.png') &&
                base != uniqueFileName) {
              await entity.delete();
            }
          }
        }
      } catch (_) {}

      final cleanSender = senderName.trim().isNotEmpty ? senderName.trim() : 'Partner';

      // Save exact unique file path, sender name, and timestamp for direct native decoding
      await HomeWidget.saveWidgetData<String>(keyScribbleImagePath, uniqueFile.path);
      await HomeWidget.saveWidgetData<String>(keyScribbleSenderName, cleanSender);
      await HomeWidget.saveWidgetData<int>(keyScribbleTimestamp, timestamp);
      await HomeWidget.saveWidgetData<String>(keyPartnerName, cleanSender);
      await HomeWidget.saveWidgetData<String>(keyScribbleSender, cleanSender);

      // Immediately update the native Android/iOS widget!
      await HomeWidget.updateWidget(
        name: scribbleWidgetName,
        androidName: scribbleWidgetAndroid,
        qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
        iOSName: scribbleWidgetIOS,
      );

      incomingScribble.value = ReceivedScribble(
        bytes: pngBytes,
        senderName: cleanSender,
        timestamp: timestamp,
      );
    } catch (e) {
      debugPrint('HomeWidgetService.receiveAndRenderBase64Scribble error: $e');
    }
  }

  /// Extracts a clean uppercase single-character initial from a display name.
  static String _extractInitial(String name, String fallback) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return fallback;
    return trimmed.characters.first.toUpperCase();
  }

  /// Saves Dual-Partner Status & Distance data to native storage via [HomeWidget.saveWidgetData],
  /// writing both the direct native XML keys (`user1_*`, `user2_*`, `distance_text`)
  /// and legacy keys (`my_*`, `partner_*`, `live_distance`).
  static Future<void> saveStatusData({
    String? myName,
    String? myStatusText,
    String? myStatusEmoji,
    required String partnerName,
    required String partnerStatusText,
    required String partnerStatusEmoji,
    required String liveDistance,
  }) async {
    if (kIsWeb) return;
    try {
      final cleanMyName = (myName != null && myName.trim().isNotEmpty) ? myName.trim() : 'You';
      final cleanMyInitial = _extractInitial(cleanMyName, 'Y');
      final normalizedMyText = normalizeStatusText(myStatusText);
      final hasMyStatus = normalizedMyText != 'No status';
      final nativeUser1Status = hasMyStatus ? normalizedMyText : 'Not updated';
      final cleanMyEmoji = hasMyStatus
          ? ((myStatusEmoji != null && myStatusEmoji.trim().isNotEmpty) ? myStatusEmoji.trim() : '💭')
          : '💭';

      final cleanPartner = partnerName.trim().isNotEmpty ? partnerName.trim() : 'Partner';
      final cleanPartnerInitial = _extractInitial(cleanPartner, 'P');
      final normalizedPartnerText = normalizeStatusText(partnerStatusText);
      final hasPartnerStatus = normalizedPartnerText != 'No status';
      final nativeUser2Status = hasPartnerStatus ? normalizedPartnerText : 'Not updated';
      final cleanPartnerEmoji = hasPartnerStatus
          ? (partnerStatusEmoji.trim().isNotEmpty ? partnerStatusEmoji.trim() : '✨')
          : '✨';

      final cleanDistance = normalizeDistanceText(liveDistance);
      final formattedDistancePill =
          cleanDistance.contains('📍') ? cleanDistance : '📍 $cleanDistance';

      // Direct Native XML keys for StatusWidgetProvider.kt
      await HomeWidget.saveWidgetData<String>(keyUser1Name, cleanMyName);
      await HomeWidget.saveWidgetData<String>(keyUser1Initial, cleanMyInitial);
      await HomeWidget.saveWidgetData<String>(keyUser1Status, nativeUser1Status);
      await HomeWidget.saveWidgetData<String>(keyUser1Emoji, cleanMyEmoji);

      await HomeWidget.saveWidgetData<String>(keyUser2Name, cleanPartner);
      await HomeWidget.saveWidgetData<String>(keyUser2Initial, cleanPartnerInitial);
      await HomeWidget.saveWidgetData<String>(keyUser2Status, nativeUser2Status);
      await HomeWidget.saveWidgetData<String>(keyUser2Emoji, cleanPartnerEmoji);

      await HomeWidget.saveWidgetData<String>(keyDistanceText, formattedDistancePill);

      // Compatible keys
      await HomeWidget.saveWidgetData<String>(keyMyName, cleanMyName);
      await HomeWidget.saveWidgetData<String>(keyMyStatusText, nativeUser1Status);
      await HomeWidget.saveWidgetData<String>(keyMyStatusEmoji, cleanMyEmoji);

      await HomeWidget.saveWidgetData<String>(keyPartnerName, cleanPartner);
      await HomeWidget.saveWidgetData<String>(keyPartnerStatusText, nativeUser2Status);
      await HomeWidget.saveWidgetData<String>(keyPartnerStatusEmoji, cleanPartnerEmoji);

      await HomeWidget.saveWidgetData<String>(keyLiveDistance, cleanDistance);
      await HomeWidget.saveWidgetData<String>(keyScribbleSender, cleanPartner);
    } catch (e) {
      debugPrint('HomeWidgetService.saveStatusData error: $e');
    }
  }

  /// Deprecated: Native Android `scribble_widget_layout.xml` provides the single frame and "♥ Sender" pill.
  /// The widget displays the raw canvas directly via `keyScribbleImagePath` without baking nested frames.
  static Future<void> _renderAndSaveScribbleBitmap({String? partnerNameOverride}) async {
    // No-op: Raw canvas PNGs are saved directly to `scribble_image_path` by `_writeScribbleFileAndUpdateWidget`.
  }

  /// Synchronizes both partners' status & distance directly to native SharedPreferences
  /// (`user1_*`, `user2_*`, `distance_text`) and immediately updates `StatusWidgetProvider`
  /// in 0ms without blocking on offscreen bitmap rendering.
  static Future<void> syncStatusWidget({
    String? myName,
    String? myStatusText,
    String? myStatusEmoji,
    String? partnerName,
    String? partnerStatusText,
    String? partnerStatusEmoji,
    String? liveDistance,
  }) async {
    if (kIsWeb) return;
    try {
      final existingMyName = await HomeWidget.getWidgetData<String>(keyUser1Name) ??
          await HomeWidget.getWidgetData<String>(keyMyName) ??
          'You';
      final existingMyText = await HomeWidget.getWidgetData<String>(keyUser1Status) ??
          await HomeWidget.getWidgetData<String>(keyMyStatusText) ??
          'Not updated';
      final existingMyEmoji = await HomeWidget.getWidgetData<String>(keyUser1Emoji) ??
          await HomeWidget.getWidgetData<String>(keyMyStatusEmoji) ??
          '💭';

      final existingPartnerName = await HomeWidget.getWidgetData<String>(keyUser2Name) ??
          await HomeWidget.getWidgetData<String>(keyPartnerName) ??
          'Partner';
      final existingPartnerText = await HomeWidget.getWidgetData<String>(keyUser2Status) ??
          await HomeWidget.getWidgetData<String>(keyPartnerStatusText) ??
          'Not updated';
      final existingPartnerEmoji = await HomeWidget.getWidgetData<String>(keyUser2Emoji) ??
          await HomeWidget.getWidgetData<String>(keyPartnerStatusEmoji) ??
          '✨';
      final existingDistance = await HomeWidget.getWidgetData<String>(keyLiveDistance) ?? '-- km apart';

      await saveStatusData(
        myName: myName ?? existingMyName,
        myStatusText: myStatusText ?? existingMyText,
        myStatusEmoji: myStatusEmoji ?? existingMyEmoji,
        partnerName: partnerName ?? existingPartnerName,
        partnerStatusText: partnerStatusText ?? existingPartnerText,
        partnerStatusEmoji: partnerStatusEmoji ?? existingPartnerEmoji,
        liveDistance: liveDistance ?? existingDistance,
      );

      await HomeWidget.updateWidget(
        name: statusWidgetName,
        androidName: statusWidgetAndroid,
        qualifiedAndroidName: statusWidgetQualifiedAndroid,
        iOSName: statusWidgetIOS,
      );
    } catch (e) {
      debugPrint('HomeWidgetService.syncStatusWidget error: $e');
    }
  }

  /// Alias for [syncStatusWidget] to preserve existing call sites.
  static Future<void> updateStatusWidget({
    String? myName,
    String? myStatusText,
    String? myStatusEmoji,
    String? partnerName,
    String? partnerStatusText,
    String? partnerStatusEmoji,
    String? liveDistance,
  }) =>
      syncStatusWidget(
        myName: myName,
        myStatusText: myStatusText,
        myStatusEmoji: myStatusEmoji,
        partnerName: partnerName,
        partnerStatusText: partnerStatusText,
        partnerStatusEmoji: partnerStatusEmoji,
        liveDistance: liveDistance,
      );

  /// Saves incoming partner Scribble image file path to native storage via [HomeWidget.saveWidgetData].
  static Future<void> saveScribbleData({
    required String scribbleImagePath,
    String? partnerName,
  }) async {
    try {
      await HomeWidget.saveWidgetData<String>(keyScribbleImagePath, scribbleImagePath);
      if (partnerName != null && partnerName.trim().isNotEmpty) {
        final cleanPartner = partnerName.trim();
        await HomeWidget.saveWidgetData<String>(keyPartnerName, cleanPartner);
        await HomeWidget.saveWidgetData<String>(keyScribbleSender, cleanPartner);
      }
    } catch (e) {
      debugPrint('HomeWidgetService.saveScribbleData error: $e');
    }
  }

  /// Triggers an update to the native Scribble Widget on both Android and iOS.
  static Future<void> updateScribbleWidget({
    String? scribbleImagePath,
    String? partnerName,
  }) async {
    try {
      if (scribbleImagePath != null) {
        await saveScribbleData(
          scribbleImagePath: scribbleImagePath,
          partnerName: partnerName,
        );
      } else if (partnerName != null && partnerName.trim().isNotEmpty) {
        final cleanPartner = partnerName.trim();
        await HomeWidget.saveWidgetData<String>(keyPartnerName, cleanPartner);
        await HomeWidget.saveWidgetData<String>(keyScribbleSender, cleanPartner);
      }

      await _renderAndSaveScribbleBitmap(partnerNameOverride: partnerName);

      await HomeWidget.updateWidget(
        name: scribbleWidgetName,
        androidName: scribbleWidgetAndroid,
        qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
        iOSName: scribbleWidgetIOS,
      );
    } catch (e) {
      debugPrint('HomeWidgetService.updateScribbleWidget error: $e');
    }
  }

  /// Clears the local scribble widget when no partner scribble exists or when a self-sent
  /// scribble is detected, resetting the physical widget to the clean empty state.
  static Future<void> clearPartnerScribbleWidget({String? partnerName}) async {
    incomingScribble.value = null;
    _lastAppliedScribbleTimestamp = null;
    if (kIsWeb) return;
    try {
      final supportDir = await _scribbleDirectory();
      try {
        for (final entity in supportDir.listSync()) {
          if (entity is File) {
            final base = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
            if (base.startsWith('scribble_') && base.endsWith('.png')) {
              await entity.delete();
            }
          }
        }
      } catch (_) {}

      final cleanPartner = (partnerName != null && partnerName.trim().isNotEmpty)
          ? partnerName.trim()
          : 'Partner';

      await _clearWidgetData(keyScribbleImagePath);
      await HomeWidget.saveWidgetData<String?>(keyScribbleSenderName, cleanPartner);
      await HomeWidget.saveWidgetData<String?>(keyScribbleSender, cleanPartner);
      await _clearWidgetData('scribble_canvas_color');
      await _clearWidgetData('canvasColor');
      await _clearWidgetData('bgColor');
      await _clearWidgetData('scribble_pencil_color');
      await _clearWidgetData('pencilColor');
      await _clearWidgetData('strokeColor');
      await HomeWidget.saveWidgetData<int?>('scribble_updated_at', 0);
      await HomeWidget.saveWidgetData<int?>(keyScribbleTimestamp, 0);

      await HomeWidget.updateWidget(
        name: scribbleWidgetName,
        androidName: scribbleWidgetAndroid,
        qualifiedAndroidName: scribbleWidgetQualifiedAndroid,
        iOSName: scribbleWidgetIOS,
      );

      incomingScribble.value = null;
      _lastAppliedScribbleTimestamp = null;
    } catch (e) {
      debugPrint('HomeWidgetService.clearPartnerScribbleWidget error: $e');
    }
  }

  /// Deprecated legacy receiver for strokes payloads.
  static Future<String?> renderIncomingPartnerScribble({
    required Map<String, dynamic> scribblePayload,
    required String partnerName,
  }) async {
    try {
      final imageBase64 = scribblePayload['imageBase64']?.toString();
      if (imageBase64 != null && imageBase64.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final currentUid = prefs.getString(_prefActiveUserUid) ?? 'local';
        await receiveAndRenderBase64Scribble(
          imageBase64: imageBase64,
          senderName: partnerName,
          currentUserUid: currentUid,
          strokesPayload: scribblePayload,
        );
      }
      return null;
    } catch (e) {
      debugPrint('HomeWidgetService.renderIncomingPartnerScribble error: $e');
      return null;
    }
  }
}

class _WidgetResumeObserver with WidgetsBindingObserver {
  DateTime _lastSync = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final now = DateTime.now();
    if (now.difference(_lastSync) < const Duration(seconds: 5)) return;
    _lastSync = now;
    unawaited(HomeWidgetService.syncFromFirestoreInBackground());
    // Back from the home screen, perhaps having just added a widget: on Android,
    // offer the background setting that keeps it updating with the app closed.
    unawaited(KeepWidgetsLive.maybeShow());
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  1. NATIVE STATUS WIDGET CARD (360x165 — Clean, Human, High-Fashion Glass)
//     - When isOffscreen == true (native widget PNG): draws dashed line +
//       subtle 28x28 soft pink ambient glow circle in center so the native
//       Android <ViewFlipper> pulsing heart overlays cleanly on top.
//     - When isOffscreen == false (in-app preview): renders the live
//       ScaleTransition pulsing heart so in-app and home screen match 100%.
// ═══════════════════════════════════════════════════════════════════════════
class NativeStatusWidgetCard extends StatelessWidget {
  final String myName;
  final String myStatusText;
  final String myStatusEmoji;
  final String? myPhotoUrl;
  final String partnerName;
  final String partnerStatusText;
  final String partnerStatusEmoji;
  final String? partnerPhotoUrl;
  final String liveDistance;
  final double? width;
  final double height;
  final bool isOffscreen;

  const NativeStatusWidgetCard({
    super.key,
    required this.myName,
    required this.myStatusText,
    required this.myStatusEmoji,
    this.myPhotoUrl,
    required this.partnerName,
    required this.partnerStatusText,
    required this.partnerStatusEmoji,
    this.partnerPhotoUrl,
    required this.liveDistance,
    this.width = 360,
    this.height = 165,
    this.isOffscreen = false,
  });

  @override
  Widget build(BuildContext context) {
    final cleanMyName = myName.trim().isNotEmpty ? myName.trim() : 'You';
    final cleanPartnerName = partnerName.trim().isNotEmpty ? partnerName.trim() : 'Partner';
    final cleanMyStatus = HomeWidgetService.normalizeStatusText(myStatusText);
    final cleanPartnerStatus = HomeWidgetService.normalizeStatusText(partnerStatusText);
    final cleanMyEmoji = myStatusEmoji.trim().isNotEmpty ? myStatusEmoji.trim() : '💭';
    final cleanPartnerEmoji = partnerStatusEmoji.trim().isNotEmpty ? partnerStatusEmoji.trim() : '✨';
    final cleanDistance = HomeWidgetService.normalizeDistanceText(liveDistance);

    // Dynamic fill level for Glass Heart Vessel: 0.0 (empty), 0.50 (half), 0.94 (full)
    final hasMyStatus = cleanMyStatus != 'No status' &&
        cleanMyStatus != 'Not updated' &&
        cleanMyStatus.isNotEmpty;
    final hasPartnerStatus = cleanPartnerStatus != 'No status' &&
        cleanPartnerStatus != 'Not updated' &&
        cleanPartnerStatus.isNotEmpty;
    final double fillLevel = (hasMyStatus && hasPartnerStatus)
        ? 0.94
        : (hasMyStatus || hasPartnerStatus)
            ? 0.50
            : 0.0;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        // Deep Rose Glass diagonal gradient (#D93A1028 to #E61C0817)
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xD93A1028),
            Color(0xE02A0C20),
            Color(0xE61C0817),
          ],
        ),
        // Razor-thin 1px specular white-pink border (#33FFB3C6)
        border: Border.all(
          color: const Color(0x33FFB3C6),
          width: 1.0,
        ),
        boxShadow: isOffscreen
            ? null
            : const [
                BoxShadow(
                  color: Color(0x40FF4D8D),
                  blurRadius: 24,
                  spreadRadius: -2,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(27),
        child: Stack(
          children: [
            // Soft pink ambient glow (#40FF4D8D) in the center
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0.0, 0.08),
                    radius: 0.72,
                    colors: [
                      Color(0x40FF4D8D),
                      Color(0x14FF75A0),
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.58, 1.0],
                  ),
                ),
              ),
            ),

            // Open, Balanced Content Structure
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Top-Center Floating Pill: tiny glowing pink pin icon + "3.1 km apart"
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: const Color(0x26FFFFFF),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0x40FFFFFF),
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: Color(0x99FF4D8D),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.location_on_rounded,
                              color: Color(0xFFFF75A0),
                              size: 12,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            cleanDistance,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFFFE5EC),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.3,
                              height: 1.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Main Row: Left Partner — Center Connection — Right Partner
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Left Column (You)
                        Expanded(
                          child: _buildOpenPartnerColumn(
                            name: cleanMyName,
                            statusEmoji: cleanMyEmoji,
                            statusText: cleanMyStatus,
                            photoUrl: myPhotoUrl,
                          ),
                        ),

                        // Center Connection Bridge aligned with native ViewFlipper (marginTop="6dp")
                        SizedBox(
                          width: 84,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                SizedBox(
                                  width: 84,
                                  height: 28,
                                  child: CustomPaint(
                                    painter: _DashedConnectionLinePainter(),
                                  ),
                                ),
                                if (isOffscreen)
                                  // Subtle soft pink ambient glow circle (28x28) for native ViewFlipper overlay
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: RadialGradient(
                                        colors: [
                                          Color(0x55FF2E7E),
                                          Color(0x22FF5C9E),
                                          Colors.transparent,
                                        ],
                                        stops: [0.0, 0.65, 1.0],
                                      ),
                                    ),
                                  )
                                else
                                  // Live sloshing liquid glass heart vessel for in-app preview
                                  _LiveGlassHeartVessel(
                                    fillLevel: fillLevel,
                                    size: 38,
                                  ),
                              ],
                            ),
                          ),
                        ),

                        // Right Column (Partner)
                        Expanded(
                          child: _buildOpenPartnerColumn(
                            name: cleanPartnerName,
                            statusEmoji: cleanPartnerEmoji,
                            statusText: cleanPartnerStatus,
                            photoUrl: partnerPhotoUrl,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOpenPartnerColumn({
    required String name,
    required String statusEmoji,
    required String statusText,
    String? photoUrl,
  }) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final showNetworkPhoto = !isOffscreen && photoUrl != null && photoUrl.trim().isNotEmpty;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Perfectly circular 52x52 Avatar + 22x22 overlapping bottom-right Emoji Badge
        SizedBox(
          width: 52,
          height: 52,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFFF6B9D),
                      Color(0xFFFF9E80),
                    ],
                  ),
                  border: Border.all(
                    color: const Color(0xFFFF8DA1),
                    width: 2.0,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x66FF4D8D),
                      blurRadius: 10,
                      spreadRadius: 0.5,
                    ),
                  ],
                ),
                child: ClipOval(
                  child: showNetworkPhoto
                      ? Image(
                          image: appImageProvider(photoUrl),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _buildInitialCircle(initial),
                        )
                      : _buildInitialCircle(initial),
                ),
              ),

              // 22x22 Circular Status Emoji Badge overlapping bottom-right edge
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2B091D),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x80FFB3C6),
                      width: 1.0,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x55000000),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      statusEmoji,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.0,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 8),

        // Partner Name ("You" / "Tester") in 12px, FontWeight.w600, soft rose-white (#FFC2D4)
        Text(
          name,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFFFFC2D4),
            fontSize: 12.0,
            fontWeight: FontWeight.w600,
            height: 1.15,
          ),
        ),

        const SizedBox(height: 2),

        // Status Text ("Eating", "Missing you", or "No status") in 14.5px, FontWeight.w800, crisp white
        Text(
          statusText,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
      ],
    );
  }

  Widget _buildInitialCircle(String initial) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFFF6B9D),
            Color(0xFFFF9E80),
          ],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

/// 3-Layer Aesthetic Neon-Glass Heart Badge used in both the Status & Distance
/// in-app preview and the ScribblePlus empty state so it matches
/// `ic_heart_beat_small.xml` / `ic_heart_beat_large.xml` 1:1:
/// 1. Outer Layer: Soft translucent rose-pink halo ring (`#26FF4D8D` fill with `#66FF85B3` `1dp` ring).
/// 2. Middle Layer: Frosted dark-berry glass circle (`#CC2B091C`) with glowing pink gradient rim (`#FF2E7E` to `#FF85B3`).
/// 3. Center Icon: 3D-style gradient heart vector (`#FF4D8D` to `#FFB3C6`) with a specular white highlight curve on the top-left lobe.
class AestheticHeartBadge extends StatelessWidget {
  final double size;

  const AestheticHeartBadge({super.key, this.size = 38});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AestheticHeartBadgePainter(),
      ),
    );
  }
}

class _AestheticHeartBadgePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final s = size.width / 56.0;

    // 1. Ambient Backlight Glow
    canvas.drawCircle(
      center,
      24.0 * s,
      Paint()
        ..color = const Color(0x229D4EDD)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      22.0 * s,
      Paint()
        ..color = const Color(0x26FF75A0)
        ..style = PaintingStyle.fill,
    );

    // 2. Dark-Obsidian Frosted Orb with Razor-Thin 1.2dp Violet-Pink Rim (42dp orb)
    final orbRadius = 21.0 * s;
    final orbRect = Rect.fromCircle(center: center, radius: orbRadius);
    canvas.drawCircle(
      center,
      orbRadius,
      Paint()
        ..color = const Color(0xD9140717)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      orbRadius,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFB3C77D),
            Color(0xFFFF75A0),
          ],
        ).createShader(orbRect)
        ..strokeWidth = 1.2 * s
        ..style = PaintingStyle.stroke,
    );

    // 3. Soft Ambient Backlight Inside Orb
    canvas.drawCircle(
      center,
      13.0 * s,
      Paint()
        ..color = const Color(0x1CFF75A0)
        ..style = PaintingStyle.fill,
    );

    // 4. Back Heart: Soft Lavender (#E0AAFF) -10° Tilt with Smooth Interlocking Curves
    final heart1 = Path()
      ..moveTo(26.6 * s, 34.6 * s)
      ..cubicTo(22.8 * s, 31.4 * s, 18.2 * s, 27.8 * s, 18.2 * s, 24.2 * s)
      ..cubicTo(18.2 * s, 20.8 * s, 21.0 * s, 18.6 * s, 23.8 * s, 19.1 * s)
      ..cubicTo(25.0 * s, 19.3 * s, 25.7 * s, 20.4 * s, 26.0 * s, 21.6 * s)
      ..cubicTo(26.6 * s, 20.2 * s, 27.6 * s, 18.8 * s, 29.6 * s, 18.5 * s)
      ..cubicTo(32.4 * s, 18.0 * s, 35.0 * s, 20.4 * s, 34.7 * s, 24.0 * s)
      ..cubicTo(34.4 * s, 27.6 * s, 30.2 * s, 31.2 * s, 26.6 * s, 34.6 * s)
      ..close();

    canvas.drawPath(
      heart1,
      Paint()
        ..color = const Color(0x15E0AAFF)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      heart1,
      Paint()
        ..color = const Color(0xFFE0AAFF)
        ..strokeWidth = 1.9 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    // 5. Front Heart: Luminous Rose-Pink (#FF75A0) +8° Tilt Intertwined Like Fine Jewelry
    final heart2 = Path()
      ..moveTo(29.4 * s, 36.4 * s)
      ..cubicTo(25.4 * s, 32.8 * s, 21.2 * s, 29.2 * s, 21.6 * s, 25.6 * s)
      ..cubicTo(22.0 * s, 22.0 * s, 24.8 * s, 20.0 * s, 27.8 * s, 20.6 * s)
      ..cubicTo(29.0 * s, 20.8 * s, 29.8 * s, 21.8 * s, 30.2 * s, 23.0 * s)
      ..cubicTo(30.8 * s, 21.6 * s, 31.8 * s, 20.3 * s, 33.8 * s, 20.0 * s)
      ..cubicTo(36.8 * s, 19.6 * s, 39.2 * s, 22.2 * s, 38.8 * s, 25.8 * s)
      ..cubicTo(38.2 * s, 29.4 * s, 33.6 * s, 33.0 * s, 29.4 * s, 36.4 * s)
      ..close();

    canvas.drawPath(
      heart2,
      Paint()
        ..color = const Color(0x1CFF75A0)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      heart2,
      Paint()
        ..color = const Color(0xFFFF75A0)
        ..strokeWidth = 1.9 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    // 6. Sparkle 1: Top-Right Crisp 4-Point Diamond Sparkle (#FFFFFF)
    final sparkle1 = Path()
      ..moveTo(40.5 * s, 11.5 * s)
      ..quadraticBezierTo(40.5 * s, 14.5 * s, 43.5 * s, 14.5 * s)
      ..quadraticBezierTo(40.5 * s, 14.5 * s, 40.5 * s, 17.5 * s)
      ..quadraticBezierTo(40.5 * s, 14.5 * s, 37.5 * s, 14.5 * s)
      ..quadraticBezierTo(40.5 * s, 14.5 * s, 40.5 * s, 11.5 * s)
      ..close();

    canvas.drawPath(
      sparkle1,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      Offset(40.5 * s, 14.5 * s),
      0.6 * s,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );

    // 7. Sparkle 2: Bottom-Left Crisp 4-Point Diamond Sparkle (#FFB3C6)
    final sparkle2 = Path()
      ..moveTo(15.5 * s, 31.5 * s)
      ..quadraticBezierTo(15.5 * s, 33.5 * s, 17.5 * s, 33.5 * s)
      ..quadraticBezierTo(15.5 * s, 33.5 * s, 15.5 * s, 35.5 * s)
      ..quadraticBezierTo(15.5 * s, 33.5 * s, 13.5 * s, 33.5 * s)
      ..quadraticBezierTo(15.5 * s, 33.5 * s, 15.5 * s, 31.5 * s)
      ..close();

    canvas.drawPath(
      sparkle2,
      Paint()
        ..color = const Color(0xFFFFB3C6)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      Offset(15.5 * s, 33.5 * s),
      0.45 * s,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Glass Heart Vessel filled with gently rippling pink liquid
/// for the In-App Status & Distance Live Preview.
class _LiveGlassHeartVessel extends StatefulWidget {
  final double fillLevel; // 0.0, 0.50, or 0.94
  final double size;

  const _LiveGlassHeartVessel({
    this.fillLevel = 0.50,
    this.size = 38.0,
  });

  @override
  State<_LiveGlassHeartVessel> createState() => _LiveGlassHeartVesselState();
}

class _LiveGlassHeartVesselState extends State<_LiveGlassHeartVessel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return CustomPaint(
          size: Size(widget.size, widget.size),
          painter: _GlassHeartLiquidPainter(
            animationValue: _controller.value,
            fillLevel: widget.fillLevel,
          ),
        );
      },
    );
  }
}

class _GlassHeartLiquidPainter extends CustomPainter {
  final double animationValue; // 0.0 to 1.0
  final double fillLevel;      // 0.0, 0.50, 0.94

  _GlassHeartLiquidPainter({
    required this.animationValue,
    required this.fillLevel,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 48.0;

    // Ambient Frosted Backlight Glow
    canvas.drawCircle(
      Offset(24.0 * s, 24.0 * s),
      20.0 * s,
      Paint()
        ..color = Color.lerp(
          const Color(0x1A9D4EDD),
          const Color(0x35FF2E7E),
          fillLevel,
        )!
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0),
    );

    // Heart Path in 48x48 Coordinate Space:
    // Cleft at (24, 15.5), Tip at (24, 40)
    final heartPath = Path()
      ..moveTo(24.0 * s, 15.5 * s)
      ..cubicTo(22.5 * s, 13.8 * s, 20.0 * s, 12.0 * s, 16.5 * s, 12.0 * s)
      ..cubicTo(10.5 * s, 12.0 * s, 7.5 * s, 17.5 * s, 8.5 * s, 23.0 * s)
      ..cubicTo(10.0 * s, 29.5 * s, 19.5 * s, 35.0 * s, 24.0 * s, 40.0 * s)
      ..cubicTo(28.5 * s, 35.0 * s, 38.0 * s, 29.5 * s, 39.5 * s, 23.0 * s)
      ..cubicTo(40.5 * s, 17.5 * s, 37.5 * s, 12.0 * s, 31.5 * s, 12.0 * s)
      ..cubicTo(28.0 * s, 12.0 * s, 25.5 * s, 13.8 * s, 24.0 * s, 15.5 * s)
      ..close();

    // 1. Draw Translucent Inner Chamber Fill
    canvas.drawPath(
      heartPath,
      Paint()
        ..color = const Color(0x33240B20)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      heartPath,
      Paint()
        ..color = const Color(0x26FFFFFF)
        ..style = PaintingStyle.fill,
    );

    // 2. Sloshing Pink Liquid (if fillLevel > 0)
    if (fillLevel > 0.01) {
      canvas.save();
      canvas.clipPath(heartPath);

      // Height: Heart spans from Y=12.0*s to Y=40.0*s (total 28*s)
      final waterBaseY = (40.0 - 28.0 * fillLevel) * s;
      final waveAmp = (fillLevel > 0.8 ? 0.9 : 1.4) * s;
      final phase = animationValue * 2 * math.pi;

      final liquidPath = Path();
      liquidPath.moveTo(0, size.height);

      // Draw continuous sine wave across width
      for (double x = 0; x <= size.width; x += 1.5) {
        final normalizedX = x / size.width;
        final y = waterBaseY +
            math.sin(normalizedX * 2 * math.pi + phase) * waveAmp +
            math.cos(normalizedX * 4 * math.pi + phase * 0.8) * (waveAmp * 0.35);
        liquidPath.lineTo(x, y);
      }
      liquidPath.lineTo(size.width, size.height);
      liquidPath.close();

      // Liquid Gradient Fill (#CCFF2E7E to #FF75A0)
      const liquidGradient = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          Color(0xEEFF2E7E),
          Color(0xFFFF75A0),
        ],
      );
      canvas.drawPath(
        liquidPath,
        Paint()
          ..shader = liquidGradient.createShader(
            Rect.fromLTWH(0, waterBaseY - 6 * s, size.width, size.height - waterBaseY + 6 * s),
          )
          ..style = PaintingStyle.fill,
      );

      // Shimmer Meniscus Line on liquid surface
      final shimmerPath = Path();
      bool first = true;
      for (double x = 6.0 * s; x <= 42.0 * s; x += 1.5) {
        final normalizedX = x / size.width;
        final y = waterBaseY +
            math.sin(normalizedX * 2 * math.pi + phase) * waveAmp +
            math.cos(normalizedX * 4 * math.pi + phase * 0.8) * (waveAmp * 0.35);
        if (first) {
          shimmerPath.moveTo(x, y);
          first = false;
        } else {
          shimmerPath.lineTo(x, y);
        }
      }
      canvas.drawPath(
        shimmerPath,
        Paint()
          ..color = const Color(0xFFFFB3C6)
          ..strokeWidth = 1.3 * s
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );

      // Micro-bubbles floating gently inside liquid
      final bubble1Y = (waterBaseY + 7.0 * s + math.sin(phase) * 1.5 * s).clamp(waterBaseY + 2.0 * s, 38.0 * s);
      final bubble2Y = (waterBaseY + 11.0 * s + math.cos(phase * 1.3) * 1.2 * s).clamp(waterBaseY + 2.0 * s, 38.0 * s);
      canvas.drawCircle(Offset(21.0 * s, bubble1Y), 0.7 * s, Paint()..color = const Color(0x99FFFFFF));
      canvas.drawCircle(Offset(27.0 * s, bubble2Y), 0.5 * s, Paint()..color = const Color(0x80FFFFFF));

      canvas.restore();
    }

    // 3. Frosted Glass Rim (#99FFE5EC, 1.4dp)
    canvas.drawPath(
      heartPath,
      Paint()
        ..color = const Color(0x99FFE5EC)
        ..strokeWidth = 1.4 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    // 4. Curved Specular Glass Highlight on Top-Left Lobe (#80FFFFFF)
    final highlightPath = Path()
      ..moveTo(12.0 * s, 21.0 * s)
      ..cubicTo(10.8 * s, 17.8 * s, 12.5 * s, 14.5 * s, 16.5 * s, 14.0 * s);
    canvas.drawPath(
      highlightPath,
      Paint()
        ..color = const Color(0x80FFFFFF)
        ..strokeWidth = 1.2 * s
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // Specular Glint Dot
    canvas.drawCircle(
      Offset(19.0 * s, 13.8 * s),
      0.6 * s,
      Paint()..color = const Color(0x99FFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassHeartLiquidPainter oldDelegate) {
    return oldDelegate.animationValue != animationValue ||
        oldDelegate.fillLevel != fillLevel;
  }
}

/// Flanks the left and right of the center heart badge with a subtle glowing
/// gradient connector line (`#00FF4D8D` -> `#99FF4D8D` -> `#00FF4D8D`) bridging
/// the two partner avatars.
class _DashedConnectionLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    const leftStart = 1.0;
    final leftEnd = (size.width / 2) - 21.0;
    final rightStart = (size.width / 2) + 21.0;
    final rightEnd = size.width - 1.0;

    void drawGradientSegment(double x0, double x1) {
      if (x1 <= x0) return;
      final rect = Rect.fromLTRB(x0, y - 2, x1, y + 2);
      final glowPaint = Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0x00FF4D8D),
            Color(0x40FF4D8D),
            Color(0x00FF4D8D),
          ],
        ).createShader(rect)
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round;
      final corePaint = Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0x00FF4D8D),
            Color(0x99FF4D8D),
            Color(0x00FF4D8D),
          ],
        ).createShader(rect)
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x0, y), Offset(x1, y), glowPaint);
      canvas.drawLine(Offset(x0, y), Offset(x1, y), corePaint);
    }

    drawGradientSegment(leftStart, leftEnd);
    drawGradientSegment(rightStart, rightEnd);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ═══════════════════════════════════════════════════════════════════════════
//  2. NATIVE SCRIBBLE WIDGET CARD (200x200 — True 1:1 Deep Rose Glass Square)
// ═══════════════════════════════════════════════════════════════════════════
class NativeScribbleWidgetCard extends StatelessWidget {
  final String partnerName;
  final ui.Image? decodedImage;
  final List<Map<String, dynamic>>? strokes;
  final double sourceWidth;
  final double sourceHeight;

  const NativeScribbleWidgetCard({
    super.key,
    required this.partnerName,
    this.decodedImage,
    this.strokes,
    this.sourceWidth = 320.0,
    this.sourceHeight = 300.0,
  });

  @override
  Widget build(BuildContext context) {
    final hasImage = decodedImage != null;
    final hasStrokes = strokes != null && strokes!.isNotEmpty;
    final hasDrawing = hasImage || hasStrokes;

    return SizedBox(
      width: 200,
      height: 200,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          // Deep Rose Glass diagonal gradient (#D93A1028 to #E61C0817)
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xD93A1028),
              Color(0xE02A0C20),
              Color(0xE61C0817),
            ],
          ),
          // Razor-thin 1px specular white-pink border (#33FFB3C6)
          border: Border.all(
            color: const Color(0x33FFB3C6),
            width: 1.0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(27),
          child: Stack(
            children: [
              // Soft pink ambient glow (#40FF4D8D) in the center
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.center,
                      radius: 0.72,
                      colors: [
                        Color(0x40FF4D8D),
                        Color(0x14FF75A0),
                        Colors.transparent,
                      ],
                      stops: [0.0, 0.58, 1.0],
                    ),
                  ),
                ),
              ),

              if (hasDrawing) ...[
                // Full-card drawing (from decoded PNG base64 or stroke vectors)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: hasImage
                        ? RawImage(
                            image: decodedImage,
                            fit: BoxFit.contain,
                          )
                        : CustomPaint(
                            painter: _NativeScribbleCanvasPainter(
                              strokes: strokes!,
                              sourceWidth: sourceWidth,
                              sourceHeight: sourceHeight,
                            ),
                          ),
                  ),
                ),

              ] else ...[
                // Empty state: Clean rose-glass canvas with subtle 3-layer heart & "Scribble?"
                const Positioned.fill(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Opacity(
                        opacity: 0.45,
                        child: AestheticHeartBadge(size: 44),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Scribble?',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xD9FFE5EC),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NativeScribbleCanvasPainter extends CustomPainter {
  final List<Map<String, dynamic>> strokes;
  final double sourceWidth;
  final double sourceHeight;

  _NativeScribbleCanvasPainter({
    required this.strokes,
    required this.sourceWidth,
    required this.sourceHeight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final double scale = math.min(size.width / sourceWidth, size.height / sourceHeight);
    final double offsetX = (size.width - sourceWidth * scale) / 2.0;
    final double offsetY = (size.height - sourceHeight * scale) / 2.0;

    const Color neonGlowColor = Color(0xFFFF4D8D);

    for (final item in strokes) {
      final ptsList = item['points'];
      if (ptsList is! List || ptsList.isEmpty) continue;

      final points = <Offset>[];
      for (final p in ptsList) {
        if (p is Map) {
          final dx = (p['x'] as num?)?.toDouble() ?? 0.0;
          final dy = (p['y'] as num?)?.toDouble() ?? 0.0;
          points.add(Offset(offsetX + dx * scale, offsetY + dy * scale));
        }
      }
      if (points.isEmpty) continue;

      final int colorInt = (item['color'] as num?)?.toInt() ?? 0xFFFFFFFF;
      final Color strokeColor = Color(colorInt);
      final double strokeWidth =
          (((item['width'] as num?)?.toDouble() ?? 4.0) * scale).clamp(2.0, 14.0);

      final glowPaint = Paint()
        ..color = neonGlowColor.withOpacity(0.45)
        ..strokeWidth = strokeWidth + 4.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);

      final corePaint = Paint()
        ..color = strokeColor
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (points.length == 1) {
        canvas.drawCircle(points.first, strokeWidth, glowPaint);
        canvas.drawCircle(
          points.first,
          strokeWidth / 2,
          Paint()..color = strokeColor,
        );
      } else {
        final path = Path()..moveTo(points.first.dx, points.first.dy);
        for (int i = 1; i < points.length; i++) {
          path.lineTo(points[i].dx, points[i].dy);
        }
        canvas.drawPath(path, glowPaint);
        canvas.drawPath(path, corePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _NativeScribbleCanvasPainter oldDelegate) => true;
}
