import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Services/performance_controller.dart';

/// The one surface behind the AI Insight cards.
///
/// It used to be three copies of the same `AnimatedContainer` — a surface
/// gradient between two alphas, a white-at-8% hairline, a black-at-20% shadow —
/// each gated on lite mode by hand. The gradient and the shadow are what made
/// this screen heavy under software GL, so the lite-mode branch stays, but the
/// surface, border and radius come from the tokens.
///
/// Public so the cards that use it can be extracted into their own widgets
/// (and therefore unit-tested) instead of living as private methods on a
/// screen that needs a signed-in Firebase user to render at all.
class InsightCard extends StatelessWidget {
  const InsightCard({super.key, required this.child, this.margin});

  final Widget child;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lite = PerformanceController.to.liteMode.value;
    return AnimatedContainer(
      duration: AppMotion.base,
      margin: margin,
      padding: EdgeInsets.all(AppSpace.s20.w),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
        borderRadius: BorderRadius.circular(AppRadius.xl.r),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
        boxShadow: lite ? null : AppElevation.raised(isDark: isDark),
      ),
      child: child,
    );
  }
}
