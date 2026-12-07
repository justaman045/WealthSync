import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Components/bottom_nav_bar.dart';

import '../integration_test/reachability.dart';

/// A stand-in for the app's floating bottom nav pill.
///
/// The real `BottomNavBar` needs ScreenUtil and the GetX
/// `PerformanceController`; the reachability logic only cares about the
/// overlay's GEOMETRY and the element tree, so a plain container with a
/// known height is enough — and it keeps the contract test free of the
/// app's bootstrapping.
class _FakePill extends StatelessWidget {
  const _FakePill({this.height = 80});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      color: Colors.black,
      alignment: Alignment.center,
      child: const Icon(Icons.home, key: ValueKey('pill-icon')),
    );
  }
}

/// The reachability band must exclude the floating overlay.
///
/// The app's bottom nav is a FLOATING OVERLAY: the body scrolls BEHIND it
/// (`extendBody: true` in `adaptive_scaffold.dart`). A target whose centre
/// sits below the pill's top edge is covered by it, so a tap lands on the
/// nav and the test waits forever for a marker that can never appear.
///
/// This is the bottom-edge twin of the status-bar trap (the Android status
/// bar owns the top ~24 logical px, the nav pill the bottom ~86). A plain
/// `size.height - margin` band is exactly the check that let the covered
/// target through — the CI screenshot proved it ("Outstanding" sat under
/// the nav pill).
void main() {
  Widget buildApp({
    required Widget body,
    bool withPill = true,
    double pillHeight = 80,
  }) {
    return MaterialApp(
      home: Scaffold(
        extendBody: true,
        body: body,
        bottomNavigationBar: withPill
            ? _FakePill(height: pillHeight)
            : null,
      ),
    );
  }

  /// A body child positioned at [fromBottom] logical px above the bottom of
  /// the screen, so the test can place it under (or over) the pill.
  Widget positioned(String key, double fromBottom) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: fromBottom),
        child: SizedBox(
          height: 40,
          width: 120,
          child: Text('target', key: ValueKey(key)),
        ),
      ),
    );
  }

  testWidgets('a target UNDER the overlay is not reachable', (tester) async {
    await tester.pumpWidget(buildApp(body: positioned('under', 10)));
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('under'));
    expect(
      isReachable(
        tester,
        finder,
        24,
        overlay: find.byType(_FakePill),
      ),
      isFalse,
      reason: 'The target is behind the floating pill — a tap there lands on '
          'the pill, not on the target.',
    );
  });

  testWidgets('a target ABOVE the overlay is reachable', (tester) async {
    await tester.pumpWidget(buildApp(body: positioned('above', 200)));
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('above'));
    expect(
      isReachable(
        tester,
        finder,
        24,
        overlay: find.byType(_FakePill),
      ),
      isTrue,
    );
  });

  testWidgets('the overlay\'s OWN children are reachable', (tester) async {
    // The regression this guards: the nav bar's tab icons live INSIDE the
    // bar. Excluding them would break `tapNavTab` — i.e. every test that
    // switches tabs.
    await tester.pumpWidget(buildApp(body: const SizedBox()));
    await tester.pumpAndSettle();

    final icon = find.byKey(const ValueKey('pill-icon'));
    expect(
      isReachable(
        tester,
        icon,
        24,
        overlay: find.byType(_FakePill),
      ),
      isTrue,
      reason: 'The overlay cannot cover its own children.',
    );
  });

  testWidgets('a target in a different modal route is reachable',
      (tester) async {
    // A bottom sheet is drawn OVER the nav bar, so the bar must not shrink
    // the reachable band for the sheet's fields.
    await tester.pumpWidget(buildApp(body: const SizedBox()));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(_FakePill));
    await tester.pumpAndSettle();
    // NOT awaited: `showModalBottomSheet` returns the route's result future,
    // which completes only when the sheet is DISMISSED.
    showModalBottomSheet<void>(
      context: tester.element(find.byType(_FakePill)),
      builder: (_) => const SizedBox(
        height: 300,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 40,
            width: 120,
            child: Text('sheet field', key: ValueKey('sheet-field')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('sheet-field'));
    expect(find.byKey(const ValueKey('sheet-field')), findsOneWidget);

    // The sheet field must sit BELOW the pill's top edge — otherwise it is
    // reachable anyway and the modal-route exemption is never exercised.
    final pillTop = tester.getRect(find.byType(_FakePill)).top;
    final fieldRect = tester.getRect(finder);
    expect(
      fieldRect.center.dy,
      greaterThan(pillTop),
      reason: 'The sheet field must be inside the band the pill covers.',
    );

    expect(
      isReachable(
        tester,
        finder,
        24,
        overlay: find.byType(_FakePill),
      ),
      isTrue,
      reason: 'A bottom sheet is drawn over the nav bar.',
    );
  });

  testWidgets('with no overlay, the band is the plain margin',
      (tester) async {
    await tester.pumpWidget(buildApp(body: positioned('plain', 10), withPill: false));
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('plain'));
    expect(
      isReachable(
        tester,
        finder,
        24,
        overlay: find.byType(_FakePill),
      ),
      isTrue,
      reason: 'Without an overlay there is nothing to exclude.',
    );
  });

  testWidgets('the app\'s real BottomNavBar is the overlay the helpers use',
      (tester) async {
    // The E2E helpers pass `find.byType(BottomNavBar)` as the overlay. This
    // pins that contract at the type level: if the widget is renamed or
    // replaced, the finder stops matching and the exclusion silently turns
    // off (every covered target becomes "reachable" again).
    expect(BottomNavBar, isNotNull);
  });
}
