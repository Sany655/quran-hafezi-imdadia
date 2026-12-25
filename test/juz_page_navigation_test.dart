import 'package:flutter_test/flutter_test.dart';
import 'package:quran_hafezi_imdadia/models/juz.dart';
import 'package:quran_hafezi_imdadia/utils/juz_page_navigation.dart';

void main() {
  final juz25And26 = [
    Juz(
      id: 25,
      nameAr: '',
      nameEn: '',
      nameBn: '',
      startPage: 483,
    ),
    Juz(
      id: 26,
      nameAr: '',
      nameEn: '',
      nameBn: '',
      startPage: 503,
    ),
  ];

  group('JuzPageNavigation', () {
    test('maps para 25 page 15 to Mushaf page 497', () {
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: juz25And26,
          juzId: 25,
          pageWithinJuz: 15,
        ),
        497,
      );
    });

    test('accepts the first and last page of a para', () {
      expect(JuzPageNavigation.pageCountForJuz(juz25And26, 25), 20);
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: juz25And26,
          juzId: 25,
          pageWithinJuz: 1,
        ),
        483,
      );
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: juz25And26,
          juzId: 25,
          pageWithinJuz: 20,
        ),
        502,
      );
    });

    test('finds the para containing a global page', () {
      expect(JuzPageNavigation.juzForGlobalPage(juz25And26, 497), 25);
      expect(JuzPageNavigation.juzForGlobalPage(juz25And26, 503), 26);
    });

    test('preserves known Juz lookup before metadata finishes loading', () {
      expect(JuzPageNavigation.juzForGlobalPage([], 497), 25);
      expect(JuzPageNavigation.juzForGlobalPage([], 612), 30);
      expect(JuzPageNavigation.juzForGlobalPage([], 0), isNull);
    });

    test('rejects invalid paras and pages outside a para', () {
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: juz25And26,
          juzId: 24,
          pageWithinJuz: 1,
        ),
        isNull,
      );
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: juz25And26,
          juzId: 25,
          pageWithinJuz: 0,
        ),
        isNull,
      );
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: juz25And26,
          juzId: 25,
          pageWithinJuz: 21,
        ),
        isNull,
      );
    });

    test('maps the final para boundary to page 612', () {
      final juz30 = Juz(
        id: 30,
        nameAr: '',
        nameEn: '',
        nameBn: '',
        startPage: 587,
      );
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: [juz30],
          juzId: 30,
          pageWithinJuz: 26,
        ),
        612,
      );
      expect(
        JuzPageNavigation.globalPageForJuzPage(
          juzList: [juz30],
          juzId: 30,
          pageWithinJuz: 27,
        ),
        isNull,
      );
    });

    test('parses Bengali and ASCII positive integers only', () {
      expect(JuzPageNavigation.parsePositiveInteger(' ১৫ '), 15);
      expect(JuzPageNavigation.parsePositiveInteger('15'), 15);
      expect(JuzPageNavigation.parsePositiveInteger('০'), isNull);
      expect(JuzPageNavigation.parsePositiveInteger('1.5'), isNull);
    });
  });
}
