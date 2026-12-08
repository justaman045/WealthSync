import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Utils/responsive.dart';

/// A bottom sheet whose content is taller than the space left above the
/// keyboard must still let the user reach its Save button.
///
/// The trap this pins — the "swallowed Save tap" that made the wealth-asset
/// E2E flaky and, in production, made an entry VANISH:
///
///  * a bottom sheet is sized by its CONTENT. When the content is taller
///    than the space above the keyboard, the sheet overflows the screen and
///    its Save button is laid out OUTSIDE the sheet's box;
///  * a button outside the sheet's box is NOT hit-testable — the sheet's
///    route clips it — so the tap lands on the modal BARRIER;
///  * the barrier DISMISSES the sheet. The entry is never written and the
///    user is left with a closed sheet and no message at all.
///
/// The fix is `Responsive.scrollableSheetBody`: the sheet's body is
/// constrained to the available space AND its content scrolls, so the Save
/// button is always inside the sheet and can always be reached.
void main() {
  const dpr = 2.625;
  // The reference E2E viewport: 1080x2400 @ 420dpi is 411x914 logical; the
  // status bar takes the top ~24, so the Flutter view is 411x890.
  const viewSize = Size(1080, 2337);
  const keyboardLogical = 400.0;

  late bool saved;

  Widget sheetContent(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Title'),
        const SizedBox(height: 16),
        // Five fields of the app's real height (~60 logical px each).
        for (var i = 0; i < 5; i++) ...[
          const SizedBox(
            height: 60,
            child: TextField(decoration: InputDecoration(labelText: 'Field')),
          ),
          const SizedBox(height: 12),
        ],
        const Text('Required field missing: Current market value'),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: () => saved = true,
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }

  Future<void> openSheet(
    WidgetTester tester, {
    required bool constrained,
  }) async {
    saved = false;
    tester.view.physicalSize = viewSize;
    tester.view.devicePixelRatio = dpr;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboardLogical * dpr);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: ctx,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (sheetCtx) => Padding(
                    padding: EdgeInsets.only(
                      bottom:
                          MediaQuery.of(sheetCtx).viewInsets.bottom,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      child: constrained
                          ? Responsive.scrollableSheetBody(
                              sheetCtx,
                              sheetContent(sheetCtx),
                            )
                          : sheetContent(sheetCtx),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'an unconstrained sheet loses the Save tap to the modal barrier',
    (tester) async {
      await openSheet(tester, constrained: false);

      expect(
        find.text('Save'),
        findsOneWidget,
        reason: 'the button is in the tree, it is just painted outside the '
            'sheet\'s box',
      );
      // The overflow is reported as a Flutter error; consume it instead of
      // letting it fail the test — the OVERFLOW is the point here.
      expect(
        tester.takeException(),
        isA<FlutterError>(),
        reason: 'the sheet overflows its box — that is what pushes the Save '
            'button out of the sheet',
      );

      await tester.tap(find.text('Save'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(
        saved,
        isFalse,
        reason: 'the tap landed on the modal BARRIER (on a device) instead of '
            'on the button — the barrier dismisses the sheet and the entry '
            'is lost',
      );
      expect(
        find.text('Save'),
        findsOneWidget,
        reason: 'the sheet is still open: the button never ran, so the '
            'entry was never written. On a device the barrier tap dismisses '
            'the sheet instead — either way the entry is lost.',
      );
    },
  );

  testWidgets(
    'a constrained, scrollable sheet keeps the Save button reachable',
    (tester) async {
      await openSheet(tester, constrained: true);

      expect(
        tester.takeException(),
        isNull,
        reason: 'the constrained body must not overflow — the content '
            'scrolls instead',
      );

      // The button can be brought into view, and the tap then reaches it.
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(
        saved,
        isTrue,
        reason: 'the Save button must stay reachable — a swallowed tap '
            'dismisses the sheet and loses the entry',
      );
    },
  );

  group('every wealth-asset sheet uses the constrained, scrollable body', () {
    const assetSheets = <String>[
      'lib/Screens/asset_detail_screen.dart',
      'lib/Screens/credit_card_detail_screen.dart',
      'lib/Screens/real_estate_detail_screen.dart',
      'lib/Screens/vehicle_detail_screen.dart',
      'lib/Screens/insurance_policy_screen.dart',
    ];

    for (final path in assetSheets) {
      test(path, () {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: '$path is missing');
        final source = file.readAsStringSync();
        expect(
          source,
          contains('Responsive.scrollableSheetBody('),
          reason: '$path must wrap its sheet body in '
              '`Responsive.scrollableSheetBody`: a sheet whose content is '
              'taller than the space above the keyboard lays its Save button '
              'outside the sheet, and the tap is swallowed by the barrier.',
        );
      });
    }
  });
}
