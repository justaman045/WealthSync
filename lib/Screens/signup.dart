import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:money_control/Components/methods.dart';
import 'package:money_control/Controllers/auth_controller.dart';
import 'package:money_control/Components/glass_container.dart'; // Unified Glass Container
import 'package:money_control/Components/colors.dart'; // App Colors
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Utils/auth_profile_fields.dart';
import 'package:money_control/Utils/auth_error_messages.dart';
import 'package:money_control/Services/error_handler.dart';
import 'package:money_control/Services/app_analytics.dart';
import 'package:money_control/Services/google_auth_service.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  // ================= EMAIL SIGN UP =================
  Future<void> _signUpWithEmail() async {
    if (_isLoading) return;
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Serialize with the app's auth-state handling. createUser signs the new
      // account in straight away; without this the app's unverified-account
      // teardown signs it back out while the calls below are still running.
      AuthController.signupInProgress = true;
      final credential = await _auth.createUserWithEmailAndPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text.trim(),
      );

      final user = credential.user;
      if (user == null) {
        AuthController.signupInProgress = false;
        return;
      }
      final email = user.email;
      if (email == null) {
        AuthController.signupInProgress = false;
        return;
      }
      // Captured up front so the Firestore write below works off the address
      // rather than a `user` that is about to be signed out.
      final uid = user.uid;
      final displayName = _nameController.text.trim();

      await user.updateDisplayName(displayName);
      await user.sendEmailVerification();

      await FirebaseFirestore.instance.collection('users').doc(email).set({
        'name': displayName,
        'email': email,
        'uid': uid,
        'provider': 'email',
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      // The app keeps unverified email accounts signed out (see
      // `_handleAuthChange`), so end the session here — after the setup work —
      // rather than racing it from the auth stream.
      AuthController.signupInProgress = false;
      await _auth.signOut();

      AppAnalytics.log(AnalyticsEvent.signupCompleted, {'method': 'email'});

      if (!mounted) return;
      setState(() => _isLoading = false);

      ErrorHandler.showSuccess('Account created! Please verify your email.');

      await Future.delayed(const Duration(seconds: 2));
      goBack();
    } on FirebaseAuthException catch (e) {
      await _abandonSession();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = friendlyAuthError(e);
      });
    } catch (e) {
      await _abandonSession();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Sign up failed';
      });
    }
  }

  /// Ends a half-finished signup.
  ///
  /// `createUserWithEmailAndPassword` signs the new account in straight away,
  /// so any failure AFTER it (the display-name update, the verification mail,
  /// the Firestore profile write) left a live session behind: the app was
  /// signed in as an unverified user with no Phase-2 controllers, the auth
  /// stream had already dropped the sign-in emission (it is ignored while
  /// `signupInProgress` is set), and the app sat there until the user signed
  /// out by hand. The session is therefore ended explicitly on every failure
  /// path.
  Future<void> _abandonSession() async {
    AuthController.signupInProgress = false;
    try {
      if (_auth.currentUser != null) await _auth.signOut();
    } catch (e) {
      debugPrint('Signup cleanup sign-out failed: $e');
    }
  }

  // ================= GOOGLE SIGN UP =================
  Future<void> _signUpWithGoogle() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Same client (and same forced account picker) as the login screen — see
      // GoogleAuthService. A second client here held a separate cached account.
      final credential =
          await GoogleAuthService.instance.obtainCredential();
      if (credential == null) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        return;
      }

      final userCredential = await _auth.signInWithCredential(credential);
      final user = userCredential.user!;
      // Signing up with an account that already exists just signs it in, so
      // these fields are gated on isNewUser — writing createdAt unconditionally
      // rewrote an existing user's creation time.
      final isNewUser = userCredential.additionalUserInfo?.isNewUser ?? false;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.email)
          .set(
            googleSignupProfileFields(
              email: user.email,
              displayName: user.displayName,
              photoUrl: user.photoURL,
              isNewUser: isNewUser,
              createdAt: FieldValue.serverTimestamp(),
              lastLogin: FieldValue.serverTimestamp(),
            ),
            SetOptions(merge: true),
          );

      if (!mounted) return;
      setState(() => _isLoading = false);
      // Same destination decision as every other sign-in path: a genuinely new
      // account needs setup, an existing one goes straight home instead of
      // being re-onboarded (which merge-writes monthly_budget to 0).
      await AuthController.to.routeAfterSignIn(user);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Google sign-up failed or cancelled';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark ? AppColors.darkGradient : AppColors.lightGradient,
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: Responsive.contentMaxWidth(context)),
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: 24.w),
                child: Column(
                  children: [
                    SizedBox(height: 20.h),
                    _buildHeader(
                          isDark ? Colors.white : AppColors.lightTextPrimary,
                        )
                        .animate()
                        .fadeIn(duration: 600.ms)
                        .slideY(begin: -0.2, end: 0, curve: Curves.easeOutBack),
                    SizedBox(height: 30.h),
                    _buildFormCard(isDark, theme)
                        .animate()
                        .fadeIn(duration: 600.ms, delay: 200.ms)
                        .slideY(begin: 0.1, end: 0, curve: Curves.easeOut),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(Color textColor) {
    return Column(
      children: [
        Icon(Icons.person_add_outlined, size: 70.sp, color: textColor),
        SizedBox(height: 10.h),
        Text(
          "Create Account",
          style: AppType.headlineSmall(textColor),
        ),
        SizedBox(height: 6.h),
        Text(
          "Join Money Control today",
          style: AppType.bodyMedium(textColor.withValues(alpha: 0.6)),
        ),
      ],
    );
  }

  Widget _buildFormCard(bool isDark, ThemeData theme) {
    final textColor = isDark ? Colors.white : AppColors.lightTextPrimary;
    final hintColor = isDark ? Colors.white54 : AppColors.lightTextSecondary;

    return GlassContainer(
      padding: EdgeInsets.all(24.w),
      borderRadius: BorderRadius.circular(24.r),
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            _buildGlassInput(
              controller: _nameController,
              label: "Full Name",
              icon: Icons.person_outline,
              isDark: isDark,
              textColor: textColor,
              hintColor: hintColor,
              validator: (v) =>
                  v != null && v.length >= 2 ? null : 'Invalid name',
            ),
            _buildGlassInput(
              controller: _emailController,
              label: "Email",
              icon: Icons.email_outlined,
              isDark: isDark,
              textColor: textColor,
              hintColor: hintColor,
              validator: (v) =>
                  v != null && v.contains('@') ? null : 'Invalid email',
            ),
            _buildGlassInput(
              controller: _passwordController,
              label: "Password",
              icon: Icons.lock_outline,
              isDark: isDark,
              textColor: textColor,
              hintColor: hintColor,
              obscure: _obscurePassword,
              validator: (v) =>
                  v != null && v.length >= 6 ? null : 'Min 6 chars',
              onVisibilityPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
            _buildGlassInput(
              controller: _confirmPasswordController,
              label: "Confirm Password",
              icon: Icons.lock_outline,
              isDark: isDark,
              textColor: textColor,
              hintColor: hintColor,
              obscure: _obscureConfirmPassword,
              validator: (v) => v == _passwordController.text
                  ? null
                  : 'Passwords do not match',
              onVisibilityPressed: () => setState(
                () => _obscureConfirmPassword = !_obscureConfirmPassword,
              ),
            ),

            if (_errorMessage != null)
              Padding(
                padding: EdgeInsets.only(bottom: 12.h),
                child: Text(
                  _errorMessage!,
                  style: AppType.bodySmall(AppColors.error),
                ),
              ),

            SizedBox(height: 10.h),

            // SIGN UP BUTTON
            Container(
              width: double.infinity,
              height: 52.h,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26.r),
                color: AppColors.primary,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.3),
                    blurRadius: 10.w,
                    offset: Offset(0.w, 4.w),
                  ),
                ],
              ),
              child: ElevatedButton(
                onPressed: _isLoading ? null : _signUpWithEmail,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(26.r),
                  ),
                ),
                child: _isLoading
                    ? SizedBox(
                        width: 24.w,
                        height: 24.w,
                        child: const CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Text(
                        "Sign Up",
                        style: AppType.titleMedium(Colors.white),
                      ),
              ),
            ),

            SizedBox(height: 16.h),

            // GOOGLE SIGN UP
            SizedBox(
              width: double.infinity,
              height: 52.h,
              child: OutlinedButton.icon(
                onPressed: _isLoading ? null : _signUpWithGoogle,
                icon: Icon(Icons.g_mobiledata, size: 28.sp),
                label: Text(
                  "Continue with Google",
                  style: TextStyle(
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark
                      ? Colors.white
                      : AppColors.darkBackground,
                  side: BorderSide(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.2)
                        : Colors.black.withValues(alpha: 0.1),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(26.r),
                  ),
                ),
              ),
            ),

            SizedBox(height: 24.h),

            GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              child: RichText(
                text: TextSpan(
                  text: "Already have an account? ",
                  style: AppType.bodySmall(hintColor),
                  children: [
                    TextSpan(
                      text: "Log In",
                      style: TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGlassInput({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required bool isDark,
    required Color textColor,
    required Color hintColor,
    required String? Function(String?) validator,
    bool obscure = false,
    VoidCallback? onVisibilityPressed,
  }) {
    return Padding(
      padding: EdgeInsets.only(bottom: 16.h),
      child: Container(
        decoration: BoxDecoration(
          color: isDark
              ? Colors.black.withValues(alpha: 0.2)
              : AppColors.lightSurface,
          borderRadius: BorderRadius.circular(16.r),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : AppColors.lightBorder,
          ),
        ),
        child: TextFormField(
          controller: controller,
          obscureText: obscure,
          validator: validator,
          style: TextStyle(color: textColor),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: TextStyle(color: hintColor),
            prefixIcon: Icon(icon, color: hintColor, size: 22.sp),
            suffixIcon: onVisibilityPressed != null
                ? IconButton(
                    icon: Icon(
                      obscure ? Icons.visibility_off : Icons.visibility,
                      color: hintColor,
                    ),
                    onPressed: onVisibilityPressed,
                  )
                : null,
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(
              horizontal: 16.w,
              vertical: 14.h,
            ),
          ),
        ),
      ),
    );
  }
}
