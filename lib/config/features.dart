import 'package:flutter/foundation.dart';

/// Per-platform feature switches.
class Features {
  Features._();

  /// The AI photo editor (Love Shop / Love Memo) is Android only. It was
  /// removed from iOS after App Review (Guidelines 1.1 and 1.2), so on iOS the
  /// tab, its screen and every premium line that mentions it are hidden.
  static bool get aiPhotoEditor => defaultTargetPlatform != TargetPlatform.iOS;

  /// Masks explicit words in chats, letters, statuses, names, calendar events
  /// and custom decks. iOS only, for App Review Guideline 1.2.
  static bool get contentFilter => defaultTargetPlatform == TargetPlatform.iOS;
}
