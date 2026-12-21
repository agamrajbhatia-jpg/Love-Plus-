import '../config/features.dart';

/// Masks explicit words in text people write before it is saved or sent.
/// App Review Guideline 1.2 asks for a filter on user content, so this runs
/// where [Features.contentFilter] is on.
class ContentFilter {
  ContentFilter._();

  // Whole words only, so ordinary words that contain one (Essex, cocktail,
  // Scunthorpe) are left alone.
  static final RegExp _blocked = RegExp(
    r'\b('
    r'sex|sexy|sexual|sexting|sexts?|nudes?|porn\w*|nsfw|onlyfans|'
    r'boobs?|boobies|tits?|titties|dicks?|cocks?|penis|pussy|pussies|vagina|'
    r'horny|orgasms?|blow ?jobs?|hand ?jobs?|masturbat\w*|dildos?|vibrators?|'
    r'cum|cumming|boners?|threesomes?|slut\w*|whores?|'
    r'(?:mother)?fuck\w*|cunts?|rape[ds]?|rapists?|'
    r'nigg(?:er|a)s?|fagg?(?:ot)?s?'
    r')\b',
    caseSensitive: false,
  );

  static String clean(String text) {
    if (!Features.contentFilter) return text;
    return text.replaceAllMapped(_blocked, (m) => '*' * m[0]!.length);
  }
}
