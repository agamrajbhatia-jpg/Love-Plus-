import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ad_service.dart';

/// Global in-app purchase service that listens to transactions for the entire app lifecycle,
/// ensures all uncompleted / stuck purchases are completed, and syncs premium status.
class IapService {
  static StreamSubscription<List<PurchaseDetails>>? _subscription;
  static final StreamController<List<PurchaseDetails>> _purchaseStreamController =
      StreamController<List<PurchaseDetails>>.broadcast();

  /// UI components (such as paywall screens) can subscribe to this broadcast stream.
  static Stream<List<PurchaseDetails>> get purchaseStream =>
      _purchaseStreamController.stream;

  static bool _isInitialized = false;

  /// Global initialization called once at app startup in main.dart
  static Future<void> initialize() async {
    if (_isInitialized) return;
    _isInitialized = true;

    try {
      final purchaseUpdates = InAppPurchase.instance.purchaseStream;
      _subscription = purchaseUpdates.listen(
        _handlePurchaseUpdates,
        onDone: () => _subscription?.cancel(),
        onError: (error) {
          debugPrint("Global IapService purchaseStream error: $error");
        },
      );

      // Flush uncompleted transactions on startup so past stuck purchases never block checkout.
      // Not on iOS: StoreKit re-delivers unfinished transactions to the listener
      // above by itself, and restoring at launch can pop an Apple ID sign-in
      // prompt the user never asked for (App Review flags that).
      final isAvailable = !kIsWeb && defaultTargetPlatform != TargetPlatform.iOS &&
          await InAppPurchase.instance.isAvailable();
      if (isAvailable) {
        debugPrint("Global IapService: Checking and flushing uncompleted purchases...");
        await InAppPurchase.instance.restorePurchases();
      }
    } catch (e) {
      debugPrint("Global IapService initialization error: $e");
    }
  }

  static Future<void> _handlePurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      debugPrint(
        "Global IapService: purchase update id=${purchase.productID}, "
        "status=${purchase.status}, pendingComplete=${purchase.pendingCompletePurchase}",
      );

      // Deliver product if purchased or restored
      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        await _unlockPremiumForUser();
      }

      // Complete purchase whenever pendingCompletePurchase is true—including on
      // PurchaseStatus.error and PurchaseStatus.canceled—so a stuck pending
      // transaction never blocks future checkout sheets.
      if (purchase.pendingCompletePurchase) {
        try {
          await InAppPurchase.instance.completePurchase(purchase);
          debugPrint("Global IapService: Successfully completed purchase ${purchase.productID}");
        } catch (e) {
          debugPrint("Global IapService: Error calling completePurchase: $e");
        }
      }
    }

    // Forward events to active UI listeners (e.g. LovePlusPremiumScreen)
    if (!_purchaseStreamController.isClosed) {
      _purchaseStreamController.add(purchases);
    }
  }

  static Future<void> _unlockPremiumForUser() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'isPremium': true,
          'hasPurchasedIap': true,
        }, SetOptions(merge: true));
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_premium_user', true);
      AdService.isUserPremium = true;
      debugPrint("Global IapService: Premium unlocked in Firestore & local storage ✨");
    } catch (e) {
      debugPrint("Global IapService: Failed to unlock premium: $e");
    }
  }

  static void dispose() {
    _subscription?.cancel();
    _purchaseStreamController.close();
  }
}
