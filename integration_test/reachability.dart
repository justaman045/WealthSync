import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Whether [element] is [ancestor] or one of its descendants.
///
/// The overlay's own children are ON the overlay, not under it: the nav bar
/// cannot cover its own tab icons.
bool isWithinElement(Element element, Element ancestor) {
  if (identical(element, ancestor)) return true;
  var found = false;
  element.visitAncestorElements((candidate) {
    if (identical(candidate, ancestor)) {
      found = true;
      return false; // stop the walk
    }
    return true;
  });
  return found;
}

/// The top edge of the floating [overlay] that covers [target], or null when
/// the overlay does not cover it.
///
/// A floating overlay (the app's bottom nav pill) is drawn OVER the body: the
/// body scrolls BEHIND it (`extendBody: true` in `adaptive_scaffold.dart`),
/// so a target whose centre sits below the overlay's top edge is covered by
/// it. A tap there lands on the overlay, not on the target — and the test
/// then waits for a marker that can never appear.
///
/// This is the bottom-edge twin of the status-bar trap: the Android status
/// bar owns the top ~24 logical pixels, and the nav pill owns the bottom
/// ~86. A generic 24 px margin is nowhere near enough, and the failure is
/// silent: the target is "on screen" by every geometric check, it is just
/// not reachable.
///
/// The overlay is measured from the live widget rather than hard-coded,
/// because its height depends on the ScreenUtil scale. Two cases make the
/// overlay NOT cover the target:
///
///  * the target is INSIDE the overlay (a nav tab icon). The overlay cannot
///    cover its own children — and `tapNavTab` taps exactly such an icon, so
///    excluding it would break every test that switches tabs;
///  * the target is in a different `ModalRoute` (a bottom sheet is drawn
///    OVER the nav bar), so the bar must not shrink the band for the sheet's
///    fields.
double? overlayCoverTop(
  WidgetTester tester,
  Finder target,
  Finder overlay,
) {
  try {
    if (overlay.evaluate().isEmpty) return null;
    final overlayFinder = overlay.first;
    final overlayRect = tester.getRect(overlayFinder);
    if (overlayRect.height <= 0 || overlayRect.top <= 0) return null;

    final targetEl = target.evaluate().first;
    final overlayEl = overlayFinder.evaluate().first;

    // The overlay's own children (the tab icons) are ON it, not under it.
    if (isWithinElement(targetEl, overlayEl)) return null;

    // A target in a different modal route (a bottom sheet) is drawn over
    // the overlay.
    if (ModalRoute.of(targetEl) != ModalRoute.of(overlayEl)) return null;

    return overlayRect.top;
  } catch (_) {
    // The overlay is not laid out (or not reachable) — no overlay to
    // account for.
    return null;
  }
}

/// Whether [finder]'s first match is in a band a tap can actually reach.
///
/// Excludes the floating overlay ([overlay], the app's bottom nav bar) and a
/// small margin on the other edges.
bool isReachable(
  WidgetTester tester,
  Finder finder,
  double margin, {
  Finder? overlay,
}) {
  try {
    final rect = tester.getRect(finder.first);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    if (rect.center.dx < margin || rect.center.dx > size.width - margin) {
      return false;
    }
    if (rect.center.dy < margin) return false;
    if (overlay != null) {
      final coverTop = overlayCoverTop(tester, finder, overlay);
      if (coverTop != null && rect.center.dy > coverTop) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}
