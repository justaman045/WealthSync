// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get a11yLentMoney => 'Lent money';

  @override
  String get a11yMoreActions => 'More actions';

  @override
  String get a11yNextMonth => 'Next month';

  @override
  String get a11yPreviousMonth => 'Previous month';

  @override
  String get a11yProStatus => 'Pro status and subscription';

  @override
  String get a11yProfilePhoto => 'Your profile';

  @override
  String a11yQuickSendTo(String name) {
    return 'Send money with UPI to $name';
  }

  @override
  String get a11yQuickSendUpi => 'Send money with UPI';

  @override
  String get a11yReceiveMoney => 'Receive money';

  @override
  String get a11yRecurringPayments => 'Recurring payments';

  @override
  String get a11ySavingsChallenges => 'Savings challenges';

  @override
  String get a11ySavingsGoals => 'Savings goals';

  @override
  String get a11yScanQrToPay => 'Scan a QR code to pay';

  @override
  String get a11ySearchTransactions => 'Search transactions';

  @override
  String get a11ySendMoney => 'Send money';

  @override
  String get a11ySpendingForecast => 'Spending forecast';

  @override
  String get accessDenied => 'Access Denied';

  @override
  String get accessDevice => 'Access from any device';

  @override
  String get activeLoans => 'Active Loans';

  @override
  String get activeTab => 'Active';

  @override
  String get add => 'Add';

  @override
  String get add2 => '+ Add';

  @override
  String get addCard => 'Add Card';

  @override
  String get addCustomAsset => 'Add Custom Asset';

  @override
  String get addFirstGoal => 'Add your first goal';

  @override
  String get addLink => 'Add Link';

  @override
  String get addLoan => 'Add Loan';

  @override
  String get addLoanTrackEMIsSee =>
      'Add a loan to track EMIs and\\nsee your repayment schedule';

  @override
  String get addNoteHint => 'Add a note...';

  @override
  String get addPerson => 'Add person';

  @override
  String get addPolicy => 'Add Policy';

  @override
  String get addProgress => 'Add Progress';

  @override
  String get addProperty => 'Add Property';

  @override
  String get addRule => 'Add Rule';

  @override
  String get addSubscription => 'Add Subscription';

  @override
  String get addVehicle => 'Add Vehicle';

  @override
  String get adminDashboard => 'Admin Dashboard';

  @override
  String get adminUtils => 'Admin Utils';

  @override
  String get advanceDueDateNextCycle =>
      'This will advance the due date to the next cycle without recording a payment.';

  @override
  String get aiInsights => 'AI Insights';

  @override
  String get alignUPIQRCodeWithin => 'Align the UPI QR code within the frame';

  @override
  String get allocation => 'Allocation';

  @override
  String get alreadyImported => 'Already Imported';

  @override
  String get amount => 'Amount';

  @override
  String get analysisAddIncomeHint =>
      'Add your income (a received Salary/Income entry) to see how much you can safely spend per day.';

  @override
  String get analysisAlreadySpent => 'Already spent today';

  @override
  String analysisBillDue(String amount, String date) {
    return 'Due $date: $amount';
  }

  @override
  String analysisBillPaid(Object category) {
    return 'You have paid your usual $category bill.';
  }

  @override
  String analysisBillPartial(Object category) {
    return '$category payment seems partial.';
  }

  @override
  String analysisBillPending(Object amount) {
    return 'Pending: you usually pay ~$amount.';
  }

  @override
  String get analysisBillPlan => 'Bill';

  @override
  String analysisBillsDueLink(String amount, String date) {
    return 'Bills $amount · next $date · View';
  }

  @override
  String analysisBillsLink(String amount) {
    return 'Bills $amount · View';
  }

  @override
  String analysisBillsOwed(Object amount, Object owed) {
    return 'Bills $amount · $owed owed · View';
  }

  @override
  String get analysisBreakdownBills => 'Bills (committed)';

  @override
  String get analysisBreakdownIncome => 'Expected income';

  @override
  String analysisBreakdownLeft(num days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return 'Left for $_temp0';
  }

  @override
  String analysisBreakdownSavings(Object rate) {
    return 'Savings ($rate%)';
  }

  @override
  String get analysisBreakdownSpent => 'Other items spent';

  @override
  String get analysisBreakdownTitle => 'How is this calculated?';

  @override
  String get analysisBudgetExhausted =>
      'Bills and savings use up this month\'s income — no discretionary budget left.';

  @override
  String get analysisCarefulSpending =>
      'Careful, you\'re slightly above today\'s safe limit.';

  @override
  String get analysisCategoryInsightsTitle => 'Category Insights';

  @override
  String analysisDaySpend(Object amount, Object day) {
    return 'Day $day: $amount';
  }

  @override
  String get analysisDisposableBudget => 'Disposable budget';

  @override
  String get analysisEmpty =>
      'No expense transactions yet.\nAdd a \'Send\' transaction to see AI insights.';

  @override
  String analysisError(Object error) {
    return 'AI Analysis Error: $error';
  }

  @override
  String analysisExcluded(Object amount) {
    return 'Excluded: $amount';
  }

  @override
  String get analysisFixedBills => 'Fixed bills';

  @override
  String analysisForecastRemaining(Object remaining) {
    return '$remaining left of forecast';
  }

  @override
  String get analysisForecastTitle => 'This Month Forecast';

  @override
  String get analysisHeatmapLegend =>
      'Darker boxes indicate higher spending days.';

  @override
  String get analysisHowCalculated => 'How is this calculated?';

  @override
  String analysisIncomeBreakdown(
    Object bills,
    num days,
    Object income,
    Object rate,
    Object remaining,
    Object saving,
    Object spent,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return 'From ~$income income: saving $saving ($rate%) and $bills for bills. Already spent $spent on other items, leaving $remaining over $_temp0.';
  }

  @override
  String get analysisIncomeLabel => 'Income';

  @override
  String get analysisItemsSpent => 'Items spent this month';

  @override
  String analysisItemsSummary(Object amount, num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transactions',
      one: 'transaction',
    );
    return '$amount · $_temp0';
  }

  @override
  String get analysisLeftToday => 'Left today';

  @override
  String get analysisManualNotSet => 'Manual not set — using Auto – Blend';

  @override
  String analysisMode(Object mode) {
    return 'Mode: $mode';
  }

  @override
  String get analysisMonthlyHeatmap => 'Monthly Spend Heatmap';

  @override
  String get analysisNoCategoryInsights =>
      'No category spending recorded this month yet.';

  @override
  String get analysisNoOtherItems =>
      'No other items yet — every expense is a bill';

  @override
  String get analysisNoSalaryWindow =>
      'No salary credits found in window (current month first week or previous month last working day)';

  @override
  String get analysisNoSpendingMonth =>
      'No spending recorded this month yet.\nAs you spend, this calendar will light up day by day.';

  @override
  String get analysisNoSpendingYet => 'No spending yet. Great start to saving!';

  @override
  String get analysisOnTrack => 'On track with usual spending.';

  @override
  String get analysisOthers => 'Others';

  @override
  String analysisOvershooting(Object percent) {
    return 'Overshooting by ~$percent%';
  }

  @override
  String analysisPerDayFallback(String amount) {
    return 'You spend about $amount a day on other items. Add income to see a safe daily limit.';
  }

  @override
  String analysisPredicted(Object amount) {
    return 'Predicted: $amount';
  }

  @override
  String get analysisProjected => 'Projected';

  @override
  String analysisProjectedOvershoot(Object percent) {
    return 'Projected +$percent% vs usual.';
  }

  @override
  String get analysisRemainingToday => 'Remaining today';

  @override
  String get analysisRetry => 'Try again';

  @override
  String get analysisSafeToSpendToday => 'Safe to spend today';

  @override
  String get analysisSalaryWindowBlend =>
      'no salary in window · using your recent average';

  @override
  String get analysisSavingsReserved => 'Savings reserved';

  @override
  String analysisScheduledNotDue(Object scheduled) {
    return '$scheduled scheduled, not yet due';
  }

  @override
  String get analysisSeeOtherItems =>
      'See which transactions count as other items';

  @override
  String get analysisSmartDailyLimit => 'Smart Daily Limit';

  @override
  String get analysisSpendPerDay => 'Safe to spend today';

  @override
  String analysisSpendingFaster(Object category) {
    return 'Spending on $category is faster than usual.';
  }

  @override
  String analysisSpendingLower(Object category) {
    return 'Good job! $category spending is lower than usual.';
  }

  @override
  String analysisSpendingNone(Object category) {
    return 'No spending on $category yet.';
  }

  @override
  String analysisSpendingOnTrack(Object category) {
    return '$category spending is on track.';
  }

  @override
  String analysisSpent(Object amount) {
    return 'Spent: $amount';
  }

  @override
  String analysisSpentOfProjected(Object projected, Object spent) {
    return '$spent spent of $projected';
  }

  @override
  String get analysisStopSpending =>
      'Stop! You\'re well above today\'s safe limit.';

  @override
  String analysisTarget(Object amount) {
    return 'Target: $amount';
  }

  @override
  String get analysisTypicalPerDay => 'Typical per day';

  @override
  String analysisUsual(Object amount) {
    return 'Usual: $amount';
  }

  @override
  String get analysisWithinLimit => 'You\'re within today\'s safe limit.';

  @override
  String get analyticsAdvanced => 'Advanced Analytics';

  @override
  String get analyticsAllCategories => 'All Categories';

  @override
  String get analyticsCategory => 'Category';

  @override
  String get analyticsDataExport => 'Data Export';

  @override
  String get analyticsExpense => 'Expense';

  @override
  String get analyticsExpenses => 'Expenses';

  @override
  String get analyticsExportCsvDesc =>
      'Export your transaction history as CSV.';

  @override
  String get analyticsExportPdfDesc =>
      'Generate detailed PDF reports for analysis.';

  @override
  String get analyticsHeatmapBillDue => 'Bill/EMI due';

  @override
  String get analyticsHeatmapHighSpend => 'High spend';

  @override
  String get analyticsHeatmapLowSpend => 'Low spend';

  @override
  String get analyticsHeatmapSalary => 'Salary';

  @override
  String get analyticsIn => 'In';

  @override
  String get analyticsInLegend => ' In';

  @override
  String get analyticsNetBalance => 'Net Balance';

  @override
  String get analyticsNotEnoughDataForTrend => 'Not enough data for trend.';

  @override
  String get analyticsOthers => 'Others';

  @override
  String get analyticsPeriod => 'Period';

  @override
  String get analyticsPersonalityBalanced => 'Balanced Spender';

  @override
  String get analyticsPersonalityBalancedDesc =>
      'Your spending is well-distributed across categories.';

  @override
  String get analyticsPersonalityBigSpender => 'Big Spender';

  @override
  String analyticsPersonalityBigSpenderDesc(Object amount) {
    return 'Your average transaction is over $amount — you go big.';
  }

  @override
  String get analyticsPersonalityCommuter => 'Commuter';

  @override
  String analyticsPersonalityCommuterDesc(Object pct) {
    return 'Transport accounts for $pct% of your expenses.';
  }

  @override
  String get analyticsPersonalityFoodie => 'Foodie';

  @override
  String analyticsPersonalityFoodieDesc(Object pct) {
    return 'Food & dining makes up $pct% of your spending.';
  }

  @override
  String get analyticsPersonalityFrequentSpender => 'Frequent Spender';

  @override
  String analyticsPersonalityFrequentSpenderDesc(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transactions in the last 30 days',
      one: '1 transaction in the last 30 days',
    );
    return '$_temp0 — always on the move.';
  }

  @override
  String get analyticsPersonalityFunSeeker => 'Fun Seeker';

  @override
  String get analyticsPersonalityFunSeekerDesc =>
      'Entertainment & leisure is your top spending category.';

  @override
  String get analyticsPersonalityJustStarting => 'Just Getting Started';

  @override
  String get analyticsPersonalityJustStartingDesc =>
      'Add more transactions to unlock your spending personality.';

  @override
  String get analyticsPersonalityShopaholic => 'Shopaholic';

  @override
  String analyticsPersonalityShopaholicDesc(Object pct) {
    return 'Shopping takes $pct% of your budget.';
  }

  @override
  String get analyticsPersonalitySmartSaver => 'Smart Saver';

  @override
  String get analyticsPersonalitySmartSaverDesc =>
      'You save over 40% of your income — great financial discipline!';

  @override
  String get analyticsReports => 'Analytics & Reports';

  @override
  String get analyticsShareReportDesc =>
      'Share your monthly report as an image.';

  @override
  String analyticsShareReportFileName(Object period) {
    return 'My $period Financial Report — Money Control';
  }

  @override
  String analyticsSpendingExceedsIncome(Object pct) {
    return 'Spending exceeds income by $pct%';
  }

  @override
  String get analyticsTaxSummary => 'Tax Summary';

  @override
  String get analyticsTaxSummaryDesc =>
      'Export categorized annual tax summary PDF.';

  @override
  String get analyticsThisMonth => 'This Month';

  @override
  String get analyticsThisWeek => 'This Week';

  @override
  String analyticsTransactionCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transactions',
      one: '1 transaction',
    );
    return '$_temp0';
  }

  @override
  String get analyticsUnknownMerchant => 'Unknown';

  @override
  String get analyticsUnlockHistory =>
      'Unlock full history and custom date ranges.';

  @override
  String get annually => 'annually';

  @override
  String get approve => 'Approve';

  @override
  String get assetsLiabilities => 'Assets − All Liabilities';

  @override
  String get auto => 'AUTO';

  @override
  String get autoPAYMISSED => 'AUTO-PAY MISSED';

  @override
  String get autoPay => 'Auto-pay';

  @override
  String get autoTagRules => 'Auto-Tag Rules';

  @override
  String get back => 'Back';

  @override
  String get backupAndRestore => 'Backup & Restore';

  @override
  String get backupAndRestoreAllData => 'Backup & Restore All Data';

  @override
  String get backupDownload => 'Download Backup';

  @override
  String get backupDownloadExplain =>
      'Saves a .json file you choose the location for. Keep it somewhere safe (email it to yourself, or a cloud drive) — a backup on the same device is not a backup.';

  @override
  String backupFailed(String error) {
    return 'Backup failed: $error';
  }

  @override
  String get backupHadNoTransactions => 'Backup had no transactions to restore';

  @override
  String backupIncompleteWarning(String collections) {
    return 'Last backup was incomplete — these could not be read: $collections. Try again before relying on that file.';
  }

  @override
  String get backupKeepOwnCopy => 'Keep your own copy';

  @override
  String get backupKeepOwnCopyBody =>
      'A backup is a single file holding every transaction, category, budget, goal, loan and asset, plus your profile. It downloads to your device and works without the app — so even a deleted account can be rebuilt from it.';

  @override
  String get backupNoDeviceSnapshot =>
      'No snapshot is stored on this device yet. One is taken automatically once a day.';

  @override
  String get backupNotSignedIn => 'You are not signed in.';

  @override
  String get backupRestoreCancel => 'Cancel';

  @override
  String get backupRestoreConfirm => 'Restore';

  @override
  String backupRestoreConfirmItems(int count) {
    return '$count items will be written back.';
  }

  @override
  String get backupRestoreConfirmTitle => 'Restore this backup?';

  @override
  String get backupRestoreExistingKept =>
      'Existing items are kept — restoring adds anything missing and updates items that are already there. Nothing is deleted.';

  @override
  String get backupRestoreExplain =>
      'Pick a backup file to restore. Existing items are kept; nothing is deleted.';

  @override
  String backupRestoreFailed(String error) {
    return 'Restore failed: $error';
  }

  @override
  String get backupRestoreFromDeviceSnapshot => 'Restore From Device Snapshot';

  @override
  String get backupRestoreFromDeviceSnapshotExplain =>
      'Your app keeps an automatic copy of the whole account on this device, refreshed once a day. Use it if something was deleted by accident.';

  @override
  String get backupRestoreFromFile => 'Restore From Backup File';

  @override
  String backupRestorePartial(
    int count,
    int failed,
    String names,
    String details,
  ) {
    return 'Restored $count items, but $failed collection(s) failed: $names. $details';
  }

  @override
  String backupRestoreSuccess(int count) {
    return 'Restored $count items.';
  }

  @override
  String backupRestoreTaken(String when) {
    return 'Backup taken $when';
  }

  @override
  String backupRestoreWrongAccount(String backupEmail, String currentEmail) {
    return 'Warning: this backup was made for $backupEmail, but you are signed in as $currentEmail.';
  }

  @override
  String get backupRestoreCrossAccountConfirm =>
      'I understand this backup is for a different account and will be imported into my current account.';

  @override
  String backupSaved(int count, int collections) {
    return 'Backup saved: $count items across $collections collections';
  }

  @override
  String get backupSectionTitle => 'Backup';

  @override
  String get backupWorking => 'Working…';

  @override
  String get balanceAddLent => '+ Add Lent';

  @override
  String get balanceDeductDues =>
      'Deduct this month\'s dues from the total balance';

  @override
  String get balanceDuesDeducted => 'Dues Deducted';

  @override
  String balanceDuesDue(String amount) {
    return '- $amount due';
  }

  @override
  String get balanceDuesHidden => '- •••• due';

  @override
  String get balanceHidden => '••••';

  @override
  String balanceHiddenAnnouncement(String title) {
    return '$title. Hidden';
  }

  @override
  String get balanceIncludeLent => 'Include lent money in the total balance';

  @override
  String get balanceLentIncluded => 'Lent Included';

  @override
  String get balanceNoDues => '- No Dues';

  @override
  String balanceStreak(int days) {
    return '$days day streak';
  }

  @override
  String balanceTapToHide(String title) {
    return '$title. Tap to hide';
  }

  @override
  String balanceVersusLastMonth(String percent) {
    return '$percent% vs same time last month';
  }

  @override
  String get bankDataImported => 'No bank data imported';

  @override
  String get bankTransactionsFound => 'No bank transactions found.';

  @override
  String get bestVALUE => 'BEST VALUE';

  @override
  String billsAutoAmount(String amount) {
    return 'Auto: $amount';
  }

  @override
  String billsAutoAmountSpent(Object amount) {
    return 'Auto: $amount (spent this month)';
  }

  @override
  String billsDueOn(String date) {
    return 'Due $date';
  }

  @override
  String get billsEmpty =>
      'No bills yet. Add spending or a recurring payment and they will appear here.';

  @override
  String get billsInvalidAmount =>
      'Enter an amount greater than 0, or leave it blank for Auto.';

  @override
  String get billsLeaveBlank =>
      'Leave it blank to go back to the automatic average.';

  @override
  String billsLeft(String amount) {
    return '$amount left';
  }

  @override
  String get billsLiability => 'Liability';

  @override
  String get billsManual => 'Manual';

  @override
  String get billsExcludedFromLimit => 'Excluded from limit';

  @override
  String get billsMonthlyAmount => 'Monthly amount';

  @override
  String billsOutstanding(String amount) {
    return 'Outstanding $amount';
  }

  @override
  String get billsPlanned => 'Planned';

  @override
  String get billsReserved => 'Reserved';

  @override
  String get billsSaveFailed => 'Could not save the bill amount. Try again.';

  @override
  String get billsSubtitle =>
      'Each bill is the average of the months with spending. A recurring payment counts as soon as it is due.';

  @override
  String get billsTapToEdit => 'Tap a category to set your own amount.';

  @override
  String get billsTitle => 'Bills this month';

  @override
  String get billsUseAuto => 'Use auto';

  @override
  String get borrowedFriend => 'Borrowed from Friend';

  @override
  String get browseLibraryTabTapCustom =>
      'Browse the Library tab or tap + Custom';

  @override
  String get budgetHint => 'e.g. 20000';

  @override
  String get budgetProUpsell =>
      'Create budgets, track spending, and get alerts with Pro.';

  @override
  String get budgetSetLimit => 'Set Limit';

  @override
  String get budgetUpdate => 'Update';

  @override
  String get cameraPermissionRequired => 'Camera permission required';

  @override
  String get cancel => 'Cancel';

  @override
  String get cancelAnytimeQuestionsAsked =>
      'Cancel anytime. No questions asked.';

  @override
  String get cancelPlan => 'Cancel Plan';

  @override
  String get cancelSubscription => 'Cancel Subscription';

  @override
  String get cancelSubscription2 => 'Cancel Subscription?';

  @override
  String get cards => 'Your Cards';

  @override
  String get categoriesFound => 'No categories found';

  @override
  String get category => 'Category';

  @override
  String get categoryNameHint => 'Category Name';

  @override
  String get categoryUse => 'Category in Use';

  @override
  String get challengeCustomDaysHint => 'Or enter custom days';

  @override
  String get challengeCustomDescription => 'Custom challenge';

  @override
  String get challengeCustomTitle => 'Custom Challenge';

  @override
  String challengeDaysLeftShort(Object days) {
    return '${days}d left';
  }

  @override
  String challengeDaysOption(Object days) {
    return '$days days';
  }

  @override
  String challengeEndsOn(Object date) {
    return 'Ends: $date';
  }

  @override
  String get challengeNameHint => 'Challenge Name';

  @override
  String challengeSaved(Object amount) {
    return '$amount saved';
  }

  @override
  String challengeSpent(Object amount) {
    return '$amount spent';
  }

  @override
  String challengeStartTitle(Object name) {
    return 'Start $name';
  }

  @override
  String challengeTarget(Object amount) {
    return 'Target: $amount';
  }

  @override
  String challengeTargetHint(Object symbol) {
    return 'Target Amount ($symbol)';
  }

  @override
  String challengeZeroSpendGoal(Object amount, Object category) {
    return 'Goal: $amount on $category';
  }

  @override
  String get changePassword => 'Change Password';

  @override
  String get chooseCurrencyStep => '1. Choose Currency';

  @override
  String get chooseUPIApp => 'Choose UPI App';

  @override
  String get clear => 'Clear';

  @override
  String get clearHistory => 'Clear History?';

  @override
  String get code => 'Your code: ';

  @override
  String get codeCopied => 'Code copied';

  @override
  String get color => 'Color';

  @override
  String get confirm => 'Confirm';

  @override
  String get couldLoadForecast => 'Could not load forecast';

  @override
  String get couldOpenBrowser => 'Could not open browser';

  @override
  String get couldOpenWhatsApp => 'Could not open WhatsApp';

  @override
  String get couldnTLoadPaymentHistory => 'Couldn\'t load payment history.';

  @override
  String get couldnTLoadSubscriptionCheck =>
      'Couldn\'t load subscription. Check your connection.';

  @override
  String get couldnTLoadSubscriptionsCheck =>
      'Couldn\'t load subscriptions. Check your connection.';

  @override
  String get create => 'Create';

  @override
  String get createRecurringPaymentEMI => 'Create recurring payment for EMI';

  @override
  String get createSplitEntries => 'Create Split Entries';

  @override
  String get creditCardAvailableBalance => 'Available balance';

  @override
  String get creditCardBalanceInputHint =>
      'Enter the amount shown by your bank app';

  @override
  String get creditCardErrorBalance => 'Enter a valid outstanding balance';

  @override
  String get creditCardErrorLimit => 'Enter a credit limit greater than zero';

  @override
  String get creditCardErrorName => 'Enter the card name';

  @override
  String get creditCardErrorSaveFailed =>
      'Could not save. Check your connection and try again.';

  @override
  String get creditCardSpentBalance => 'Spent';

  @override
  String get creditCards => 'Credit Cards';

  @override
  String get creditCardsAdded => 'No credit cards added';

  @override
  String get currency => 'Currency';

  @override
  String get currentPlan => 'Current Plan';

  @override
  String get custom => 'Custom';

  @override
  String get customizeWhichCategoriesCount =>
      'Customize which categories count';

  @override
  String get dailyLimitTreatment => 'Daily limit treatment';

  @override
  String get dataBackedUpSecurely => 'Data backed up securely';

  @override
  String get dataFilters => 'Data Filters';

  @override
  String get dataSupport => 'Data & Support';

  @override
  String get date => 'Date';

  @override
  String get debugForceExpiry => 'Debug: Force Expiry';

  @override
  String get defaultRulesCanTDeleted => 'Default rules can\'t be deleted';

  @override
  String get delete => 'Delete';

  @override
  String get delete2 => 'Delete?';

  @override
  String get deleteAnyway => 'Delete Anyway';

  @override
  String deleteCategoryContent(Object category) {
    return 'Do you want to delete \'$category\'?\n\n• This will NOT delete existing transactions.\n• Category will simply be removed from your list.';
  }

  @override
  String get deleteCategoryTitle => 'Delete Category';

  @override
  String get deleteGoal => 'Delete Goal?';

  @override
  String get deleteItemPermanently => 'This will delete this item permanently.';

  @override
  String get deleteNotificationHistory =>
      'This will delete all your notification history.';

  @override
  String get deleteSubscription => 'Delete Subscription?';

  @override
  String get deleteTransaction => 'Delete Transaction';

  @override
  String get dismiss => 'Dismiss';

  @override
  String get done => 'Done!';

  @override
  String get due => 'Due';

  @override
  String get duplicateTransaction => 'Duplicate Transaction';

  @override
  String get durationDays => 'Duration (days)';

  @override
  String get editProfile => 'Edit Profile';

  @override
  String get editTransaction => 'Edit Transaction';

  @override
  String get endFreeTrial => 'End Free Trial?';

  @override
  String get endTrial => 'End Trial';

  @override
  String get enjoyUnlimitedAccessPremiumFeatures =>
      'Enjoy unlimited access to all premium features.';

  @override
  String get enterBudgetError => 'Please enter a budget';

  @override
  String get enterEmailForceExpiryDate =>
      'Enter email to force expiry date to yesterday.';

  @override
  String get enterNameHint => 'Enter name';

  @override
  String get enterTransactionID => 'Enter Transaction ID';

  @override
  String get enterValidTargetAmount => 'Enter a valid target amount';

  @override
  String get entries => 'Entries';

  @override
  String get error => 'Error';

  @override
  String get errorLoadingCategories => 'Error loading categories';

  @override
  String get est => 'est.';

  @override
  String get evenSplit => 'Even split';

  @override
  String get expenseSectionTitle => 'EXPENSES';

  @override
  String get expensesSoFar => 'Expenses So Far';

  @override
  String get expireNow => 'Expire Now';

  @override
  String get expired => 'Expired';

  @override
  String get expiryDate => 'Expiry Date:';

  @override
  String get exportCSV => 'Export CSV';

  @override
  String get exportPDF => 'Export PDF';

  @override
  String get failedLoadWealthDataPull =>
      'Failed to load wealth data. Pull down to retry.';

  @override
  String get female => 'Female';

  @override
  String get financialSummary => 'Financial Summary';

  @override
  String get freeTrialActive => 'Free Trial Active';

  @override
  String get freeTrialBeenEnded => 'Your free trial has been ended.';

  @override
  String get freeTrialEnded => 'Your free trial has ended';

  @override
  String get fullProAccessDuringTrial =>
      'You have full Pro access during your trial. Subscribe before it ends to keep everything.';

  @override
  String get gender => 'Gender';

  @override
  String get general => 'General';

  @override
  String get goBack => 'Go Back';

  @override
  String get goProfile => 'Go to Profile';

  @override
  String get goalNameRequired => 'Goal name is required';

  @override
  String goalsAddTo(Object name) {
    return 'Add to $name';
  }

  @override
  String get goalsAmountToAdd => 'Amount to add';

  @override
  String goalsDaysLeft(Object count) {
    return '$count days left';
  }

  @override
  String goalsDaysOverdue(Object count) {
    return '$count days overdue';
  }

  @override
  String goalsDeleteConfirm(Object name) {
    return 'Delete \"$name\"? This cannot be undone.';
  }

  @override
  String get goalsYet => 'No goals yet';

  @override
  String get grantPermission => 'Grant Permission';

  @override
  String get handlesRestoringLocalCacheMerge =>
      'This handles restoring from local cache. Merge restored transactions with current data?';

  @override
  String get home => 'Home';

  @override
  String get homeDataUnavailableSubtitle =>
      'Check your connection and try again.';

  @override
  String get homeDataUnavailableTitle => 'Couldn\'t load transactions';

  @override
  String get homeLeftOver => 'Left';

  @override
  String get homeMoneyIn => 'In';

  @override
  String get homeMoneyOut => 'Out';

  @override
  String get homeThisMonth => 'This month';

  @override
  String get homeWidget => 'Home Widget';

  @override
  String get homeWidgetQuickAddSubtitle =>
      'Show “+ Add” on the widget so one tap starts a new transaction.';

  @override
  String get homeWidgetQuickAddTitle => 'Quick add shortcut';

  @override
  String get homeWidgetStepAddBody =>
      'Long-press your home screen, tap Widgets, search for “WealthSync”, then drag it onto your home screen.';

  @override
  String get homeWidgetStepAddTitle => 'Add the widget';

  @override
  String get homeWidgetStepRefreshBody =>
      'Your balance refreshes every time you add, import or edit a transaction — no manual setup needed.';

  @override
  String get homeWidgetStepRefreshTitle => 'Always up to date';

  @override
  String get homeWidgetStepTapBody =>
      'Tapping the widget opens WealthSync. Tap “+ Add” to start a new transaction straight away.';

  @override
  String get homeWidgetStepTapTitle => 'Tap to open';

  @override
  String get homeWidgetTotalBalance => 'Total Balance';

  @override
  String get howCategoryCountsTowardSmart =>
      'How this category counts toward your Smart Daily Limit. Ignored categories (e.g. investments/SIPs) never reduce it.';

  @override
  String get icon => 'Icon';

  @override
  String get idealIncome => 'Ideal Income';

  @override
  String get imageSelected => 'No image selected';

  @override
  String get importAnyway => 'Import Anyway';

  @override
  String get importBankCSV => 'Import Bank CSV';

  @override
  String get importData => 'Import Data';

  @override
  String get importSmsTooltip => 'Import from SMS';

  @override
  String get imported => 'Imported';

  @override
  String get incomeModeBlend => 'Auto – Blend (3-month average)';

  @override
  String get incomeModeBlendHint =>
      'Averages your recent months of income, weighted toward the current month.';

  @override
  String get incomeModeChooserIntro =>
      'How should we estimate your monthly income? You can change this any time in Settings.';

  @override
  String get incomeModeManual => 'Manual';

  @override
  String get incomeModeManualAmountLabel => 'Monthly income';

  @override
  String get incomeModeManualHint =>
      'You enter the amount yourself; nothing is inferred from your transactions.';

  @override
  String get incomeModeManualRequired =>
      'Enter your monthly income to use Manual.';

  @override
  String get incomeModeSalaryWindow =>
      'Auto – Salary window (current month first week or previous month last working day)';

  @override
  String get incomeModeSalaryWindowHint =>
      'Counts income added in the first week of the month or on the last working day as salary.';

  @override
  String get incomeSectionTitle => 'INCOME';

  @override
  String get incomeSoFar => 'Income So Far';

  @override
  String get incomeSource => 'Income Source';

  @override
  String get insurancePolicies => 'Insurance Policies';

  @override
  String get invalidNumberError => 'Invalid number';

  @override
  String get invalidSubscriptionDataFormat =>
      'Invalid subscription data format';

  @override
  String get inviteFriends => 'Invite Friends';

  @override
  String get inviteFriendsGetProFree => 'Invite friends, get Pro free';

  @override
  String get issuesFound => 'No issues found';

  @override
  String get keepPlan => 'Keep Plan';

  @override
  String get keepTrial => 'Keep Trial';

  @override
  String get keywordsYetTapAdd => 'No keywords yet — tap Add';

  @override
  String get ledgerCopiedClipboard => 'Ledger copied to clipboard';

  @override
  String get ledgerEntries => 'No ledger entries';

  @override
  String get lentAddTopUp => 'Add top-up';

  @override
  String get lentAlreadySettled => 'Already Settled';

  @override
  String lentAmountLeft(Object amount) {
    return '$amount left';
  }

  @override
  String get lentBorrowedFrom => 'Borrowed from';

  @override
  String get lentEmptySubtitle =>
      'Track what you lend to friends and what you borrow from them, and settle up in one tap.';

  @override
  String lentGrandSum(Object label) {
    return 'Grand Sum ($label)';
  }

  @override
  String get lentLentTo => 'Lent to';

  @override
  String get lentNetOwedToYou => 'Net Owed to You';

  @override
  String get lentNetYouOwe => 'Net You Owe';

  @override
  String get lentNoActiveRecords => 'No active lent money records.';

  @override
  String get lentOwedToYou => 'Owed to You';

  @override
  String get lentPending => 'Pending';

  @override
  String get lentRemoveTopUp => 'Remove top-up';

  @override
  String lentRepaid(Object amount) {
    return 'Repaid $amount';
  }

  @override
  String get lentRepay => 'Repay';

  @override
  String get lentSelectEntryDetails => 'Select an entry to view details';

  @override
  String get lentSettle => 'Settle';

  @override
  String get lentSettled => 'Settled';

  @override
  String get lentTopUps => 'Top-ups';

  @override
  String get lentTopUpsEmpty => 'No top-ups recorded.';

  @override
  String get lentTopUpsHint =>
      'Money you lent this person after the original entry.';

  @override
  String lentTopUpsTotal(Object amount) {
    return '$amount total';
  }

  @override
  String get lentYouOwe => 'You Owe';

  @override
  String get libraryTab => 'Library';

  @override
  String get limit => 'Limit';

  @override
  String get link => 'Link';

  @override
  String get linkTransaction => 'Link Transaction';

  @override
  String get linkTransaction2 => 'Link Transaction?';

  @override
  String get linked => 'LINKED';

  @override
  String get loading => 'Loading...';

  @override
  String get loanBalanceCol => 'Balance';

  @override
  String get loanInterestCol => 'Interest';

  @override
  String get loanMonthCol => 'Month';

  @override
  String loanMonthlyAmount(Object amount) {
    return '$amount/mo';
  }

  @override
  String loanMonthsPaidOf(Object paid, Object total) {
    return '$paid/$total mo paid';
  }

  @override
  String loanOutstanding(Object amount) {
    return 'Outstanding: $amount';
  }

  @override
  String loanPercentPaid(Object percent) {
    return '$percent% paid';
  }

  @override
  String get loanPrincipalCol => 'Principal';

  @override
  String loanRatePerAnnum(Object rate, Object type) {
    return '$type • $rate% p.a.';
  }

  @override
  String loanScheduleTitle(Object name) {
    return '$name — Schedule';
  }

  @override
  String loanStartedOn(Object date) {
    return 'Started $date';
  }

  @override
  String loanTotalInterest(Object amount) {
    return 'Total interest: $amount';
  }

  @override
  String get loanTracker => 'Loan Tracker';

  @override
  String get loansTrackedYet => 'No loans tracked yet';

  @override
  String get localBackupFoundTapBackup =>
      'No local backup found. Tap \'Backup Data\' first.';

  @override
  String get logged => 'Not logged in';

  @override
  String get loseProAccessImmediatelyCannot =>
      'You will lose Pro access immediately. This cannot be undone.';

  @override
  String get male => 'Male';

  @override
  String get manageSubscription => 'Manage Subscription';

  @override
  String get manageUsers => 'Manage Users';

  @override
  String get manageVisibility => 'Manage Visibility';

  @override
  String get manualMonthlyIncome => 'Manual Monthly Income';

  @override
  String get markPaid => 'Mark Paid';

  @override
  String get markPaid2 => 'Mark as Paid?';

  @override
  String get masterToggleOffNothingPosted =>
      'Master toggle is off — nothing will be posted until you turn it back on.';

  @override
  String get matchCSVHeadersAppFields => 'Match CSV headers to app fields';

  @override
  String get migrate => 'Migrate to:';

  @override
  String get migrateDelete => 'Migrate & Delete';

  @override
  String get missingRecurringPayment => 'Missing Recurring Payment';

  @override
  String get moneyReceived => 'Money Received!';

  @override
  String get moneyReceivedSuccess => 'You received money successfully.';

  @override
  String get moneySent => 'Money Sent!';

  @override
  String get moneySentSuccess => 'Your payment has been sent successfully.';

  @override
  String get monthlyCommitment => 'Monthly Commitment';

  @override
  String get monthlyEMI => 'Monthly EMI';

  @override
  String get monthlyForecastTitle => 'Monthly Forecast';

  @override
  String get name => 'Name';

  @override
  String get newCategory => 'New Category';

  @override
  String get newCategory2 => 'New category';

  @override
  String get noCategoriesFound => 'No categories found';

  @override
  String get noTransactions => 'No Transactions';

  @override
  String get noTransactionsSubtitle =>
      'You haven\'t made any transactions yet.';

  @override
  String get notRecommended => 'Not recommended';

  @override
  String get note => 'Note';

  @override
  String get notifications => 'Notifications';

  @override
  String get notificationsYet => 'No notifications yet';

  @override
  String get onboardingReferralHint => 'e.g. AMAN05';

  @override
  String get onboardingReferralOptional => 'Referral Code (Optional)';

  @override
  String get onboardingReferralPitch =>
      'Have a friend’s code? Get 1 month free!';

  @override
  String get onboardingSubtitle =>
      'Let\'s set up your financial goals in 2 steps.';

  @override
  String get openSettings => 'Open Settings';

  @override
  String get openUPIApp => 'Open UPI App';

  @override
  String get opening => 'Opening: ';

  @override
  String get other => 'Other';

  @override
  String get otherItemsCounted => 'Counted as other items';

  @override
  String get otherItemsCountedEmpty =>
      'No other items this month. Every expense so far is a fixed bill or EMI.';

  @override
  String get otherItemsExcluded => 'Excluded (bills & fixed)';

  @override
  String get otherItemsExcludedEmpty =>
      'No fixed bills recorded this month yet.';

  @override
  String get otherItemsExcludedToggle => 'Excluded: bills & fixed';

  @override
  String get otherItemsIgnored => 'Ignored (not counted in limit)';

  @override
  String get otherItemsIgnoredEmpty =>
      'No ignored categories this month. Mark a category as \"Ignore in limit\" to keep investments/SIPs out of your daily limit.';

  @override
  String get otherItemsIgnoredToggle => 'Ignored: not counted in limit';

  @override
  String otherItemsTitle(Object month) {
    return 'Other items · $month';
  }

  @override
  String otherItemsTransactionCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transactions this month',
      one: '1 transaction this month',
    );
    return '$_temp0';
  }

  @override
  String get out => ' Out';

  @override
  String get out2 => 'Out';

  @override
  String get outstanding => 'Outstanding';

  @override
  String get paid => 'Paid';

  @override
  String get payViaUPI => 'Pay via UPI';

  @override
  String get paymentCouldNotComplete => 'Payment could not be completed.';

  @override
  String get paymentHistory => 'Payment History';

  @override
  String get paymentHistoryLinkedYet => 'No payment history linked yet.';

  @override
  String get paymentMode => 'Payment Mode';

  @override
  String get paymentProcessing => 'Your payment is being processed.';

  @override
  String get paymentSettings => 'Payment Settings';

  @override
  String get paymentSettingsChangedElsewhere =>
      'Payment settings changed on another device. Reload to see the latest, or save to overwrite.';

  @override
  String get paymentSettingsLastUpdated => 'Last updated';

  @override
  String get pendingRequests => 'No Pending Requests';

  @override
  String get pleaseEnterValidAmount => 'Please enter a valid amount';

  @override
  String get policies => 'Policies';

  @override
  String get policiesAdded => 'No policies added';

  @override
  String get preferSay => 'Prefer not to say';

  @override
  String get previewingFirst5Rows => 'Previewing first 5 rows:';

  @override
  String get proStatus => 'Pro Status:';

  @override
  String get proSubscriptionBeenCancelled =>
      'Your Pro subscription has been cancelled.';

  @override
  String get processingTransaction => 'Processing Transaction';

  @override
  String get progress => 'In Progress';

  @override
  String get projectedRemaining => 'Projected Remaining';

  @override
  String get properties => 'Properties';

  @override
  String get propertiesAdded => 'No properties added';

  @override
  String get quickOverview => 'Quick Overview';

  @override
  String get reImport => 'Re-import';

  @override
  String get reImportTransactions => 'Re-import Transactions';

  @override
  String get realEstate => 'Real Estate';

  @override
  String get receiptScanner => 'Receipt Scanner';

  @override
  String get receive => 'Receive';

  @override
  String get receiveMoney => 'Receive Money';

  @override
  String get received => 'Received';

  @override
  String get recentTransactions => 'Recent Transactions';

  @override
  String get recipient => 'Recipient';

  @override
  String get recommended => 'Recommended';

  @override
  String get recordPayment => 'Record Payment';

  @override
  String get recurringAutoCalcToggle => 'Auto-calculate outstanding';

  @override
  String get recurringAutoPayHint =>
      'When due, a transaction is created automatically.';

  @override
  String get recurringCarryForwardToggle => 'Carry forward missed payments';

  @override
  String get recurringCategoryLabel => 'Category';

  @override
  String get recurringEditSubscription => 'Edit Subscription';

  @override
  String get recurringEditTooltip => 'Edit subscription';

  @override
  String get recurringFrequencyLabel => 'Frequency';

  @override
  String get recurringFrequencyMonthly => 'Monthly';

  @override
  String get recurringFrequencyWeekly => 'Weekly';

  @override
  String get recurringFrequencyYearly => 'Yearly';

  @override
  String get recurringInterestLabel => 'Interest rate';

  @override
  String get recurringInterestRate => 'Interest rate';

  @override
  String get recurringInterestRateHint => 'e.g. 12 for 12% annual';

  @override
  String get recurringKindBill => 'Bill';

  @override
  String get recurringKindCreditCard => 'Credit card';

  @override
  String get recurringKindLoanEmi => 'Loan EMI';

  @override
  String recurringLiabilityDue(String amount) {
    return '$amount in liability payments due';
  }

  @override
  String get recurringManualPayHint =>
      'Remind me when due — I\'ll mark it paid manually.';

  @override
  String get recurringNameLabel => 'Name (e.g. Netflix)';

  @override
  String get recurringNewSubscription => 'New Subscription';

  @override
  String get recurringNextPaymentLabel => 'Next Payment:';

  @override
  String get recurringOutstandingHint =>
      'What you still owe. Shown separately; it is not an expense this month.';

  @override
  String get recurringOutstandingLabel => 'Outstanding balance';

  @override
  String get recurringPaidLabel => 'PAID';

  @override
  String get recurringPausedLabel => 'PAUSED';

  @override
  String get recurringPendingLabel => 'PENDING';

  @override
  String get recurringRequired => 'Required';

  @override
  String get recurringSaveFailed => 'Failed to save. Please try again.';

  @override
  String get recurringTermLabel => 'Term (months)';

  @override
  String get recurringTypeLabel => 'Type';

  @override
  String get referralCODE => 'YOUR REFERRAL CODE';

  @override
  String get reject => 'Reject';

  @override
  String get reload => 'Reload';

  @override
  String get remove => 'Remove';

  @override
  String get removeEntry => 'Remove entry?';

  @override
  String get removeEntry2 => 'Remove this entry?';

  @override
  String get removeLoan => 'Remove Loan';

  @override
  String get removeLoanItsLinkedRecurring =>
      'This will remove the loan and its linked recurring payment (if any).';

  @override
  String get removePolicy => 'Remove this policy?';

  @override
  String get removeProperty => 'Remove this property?';

  @override
  String get removeVehicle => 'Remove this vehicle?';

  @override
  String get repaymentHistory => 'Repayment History';

  @override
  String get repaymentsRecordedYet => 'No repayments recorded yet.';

  @override
  String get requestReviewedAdminNotifiedOnce =>
      'Your request will be reviewed by the admin. You will be notified once approved.';

  @override
  String get restore => 'Restore';

  @override
  String get restoreData => 'Restore Data';

  @override
  String restoreFailed(String error) {
    return 'Restore failed: $error';
  }

  @override
  String get restorePurchases => 'Restore Purchases';

  @override
  String restoredFromBackup(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Restored $count transactions',
      one: 'Restored 1 transaction',
    );
    return '$_temp0 from backup';
  }

  @override
  String restoredFromPreservedBackup(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Restored $count transactions',
      one: 'Restored 1 transaction',
    );
    return '$_temp0 from backup — the preserved pre-deletion copy';
  }

  @override
  String get retry => 'Retry';

  @override
  String get salaryDetected => 'Salary Detected';

  @override
  String get save => 'Save';

  @override
  String get save33 => 'SAVE 33%';

  @override
  String get saveChanges => 'Save Changes';

  @override
  String get savePdf => 'Save PDF';

  @override
  String get saveSettings => 'Save Settings';

  @override
  String get saveTRANSACTION => 'SAVE TRANSACTION';

  @override
  String get savedLocally => 'Saved locally';

  @override
  String get savingRate => 'Saving rate';

  @override
  String get savingsChallenges => 'Savings Challenges';

  @override
  String get savingsTarget => 'Savings Target';

  @override
  String get scanAgain => 'Scan Again';

  @override
  String get scanQR => 'Scan QR';

  @override
  String get scannedTextSave => 'No scanned text to save.';

  @override
  String get securityPrivacy => 'Security & Privacy';

  @override
  String get selectCategory => 'Select Category';

  @override
  String get selectCategory2 => 'Select category';

  @override
  String get selectCategoryError => 'Select a category';

  @override
  String get selectColumn => 'Select Column';

  @override
  String get selectCurrency => 'Select Currency';

  @override
  String get selectGender => 'Select Gender';

  @override
  String get selectSubscriptionViewDetails =>
      'Select a subscription to view details';

  @override
  String get selectTransactionViewDetails =>
      'Select a transaction to view details';

  @override
  String get send => 'Send';

  @override
  String get sendMoney => 'Send Money';

  @override
  String get sender => 'Sender';

  @override
  String get sent => 'Sent';

  @override
  String get setAgeFirst => 'Set Your Age First';

  @override
  String get setBudgetStep => '2. Set Monthly Budget';

  @override
  String get setSavingsPurchaseGoalTrack =>
      'Set a savings or purchase goal\\nand track your progress.';

  @override
  String get settings => 'Settings';

  @override
  String get share => 'Share';

  @override
  String get shareReport => 'Share Report';

  @override
  String shareScreenshotFailed(Object error) {
    return 'Failed to share screenshot: $error';
  }

  @override
  String get shareSetAsideBeforeAI =>
      'This share is set aside before your AI Insights daily spending limit is calculated.';

  @override
  String get signConventionError => 'Sign Convention Error';

  @override
  String get signCorrected => 'Sign corrected';

  @override
  String get skip => 'Skip';

  @override
  String get skipPayment => 'Skip this Payment';

  @override
  String get skipPayment2 => 'Skip this payment?';

  @override
  String get smartMode => 'Smart Mode';

  @override
  String get smartModeVisibilityFollowsAge =>
      'Smart Mode is on — visibility follows your age recommendations. Turn it off to customize manually.';

  @override
  String get smartSuggestions => 'Smart Suggestions';

  @override
  String get smsPermissionPreviouslyDeniedPlease =>
      'SMS permission was previously denied. Please enable \"SMS\" permission in app settings to import transactions.';

  @override
  String get smsPermissionRequired => 'SMS Permission Required';

  @override
  String get smsTransactionsMatchingKeywordAuto =>
      'SMS transactions matching any keyword are auto-tagged to that category. Grey chips are defaults (read-only).';

  @override
  String get spendingHeatmap => 'Spending Heatmap';

  @override
  String get spendingPersonality => 'Your Spending Personality';

  @override
  String get spentOtherItems => 'Spent on other items';

  @override
  String get splashContinue => 'Continue';

  @override
  String get splashGetStarted => 'Get Started';

  @override
  String get splashHeadlineFillWallet => 'Fill Your Wallet';

  @override
  String get splashHeadlineSaveMoney => 'Save your Money';

  @override
  String get splashHeadlineTrackExpenses => 'Track Your Expenses';

  @override
  String get splashLetsStart => 'Let\'s Start';

  @override
  String get splashSubtitleFillWallet =>
      'Take control of your earnings by working smarter and building your own success story.';

  @override
  String get splashSubtitleSaveMoney =>
      'Discover smart ways to manage your finances and grow your savings—start making your money work for you, effortlessly and securely.';

  @override
  String get splashSubtitleTrackExpenses =>
      'Monitor your spending habits effortlessly and take control of your financial goals in real time.';

  @override
  String get splitBill => 'Split a Bill';

  @override
  String get start => 'Start';

  @override
  String get startChallenge => 'Start Challenge';

  @override
  String get startFirstChallenge => 'Start your first challenge 🎯';

  @override
  String get startTracking => 'Start Tracking';

  @override
  String get status => 'Status';

  @override
  String get submitVerification => 'Submit for Verification';

  @override
  String get subscriptionDataFound => 'Subscription data not found';

  @override
  String get subscriptionDetails => 'Subscription Details';

  @override
  String get subscriptionFound => 'Subscription not found';

  @override
  String get subscriptionsYet => 'No subscriptions yet';

  @override
  String get success => 'Success';

  @override
  String get suggestedRules => 'Suggested Rules';

  @override
  String get suggestionsYetAddDataGet =>
      'No suggestions yet. Add data to get insights!';

  @override
  String get superchargeFinancialControlPremiumFeat =>
      'Supercharge your financial control with premium features designed for growth.';

  @override
  String get sureWantCancelLoseAccess =>
      'Are you sure you want to cancel? You will lose access to Pro features at the end of the billing period.';

  @override
  String get sureWantDeleteSubscriptionPast =>
      'Are you sure you want to delete this subscription? Past transactions will remain, but future reminders will stop.';

  @override
  String get sureWantDeleteTransaction =>
      'Are you sure you want to delete this transaction?';

  @override
  String get tabAll => 'All';

  @override
  String get tabIncome => 'Income';

  @override
  String get tabOutcome => 'Outcome';

  @override
  String get tapAddFirstEntry => 'Tap + to add your first entry';

  @override
  String get tapResolve => 'Tap to resolve';

  @override
  String get tapTrackCardOutstanding => 'Tap + to track your card outstanding';

  @override
  String get tapTrackLifeInsuranceULIPs =>
      'Tap + to track life insurance and ULIPs';

  @override
  String get tapTrackRealEstate => 'Tap + to track your real estate';

  @override
  String get tapTrackVehicles => 'Tap + to track your vehicles';

  @override
  String get tax => 'Tax';

  @override
  String get taxSummaryPDF => 'Tax Summary PDF';

  @override
  String get theseNonBillExpensesRent =>
      'These are your non-bill expenses. Rent, EMIs, bills, subscriptions and other fixed payments are excluded — open the excluded list below to see them.';

  @override
  String get today => 'Today';

  @override
  String get topMerchants => 'Top Merchants';

  @override
  String get total => 'Total';

  @override
  String get totalNetWorth => 'Total Net Worth';

  @override
  String get totalOutstanding => 'Total Outstanding';

  @override
  String get trackNetflixRentSpotifyEtc => 'Track Netflix, Rent, Spotify, etc.';

  @override
  String get trackingOnly => 'Tracking only';

  @override
  String get transactionAlreadyImportedCreateDuplic =>
      'This transaction was already imported. Create a duplicate?';

  @override
  String get transactionAudit => 'Transaction Audit';

  @override
  String get transactionDetails => 'Transaction Details';

  @override
  String get transactionFailed => 'Transaction Failed!';

  @override
  String get transactionHistoryTitle => 'Transaction History';

  @override
  String get transactionIDShownUPIApp =>
      'The transaction ID is shown in your UPI app after payment.';

  @override
  String get transactionId => 'Transaction ID';

  @override
  String get transactionPdfFooter => 'Generated using Money Control App';

  @override
  String get transactionReceipt => 'Transaction Receipt';

  @override
  String get transactions => 'Transactions';

  @override
  String get transactionsFound => 'No transactions found.';

  @override
  String get typeUPIIDInstead => 'Type UPI ID instead';

  @override
  String get uncategorized => 'Uncategorized';

  @override
  String get unknown => 'Unknown';

  @override
  String get unknownRecipient => 'Unknown';

  @override
  String get unlockProAccess => 'Unlock Pro Access';

  @override
  String get updateDueDateCreatingTransaction =>
      'This will update the due date and creating a transaction record.';

  @override
  String get updateValueOrTarget => 'Update Value / Target';

  @override
  String get upgradeProNow => 'Upgrade to Pro Now';

  @override
  String get upgradeRequestCurrentlyUnderReview =>
      'Your upgrade request is currently under review by the administration. You will be notified once your account is upgraded to Pro.';

  @override
  String get upiID => 'Your UPI ID';

  @override
  String get upiQRCodeTryAgain => 'Not a UPI QR code — try again';

  @override
  String get userLogged => 'User not logged in';

  @override
  String get usersAskedPayUPIID =>
      'Users will be asked to pay this UPI ID and enter the resulting transaction ID.';

  @override
  String get usersFound => 'No users found.';

  @override
  String get vehicles => 'Vehicles';

  @override
  String get vehicles2 => 'Your Vehicles';

  @override
  String get vehiclesAdded => 'No vehicles added';

  @override
  String get verificationProgress => 'Verification In Progress';

  @override
  String get viewAdvancedCategoryTrends => 'View Advanced Category Trends';

  @override
  String get visibleAssets => 'No visible assets';

  @override
  String get wealthAddCustomAsset => 'Add Custom Asset';

  @override
  String get wealthAutoCalculated => 'Auto-calculated';

  @override
  String get wealthBuilder => 'Wealth Builder';

  @override
  String get wealthBuilderPersonalisesEveryTarget =>
      'Wealth Builder personalises every target — emergency fund, equity allocation, retirement corpus — based on your age.\\n\\nAdd your date of birth in your profile to get started.';

  @override
  String get wealthCalculatedBasis => 'Calculated based on expenses & age';

  @override
  String get wealthCcMonthlyInterest => 'CC interest/mo @36%';

  @override
  String wealthCoverage(Object amount) {
    return 'Coverage: $amount';
  }

  @override
  String get wealthCurrentBankBalance => 'Current Bank Balance';

  @override
  String get wealthCurrentMonthlyExpense => 'Current monthly expense';

  @override
  String get wealthCurrentValue => 'Current Value';

  @override
  String get wealthCustomAsset => 'Custom Asset';

  @override
  String get wealthCustomAssets => 'Custom Assets';

  @override
  String wealthCustomModeAge(Object age) {
    return 'Custom Mode · Age $age';
  }

  @override
  String get wealthEnterExpense => 'Enter expense';

  @override
  String get wealthFdProjected1Yr => 'FD 1yr @7%';

  @override
  String get wealthGroupAlternativeAssets => 'Alternative Assets';

  @override
  String get wealthGroupEquityAndGrowth => 'Equity & Growth';

  @override
  String get wealthGroupLiabilities => 'Liabilities';

  @override
  String get wealthGroupLiquidAndFixedIncome => 'Liquid & Fixed Income';

  @override
  String get wealthGroupPhysicalAssets => 'Physical Assets';

  @override
  String get wealthGroupProtectionAndBusiness => 'Protection & Business';

  @override
  String get wealthGroupRetirement => 'Retirement';

  @override
  String get wealthIdealAnnualIncome => 'Ideal Annual Income';

  @override
  String get wealthIdealMonthlyIncome => 'Ideal Monthly Income';

  @override
  String wealthIncludesSavings(String amount) {
    return 'incl. savings of $amount /mo';
  }

  @override
  String get wealthLeaveEmptyAutoAverage =>
      'Leave empty to use auto-calculated average';

  @override
  String wealthLoanCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count loans',
      one: '1 loan',
    );
    return '$_temp0';
  }

  @override
  String wealthManualTarget(Object amount) {
    return 'Manual target: $amount';
  }

  @override
  String get wealthMonthlyExpense => 'Monthly Expense';

  @override
  String get wealthMonthlyExpenseBasis => 'Monthly Expense Basis';

  @override
  String get wealthPfProjected1Yr => 'PF 1yr @7.1%';

  @override
  String get wealthPhaseAdvanced => 'Advanced';

  @override
  String get wealthPhaseAdvancedSubtitle =>
      'Diversifiers for when your foundation is solid.';

  @override
  String get wealthPhaseBuildWealth => 'Build wealth';

  @override
  String get wealthPhaseBuildWealthSubtitle =>
      'Long-term growth and retirement accumulation for the long run.';

  @override
  String wealthPhaseHeading(Object name, Object phase) {
    return 'Phase $phase · $name';
  }

  @override
  String get wealthPhaseStartHere => 'Start here';

  @override
  String get wealthPhaseStartHereSubtitle =>
      'Emergency fund, protection and paying off debt come first.';

  @override
  String get wealthRecommendedForYou => 'Recommended for You';

  @override
  String get wealthSetOwnGoal => 'Set your own goal — leave empty for formula';

  @override
  String wealthSmartModeAge(Object age) {
    return 'Smart Mode · Age $age';
  }

  @override
  String wealthSuggested(Object amount) {
    return 'Suggested: $amount';
  }

  @override
  String wealthSuggestedCoverage(Object amount) {
    return 'Suggested coverage: $amount';
  }

  @override
  String get wealthTapToManage => 'Tap to manage';

  @override
  String get wealthTapToUpdate => 'Tap to update';

  @override
  String wealthTarget(Object amount) {
    return 'Target: $amount';
  }

  @override
  String get wealthTargetGoalFormula => 'Target Goal (Formula)';

  @override
  String get wealthTargetGoalManual => 'Target Goal (Manual)';

  @override
  String get wealthTypicalIncomeArea => 'Typical income in your area';

  @override
  String get wealthUpdateExpense => 'Update Expense';

  @override
  String get wealthUpdateMonthlyExpense => 'Update Monthly Expense';

  @override
  String wealthUpdateTitle(Object title) {
    return 'Update $title';
  }

  @override
  String get wealthValue => 'Value';

  @override
  String get wealthYouEarnToday => 'You earn today';

  @override
  String get wealthYourAssets => 'Your Assets';

  @override
  String get wealthsync => '💰 WealthSync';

  @override
  String get wealthsyncNeedsCameraAccessScan =>
      'WealthSync needs camera access to scan UPI QR codes. Open Settings to grant it.';

  @override
  String get wealthsyncWeb => 'WealthSync Web';

  @override
  String get welcomeBack => 'Welcome back,';

  @override
  String welcomeUser(Object name) {
    return 'Welcome, $name';
  }

  @override
  String get whatShouldEarnStayTrack => 'What you should earn to stay on track';

  @override
  String get whenFriendSignsUpCode =>
      'When a friend signs up with your code, you both get +30 days of Pro — and every additional friend adds 30 more.';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get emergencyFundTitle => 'Emergency Fund';

  @override
  String get emergencyFundSubtitle => 'Six months of income as a safety net';

  @override
  String get emergencyFundCreatePrompt => 'Create Emergency Fund?';

  @override
  String get emergencyFundCreateBody =>
      'Your balance is below 6× your monthly income. Create an emergency fund goal to reserve this money?';

  @override
  String get emergencyFundCreateConfirm => 'Create';

  @override
  String get emergencyFundCreateSkip => 'Not now';

  @override
  String get emergencyFundOptIn => 'Emergency Fund';

  @override
  String get emergencyFundOptInSubtitle =>
      'Auto-create a 6-month income savings goal';

  @override
  String get emergencyFundReserved => 'Reserved for emergency fund';

  @override
  String get emergencyFundReached => 'Emergency fund target reached';
}
