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
double? overlayCoverTop(WidgetTester tester, Finder target, Finder overlay) {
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

/// Whether [finder]'s first match lives inside a bottom SHEET.
///
/// A bottom sheet is a modal route with a DRAG-TO-DISMISS gesture: a
/// downward drag inside it closes the sheet (and loses whatever the user had
/// typed into it). A pushed screen is NOT a sheet — dragging down there
/// scrolls the page, which is exactly what the harness needs.
///
/// This is deliberately narrower than "the target is in a different route":
/// every pushed route is a different route from the nav bar, but only a
/// sheet can be dismissed by a downward drag.
bool isInBottomSheet(WidgetTester tester, Finder finder) {
  try {
    final element = finder.evaluate().first;
    return find
        .byType(BottomSheet)
        .evaluate()
        .any((sheet) => isWithinElement(element, sheet));
  } catch (_) {
    return false;
  }
}

/// Whether a tap at the centre of [finder]'s first match would actually
/// REACH it.
///
/// The geometric band is not enough. A widget can be well inside the screen
/// and still be COVERED by something drawn on top of it: the floating nav
/// pill, an opaque card, a modal barrier. A tap there lands on the cover,
/// not on the target — and the test then waits forever for a marker that can
/// never appear.
///
/// This is the same check Flutter itself uses for `warnIfMissed` (see
/// `WidgetController.getCenter`), so it agrees with the framework about what
/// "the tap reached the widget" means.
bool isHitTestable(WidgetTester tester, Finder finder) {
  try {
    final element = finder.evaluate().first;
    final box = element.renderObject;
    if (box is! RenderBox) return false;
    final location = box.localToGlobal(box.size.center(Offset.zero));
    final result = tester.hitTestOnBinding(location);
    return result.path.any(
      (entry) => isRenderObjectAncestorOfTarget(box, entry.target),
    );
  } catch (_) {
    return false;
  }
}

/// The render object that COVERS [finder]'s first match, or null when the
/// tap reaches the target (or when nothing covers it).
///
/// The hit-test path is ordered from the root down to the widget that
/// actually receives the pointer event. Walking it from the deepest entry:
///
///  * an entry that IS the target (or one of its descendants) means the tap
///    REACHES the target — nothing covers it;
///  * an entry that is an ANCESTOR of the target (the Overlay, the Scaffold)
///    is not a cover;
///  * anything else is the widget painted over the target.
///
/// The scroll helper uses the cover's position to decide which way to
/// scroll: a cover at the TOP of the screen (the app bar of a screen with
/// `extendBodyBehindAppBar: true`) needs the target to move DOWN, a cover at
/// the BOTTOM (the floating nav pill) needs it to move UP.
RenderObject? coverOf(WidgetTester tester, Finder finder) {
  try {
    final element = finder.evaluate().first;
    final box = element.renderObject;
    if (box is! RenderBox) return null;
    final location = box.localToGlobal(box.size.center(Offset.zero));
    final result = tester.hitTestOnBinding(location);
    for (final entry in result.path.toList().reversed) {
      final target = entry.target;
      if (isRenderObjectAncestorOfTarget(box, target)) return null;
      if (target is RenderObject &&
          isRenderObjectAncestorOfTarget(target, box)) {
        // An ancestor of the target (the Overlay, the Scaffold) — not a cover.
        continue;
      }
      return target is RenderObject ? target : null;
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// Whether the centre of [finder]'s first match is inside the VIEW.
///
/// A target that is off the bottom of the screen is not reachable — a tap
/// there lands on nothing. The margin is applied to the sides and the top
/// (where the Android status bar owns the first ~24 logical px) but NOT to
/// the bottom: content that legitimately reaches the bottom edge of the
/// screen (the last field of a bottom sheet) is perfectly tappable, and the
/// hit test is what decides whether the tap actually arrives.
bool isInsideView(WidgetTester tester, Finder finder, double margin) {
  try {
    final rect = tester.getRect(finder.first);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    if (rect.center.dx < margin || rect.center.dx > size.width - margin) {
      return false;
    }
    if (rect.center.dy < margin) return false;
    if (rect.center.dy > size.height) return false;
    return true;
  } catch (_) {
    return false;
  }
}

/// Whether the floating [overlay] covers [finder]'s first match.
///
/// The app's bottom nav is a floating pill painted OVER the body. Its
/// background is a `BoxDecoration` with a border radius, so it absorbs a
/// tap over its rounded rectangle — but NOT over the four corner arcs, and
/// NOT over the 24 px margin strip around it (the margin is OUTSIDE the
/// decorated box). The hit test therefore cannot see the WHOLE band the
/// pill occupies, and a target whose centre falls in one of those
/// transparent regions would be reported as "tappable" while the user
/// sees the pill sitting on top of it.
///
/// That is why the overlay needs its own GEOMETRIC exclusion: the target is
/// under the pill's top edge, and the pill's height depends on the
/// ScreenUtil scale, so it is measured, never hard-coded.
///
/// The exclusion is deliberately conservative — it uses the pill's whole
/// box, not just its rounded rectangle — because a harness that scrolls a
/// little too far is harmless, while one that taps a covered target hangs.
bool isCoveredByOverlay(WidgetTester tester, Finder finder, Finder overlay) {
  final coverTop = overlayCoverTop(tester, finder, overlay);
  if (coverTop == null) return false;
  try {
    return tester.getRect(finder.first).center.dy > coverTop;
  } catch (_) {
    return false;
  }
}

/// Whether [finder]'s first match is in a band a tap can actually reach.
///
/// A target is reachable when ALL of these hold:
///
///  * its centre is inside the VIEW ([isInsideView]);
///  * the floating overlay (the app's bottom nav bar) does not cover it
///    ([isCoveredByOverlay]);
///  * a tap at its centre would actually reach it ([isHitTestable]).
///
/// The three checks are INDEPENDENT exclusions — none of them replaces
/// another. The view bound rules out a target that is simply off the
/// screen; the overlay check rules out the band the floating pill occupies
/// (including the parts of that band the hit test cannot see); the hit
/// test is the honest criterion for everything else: it is exactly what
/// the framework does with the pointer event, so the harness and the app
/// agree about whether the tap arrived.
///
/// The view bound and the overlay exclusion must never be traded for one
/// another: when the overlay check replaced the plain bottom bound, a target
/// ~1300 px down a settings list was called "reachable" on a screen with no
/// nav bar, the scroll helper returned without scrolling, and the tap landed
/// on nothing.
bool isReachable(
  WidgetTester tester,
  Finder finder,
  double margin, {
  Finder? overlay,
}) {
  if (!isInsideView(tester, finder, margin)) return false;
  if (overlay != null && isCoveredByOverlay(tester, finder, overlay)) {
    return false;
  }
  if (!isHitTestable(tester, finder)) return false;
  return true;
}
