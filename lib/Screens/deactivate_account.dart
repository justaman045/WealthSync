import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:money_control/Controllers/auth_controller.dart';
import 'package:money_control/Screens/loginscreen.dart';
import 'package:money_control/Services/error_handler.dart';
import 'package:money_control/Services/full_backup_service.dart';
import 'package:money_control/Services/local_backup_service.dart';
import 'package:money_control/Services/user_service.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Components/colors.dart';

class DeactivateAccountScreen extends StatefulWidget {
  const DeactivateAccountScreen({super.key});

  @override
  State<DeactivateAccountScreen> createState() =>
      _DeactivateAccountScreenState();
}

class _DeactivateAccountScreenState extends State<DeactivateAccountScreen> {
  bool processing = false;
  String? error;
  String? success;

  Future<void> _deleteAccount() async {
    // Captured before the deletion: the purge below is keyed by email, and the
    // session the app still holds must not be relied on afterwards.
    final email = FirebaseAuth.instance.currentUser?.email;
    setState(() {
      processing = true;
      error = null;
      success = null;
    });

    try {
      // Hard Delete using UserService
      await UserService().deleteAccount();

      // The account's cloud data is gone, but this device still holds two full
      // copies of it: the transaction mirror and the daily snapshot. Both are
      // keyed by email so a later account could never read them — they would
      // simply linger on the device forever.
      if (email != null && email.isNotEmpty) {
        try {
          await LocalBackupService.clearUserBackup(email);
          await FullBackupService.clearLocalSnapshot(email);
        } catch (e) {
          debugPrint('Local data purge after account deletion: $e');
        }
      }

      // The auth account is gone, but FirebaseAuth still holds the session
      // until it is explicitly signed out. Doing that here (instead of a
      // navigation-only "logout" after a delay) means the app tears the dead
      // session down immediately, so no authenticated screen is left on the
      // stack showing data the user no longer owns.
      //
      // The user-scoped teardown is invoked EXPLICITLY, not left to the auth
      // stream: the delete path is the one place where the account's cloud
      // data is already gone while the in-memory state still is, and a failed
      // or skipped sign-out would leave the previous account's controllers,
      // caches and analytics id alive on a shared device.
      try {
        await AuthController.disposeUserScopedState();
      } catch (e) {
        debugPrint('User-scoped teardown after account deletion: $e');
      }
      try {
        await FirebaseAuth.instance.signOut();
      } catch (e) {
        debugPrint('Sign out after account deletion: $e');
      }

      if (!mounted) return;
      ErrorHandler.showSuccess(
        'Your account has been deleted. You have been logged out.',
      );
      Get.offAll(() => const LoginScreen());
      if (mounted) {
        setState(() => success = "Your account has been deleted.");
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.toString().contains("Security Check")
            ? "Please log out and log in again to confirm deletion."
            : "Failed to delete account: $e";
        processing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final gradientColors = isDark
        ? [
            AppColors.darkBackground,
            AppColors.darkSurface.withValues(alpha: 0.95),
          ]
        : [AppColors.lightBackground, AppColors.lightBorder];

    final textColor = isDark ? Colors.white : AppColors.darkBackground;
    final secondaryTextColor = isDark
        ? Colors.white.withValues(alpha: 0.6)
        : AppColors.darkBackground.withValues(alpha: 0.6);
    final cardColor = isDark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.white.withValues(alpha: 0.6);

    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Colors.white.withValues(alpha: 0.4);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradientColors,
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          title: Text(
            "Delete Account",
            style: AppType.titleMedium(textColor),
          ),
          leading: IconButton(
            icon: Icon(Icons.arrow_back_ios, color: textColor, size: 20.sp),
            onPressed: () => Navigator.of(context).pop(),
          ),
          toolbarHeight: 64.h,
        ),
        body: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: 18.w, vertical: 20.h),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: Responsive.contentMaxWidth(context)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Container(
                padding: EdgeInsets.all(24.w),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(20.r),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.3),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.2 : 0.05,
                      ),
                      blurRadius: 15.w,
                      offset: Offset(0, 5.w),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Container(
                      padding: EdgeInsets.all(16.w),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.delete_forever_rounded,
                        color: AppColors.error,
                        size: 40.sp,
                      ),
                    ),
                    SizedBox(height: 16.h),
                    Text(
                      "Delete Account Permanently?",
                      textAlign: TextAlign.center,
                      style: AppType.titleMedium(textColor),
                    ),
                    SizedBox(height: 12.h),
                    Text(
                      "This action cannot be undone. All your data including transactions, recurring payments, and wealth records will be permanently erased.",
                      textAlign: TextAlign.center,
                      style: AppType.bodySmall(secondaryTextColor),
                    ),
                    if (error != null) ...[
                      SizedBox(height: 16.h),
                      Text(
                        error!,
                        style: AppType.bodySmall(AppColors.error),
                      ),
                    ],
                    if (success != null) ...[
                      SizedBox(height: 16.h),
                      Text(
                        success!,
                        style: AppType.bodySmall(AppColors.success),
                      ),
                    ],
                    SizedBox(height: 30.h),
                    SizedBox(
                      width: double.infinity,
                      height: 52.h,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.error,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(26.r),
                          ),
                          shadowColor: AppColors.error.withValues(alpha: 0.4),
                        ),
                        onPressed: processing
                            ? null
                            : () {
                                showDialog(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    backgroundColor: isDark
                                        ? AppColors.darkSurface
                                        : Colors.white,
                                    title: Text(
                                      "Final Confirmation",
                                      style: TextStyle(color: textColor),
                                    ),
                                    content: Text(
                                      "Are you absolutely sure? This implies permanent data loss.",
                                      style: TextStyle(
                                        color: secondaryTextColor,
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(ctx),
                                        child: Text(
                                          "Cancel",
                                          style: TextStyle(
                                            color: secondaryTextColor,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () async {
                                          Navigator.pop(ctx);
                                          await _deleteAccount();
                                        },
                                        child: const Text(
                                          "DELETE",
                                          style: TextStyle(
                                            color: AppColors.error,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                        child: processing
                            ? SizedBox(
                                width: 24.w,
                                height: 24.w,
                                child: const CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                "Permanently Delete",
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15.sp,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 32.h),
              Center(
                child: Text(
                  "Need help?",
                  style: AppType.titleSmall(secondaryTextColor),
                ),
              ),
              SizedBox(height: 8.h),
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(16.r),
                  border: Border.all(color: borderColor, width: 1),
                ),
                padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 14.h),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.email_outlined,
                      color: secondaryTextColor,
                      size: 20.sp,
                    ),
                    SizedBox(width: 8.w),
                    SelectableText(
                      "work.amanojha30@gmail.com",
                      style: AppType.bodySmall(textColor),
                    ),
                  ],
                ),
              ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
