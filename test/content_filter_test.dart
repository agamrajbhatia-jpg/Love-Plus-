import 'package:couple_app/data/library_vault.dart';
import 'package:couple_app/utils/content_filter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('masks explicit words on iOS and leaves ordinary words alone', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(ContentFilter.clean('send NUDES now'), 'send ***** now');
    expect(ContentFilter.clean('cocktails in Essex, love you ❤️'),
        'cocktails in Essex, love you ❤️');
  });

  test('does nothing on Android', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(ContentFilter.clean('sexy'), 'sexy');
  });

  test('every Would You Rather card splits into two options', () {
    final cards = LibraryVault.games.values
        .expand((v) => v as Iterable)
        .whereType<String>()
        .where((q) => q.startsWith('Would you rather'));
    expect(cards, isNotEmpty);
    for (final q in cards) {
      expect(q.split(' or ').length, greaterThanOrEqualTo(2), reason: q);
    }
  });
}
