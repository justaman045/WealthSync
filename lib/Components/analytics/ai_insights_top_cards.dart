import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:money_control/Components/feature_gate.dart';
import 'package:money_control/Components/staggered_slide_fade.dart';
import 'package:money_control/Utils/responsive.dart';

/// The AI Insights "top cards" block: the monthly forecast + daily limit pair
/// and the "Items Spent" card.
///
/// Public so the kill-switch layout can be tested. The screen that hosts it
/// (`AIInsightsScreen`) only renders for a signed-in Firebase user, so the
/// gate wiring could not be reached from a test while it was inline in
/// `build()` — the `ai_other_items` feature had no coverage at all.
///
/// The layout rules this encodes:
///
/// * `ai_monthly_forecast` and `ai_daily_limit` share a wide Row / narrow
///   column, and their whole block (plus its trailing spacing) collapses when
///   BOTH are hidden. Each card hides independently on its own flag, so the
///   surviving card fills the width.
/// * `ai_other_items` is its OWN feature and lives OUTSIDE that block: it
///   must survive when the forecast and the daily limit are hidden. It used
///   to live inside the block, so hiding both of those silently removed a
///   feature that was still `enabled` — the admin UI showed it as on while
///   no user could reach it.
class AiInsightsTopCards extends StatelessWidget {
  const AiInsightsTopCards({
    super.key,
    required this.forecastCard,
    required this.dailyLimitCard,
    required this.otherItemsCard,
  });

  final Widget forecastCard;
  final Widget dailyLimitCard;
  final Widget otherItemsCard;

  @override
  Widget build(BuildContext context) {
    final isWide = Responsive.isWideForm(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FeatureSection(
          flagKeys: ['ai_monthly_forecast', 'ai_daily_limit'],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: FeatureVisible(
                        flagKey: 'ai_monthly_forecast',
                        child: StaggeredSlideFade(
                          delay: 0,
                          child: forecastCard,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: FeatureVisible(
                        flagKey: 'ai_daily_limit',
                        child: StaggeredSlideFade(
                          delay: 100,
                          child: dailyLimitCard,
                        ),
                      ),
                    ),
                  ],
                )
              else ...[
                FeatureVisible(
                  flagKey: 'ai_monthly_forecast',
                  child: StaggeredSlideFade(
                    delay: 0,
                    child: forecastCard,
                  ),
                ),
                FeatureVisible(
                  flagKey: 'ai_daily_limit',
                  child: Padding(
                    padding: EdgeInsets.only(top: 20.h),
                    child: StaggeredSlideFade(
                      delay: 100,
                      child: dailyLimitCard,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
            ],
          ),
        ),
        FeatureVisible(
          flagKey: 'ai_other_items',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StaggeredSlideFade(delay: 150, child: otherItemsCard),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ],
    );
  }
}
