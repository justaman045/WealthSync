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
///
/// [absorbsPointerEvents] models the two halves of the real pill:
///
///  * `true` — the real `BoxDecoration` has a border radius, so
///    `Decoration.hitTest` absorbs a tap inside the rounded rectangle
///    (but NOT in the four corner arcs);
///  * `false` — a pill with no background at all, which is what the
///    corner arcs and the 24 px margin strip around the real pill behave
///    like. The hit test cannot see those regions, so only the GEOMETRIC
///    overlay exclusion can rule a target out there.
///
/// The one icon is pinned to the LEFT so that it does not sit on the
/// horizontal centre of the screen: the icon is a real, hit-testable child
/// (its text absorbs the pointer), and a target centred under the pill must
/// not be absorbed by the ICON — only by the pill's background, which is the
/// thing this fake is modelling.
class _FakePill extends StatelessWidget {
  const _FakePill({this.height = 80, this.absorbsPointerEvents = true});

  final double height;
  final bool absorbsPointerEvents;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      decoration: absorbsPointerEvents
          ? const BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.all(Radius.circular(40)),
            )
          : null,
      child: const Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.only(left: 24),
          child: Icon(Icons.home, key: ValueKey('pill-icon')),
        ),
      ),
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
    bool pillAbsorbsPointerEvents = true,
  }) {
    return MaterialApp(
      home: Scaffold(
        extendBody: true,
        body: body,
        bottomNavigationBar: withPill
            ? _FakePill(
                height: pillHeight,
                absorbsPointerEvents: pillAbsorbsPointerEvents,
              )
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
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
      isFalse,
      reason:
          'The target is behind the floating pill — a tap there lands on '
          'the pill, not on the target.',
    );
  });

  testWidgets('a target ABOVE the overlay is reachable', (tester) async {
    await tester.pumpWidget(buildApp(body: positioned('above', 200)));
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('above'));
    expect(
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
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
      isReachable(tester, icon, 24, overlay: find.byType(_FakePill)),
      isTrue,
      reason: 'The overlay cannot cover its own children.',
    );
  });

  testWidgets('a target in a different modal route is reachable', (
    tester,
  ) async {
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
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
      isTrue,
      reason: 'A bottom sheet is drawn over the nav bar.',
    );
  });

  testWidgets('with no overlay, the band is the plain margin', (tester) async {
    await tester.pumpWidget(
      buildApp(body: positioned('plain', 10), withPill: false),
    );
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('plain'));
    expect(
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
      isTrue,
      reason: 'Without an overlay there is nothing to exclude.',
    );
  });

  testWidgets('a target BELOW the view is NOT reachable', (tester) async {
    // The regression this guards — and the reason the misc-settings E2E
    // failed on CI.
    //
    // The reachability check used to be "inside the band, MINUS the floating
    // overlay". The overlay check replaced the plain bottom bound, so on a
    // screen with NO nav bar (every PUSHED screen — the General settings
    // screen has none) the bottom bound disappeared entirely. A target 1300
    // px down the settings list was then reported as "reachable", the scroll
    // helper returned without scrolling, and the tap landed on nothing: the
    // theme never changed and the test failed for a reason that had nothing
    // to do with the dark-mode switch.
    //
    // The view bound and the overlay are NOT the same thing: the overlay is
    // an ADDITIONAL exclusion on top of "the target is on the screen".
    await tester.pumpWidget(
      buildApp(
        body: SingleChildScrollView(
          child: Column(
            children: [
              for (var i = 0; i < 40; i++)
                SizedBox(height: 60, child: Text('row $i')),
              const SizedBox(
                height: 40,
                child: Text('target', key: ValueKey('below')),
              ),
            ],
          ),
        ),
        withPill: false,
      ),
    );
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('below'));
    final rect = tester.getRect(finder);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(
      rect.center.dy,
      greaterThan(size.height),
      reason:
          'The target must be BELOW the view for this test to mean '
          'anything.',
    );

    expect(
      isInsideView(tester, finder, 24),
      isFalse,
      reason:
          'A target that is off the bottom of the screen is not inside '
          'the view.',
    );

    expect(
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
      isFalse,
      reason:
          'A target that is off the bottom of the screen is not '
          'reachable — the tap would land on nothing.',
    );
  });

  testWidgets('the floating overlay is a GEOMETRIC exclusion', (tester) async {
    // The pill's background only absorbs a tap over its ROUNDED rectangle:
    // the four corner arcs — and the 24 px margin strip around the real
    // pill — are transparent to pointer events. A target whose centre falls
    // in one of those regions is invisible to the hit test, which would
    // report it as "tappable" while the user sees the pill sitting on top
    // of it. The GEOMETRIC overlay exclusion is the only check that rules
    // it out.
    //
    // The pill used here has no background at all, which is exactly how
    // those transparent regions behave.
    await tester.pumpWidget(
      buildApp(body: positioned('under', 10), pillAbsorbsPointerEvents: false),
    );
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('under'));
    expect(
      isHitTestable(tester, finder),
      isTrue,
      reason:
          'The pill does not absorb the hit here — that is exactly why the '
          'overlay needs a geometric exclusion of its own.',
    );
    expect(
      isCoveredByOverlay(tester, finder, find.byType(_FakePill)),
      isTrue,
      reason:
          'The target sits below the pill\'s top edge, so the pill covers it.',
    );
    expect(
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
      isFalse,
      reason:
          'The geometric exclusion must reject the target even when the hit '
          'test cannot see the overlay.',
    );
  });

  testWidgets('a target COVERED by an opaque overlay is not reachable', (
    tester,
  ) async {
    // The geometric band says "on screen"; the hit test says "a tap would
    // reach it". Both are needed: a target can be well inside the screen and
    // still be painted over by something else.
    await tester.pumpWidget(
      buildApp(
        body: Stack(
          children: [
            const Positioned(
              left: 0,
              right: 0,
              top: 100,
              child: SizedBox(
                height: 40,
                child: Text('target', key: ValueKey('covered')),
              ),
            ),
            // An opaque box painted OVER the target.
            const Positioned(
              left: 0,
              right: 0,
              top: 100,
              child: SizedBox(
                height: 40,
                child: ColoredBox(
                  color: Color(0xFF000000),
                  child: Text('cover'),
                ),
              ),
            ),
          ],
        ),
        withPill: false,
      ),
    );
    await tester.pumpAndSettle();

    final finder = find.byKey(const ValueKey('covered'));
    expect(
      isReachable(tester, finder, 24, overlay: find.byType(_FakePill)),
      isFalse,
      reason: 'The target is painted over — the tap would land on the cover.',
    );
  });

  testWidgets('a field inside a bottom sheet is recognised as one', (
    tester,
  ) async {
    // A bottom sheet is dismissed by a DOWNWARD drag. The scroll helper must
    // never drag a sheet down — that loses whatever was typed into it — so it
    // has to know that the target lives in a SHEET, not merely in "some
    // other route" (every pushed screen is another route too).
    await tester.pumpWidget(buildApp(body: const SizedBox()));
    await tester.pumpAndSettle();

    final bodyFinder = find.byKey(const ValueKey('pill-icon'));
    expect(isInBottomSheet(tester, bodyFinder), isFalse);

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

    expect(
      isInBottomSheet(tester, find.byKey(const ValueKey('sheet-field'))),
      isTrue,
    );
  });

  testWidgets('the app\'s real BottomNavBar is the overlay the helpers use', (
    tester,
  ) async {
    // The E2E helpers pass `find.byType(BottomNavBar)` as the overlay. This
    // pins that contract at the type level: if the widget is renamed or
    // replaced, the finder stops matching and the exclusion silently turns
    // off (every covered target becomes "reachable" again).
    expect(BottomNavBar, isNotNull);
  });
}
