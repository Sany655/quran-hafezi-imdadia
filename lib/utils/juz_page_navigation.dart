import '../models/juz.dart';

class JuzPageNavigation {
  static const int totalPages = 612;

  static int? parsePositiveInteger(String input) {
    const bengaliDigits = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];
    var normalized = input.trim();
    for (var i = 0; i < bengaliDigits.length; i++) {
      normalized = normalized.replaceAll(bengaliDigits[i], '$i');
    }

    if (normalized.isEmpty || !RegExp(r'^\d+$').hasMatch(normalized)) {
      return null;
    }
    final value = int.tryParse(normalized);
    return value != null && value > 0 ? value : null;
  }

  static int? pageCountForJuz(List<Juz> juzList, int juzId) {
    final current = _findJuz(juzList, juzId);
    if (current == null ||
        current.startPage < 1 ||
        current.startPage > totalPages) {
      return null;
    }

    final nextStartPage = _nextStartPage(juzList, current);
    if (nextStartPage == null ||
        nextStartPage <= current.startPage ||
        nextStartPage > totalPages + 1) {
      return null;
    }
    return nextStartPage - current.startPage;
  }

  static int? globalPageForJuzPage({
    required List<Juz> juzList,
    required int juzId,
    required int pageWithinJuz,
  }) {
    if (pageWithinJuz < 1) return null;
    final current = _findJuz(juzList, juzId);
    if (current == null ||
        current.startPage < 1 ||
        current.startPage > totalPages) {
      return null;
    }

    final nextStartPage = _nextStartPage(juzList, current);
    if (nextStartPage == null ||
        nextStartPage <= current.startPage ||
        nextStartPage > totalPages + 1) {
      return null;
    }
    final pageCount = nextStartPage - current.startPage;
    if (pageWithinJuz > pageCount) return null;

    final globalPage = current.startPage + pageWithinJuz - 1;
    return globalPage <= totalPages ? globalPage : null;
  }

  static int? juzForGlobalPage(List<Juz> juzList, int page) {
    if (page < 1 || page > totalPages) return null;

    if (juzList.isEmpty) {
      var currentJuz = 1;
      for (var i = 0; i < _standardJuzBoundaries.length; i++) {
        if (page < _standardJuzBoundaries[i]) break;
        currentJuz = i + 1;
      }
      return currentJuz;
    }

    final orderedJuz = [...juzList]..sort((a, b) => a.id.compareTo(b.id));
    var currentJuz = orderedJuz.first.id;
    for (final juz in orderedJuz) {
      if (page < juz.startPage) break;
      currentJuz = juz.id;
    }
    return currentJuz;
  }

  static const _standardJuzBoundaries = [
    2, 23, 43, 63, 83, 103, 123, 143, 163, 183,
    203, 223, 243, 263, 283, 303, 323, 343, 363, 383,
    403, 423, 443, 463, 483, 503, 523, 543, 563, 587,
  ];

  static Juz? _findJuz(List<Juz> juzList, int juzId) {
    for (final juz in juzList) {
      if (juz.id == juzId) return juz;
    }
    return null;
  }

  static int? _nextStartPage(List<Juz> juzList, Juz current) {
    if (current.id == 30) return totalPages + 1;
    return _findJuz(juzList, current.id + 1)?.startPage;
  }
}
