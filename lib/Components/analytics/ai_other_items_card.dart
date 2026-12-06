import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:money_control/Components/analytics/insight_card.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Screens/other_items_screen.dart';
import 'package:money_control/Utils/insights_math.dart';
import 'package:money_control/l10n/app_localizations.dart';

/// The "Items Spent" card on the AI Insights screen — the entry point to the
/// per-category breakdown of everything that is not a fixed bill.
///
/// Extracted from `AIInsightsScreen` for two reasons:
///
/// 1. The screen itself only renders for a signed-in Firebase user, so the
///    `ai_other_items` kill-switch could not be exercised by any test while
///    the card was a private method on it.
/// 2. The card is its OWN feature: it must survive when the forecast and the
///    daily-limit cards are hidden. It used to live inside the
///    `FeatureSection` keyed on those two flags, so hiding both of them also
///    removed this card even though `ai_other_items` was still `enabled` — the
///    admin UI then showed a feature as on that no user could reach.
class AiOtherItemsCard extends StatelessWidget {
  const AiOtherItemsCard({super.key, required this.insights});

  final MonthInsights insights;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final sym = CurrencyController.to.currencySymbol.value;
    final count = insights.currentVariableTxCount;
    final total = insights.variableSpentMtd;

    return GestureDetector(
      onTap: () => Get.to(() => const OtherItemsScreen()),
      child: InsightCard(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.analysisItemsSpent,
                    style: AppType.labelLarge(
                      scheme.onSurface.withValues(alpha: 0.95),
                    ),
                  ),
                  SizedBox(height: 4.h),
                  Text(
                    count == 0
                        ? l10n.analysisNoOtherItems
                        : l10n.analysisItemsSummary(
                            "$sym${total.toStringAsFixed(0)}",
                            count,
                          ),
                    style: AppType.bodySmall(
                      scheme.onSurface.withValues(alpha: 0.75),
                    ),
                  ),
                  SizedBox(height: 2.h),
                  Text(
                    l10n.analysisSeeOtherItems,
                    style: AppType.labelSmall(scheme.primary),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              color: scheme.onSurface.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }
}
