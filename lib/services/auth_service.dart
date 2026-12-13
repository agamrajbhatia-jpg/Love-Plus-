import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// User-friendly authentication exception mapped from [FirebaseAuthException] or provider errors.
class AuthServiceException implements Exception {
  final String message;
  final String? code;

  const AuthServiceException(this.message, {this.code});

  @override
  String toString() => message;
}

/// Result returned when Sign in with Apple completes successfully.
class AppleSignInResult {
  final UserCredential userCredential;
  final String? displayName;

  const AppleSignInResult({
    required this.userCredential,
    this.displayName,
  });
}

/// Centralized Firebase Authentication & Account Lifecycle Service
/// supporting Email/Password, Google Sign-In, Sign in with Apple, and Account Deletion.
class AuthService {
  AuthService._();

  static const String _webGoogleClientId =
      '446572633895-hebvlgt9sbd1hn6lfr7ovfndd2l1fr6g.apps.googleusercontent.com';
  static const String _iosGoogleClientId =
      '446572633895-tbmqo8vpaeqom3plf3ljvd3b1jdn9pfi.apps.googleusercontent.com';

  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9.!#$%&’*+/=?^_`{|}~-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$',
  );

  /// Returns true when [email] matches a valid standard email format.
  static bool isValidEmail(String email) {
    final trimmed = email.trim();
    return trimmed.isNotEmpty && _emailRegex.hasMatch(trimmed);
  }

  /// Generates a cryptographically secure random nonce for Sign in with Apple.
  static String _generateNonce([int length = 32]) {
    const charset =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(length, (_) => charset[random.nextInt(charset.length)])
        .join();
  }

  /// Computes the hex-encoded SHA-256 hash of [input].
  static String _sha256ofString(String input) {
    final bytes = utf8.encode(input);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  static GoogleSignIn _createGoogleSignIn() {
    return GoogleSignIn(
      clientId: (!kIsWeb && Platform.isIOS) ? _iosGoogleClientId : null,
      serverClientId: _webGoogleClientId,
    );
  }

  /// Signs in an existing user with Email & Password.
  static Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) {
    return FirebaseAuth.instance.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  /// Registers a new user with Email & Password.
  static Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) {
    return FirebaseAuth.instance.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  /// Signs in with Google across Web, iOS, and Android.
  /// Returns `null` if the user cancels the sign-in flow.
  static Future<UserCredential?> signInWithGoogle() async {
    if (kIsWeb) {
      final provider = GoogleAuthProvider();
      return FirebaseAuth.instance.signInWithPopup(provider);
    }

    try {
      final googleSignIn = _createGoogleSignIn();
      final GoogleSignInAccount? googleUser = await googleSignIn.signIn();
      if (googleUser == null) return null;

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;
      if (googleAuth.idToken == null && googleAuth.accessToken == null) {
        throw const AuthServiceException(
          'Missing Google Auth Token from Google Services.',
          code: 'missing-token',
        );
      }

      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      return await FirebaseAuth.instance.signInWithCredential(credential);
    } on PlatformException catch (e) {
      if (e.code == 'sign_in_canceled') return null;
      if (e.code == 'network_error') {
        throw const AuthServiceException(
          'Network connection error. Please check your internet connection.',
          code: 'network_error',
        );
      }
      if (e.code == 'sign_in_failed' &&
          e.message != null &&
          (e.message!.contains('10') ||
              e.message!.contains('developer error'))) {
        throw const AuthServiceException(
          'Google Sign-In configuration error. Please check Play Services / OAuth client setup.',
          code: 'sign_in_failed',
        );
      }
      throw AuthServiceException(
        e.message?.isNotEmpty == true
            ? e.message!
            : 'Google Sign-In failed. Please try again.',
        code: e.code,
      );
    }
  }

  /// Signs in with Apple using a SHA-256 nonce and Firebase [OAuthProvider].
  /// Returns `null` if the user cancels the Apple authorization sheet.
  static Future<AppleSignInResult?> signInWithApple() async {
    try {
      final rawNonce = _generateNonce();
      final hashedNonce = _sha256ofString(rawNonce);

      final appleCredential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: hashedNonce,
      );

      final identityToken = appleCredential.identityToken;
      if (identityToken == null || identityToken.isEmpty) {
        throw const AuthServiceException(
          'Unable to verify Apple identity token. Please try again.',
          code: 'missing-apple-id-token',
        );
      }

      final oauthCredential = OAuthProvider('apple.com').credential(
        idToken: identityToken,
        rawNonce: rawNonce,
        accessToken: appleCredential.authorizationCode,
      );

      final userCredential =
          await FirebaseAuth.instance.signInWithCredential(oauthCredential);

      final fullName = [
        appleCredential.givenName?.trim(),
        appleCredential.familyName?.trim(),
      ].whereType<String>().where((s) => s.isNotEmpty).join(' ');

      if (fullName.isNotEmpty && userCredential.user != null) {
        try {
          await userCredential.user!.updateDisplayName(fullName);
        } catch (e) {
          debugPrint('Apple displayName update skipped: $e');
        }
      }

      return AppleSignInResult(
        userCredential: userCredential,
        displayName: fullName.isNotEmpty ? fullName : null,
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        return null;
      }
      throw AuthServiceException(
        e.message.isNotEmpty
            ? e.message
            : 'Sign in with Apple failed. Please try again.',
        code: e.code.name,
      );
    }
  }

  /// Sends a Firebase password reset email to [email] and maps common
  /// [FirebaseAuthException] codes into clear, user-friendly messages.
  static Future<void> sendPasswordResetEmail(String email) async {
    final trimmedEmail = email.trim();
    if (trimmedEmail.isEmpty) {
      throw const AuthServiceException(
        'Please enter your email address.',
        code: 'missing-email',
      );
    }
    if (!isValidEmail(trimmedEmail)) {
      throw const AuthServiceException(
        'Please enter a valid email address.',
        code: 'invalid-email',
      );
    }

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: trimmedEmail);
    } on FirebaseAuthException catch (e) {
      throw AuthServiceException(
        _mapPasswordResetError(e),
        code: e.code,
      );
    } catch (_) {
      throw const AuthServiceException(
        'Something went wrong while sending the reset link. Please try again.',
      );
    }
  }

  /// Signs out the currently authenticated Firebase user and clears Google session if active.
  static Future<void> signOut() async {
    if (!kIsWeb) {
      try {
        await _createGoogleSignIn().signOut();
      } catch (_) {}
    }
    await FirebaseAuth.instance.signOut();
  }

  /// Permanently deletes the current user's account:
  /// 1. Re-authenticates if required and revokes the Apple token via
  ///    [FirebaseAuth.instance.revokeTokenWithAuthorizationCode] when signed in with Apple.
  /// 2. Cleans up Firestore partner link & couple fields and deletes `users/{uid}`.
  /// 3. Deletes any stored profile photo in Firebase Storage.
  /// 4. Deletes the Firebase Auth user and clears local SharedPreferences.
  static Future<void> deleteAccount({String? passwordForReauth}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const AuthServiceException(
        'No signed-in account found.',
        code: 'no-current-user',
      );
    }

    final uid = user.uid;
    final bool isAppleUser =
        user.providerData.any((info) => info.providerId == 'apple.com');
    final bool isGoogleUser =
        user.providerData.any((info) => info.providerId == 'google.com');
    final bool isPasswordUser =
        user.providerData.any((info) => info.providerId == 'password');

    // Step 1: Re-authenticate & obtain fresh Apple authorizationCode before touching data.
    String? appleAuthorizationCode;
    if (isAppleUser) {
      try {
        final rawNonce = _generateNonce();
        final hashedNonce = _sha256ofString(rawNonce);
        final appleCred = await SignInWithApple.getAppleIDCredential(
          scopes: [
            AppleIDAuthorizationScopes.email,
            AppleIDAuthorizationScopes.fullName,
          ],
          nonce: hashedNonce,
        );
        final idToken = appleCred.identityToken;
        if (idToken == null || idToken.isEmpty) {
          throw const AuthServiceException(
            'Apple verification failed. Account was not deleted.',
            code: 'apple-reauth-failed',
          );
        }
        final oauthCred = OAuthProvider('apple.com').credential(
          idToken: idToken,
          rawNonce: rawNonce,
          accessToken: appleCred.authorizationCode,
        );
        await user.reauthenticateWithCredential(oauthCred);
        appleAuthorizationCode = appleCred.authorizationCode;
      } on SignInWithAppleAuthorizationException catch (e) {
        if (e.code == AuthorizationErrorCode.canceled) {
          throw const AuthServiceException(
            'Apple verification was cancelled. Account was not deleted.',
            code: 'canceled',
          );
        }
        throw AuthServiceException(
          e.message.isNotEmpty
              ? e.message
              : 'Apple verification failed. Please try again.',
          code: e.code.name,
        );
      }
    } else if (isGoogleUser && !kIsWeb) {
      final googleSignIn = _createGoogleSignIn();
      final googleUser =
          await googleSignIn.signInSilently() ?? await googleSignIn.signIn();
      if (googleUser == null) {
        throw const AuthServiceException(
          'Google verification was cancelled. Account was not deleted.',
          code: 'canceled',
        );
      }
      final googleAuth = await googleUser.authentication;
      await user.reauthenticateWithCredential(
        GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        ),
      );
    } else if (isPasswordUser &&
        passwordForReauth != null &&
        passwordForReauth.isNotEmpty &&
        user.email != null) {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(
          email: user.email!,
          password: passwordForReauth,
        ),
      );
    }

    // Step 2: Revoke Apple Sign-In token when deleting an Apple account.
    if (isAppleUser &&
        appleAuthorizationCode != null &&
        appleAuthorizationCode.isNotEmpty) {
      await FirebaseAuth.instance
          .revokeTokenWithAuthorizationCode(appleAuthorizationCode);
    }

    // Step 3: Remove user's Firestore data while user is still authenticated.
    final userDocRef = FirebaseFirestore.instance.collection('users').doc(uid);
    final userSnap = await userDocRef.get();
    if (userSnap.exists) {
      final userData = userSnap.data() ?? {};
      final coupleId = userData['coupleId']?.toString();
      final partnerUid = userData['partnerUid']?.toString();

      if (partnerUid != null && partnerUid.isNotEmpty) {
        try {
          await FirebaseFirestore.instance
              .collection('users')
              .doc(partnerUid)
              .update({
            'isPaired': false,
            'coupleId': FieldValue.delete(),
            'partnerUid': FieldValue.delete(),
          });
        } catch (e) {
          debugPrint('Partner unpair cleanup warning during deleteAccount: $e');
        }
      }

      if (coupleId != null && coupleId.isNotEmpty) {
        try {
          await FirebaseFirestore.instance
              .collection('couples')
              .doc(coupleId)
              .set({
            'statuses': {uid: FieldValue.delete()},
            'status_$uid': FieldValue.delete(),
            'locations': {uid: FieldValue.delete()},
            'battery': {uid: FieldValue.delete()},
            'activeScribbles': {uid: FieldValue.delete()},
          }, SetOptions(merge: true));
        } catch (e) {
          debugPrint('Couple doc cleanup warning during deleteAccount: $e');
        }
      }

      await userDocRef.delete();
    }

    // Step 4: Remove profile picture from Firebase Storage if one exists.
    try {
      await FirebaseStorage.instance
          .ref()
          .child('profile_pictures/$uid')
          .delete();
    } catch (_) {}

    // Step 5: Delete the Firebase Auth user.
    try {
      await user.delete();
    } on FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') {
        throw const AuthServiceException(
          'Please re-enter your password to confirm account deletion.',
          code: 'requires-recent-login',
        );
      }
      throw AuthServiceException(
        e.message ?? 'Could not delete account. Please try again.',
        code: e.code,
      );
    }

    // Step 6: Clear local state & cached third-party sessions.
    if (isGoogleUser && !kIsWeb) {
      try {
        await _createGoogleSignIn().disconnect();
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}
  }

  static String _mapPasswordResetError(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'That email address does not look valid. Please check and try again.';
      case 'user-not-found':
        return 'No Love Plus account was found with that email address.';
      case 'too-many-requests':
        return 'Too many reset attempts. Please wait a few minutes before trying again.';
      case 'network-request-failed':
        return 'No internet connection. Please check your network and try again.';
      case 'missing-email':
        return 'Please enter your email address.';
      default:
        return e.message ?? 'Could not send reset email. Please try again.';
    }
  }
}
