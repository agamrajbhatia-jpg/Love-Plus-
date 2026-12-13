import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'dart:async';
import 'dart:math';
import 'dart:io';
import 'package:firebase_storage/firebase_storage.dart';
import '../services/notification_service.dart';
import '../services/home_widget_service.dart';

class ChatTheme {
  final String id;
  final String name;
  final String emoji;
  final List<Color> backgroundColors;
  final List<Color> userBubbleColors;
  final List<Color> partnerBubbleColors;
  final Color userTextColor;
  final Color partnerTextColor;
  final Color? partnerBorderColor;
  final Color userShadowColor;
  final Color accentColor;

  const ChatTheme({
    required this.id,
    required this.name,
    required this.emoji,
    required this.backgroundColors,
    required this.userBubbleColors,
    required this.partnerBubbleColors,
    this.userTextColor = Colors.white,
    this.partnerTextColor = Colors.black87,
    this.partnerBorderColor,
    this.userShadowColor = Colors.black12,
    this.accentColor = const Color(0xFFE295B4),
  });
}

class ChatMessage {
  final String id;
  final String text;
  final bool isUser;
  final String? type;
  final String? replyingToText;
  final String? imageUrl;
  final String? senderAvatar;
  final DateTime timestamp;
  final String? realSenderId;
  final String? purpose;
  bool isLiked;
  bool isRead;

  ChatMessage({
    required this.id,
    required this.text,
    required this.isUser,
    DateTime? timestamp,
    this.type,
    this.replyingToText,
    this.imageUrl,
    this.senderAvatar,
    this.isLiked = false,
    this.isRead = false,
    this.realSenderId,
    this.purpose,
  }) : timestamp = timestamp ?? DateTime.now();
}

class AppState extends ChangeNotifier {
  AppState() {
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final themeId = prefs.getString('chatThemeId');
    if (themeId != null) {
      try {
        chatTheme = availableThemes.firstWhere((t) => t.id == themeId);
        notifyListeners();
      } catch (e) {
        // ignore
      }
    }
  }
  bool isLinked = false;
  String? userName;
  String? partnerName;
  String? customPartnerNickname;
  String? userPhotoUrl;
  String? connectionCode;
  String? userRole; // "BF" or "GF"

  String get effectivePartnerName {
    if (customPartnerNickname != null && customPartnerNickname!.trim().isNotEmpty) {
      return customPartnerNickname!.trim();
    }
    return partnerName ?? 'Partner';
  }
  
  String? userOotdImage;
  String? partnerOotdImage;

  // Live Status State
  String? userStatusEmoji;
  String? userStatusText;
  DateTime? userStatusUpdatedAt;

  String? partnerStatusEmoji;
  String? partnerStatusText;
  DateTime? partnerStatusUpdatedAt;

  String get userStatusDisplay {
    if (userStatusEmoji != null && userStatusEmoji!.isNotEmpty && userStatusText != null && userStatusText!.isNotEmpty) {
      return '$userStatusEmoji $userStatusText';
    }
    if (userStatusText != null && userStatusText!.isNotEmpty) return userStatusText!;
    if (userStatusEmoji != null && userStatusEmoji!.isNotEmpty) return userStatusEmoji!;
    return 'Set status';
  }

  String get partnerStatusDisplay {
    if (partnerStatusEmoji != null && partnerStatusEmoji!.isNotEmpty && partnerStatusText != null && partnerStatusText!.isNotEmpty) {
      return '$partnerStatusEmoji $partnerStatusText';
    }
    if (partnerStatusText != null && partnerStatusText!.isNotEmpty) return partnerStatusText!;
    if (partnerStatusEmoji != null && partnerStatusEmoji!.isNotEmpty) return partnerStatusEmoji!;
    return 'No status set';
  }

  int _currentCoins = 1000;
  int get currentCoins => _currentCoins;

  int userGameScore = 0;
  int partnerGameScore = 0;
  DateTime? lastPlayedHowWell;

  void addGamePoints(int points, {required bool isUser}) {
    if (isUser) {
      userGameScore += points;
      if (currentCoupleId != null && currentUid != null) {
        FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).set({
          'score_$currentUid': userGameScore,
        }, SetOptions(merge: true));
      }
    } else {
      partnerGameScore += points;
    }
    notifyListeners();
  }

  void markHowWellPlayed() {
    lastPlayedHowWell = DateTime.now();
    notifyListeners();
  }

  DateTime? lastPlayedScenarioScale;

  void markScenarioScalePlayed() {
    lastPlayedScenarioScale = DateTime.now();
    notifyListeners();
  }

  DateTime? lastPlayedTicTacToe;

  void markTicTacToePlayed() {
    lastPlayedTicTacToe = DateTime.now();
    notifyListeners();
  }

  DateTime? lastPlayedHowMad;

  void markHowMadPlayed() {
    lastPlayedHowMad = DateTime.now();
    notifyListeners();
  }

  DateTime? lastPlayedExposeUs;

  void markExposeUsPlayed() {
    lastPlayedExposeUs = DateTime.now();
    notifyListeners();
  }

  String? currentUid;
  String? currentCoupleId;
  StreamSubscription? _messagesSub;

  StreamSubscription<DocumentSnapshot>? _userDocSub;
  
  void listenToUserDoc(String uid) {
    if (currentUid == uid && _userDocSub != null) return;
    _userDocSub?.cancel();
    _userDocSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((doc) {
      if (doc.exists) {
        syncUserFromFirestore(uid, doc.data() as Map<String, dynamic>);
      }
    });
  }

  void syncUserFromFirestore(String uid, Map<String, dynamic> data) {
    NotificationService.syncFCMToken(uid);
    bool changed = false;
    if (currentUid != uid) {
      currentUid = uid;
      changed = true;
    }
    
    if (userName != data['name']) {
      userName = data['name'];
      changed = true;
    }
    final String? photo = data['photoUrl'] ?? data['profileImageUrl'];
    if (photo != userPhotoUrl) {
      userPhotoUrl = photo;
      changed = true;
    }
    if (userRole != data['role']) {
      userRole = data['role'];
      changed = true;
    }
    if (connectionCode != data['connectionCode']) {
      connectionCode = data['connectionCode'];
      changed = true;
    }
    
    final bool newReadReceipts = data['readReceiptsEnabled'] ?? true;
    if (readReceiptsEnabled != newReadReceipts) {
      readReceiptsEnabled = newReadReceipts;
      changed = true;
    }

    if (data['status'] != null && data['status'] is Map) {
      final s = data['status'] as Map;
      final newEmoji = s['emoji']?.toString();
      final newText = s['text']?.toString();
      if (newEmoji != userStatusEmoji || newText != userStatusText) {
        userStatusEmoji = newEmoji;
        userStatusText = newText;
        if (s['updatedAt'] is Timestamp) {
          userStatusUpdatedAt = (s['updatedAt'] as Timestamp).toDate();
        }
        changed = true;
      }
    }

    // Load local cached status & nickname for partner
    SharedPreferences.getInstance().then((prefs) {
      final cachedNick = prefs.getString('custom_partner_nickname_$uid');
      if (cachedNick != null && cachedNick.isNotEmpty && cachedNick != customPartnerNickname) {
        customPartnerNickname = cachedNick;
        notifyListeners();
      }
      if (userStatusEmoji == null && userStatusText == null) {
        final cachedEmoji = prefs.getString('user_status_emoji_$uid');
        final cachedText = prefs.getString('user_status_text_$uid');
        if (cachedEmoji != null || cachedText != null) {
          userStatusEmoji = cachedEmoji;
          userStatusText = cachedText;
          notifyListeners();
        }
      }
    });
    
    final coupleId = data['coupleId'];
    if (coupleId != null) {
      if (coupleId != currentCoupleId) {
        currentCoupleId = coupleId;
        isLinked = true;
        partnerName = data['partnerName'] ?? "Lover";
        if (coupleId.contains('_') && (partnerUid == null || partnerUid!.isEmpty)) {
          partnerUid = coupleId.split('_').firstWhere((id) => id != uid, orElse: () => '');
          if (partnerUid != null && partnerUid!.isNotEmpty) {
            _listenToPartnerUser(partnerUid);
          }
        }
        _listenToMessages(coupleId);
        _listenToCoupleData(coupleId);
        _listenToChallenges(coupleId);
        changed = true;
      }
      HomeWidgetService.attachGlobalCoupleListener(
        coupleId: coupleId,
        currentUserUid: uid,
        currentUserName: userName,
        fallbackPartnerName: effectivePartnerName,
      );
      _syncDualStatusWidget();
    }
    
    if (changed) {
      notifyListeners();
    }
  }

  StreamSubscription? _coupleSub;
  StreamSubscription? _partnerUserSub;
  StreamSubscription? _incomingWidgetSub;
  StreamSubscription? _challengesSub;
  bool isPartnerTyping = false;
  bool readReceiptsEnabled = true;
  String? partnerPhotoUrl;
  String? partnerUid;
  String _lastLiveDistance = '-- km apart';

  String _computeLiveDistanceLabel(Map<String, dynamic> data, String? myUid, String? pUid) {
    try {
      if (data['distanceKm'] is num) {
        final double km = (data['distanceKm'] as num).toDouble();
        if (km < 0.1) return 'Together now ✨';
        if (km < 1) return '${(km * 1000).round()} m apart';
        if (km < 10) return '${km.toStringAsFixed(1)} km apart';
        return '${km.round()} km apart';
      }
      if (myUid == null || pUid == null || pUid.isEmpty) return '-- km apart';
      final locations = data['locations'] as Map<String, dynamic>?;
      if (locations == null) return '-- km apart';
      final myLoc = locations[myUid] as Map<String, dynamic>?;
      final pLoc = locations[pUid] as Map<String, dynamic>?;
      if (myLoc == null || pLoc == null) return '-- km apart';
      final lat1 = (myLoc['lat'] as num?)?.toDouble();
      final lng1 = (myLoc['lng'] as num?)?.toDouble();
      final lat2 = (pLoc['lat'] as num?)?.toDouble();
      final lng2 = (pLoc['lng'] as num?)?.toDouble();
      if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) return '-- km apart';

      const double p = 0.017453292519943295;
      final double a = 0.5 -
          cos((lat2 - lat1) * p) / 2 +
          cos(lat1 * p) * cos(lat2 * p) * (1 - cos((lng2 - lng1) * p)) / 2;
      final double km = 12742 * asin(sqrt(a));
      if (km < 0.1) return 'Together now ✨';
      if (km < 1) return '${(km * 1000).round()} m apart';
      if (km < 10) return '${km.toStringAsFixed(1)} km apart';
      return '${km.round()} km apart';
    } catch (_) {
      return '-- km apart';
    }
  }

  void _syncDualStatusWidget({String? overridePartnerName}) {
    final bool hasMy = userStatusText != null && userStatusText!.trim().isNotEmpty;
    final bool hasPartner = partnerStatusText != null && partnerStatusText!.trim().isNotEmpty;
    HomeWidgetService.syncStatusWidget(
      myName: (userName != null && userName!.trim().isNotEmpty) ? userName!.trim() : 'You',
      myStatusText: hasMy ? userStatusText!.trim() : 'Not updated',
      myStatusEmoji: hasMy ? (userStatusEmoji ?? '💭') : '💭',
      partnerName: overridePartnerName ?? effectivePartnerName,
      partnerStatusText: hasPartner ? partnerStatusText!.trim() : 'Not updated',
      partnerStatusEmoji: hasPartner ? (partnerStatusEmoji ?? '✨') : '✨',
      liveDistance: _lastLiveDistance,
    );
  }

  void _listenToIncomingWidgetNode(String coupleId, String myUid) {
    _incomingWidgetSub?.cancel();
    _incomingWidgetSub = FirebaseFirestore.instance
        .collection('couples')
        .doc(coupleId)
        .collection('users')
        .doc(myUid)
        .snapshots()
        .listen((doc) {
      if (!doc.exists) return;
      final d = doc.data();
      if (d == null) return;
      final incoming = d['incoming_widget_data'];
      if (incoming is Map) {
        final incomingMap = Map<String, dynamic>.from(incoming);
        final senderUid = incomingMap['senderUid']?.toString();
        // Strictly ignore anything created by currentUid
        if (senderUid != null && senderUid == currentUid) return;

        final pName = incomingMap['partner_name']?.toString() ?? effectivePartnerName;
        // Legacy `scribble_payload` is intentionally ignored: ScribblePlus now
        // syncs only via the OOTD-style path so stale payloads can't overwrite it.
        if (incomingMap['partner_status_text'] != null || incomingMap['partner_status_emoji'] != null) {
          partnerStatusEmoji = incomingMap['partner_status_emoji']?.toString() ?? partnerStatusEmoji;
          partnerStatusText = incomingMap['partner_status_text']?.toString() ?? partnerStatusText;
          _syncDualStatusWidget(overridePartnerName: pName);
        }
      }
    });
  }

  void _listenToPartnerUser(String? pUid) {
    _partnerUserSub?.cancel();
    if (pUid == null) return;
    _partnerUserSub = FirebaseFirestore.instance.collection('users').doc(pUid).snapshots().listen((doc) {
      if (doc.exists) {
        final data = doc.data();
        final String? newPhoto = data?['photoUrl'] ?? data?['profileImageUrl'] ?? data?['avatarUrl'];
        final String? newName = data?['name'];
        bool changed = false;
        if (newPhoto != partnerPhotoUrl) {
          partnerPhotoUrl = newPhoto;
          changed = true;
        }
        if (newName != null && newName.isNotEmpty && newName != partnerName) {
          partnerName = newName;
          changed = true;
        }
        if (data?['status'] != null && data?['status'] is Map) {
          final pStatus = data!['status'] as Map;
          final newEmoji = pStatus['emoji']?.toString();
          final newText = pStatus['text']?.toString();
          DateTime? newDate;
          if (pStatus['updatedAt'] is Timestamp) {
            newDate = (pStatus['updatedAt'] as Timestamp).toDate();
          }
          if (newEmoji != partnerStatusEmoji || newText != partnerStatusText) {
            partnerStatusEmoji = newEmoji;
            partnerStatusText = newText;
            partnerStatusUpdatedAt = newDate;
            changed = true;
            _syncDualStatusWidget();
          }
        }
        if (changed) notifyListeners();
      }
    });
  }

  void _listenToCoupleData(String coupleId) {
    _coupleSub?.cancel();
    if (currentUid != null) {
      _listenToIncomingWidgetNode(coupleId, currentUid!);
    }
    _coupleSub = FirebaseFirestore.instance.collection('couples').doc(coupleId).snapshots().listen((snapshot) {
      if (snapshot.exists) {
        final data = snapshot.data()!;
        var pUid = currentUid == data['user1'] ? data['user2'] : data['user1'];
        if ((pUid == null || pUid.toString().isEmpty) && coupleId.contains('_')) {
          pUid = coupleId.split('_').firstWhere((id) => id != currentUid, orElse: () => '');
        }

        if (pUid != null && pUid.toString().isNotEmpty && (pUid != partnerUid || _partnerUserSub == null)) {
          partnerUid = pUid.toString();
          _listenToPartnerUser(partnerUid);
        }

        // Custom Partner Nickname sync from Firestore
        if (data['partnerNicknames'] != null && data['partnerNicknames'] is Map && currentUid != null) {
          final nicknamesMap = data['partnerNicknames'] as Map<String, dynamic>;
          final myNickForPartner = nicknamesMap[currentUid];
          if (myNickForPartner != null && myNickForPartner is String && myNickForPartner != customPartnerNickname) {
            customPartnerNickname = myNickForPartner;
            notifyListeners();
          }
        }

        // Chat Theme sync from Firestore
        final themeId = data['chatThemeId'];
        if (themeId != null && themeId is String && themeId != chatTheme?.id) {
          try {
            chatTheme = availableThemes.firstWhere((t) => t.id == themeId);
            notifyListeners();
          } catch (_) {}
        }

        final newIsTyping = data['typing_$pUid'] ?? false;
        
        if (isPartnerTyping != newIsTyping) {
          isPartnerTyping = newIsTyping;
          notifyListeners();
        }
        
        final newMyScore = data['score_$currentUid'] ?? 0;
        final newPartnerScore = data['score_$pUid'] ?? 0;
        if (userGameScore != newMyScore || partnerGameScore != newPartnerScore) {
          userGameScore = newMyScore as int;
          partnerGameScore = newPartnerScore as int;
          notifyListeners();
        }

        // Live Status sync from couple document for current user
        bool myStatusChanged = false;
        final statusesRoot = data['statuses'];
        Map? myStatusMap;
        if (currentUid != null && statusesRoot is Map && statusesRoot[currentUid] is Map) {
          myStatusMap = statusesRoot[currentUid] as Map;
        } else if (currentUid != null && data['status_$currentUid'] is Map) {
          myStatusMap = data['status_$currentUid'] as Map;
        }

        if (myStatusMap != null) {
          final newEmoji = myStatusMap['emoji']?.toString();
          final newText = myStatusMap['text']?.toString();
          DateTime? newDate;
          if (myStatusMap['updatedAt'] is Timestamp) {
            newDate = (myStatusMap['updatedAt'] as Timestamp).toDate();
          }
          if (newEmoji != userStatusEmoji || newText != userStatusText) {
            userStatusEmoji = newEmoji;
            userStatusText = newText;
            userStatusUpdatedAt = newDate;
            myStatusChanged = true;
            notifyListeners();
          }
        } else if (currentUid != null && (userStatusEmoji != null || userStatusText != null)) {
          userStatusEmoji = null;
          userStatusText = null;
          userStatusUpdatedAt = null;
          myStatusChanged = true;
          notifyListeners();
        }

        // Live Status & Scribble sync from couple document
        if (pUid != null && pUid.toString().isNotEmpty && pUid.toString() != currentUid) {
          final computedDist = _computeLiveDistanceLabel(data, currentUid, pUid.toString());
          final bool distChanged = computedDist != _lastLiveDistance;
          _lastLiveDistance = computedDist;

          bool partnerStatusChanged = false;
          Map? pStatusMap;
          if (statusesRoot is Map && statusesRoot[pUid] is Map) {
            pStatusMap = statusesRoot[pUid] as Map;
          } else if (data['status_$pUid'] is Map) {
            pStatusMap = data['status_$pUid'] as Map;
          }

          if (pStatusMap != null) {
            final newEmoji = pStatusMap['emoji']?.toString();
            final newText = pStatusMap['text']?.toString();
            DateTime? newDate;
            if (pStatusMap['updatedAt'] is Timestamp) {
              newDate = (pStatusMap['updatedAt'] as Timestamp).toDate();
            }
            if (newEmoji != partnerStatusEmoji || newText != partnerStatusText) {
              partnerStatusEmoji = newEmoji;
              partnerStatusText = newText;
              partnerStatusUpdatedAt = newDate;
              partnerStatusChanged = true;
              notifyListeners();
            }
          } else if (partnerStatusEmoji != null || partnerStatusText != null) {
            partnerStatusEmoji = null;
            partnerStatusText = null;
            partnerStatusUpdatedAt = null;
            partnerStatusChanged = true;
            notifyListeners();
          }

          if (myStatusChanged || partnerStatusChanged || distChanged) {
            _syncDualStatusWidget();
          }

          // ScribblePlus is synced via the OOTD-style path
          // (`couples/{coupleId}/ootd/scribble_{partnerUid}`) inside
          // HomeWidgetService.attachPartnerScribbleListener — never from here.
        } else if (myStatusChanged) {
          _syncDualStatusWidget();
        }
      }
    });
  }

  void _listenToMessages(String coupleId) {
    _messagesSub?.cancel();
    _messagesSub = FirebaseFirestore.instance
      .collection('couples')
      .doc(coupleId)
      .collection('messages')
      .orderBy('timestamp', descending: true)
      .snapshots()
      .listen((snapshot) {
        messages = snapshot.docs.map((doc) {
          final d = doc.data();
            return ChatMessage(
              id: doc.id,
              text: d['text'] ?? '',
              isUser: d['senderId'] == currentUid,
              timestamp: (d['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now(),
              type: d['type'],
              replyingToText: d['replyingToText'],
              imageUrl: d['imageUrl'],
              isLiked: d['isLiked'] ?? false,
              isRead: d['isRead'] ?? false,
              realSenderId: d['realSenderId'],
              purpose: d['purpose'],
            );
        }).toList();
        notifyListeners();
    });
  }

  Future<void> setUserRole(String role) async {
    userRole = role;
    notifyListeners();
    if (currentUid != null) {
      await FirebaseFirestore.instance.collection('users').doc(currentUid).update({'role': role});
    }
  }

  Future<void> setUserName(String name) async {
    userName = name;
    notifyListeners();
    if (currentUid != null) {
      await FirebaseFirestore.instance.collection('users').doc(currentUid).update({'name': name});
    }
  }

  Future<void> generateCode() async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? currentUid;
      if (uid == null) {
        print('Generate Code Error: User ID is null');
        return;
      }
      
      const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
      final rnd = Random();
      final code = String.fromCharCodes(Iterable.generate(6, (_) => chars.codeUnitAt(rnd.nextInt(chars.length))));
      
      // Ensure the generated code is actually being saved to Firestore
      await FirebaseFirestore.instance.collection('users').doc(uid).set({'connectionCode': code}, SetOptions(merge: true)).timeout(const Duration(seconds: 5));
      
      // Successfully generated and saved, now assign to state variable and update UI
      currentUid = uid;
      connectionCode = code;
      notifyListeners();
    } catch (e) {
      print('Generate Code Error: $e');
      rethrow;
    }
  }

  Future<void> linkWithPartner(String code, [String? pName]) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) throw Exception('Authentication error: Please sign out and sign back in.');
    final currentUserId = currentUser.uid;
    
    final safeCode = code.trim().toUpperCase();
    
    final query = await FirebaseFirestore.instance.collection('users').where('connectionCode', isEqualTo: safeCode).limit(1).get();
    
    if (query.docs.isEmpty) throw Exception('Invalid connection code. Partner not found.');
    
    final partnerDoc = query.docs.first;
    final partnerUid = partnerDoc.id;
    
    if (partnerUid == currentUserId) throw Exception('You cannot link with your own code.');
    
    final pData = partnerDoc.data();
    if (pData['coupleId'] != null) throw Exception('Partner is already linked!');
    
    final uids = [currentUserId, partnerUid]..sort();
    final coupleId = '${uids[0]}_${uids[1]}';
    
    final batch = FirebaseFirestore.instance.batch();
    
    final coupleRef = FirebaseFirestore.instance.collection('couples').doc(coupleId);
    batch.set(coupleRef, {
      'user1': uids[0],
      'user2': uids[1],
      'createdAt': FieldValue.serverTimestamp(),
    });
    
    final myRef = FirebaseFirestore.instance.collection('users').doc(currentUserId);
    batch.update(myRef, {
      'coupleId': coupleId,
      'partnerName': pName ?? "Lover",
      'partnerId': partnerUid,
      'linkedPartnerUid': partnerUid,
    });
    
    final pRef = FirebaseFirestore.instance.collection('users').doc(partnerUid);
    batch.update(pRef, {
      'coupleId': coupleId,
      'partnerName': userName ?? "Lover", 
      'partnerId': currentUserId,
      'linkedPartnerUid': currentUserId,
    });
    
    await batch.commit();
  }

  void setUserOotdImage(String url) {
    userOotdImage = url;
    notifyListeners();
  }

  Future<void> uploadOotdImage(File image) async {
    if (currentCoupleId == null || currentUid == null) return;
    
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = '$timestamp.jpg';
    final path = 'ootd/$currentCoupleId/$currentUid/$fileName';
    final ref = FirebaseStorage.instance.ref().child(path);
    
    final fileBytes = await image.readAsBytes();
    final uploadTask = await ref.putData(
      fileBytes,
      SettableMetadata(contentType: 'image/jpeg'),
    );
    final url = await uploadTask.ref.getDownloadURL();
    
    await FirebaseFirestore.instance
      .collection('couples')
      .doc(currentCoupleId)
      .collection('ootd')
      .doc(currentUid)
      .set({
        'imageUrl': url,
        'timestamp': FieldValue.serverTimestamp(),
        'hypeCount': 0,
      }, SetOptions(merge: true));
  }

  Future<void> incrementHype(String targetUid) async {
    if (currentCoupleId == null) return;
    await FirebaseFirestore.instance
      .collection('couples')
      .doc(currentCoupleId)
      .collection('ootd')
      .doc(targetUid)
      .update({
        'hypeCount': FieldValue.increment(1),
      });
  }
  
  void spendCoins(int amount) {
    if (_currentCoins >= amount) {
      _currentCoins -= amount;
      notifyListeners();
    }
  }

  ChatTheme? chatTheme;

  Future<void> updatePartnerNickname(String newNickname) async {
    final trimmed = newNickname.trim();
    customPartnerNickname = trimmed.isEmpty ? null : trimmed;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      if (currentUid != null) {
        if (customPartnerNickname != null) {
          await prefs.setString('custom_partner_nickname_$currentUid', customPartnerNickname!);
        } else {
          await prefs.remove('custom_partner_nickname_$currentUid');
        }
      }

      if (currentCoupleId != null && currentUid != null) {
        await FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).set({
          'partnerNicknames': {
            currentUid!: customPartnerNickname,
          }
        }, SetOptions(merge: true));

        await FirebaseFirestore.instance
            .collection('couples')
            .doc(currentCoupleId)
            .collection('partnerNicknames')
            .doc(currentUid!)
            .set({
          'nickname': customPartnerNickname,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        if (customPartnerNickname != null) {
          NotificationService.dispatchPushNotification(
            coupleId: currentCoupleId,
            partnerUid: partnerUid,
            title: '✏️ New Partner Nickname',
            body: '${(userName != null && userName!.isNotEmpty) ? userName! : "Your partner"} set your nickname to "$customPartnerNickname"',
            type: 'chat',
            chatId: currentCoupleId,
          );
        }
      }
    } catch (e) {
      debugPrint("Error updating partner nickname: $e");
    }
  }

  Future<void> updateUserAvatar(File imageFile) async {
    if (currentUid == null) return;
    try {
      final storageRef = FirebaseStorage.instance.ref().child('profile_pictures/$currentUid');
      await storageRef.putFile(imageFile);
      final downloadUrl = await storageRef.getDownloadURL();
      await FirebaseFirestore.instance.collection('users').doc(currentUid).update({
        'photoUrl': downloadUrl,
      });
      userPhotoUrl = downloadUrl;
      notifyListeners();
    } catch (e) {
      debugPrint("Error updating avatar: $e");
      rethrow;
    }
  }

  void setChatTheme(ChatTheme? theme) async {
    chatTheme = theme;
    notifyListeners();
    if (theme != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('chatThemeId', theme.id);

      if (currentCoupleId != null) {
        await FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).set({
          'chatThemeId': theme.id,
        }, SetOptions(merge: true));

        NotificationService.dispatchPushNotification(
          coupleId: currentCoupleId,
          partnerUid: partnerUid,
          title: '🎨 New Chat Theme',
          body: '${(userName != null && userName!.isNotEmpty) ? userName! : "Your partner"} changed the ambiance to ${theme.name} ${theme.emoji}',
          type: 'theme',
          chatId: currentCoupleId,
        );
      }
    }
  }

  final List<ChatTheme> availableThemes = [
    const ChatTheme(
      id: 'sunset_aurora',
      name: 'Sunset Aurora',
      emoji: '🌅',
      backgroundColors: [Color(0xFF8A2387), Color(0xFFE94057), Color(0xFFF27121)],
      userBubbleColors: [Color(0xFFFF7E5F), Color(0xFFFEB47B)],
      partnerBubbleColors: [Color(0x33FF7E5F), Color(0x33FEB47B)],
      userTextColor: Colors.white,
      partnerTextColor: Colors.white,
      partnerBorderColor: Color(0x55FF7E5F),
      userShadowColor: Color(0xFFFFD700),
      accentColor: Color(0xFFFFD700),
    ),
    const ChatTheme(
      id: 'enchanted_sakura',
      name: 'Enchanted Sakura',
      emoji: '🌸',
      backgroundColors: [Color(0xFF0F0C29), Color(0xFF302B63), Color(0xFF24243E)],
      userBubbleColors: [Color(0x88FFB7B2), Color(0x88FF9A9E)],
      partnerBubbleColors: [Color(0x18FFFFFF), Color(0x18FFFFFF)],
      userTextColor: Colors.white,
      partnerTextColor: Colors.white,
      partnerBorderColor: Color(0x88FFB7B2),
      userShadowColor: Color(0xFFFF9A9E),
      accentColor: Color(0xFFFF9A9E),
    ),
    const ChatTheme(
      id: 'cyber_bloom',
      name: 'Cyber Bloom',
      emoji: '⚡',
      backgroundColors: [Color(0xFF000000), Color(0xFF0A0A0A)],
      userBubbleColors: [Color(0x33FF007F), Color(0x3300FFFF)],
      partnerBubbleColors: [Color(0x11FFFFFF), Color(0x11FFFFFF)],
      userTextColor: Colors.white,
      partnerTextColor: Colors.white,
      partnerBorderColor: Color(0x8800FFFF),
      userShadowColor: Color(0xFFFF007F),
      accentColor: Color(0xFF00FFFF),
    ),
  ];

  List<ChatMessage> messages = [];
  
  int get unreadCount => messages.where((m) => !m.isUser && !m.isRead).length;

  void addMessage(ChatMessage message) {
    if (currentCoupleId == null || currentUid == null) return;
    
    FirebaseFirestore.instance
      .collection('couples')
      .doc(currentCoupleId)
      .collection('messages')
      .add({
        'text': message.text,
        'senderId': currentUid,
        'timestamp': FieldValue.serverTimestamp(),
        'type': message.type,
        'replyingToText': message.replyingToText,
        'imageUrl': message.imageUrl,
        'isLiked': message.isLiked,
      });

    NotificationService.dispatchPushNotification(
      coupleId: currentCoupleId,
      partnerUid: partnerUid,
      title: '💬 New message from ${(userName != null && userName!.isNotEmpty) ? userName! : "Your partner"}',
      body: message.text.isNotEmpty ? message.text : (message.imageUrl != null ? '📸 Sent a photo' : 'Sent a message'),
      type: 'chat',
      chatId: currentCoupleId,
    );
  }

  void toggleLike(String messageId) {
    if (currentCoupleId == null) return;
    
    var msg = messages.firstWhere((m) => m.id == messageId, orElse: () => messages.first);
    final newLikeState = !msg.isLiked;
    
    FirebaseFirestore.instance
      .collection('couples')
      .doc(currentCoupleId)
      .collection('messages')
      .doc(messageId)
      .update({'isLiked': newLikeState});
      
    if (newLikeState) {
      NotificationService.dispatchPushNotification(
        coupleId: currentCoupleId,
        partnerUid: partnerUid,
        title: '❤️ Message Loved',
        body: '${(userName != null && userName!.isNotEmpty) ? userName! : "Your partner"} loved your message!',
        type: 'chat',
        chatId: currentCoupleId,
      );
    }
  }

  Future<void> setTypingStatus(bool isTyping) async {
    if (currentCoupleId == null || currentUid == null) return;
    await FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).update({
      'typing_$currentUid': isTyping,
    });
  }

  /// Synchronously updates local status state and immediate OS Home Screen widget in 0ms (zero UI lag)
  void updateStatusOptimistic({required String emoji, required String text}) {
    userStatusEmoji = emoji.trim();
    userStatusText = text.trim();
    userStatusUpdatedAt = DateTime.now();
    notifyListeners();
    _syncDualStatusWidget();
  }

  /// Asynchronously persists status to SharedPreferences, Firestore (both couple doc & user doc),
  /// and dispatches FCM notification without blocking the UI thread.
  Future<void> persistStatusToFirestore({required String emoji, required String text}) async {
    try {
      final cleanEmoji = emoji.trim();
      final cleanText = text.trim();
      final prefs = await SharedPreferences.getInstance();
      if (currentUid != null) {
        await prefs.setString('user_status_emoji_$currentUid', cleanEmoji);
        await prefs.setString('user_status_text_$currentUid', cleanText);
      }

      final statusPayload = {
        'emoji': cleanEmoji,
        'text': cleanText,
        'updatedAt': FieldValue.serverTimestamp(),
      };

      // Write to couple's Firestore document
      if (currentCoupleId != null && currentUid != null) {
        await FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).set({
          'statuses': {
            currentUid!: statusPayload,
          },
          'status_$currentUid': statusPayload,
        }, SetOptions(merge: true));

        if (partnerUid != null && partnerUid!.isNotEmpty && partnerUid != currentUid) {
          await FirebaseFirestore.instance
              .collection('couples')
              .doc(currentCoupleId)
              .collection('users')
              .doc(partnerUid)
              .set({
            'incoming_widget_data': {
              'senderUid': currentUid,
              'partner_name': userName ?? 'Partner',
              'partner_status_emoji': cleanEmoji,
              'partner_status_text': cleanText,
              'updatedAt': FieldValue.serverTimestamp(),
            },
          }, SetOptions(merge: true));
        }
      }

      if (currentUid != null) {
        await FirebaseFirestore.instance.collection('users').doc(currentUid).set({
          'status': statusPayload,
        }, SetOptions(merge: true));
      }

      if (currentCoupleId != null) {
        NotificationService.dispatchPushNotification(
          coupleId: currentCoupleId!,
          partnerUid: partnerUid,
          title: '${userName ?? "Your partner"} updated their status',
          body: '$cleanEmoji $cleanText',
          type: 'status',
          extraData: {
            'status_emoji': cleanEmoji,
            'status_text': cleanText,
            'partner_name': userName ?? 'Partner',
            'partner_status_emoji': cleanEmoji,
            'partner_status_text': cleanText,
          },
        );
      }

      // Final re-sync to ensure any server timestamps or edge-state parity
      _syncDualStatusWidget();
    } catch (e) {
      debugPrint("Error persisting status to Firestore: $e");
      rethrow;
    }
  }

  Future<void> updateStatus({required String emoji, required String text}) async {
    final prevEmoji = userStatusEmoji;
    final prevText = userStatusText;
    final prevUpdatedAt = userStatusUpdatedAt;

    updateStatusOptimistic(emoji: emoji, text: text);

    try {
      await persistStatusToFirestore(emoji: emoji, text: text);
    } catch (e) {
      debugPrint("Error persisting status to Firestore, rolling back: $e");
      userStatusEmoji = prevEmoji;
      userStatusText = prevText;
      userStatusUpdatedAt = prevUpdatedAt;
      notifyListeners();
      _syncDualStatusWidget();
      rethrow;
    }
  }

  /// Synchronously clears local status state and immediate OS Home Screen widget in 0ms (zero UI lag)
  void clearStatusOptimistic() {
    userStatusEmoji = null;
    userStatusText = null;
    userStatusUpdatedAt = null;
    notifyListeners();
    _syncDualStatusWidget();
  }

  Future<void> clearStatus() async {
    final prevEmoji = userStatusEmoji;
    final prevText = userStatusText;
    final prevUpdatedAt = userStatusUpdatedAt;

    clearStatusOptimistic();

    try {
      await persistClearStatusToFirestore();
    } catch (e) {
      debugPrint("Error clearing status, rolling back: $e");
      userStatusEmoji = prevEmoji;
      userStatusText = prevText;
      userStatusUpdatedAt = prevUpdatedAt;
      notifyListeners();
      _syncDualStatusWidget();
      rethrow;
    }
  }

  /// Asynchronously removes status from SharedPreferences and Firestore without blocking UI thread.
  Future<void> persistClearStatusToFirestore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (currentUid != null) {
        await prefs.remove('user_status_emoji_$currentUid');
        await prefs.remove('user_status_text_$currentUid');
      }

      if (currentCoupleId != null && currentUid != null) {
        await FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).set({
          'statuses': {
            currentUid!: FieldValue.delete(),
          },
          'status_$currentUid': FieldValue.delete(),
        }, SetOptions(merge: true));
      }

      if (currentUid != null) {
        await FirebaseFirestore.instance.collection('users').doc(currentUid).update({
          'status': FieldValue.delete(),
        });
      }
    } catch (e) {
      debugPrint("Error persisting clear status to Firestore: $e");
      rethrow;
    }
  }

  Future<void> markMessagesAsRead() async {
    if (currentCoupleId == null || currentUid == null) return;
    
    final unreadMessages = messages.where((m) => !m.isUser && !m.isRead).toList();
    if (unreadMessages.isEmpty) return;

    final batch = FirebaseFirestore.instance.batch();
    for (var msg in unreadMessages) {
      final ref = FirebaseFirestore.instance
          .collection('couples')
          .doc(currentCoupleId)
          .collection('messages')
          .doc(msg.id);
      batch.update(ref, {'isRead': true});
    }
    await batch.commit();
  }

  Future<void> toggleReadReceipts(bool enabled) async {
    if (currentUid == null) return;
    readReceiptsEnabled = enabled;
    notifyListeners();
    await FirebaseFirestore.instance.collection('users').doc(currentUid).update({
      'readReceiptsEnabled': enabled,
    });
  }

  Future<void> updateLocation(double lat, double lng, String city) async {
    if (currentCoupleId == null || currentUid == null) return;
    
    await FirebaseFirestore.instance.collection('couples').doc(currentCoupleId).set({
      'locations': {
        currentUid!: {
          'lat': lat,
          'lng': lng,
          'city': city,
          'timestamp': FieldValue.serverTimestamp(),
        }
      }
    }, SetOptions(merge: true));
  }

  // Pending challenges for games
  List<Map<String, dynamic>> pendingChallenges = [];

  void _listenToChallenges(String coupleId) {
    _challengesSub?.cancel();
    _challengesSub = FirebaseFirestore.instance
      .collection('couples')
      .doc(coupleId)
      .collection('challenges')
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .listen((snapshot) {
        pendingChallenges = snapshot.docs.map((doc) {
          final data = doc.data();
          data['id'] = doc.id; // overwrite id to be doc id
          return data;
        }).toList();
        notifyListeners();
      });
  }

  Future<void> addPendingChallenge(Map<String, dynamic> challenge) async {
    if (currentCoupleId == null || currentUid == null) return;
    
    // Convert 'from': 'Partner' local logic to targetId/senderId
    final targetId = challenge['targetId'] ?? (currentUid == currentCoupleId!.split('_')[0] ? currentCoupleId!.split('_')[1] : currentCoupleId!.split('_')[0]);
    
    challenge['senderId'] = currentUid;
    challenge['targetId'] = targetId;
    challenge['status'] = 'pending';
    challenge['timestamp'] = FieldValue.serverTimestamp();

    await FirebaseFirestore.instance
      .collection('couples')
      .doc(currentCoupleId)
      .collection('challenges')
      .add(challenge);
  }

  Future<void> removePendingChallenge(String id) async {
    if (currentCoupleId == null) return;
    
    await FirebaseFirestore.instance
      .collection('couples')
      .doc(currentCoupleId)
      .collection('challenges')
      .doc(id)
      .update({'status': 'completed'});
  }

  // LOVE BOARD FEATURE
  Future<void> requestPushPermissions() async {
    FirebaseMessaging messaging = FirebaseMessaging.instance;
    await messaging.requestPermission();
    // Retrieve token if needed: String? token = await messaging.getToken();
  }

  Future<void> postToLoveBoard({
    required String text,
    required String purpose,
    required int colorIndex,
    required bool isGift,
  }) async {
    if (currentCoupleId == null || currentUid == null) return;
    
    final batch = FirebaseFirestore.instance.batch();
    
    // 1. Write to love_board
    final boardRef = FirebaseFirestore.instance
        .collection('couples')
        .doc(currentCoupleId)
        .collection('love_board')
        .doc();
        
    batch.set(boardRef, {
      'text': text,
      'purpose': purpose,
      'colorIndex': colorIndex,
      'isGift': isGift,
      'senderId': currentUid,
      'timestamp': FieldValue.serverTimestamp(),
    });
    
    // 2. Write automated message to chat
    final msgRef = FirebaseFirestore.instance
        .collection('couples')
        .doc(currentCoupleId)
        .collection('messages')
        .doc();
        
    batch.set(msgRef, {
      'senderId': 'system', // Distinguish as a system automated message
      'realSenderId': currentUid,
      'purpose': purpose, // Save the purpose for dynamic rendering
      'text': '', // Handled dynamically in UI
      'type': 'love_board_post',
      'timestamp': FieldValue.serverTimestamp(),
    });
    
    await batch.commit();
    
    // 3. Dispatch FCM Push Notification to partner
    NotificationService.dispatchPushNotification(
      coupleId: currentCoupleId,
      partnerUid: partnerUid,
      title: '💌 New Love Letter',
      body: '${(userName != null && userName!.isNotEmpty) ? userName! : "Your partner"} just posted a $purpose.',
      type: 'memo',
      chatId: currentCoupleId,
    );
  }

  // GAME INDEX TRACKING
  Future<int> fetchDailyGameIndex(String gameKey, int itemsPerDay) async {
    if (currentCoupleId == null) return 0;
    
    final docRef = FirebaseFirestore.instance.collection('couples').doc(currentCoupleId);
    
    final now = DateTime.now();
    final todayStr = "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
    
    int startIndex = 0;
    
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(docRef);
      if (!snapshot.exists) return;
      
      final data = snapshot.data()!;
      final currentIndex = data['${gameKey}_index'] as int? ?? 0;
      final lastDate = data['${gameKey}_lastDate'] as String?;
      
      if (lastDate != todayStr) {
        startIndex = (lastDate == null) ? 0 : (currentIndex + itemsPerDay);
        transaction.update(docRef, {
          '${gameKey}_lastDate': todayStr,
          '${gameKey}_index': startIndex,
        });
      } else {
        startIndex = currentIndex;
      }
    });
    
    return startIndex;
  }

  // FILE UPLOADS
  Future<String?> uploadImage(File image) async {
    if (currentCoupleId == null) return null;
    try {
      final fileName = DateTime.now().millisecondsSinceEpoch.toString() + '.jpg';
      final ref = FirebaseStorage.instance.ref().child('couples').child(currentCoupleId!).child('images').child(fileName);
      await ref.putFile(image);
      return await ref.getDownloadURL();
    } catch (e) {
      debugPrint("Error uploading image: $e");
      return null;
    }
  }

  Future<String?> uploadVoiceNote(File audio) async {
    if (currentCoupleId == null) return null;
    try {
      final fileName = DateTime.now().millisecondsSinceEpoch.toString() + '.m4a';
      final ref = FirebaseStorage.instance.ref().child('couples').child(currentCoupleId!).child('audio').child(fileName);
      await ref.putFile(audio);
      return await ref.getDownloadURL();
    } catch (e) {
      debugPrint("Error uploading audio: $e");
      return null;
    }
  }

  // PUSH NOTIFICATIONS & TOKENS
  Future<void> setupFCMToken() async {
    if (currentUid == null) return;
    try {
      final messaging = FirebaseMessaging.instance;
      NotificationSettings settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      
      if (settings.authorizationStatus == AuthorizationStatus.authorized || settings.authorizationStatus == AuthorizationStatus.provisional) {
        String? token = await messaging.getToken();
        if (token != null) {
          await FirebaseFirestore.instance.collection('users').doc(currentUid).set({'fcmToken': token}, SetOptions(merge: true));
        }
        
        messaging.onTokenRefresh.listen((newToken) {
          FirebaseFirestore.instance.collection('users').doc(currentUid).set({'fcmToken': newToken}, SetOptions(merge: true));
        });
      }
    } catch (e) {
      debugPrint("Error setting up FCM token: $e");
    }
  }
}






