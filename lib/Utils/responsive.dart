import 'package:flutter/material.dart';

class Responsive {
  Responsive._();

  static bool isTablet(BuildContext context) =>
      MediaQuery.of(context).size.shortestSide >= 600;

  static bool isLandscape(BuildContext context) =>
      MediaQuery.of(context).orientation == Orientation.landscape;

  static double screenWidth(BuildContext context) =>
      MediaQuery.of(context).size.width;

  static int gridColumns(BuildContext context) {
    final width = screenWidth(context);
    if (width >= 1200) return 4;
    if (width >= 900) return 3;
    return 2;
  }

  static int wealthGridColumns(BuildContext context) => gridColumns(context);

  static double childAspectRatio(BuildContext context, {double base = 0.8}) {
    if (!isTablet(context)) return base;
    return base * 1.25;
  }

  static double contentMaxWidth(BuildContext context) {
    final width = screenWidth(context);
    if (width > 1100) return 1100;
    return width;
  }

  static bool isWideForm(BuildContext context) =>
      isTablet(context) && isLandscape(context);

  static double sheetMaxWidth(BuildContext context) {
    if (!isTablet(context)) return double.infinity;
    final w = screenWidth(context);
    if (w > 600) return 520;
    return w;
  }

  static Widget wrapSheetContent(BuildContext context, Widget child) {
    final maxW = sheetMaxWidth(context);
    if (maxW == double.infinity) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: child,
      ),
    );
  }

  /// Wraps a bottom sheet's body so it can never grow past the space that is
  /// actually available, and lets its content scroll.
  ///
  /// The trap this closes: a bottom sheet is sized by its CONTENT. When the
  /// content is taller than the space left above the keyboard, the sheet
  /// overflows the screen and its Save button is laid out OUTSIDE the
  /// sheet's box — the button is then NOT hit-testable, the tap lands on the
  /// modal BARRIER, and the sheet is dismissed without saving. The user
  /// watches their entry vanish with no message at all.
  ///
  /// The constraint alone would only turn the overflow into a RenderFlex
  /// overflow (the button is still clipped away), so the body is BOTH
  /// constrained and scrollable: the sheet never exceeds the available
  /// space, and every control stays reachable with the keyboard open.
  static Widget scrollableSheetBody(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // The space above the keyboard. A small floor keeps the layout valid if
    // the inset ever exceeds the screen (a split-screen / floating-window
    // edge case).
    final available = (media.size.height - keyboard).clamp(
      120.0,
      double.infinity,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: available),
      child: SingleChildScrollView(child: child),
    );
  }
}
