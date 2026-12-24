import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quran_hafezi_imdadia/screens/quran_pages_screen.dart';

void main() {
  testWidgets('identifies this as the Mushaf-only edition', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: QuranPagesScreen()),
    );

    expect(find.text('পৃষ্ঠা ১ / ৬১২'), findsOneWidget);
    expect(find.text('শুধু মুশাফের পৃষ্ঠা • অনুবাদ ও তাফসীর নেই'), findsOneWidget);
    expect(find.byTooltip('পরের পৃষ্ঠা'), findsOneWidget);
  });

  testWidgets('accepts Bengali page digits and rejects out-of-range pages', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: QuranPagesScreen()),
    );

    await tester.tap(find.byKey(const Key('jumpPageButton')));
    await tester.pumpAndSettle();
    final pageInput = find.byKey(const Key('pageNumberInput'));
    await tester.enterText(pageInput, '০');
    await tester.tap(find.byKey(const Key('goToPageButton')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('পৃষ্ঠা ১ / ৬১২'), findsOneWidget);

    await tester.enterText(pageInput, '৬১২');
    await tester.tap(find.byKey(const Key('goToPageButton')));
    await tester.pumpAndSettle();
    expect(find.text('পৃষ্ঠা ৬১২ / ৬১২'), findsOneWidget);

    await tester.tap(find.byKey(const Key('jumpPageButton')));
    await tester.pumpAndSettle();
    await tester.enterText(pageInput, '৬১৩');
    await tester.tap(find.byKey(const Key('goToPageButton')));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('পৃষ্ঠা ৬১২ / ৬১২'), findsOneWidget);
  });
}
