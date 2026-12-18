import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_service.dart';

/// Free notifications without Cloud Functions.
///
/// Every time the app sends something to the partner (chat message, OOTD,
/// love letter, status, scribble, theme...), NotificationService
/// .dispatchPushNotification also writes a copy to
/// `couples/{coupleId}/notifications` with `recipientUid`, `title` and `body`.
/// Without a server those copies were never turned into a notification.
///
/// This watcher turns them into local notifications on the partner's phone:
/// - live, while the app process is alive (foreground or background);
/// - every 15 minutes from the Android background worker when it isn't.
class PartnerNotificationWatcher {
  PartnerNotificationWatcher._();

  static const String _prefCoupleId = 'hw_active_couple_id';
  static const String _prefUserUid = 'hw_active_user_uid';
  static const String _prefLastSeenMs = 'pn_last_seen_ms';
  static const String _prefShownIds = 'pn_shown_ids';

  /// Server timestamps and device clocks can differ a little; re-check a
  /// short window before the last one seen (duplicates are filtered by id).
  static const Duration _slack = Duration(minutes: 3);

  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;
  static String? _coupleId;
  static String? _uid;
  static bool _appInForeground = true;
  static _LifecycleObserver? _observer;

  /// Main isolate: listen for new notifications for [uid] in this couple.
  static Future<void> attach({required String coupleId, required String uid}) async {
    if (kIsWeb) return;
    if (_sub != null && _coupleId == coupleId && _uid == uid) return;
    await _sub?.cancel();
    _coupleId = coupleId;
    _uid = uid;

    if (_observer == null) {
      _observer = _LifecycleObserver();
      WidgetsBinding.instance.addObserver(_observer!);
    }

    final prefs = await SharedPreferences.getInstance();
    var lastSeen = prefs.getInt(_prefLastSeenMs);
    if (lastSeen == null) {
      // First run: don't replay old history as a flood of notifications.
      lastSeen = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt(_prefLastSeenMs, lastSeen);
    }
    final since = DateTime.fromMillisecondsSinceEpoch(lastSeen).subtract(_slack);
    var firstSnapshot = true;

    _sub = FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .collection('notifications')
        .where('timestamp', isGreaterThan: Timestamp.fromDate(since))
        .orderBy('timestamp')
        .snapshots()
        .listen(
      (snap) {
        final isFirst = firstSnapshot;
        firstSnapshot = false;
        final added = snap.docChanges
            .where((c) => c.type == DocumentChangeType.added)
            .map((c) => c.doc)
            .toList();
        if (added.isEmpty) return;
        // Opening the app: anything that arrived while it was closed is
        // already visible in the app, so just mark it seen.
        unawaited(_handle(added, uid: uid, live: true, silent: isFirst && _appInForeground));
      },
      onError: (e) => debugPrint('PartnerNotificationWatcher listen error: $e'),
    );
  }

  /// When the push arrives first, it would otherwise be shown twice.
  static const Duration _pushGrace = Duration(seconds: 20);

  /// Called when a real push for [notifId] reached this phone.
  static Future<void> markShown(String notifId) => _addShown([notifId]);

  static Future<Set<String>> _shownIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return (prefs.getStringList(_prefShownIds) ?? const <String>[]).toSet();
  }

  static Future<void> _addShown(Iterable<String> ids) async {
    final add = ids.toList();
    if (add.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final list = (prefs.getStringList(_prefShownIds) ?? <String>[]).toList();
    for (final id in add) {
      if (!list.contains(id)) list.add(id);
    }
    final trimmed = list.length > 150 ? list.sublist(list.length - 150) : list;
    await prefs.setStringList(_prefShownIds, trimmed);
  }

  static Future<void> detach() async {
    await _sub?.cancel();
    _sub = null;
    _coupleId = null;
    _uid = null;
  }

  /// One-shot check used by the background worker (app closed).
  static Future<void> checkInBackground() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final coupleId = prefs.getString(_prefCoupleId);
      final uid = prefs.getString(_prefUserUid);
      if (coupleId == null || coupleId.isEmpty || uid == null || uid.isEmpty) return;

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

      final lastSeen = prefs.getInt(_prefLastSeenMs);
      if (lastSeen == null) {
        await prefs.setInt(_prefLastSeenMs, DateTime.now().millisecondsSinceEpoch);
        return;
      }
      final since = DateTime.fromMillisecondsSinceEpoch(lastSeen).subtract(_slack);
      final snap = await FirebaseFirestore.instance
          .collection('couples')
          .doc(coupleId)
          .collection('notifications')
          .where('timestamp', isGreaterThan: Timestamp.fromDate(since))
          .orderBy('timestamp')
          .limit(30)
          .get()
          .timeout(const Duration(seconds: 20));
      await _handle(snap.docs, uid: uid, live: false);
    } catch (e) {
      debugPrint('PartnerNotificationWatcher.checkInBackground error: $e');
    }
  }

  static Future<void> _handle(
    List<DocumentSnapshot<Map<String, dynamic>>> docs, {
    required String uid,
    required bool live,
    bool silent = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // the worker isolate may have shown some already
    final shown = (prefs.getStringList(_prefShownIds) ?? <String>[]).toList();
    var lastSeen = prefs.getInt(_prefLastSeenMs) ?? 0;

    final fresh = <_PartnerNote>[];
    for (final doc in docs) {
      final data = doc.data();
      if (data == null) continue;
      final ts = data['timestamp'];
      if (ts is! Timestamp) continue; // still pending on the sender's side
      final ms = ts.millisecondsSinceEpoch;
      if (ms > lastSeen) lastSeen = ms;

      if (shown.contains(doc.id)) continue;
      if (data['recipientUid'] != uid || data['senderId'] == uid) {
        shown.add(doc.id);
        continue;
      }

      final notification = data['notification'];
      final title = (notification is Map ? notification['title'] : null)?.toString() ??
          data['title']?.toString() ?? '';
      final body = (notification is Map ? notification['body'] : null)?.toString() ??
          data['body']?.toString() ?? '';
      if (title.isEmpty && body.isEmpty) continue;
      final extra = data['data'];
      final type = (extra is Map ? extra['type'] : null)?.toString() ?? '';
      fresh.add(_PartnerNote(doc.id, title, body, type));
    }

    await prefs.setInt(_prefLastSeenMs, lastSeen);
    await _addShown(shown.where((id) => !fresh.any((n) => n.id == id)));

    if (silent) {
      await _addShown(fresh.map((n) => n.id));
      return;
    }

    // The real push (when it's working) usually lands within a few seconds
    // and marks the id as shown. Give it that chance before showing our own.
    if (live && fresh.isNotEmpty) {
      await Future<void>.delayed(_pushGrace);
    }
    final alreadyShown = await _shownIds();
    final toShow = fresh.where((n) => !alreadyShown.contains(n.id)).toList();
    await _addShown(fresh.map((n) => n.id));

    for (final note in toShow) {
      // While the app is open the user already sees chat messages in it.
      if (live && _appInForeground && note.type == 'chat') continue;
      await NotificationService.showPartnerNotification(
        id: note.id.hashCode & 0x7fffffff,
        title: note.title,
        body: note.body,
      );
    }
  }
}

class _PartnerNote {
  final String id;
  final String title;
  final String body;
  final String type;
  _PartnerNote(this.id, this.title, this.body, this.type);
}

class _LifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    PartnerNotificationWatcher._appInForeground = state == AppLifecycleState.resumed;
  }
}
