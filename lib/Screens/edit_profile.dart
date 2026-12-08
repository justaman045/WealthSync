import 'package:money_control/l10n/app_localizations.dart';
import 'package:money_control/Components/profile_avatar.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:money_control/Controllers/profile_controller.dart';
import 'package:money_control/Controllers/tutorial_controller.dart';
import 'package:money_control/Services/error_handler.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Config/app_strings.dart';
import 'package:money_control/Utils/display_name.dart';
import 'package:money_control/Utils/profile_update.dart';
import 'package:money_control/Utils/responsive.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final ProfileController _profileController;
  final _auth = FirebaseAuth.instance;
  final _firestore = FirebaseFirestore.instance;

  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  DateTime? _dob;
  String? _gender;

  // The dropdown only offers these; a legacy/unknown stored value must not be
  // passed to DropdownButton.value (it asserts when absent from items).
  static const Set<String> _validGenders = {
    'male',
    'female',
    'other',
    'prefer_not_to_say',
  };

  bool _isLoading = false;

  /// Controllers the user has typed into since the screen opened.
  ///
  /// `_loadUserData` is async and can land *after* typing starts on a slow
  /// connection. Overwriting the controllers there silently discarded the edit,
  /// and the following save wrote the prefilled value back — so a rename looked
  /// like a no-op (the E2E rename flow caught exactly that). Prefill therefore
  /// skips any controller in this set, and only adopts a stored `dob`/`gender`
  /// while those are still unset.
  final Set<TextEditingController> _edited = {};

  void _prefill(TextEditingController controller, String? value) {
    if (_edited.contains(controller)) return;
    final next = value ?? '';
    if (controller.text == next) return;
    controller.text = next;
  }

  // Fetch Firestore data for the current user
  Future<void> _loadUserData() async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      final doc = await _firestore.collection('users').doc(user.email).get();
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;

        if (mounted) {
          setState(() {
            // Google accounts used to store only `displayName`, so a missing
            // `firstName` is not a blank field — split the display name instead
            // of dumping all of it into First name and persisting that on save.
            final storedFirst =
                (data['firstName'] as String?)?.trim() ?? '';
            final storedLast = (data['lastName'] as String?)?.trim() ?? '';
            final fallback = splitDisplayName(user.displayName);
            _prefill(
              _firstNameController,
              storedFirst.isNotEmpty ? storedFirst : fallback.firstName,
            );
            _prefill(
              _lastNameController,
              storedLast.isNotEmpty
                  ? storedLast
                  : (storedFirst.isNotEmpty ? '' : fallback.lastName),
            );
            _prefill(_phoneController, data['phone']?.toString());
            _prefill(_addressController, data['address']?.toString());
            final rawGender = data['gender'] as String?;
            _gender ??= _validGenders.contains(rawGender) ? rawGender : null;

            final dob = data['dob'];
            if (dob is Timestamp) {
              _dob ??= dob.toDate();
            }
          });
        }
      }
    } catch (e) {
      debugPrint("Error loading user data: $e");
    }
  }

  Future<void> _saveUserData() async {
    final user = _auth.currentUser;
    if (user == null) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    try {
      // Merge keeps every field the form does not own. dob/age are omitted
      // (not written as null) when the picker is empty, so an age captured
      // elsewhere survives a rename — see buildProfileUpdate.
      final fields = buildProfileUpdate(
        firstName: _firstNameController.text,
        lastName: _lastNameController.text,
        phone: _phoneController.text,
        address: _addressController.text,
        gender: _gender,
        dob: _dob,
        age: _dob == null ? null : _calculateAge(_dob!),
      );
      fields['email'] = user.email; // auto from auth
      fields['updatedAt'] = FieldValue.serverTimestamp();
      await _firestore
          .collection('users')
          .doc(user.email)
          .set(fields, SetOptions(merge: true)); // keep existing fields

      if (mounted && !TutorialController.isTestMode) {
        ErrorHandler.showSuccess("Profile updated successfully");
      }
      if (mounted) setState(() => _isLoading = false);
      await _profileController.refreshFromFirestore();
    } catch (e) {
      debugPrint("Error saving user data: $e");
      if (mounted) setState(() => _isLoading = false);

      ErrorHandler.showError("Error saving profile: $e");
    }
  }

  @override
  void initState() {
    super.initState();
    if (!Get.isRegistered<ProfileController>()) {
      Get.put(ProfileController());
    }
    _profileController = Get.find<ProfileController>();
    _loadUserData();
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = _auth.currentUser;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark ? AppColors.darkGradient : AppColors.lightGradient,
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          titleSpacing: 0,
          iconTheme: IconThemeData(
            color: isDark ? Colors.white : AppColors.lightTextPrimary,
          ),
          title: Text(
            AppLocalizations.of(context)!.editProfile,
            style: AppType.titleMedium(isDark ? Colors.white : AppColors.lightTextPrimary),
          ),
          leading: IconButton(
            icon: Icon(
              Icons.arrow_back_ios,
              size: 19.sp,
              color: isDark ? Colors.white : AppColors.lightTextPrimary,
            ),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          centerTitle: true,
        ),
        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: Responsive.contentMaxWidth(context),
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: 20.w,
                      vertical: 10.h,
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          SizedBox(height: 20.h),

                          // Avatar with Glow. No upload affordance: Cloud
                          // Storage requires the Blaze plan, so the picture is
                          // whatever the sign-in provider supplies (Google's
                          // photoURL) or the bundled placeholder asset.
                          Obx(() {
                            final url = _profileController.photoURL.value;
                            return Hero(
                              tag: 'profile_pic',
                              child: Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.primary.withValues(
                                        alpha: 0.3,
                                      ),
                                      blurRadius: 20.w,
                                      spreadRadius: 2.w,
                                    ),
                                  ],
                                ),
                                child: AppAvatar(url: url, size: 100.r),
                              ),
                            );
                          }),

                          SizedBox(height: 40.h),

                          // Editable fields
                          _buildGlassTextField(
                            label: "First Name",
                            fieldKey: const ValueKey('edit_profile_first_name'),
                            controller: _firstNameController,
                            isDark: isDark,
                            validator: (value) {
                              final v = value?.trim() ?? '';
                              if (v.isEmpty) return "First name is required";
                              if (v.length > 50) return "Max 50 characters";
                              return null;
                            },
                          ),
                          _buildGlassTextField(
                            label: "Last Name",
                            fieldKey: const ValueKey('edit_profile_last_name'),
                            controller: _lastNameController,
                            isDark: isDark,
                            validator: (value) {
                              final v = value?.trim() ?? '';
                              if (v.length > 50) return "Max 50 characters";
                              return null;
                            },
                          ),
                          _buildDatePickerField(
                            key: const ValueKey('edit_profile_dob'),
                            label: "Date of Birth",
                            selectedDate: _dob,
                            isDark: isDark,
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: _dob ?? DateTime(2000),
                                firstDate: DateTime(1900),
                                lastDate: DateTime.now(),
                                builder: (context, child) {
                                  final isDark = Get.isDarkMode;
                                  return Theme(
                                    data: Theme.of(context).copyWith(
                                      colorScheme: isDark
                                          ? const ColorScheme.dark(
                                              primary: AppColors.secondary,
                                              onPrimary: Colors.black,
                                              surface: AppColors.darkSurface,
                                              onSurface:
                                                  AppColors.darkTextPrimary,
                                            )
                                          : const ColorScheme.light(
                                              primary: AppColors.primary,
                                              onPrimary: Colors.white,
                                              surface: AppColors.lightSurface,
                                              onSurface:
                                                  AppColors.lightTextPrimary,
                                            ),
                                      dialogTheme: DialogThemeData(
                                        backgroundColor: isDark
                                            ? AppColors.darkSurface
                                            : AppColors.lightSurface,
                                      ),
                                    ),
                                    child: child!,
                                  );
                                },
                              );
                              if (picked != null && mounted) {
                                setState(() => _dob = picked);
                              }
                            },
                          ),
                          // Show Age separately if needed, or integrated into the label above?
                          // User said "only dob is visible to the user".
                          // But also "getting the dob ... then calculating the age".
                          // I'll show Age as a read-only info snippet below DOB or inside it.
                          if (_dob != null)
                            Padding(
                              padding: EdgeInsets.only(bottom: 20.h),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  "Age: ${_calculateAge(_dob!)} years",
                                  style: AppType.titleSmall(AppColors.primary),
                                ),
                              ),
                            ),
                          _buildGenderPicker(isDark: isDark),
                          _buildGlassTextField(
                            label: "Email",
                            fieldKey: const ValueKey('edit_profile_email'),
                            value: user?.email ?? '',
                            enabled: false,
                            isDark: isDark,
                          ),
                          _buildGlassTextField(
                            label: "Phone Number",
                            fieldKey: const ValueKey('edit_profile_phone'),
                            controller: _phoneController,
                            isDark: isDark,
                            validator: (value) {
                              final v = value?.trim() ?? '';
                              if (v.isEmpty) return null;
                              if (!RegExp(r'^\+?\d{6,13}$').hasMatch(v)) {
                                return "Enter a valid phone number";
                              }
                              return null;
                            },
                          ),
                          _buildGlassTextField(
                            label: "Address",
                            fieldKey: const ValueKey('edit_profile_address'),
                            controller: _addressController,
                            isDark: isDark,
                            validator: (value) {
                              final v = value?.trim() ?? '';
                              if (v.length > 200) return "Max 200 characters";
                              return null;
                            },
                          ),

                          SizedBox(height: 32.h),

                          // Save Button
                          GestureDetector(
                            onTap: _saveUserData,
                            child: Container(
                              width: double.infinity,
                              height: 56.h,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    AppColors.primary,
                                    AppColors.primary,
                                  ],
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                ),
                                borderRadius: BorderRadius.circular(28.r),
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.primary.withValues(
                                      alpha: 0.4,
                                    ),
                                    blurRadius: 15.w,
                                    offset: Offset(0, 8.w),
                                  ),
                                ],
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                AppStrings.saveChanges,
                                style: AppType.titleMedium(Colors.white),
                              ),
                            ),
                          ),

                          SizedBox(height: 20.h),

                          // Change Password
                          SizedBox(
                            width: double.infinity,
                            height: 56.h,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side: BorderSide(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.3)
                                      : AppColors.lightBorder,
                                  width: 1.5,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(28.r),
                                ),
                              ),
                              onPressed: () async {
                                final email = user?.email;
                                if (email != null) {
                                  await _auth.sendPasswordResetEmail(
                                    email: email,
                                  );
                                  ErrorHandler.showSuccess(
                                    'Password reset link sent to your email',
                                  );
                                }
                              },
                              child: Text(
                                AppLocalizations.of(context)!.changePassword,
                                style: AppType.labelLarge(isDark
                                      ? Colors.white
                                      : AppColors.lightTextPrimary),
                              ),
                            ),
                          ),

                          SizedBox(height: 30.h),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildGlassTextField({
    required String label,
    Key? fieldKey,
    TextEditingController? controller,
    String? value,
    bool enabled = true,
    bool isDark = true,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppType.titleSmall(isDark ? Colors.white70 : AppColors.lightTextSecondary),
        ),
        SizedBox(height: 8.h),
        Container(
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.grey.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16.r),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.1)
                  : Colors.grey.withValues(alpha: 0.2),
            ),
          ),
          child: TextFormField(
            key: fieldKey,
            controller: controller,
            enabled: enabled,
            onChanged: controller == null
                ? null
                : (_) => _edited.add(controller),
            initialValue: controller == null ? value ?? '' : null,
            validator: enabled ? validator : null,
            style: AppType.bodyLarge(enabled
                  ? (isDark ? Colors.white : AppColors.lightTextPrimary)
                  : (isDark ? Colors.white38 : AppColors.lightTextSecondary)),
            decoration: InputDecoration(
              contentPadding: EdgeInsets.symmetric(
                horizontal: 16.w,
                vertical: 16.h,
              ),
              border: InputBorder.none,
              focusedBorder: InputBorder.none,
              enabledBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              hintStyle: AppType.bodyLarge(isDark ? Colors.white24 : AppColors.lightTextTertiary),
            ),
          ),
        ),
        SizedBox(height: 20.h),
      ],
    );
  }

  Widget _buildGenderPicker({required bool isDark}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppLocalizations.of(context)!.gender,
          style: AppType.titleSmall(isDark ? Colors.white70 : AppColors.lightTextSecondary),
        ),
        SizedBox(height: 8.h),
        Container(
          padding: EdgeInsets.symmetric(horizontal: 16.w),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.grey.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16.r),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.1)
                  : Colors.grey.withValues(alpha: 0.2),
            ),
          ),
          child: DropdownButton<String>(
            value: _gender,
            isExpanded: true,
            underline: const SizedBox.shrink(),
            icon: Icon(
              Icons.arrow_drop_down_rounded,
              color: isDark ? Colors.white70 : AppColors.lightTextSecondary,
            ),
            dropdownColor: isDark
                ? AppColors.darkSurface
                : AppColors.lightSurface,
            style: AppType.bodyLarge(isDark ? Colors.white : AppColors.lightTextPrimary),
            items: [
              DropdownMenuItem(value: 'male', child: Text(AppLocalizations.of(context)!.male)),
              DropdownMenuItem(value: 'female', child: Text(AppLocalizations.of(context)!.female)),
              DropdownMenuItem(value: 'other', child: Text(AppLocalizations.of(context)!.other)),
              DropdownMenuItem(
                value: 'prefer_not_to_say',
                child: Text(AppLocalizations.of(context)!.preferSay),
              ),
            ],
            onChanged: (val) {
              setState(() => _gender = val);
            },
            hint: Text(
              AppLocalizations.of(context)!.selectGender,
              style: AppType.bodyLarge(isDark ? Colors.white38 : AppColors.lightTextSecondary),
            ),
          ),
        ),
        SizedBox(height: 20.h),
      ],
    );
  }

  Widget _buildDatePickerField({
    Key? key,
    required String label,
    required DateTime? selectedDate,
    required VoidCallback onTap,
    bool isDark = true,
  }) {
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppType.titleSmall(isDark ? Colors.white70 : AppColors.lightTextSecondary),
        ),
        SizedBox(height: 8.h),
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 16.h),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.05)
                  : Colors.grey.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16.r),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.1)
                    : Colors.grey.withValues(alpha: 0.2),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  selectedDate != null
                      ? "${selectedDate.day}/${selectedDate.month}/${selectedDate.year}"
                      : "Select Date",
                  style: AppType.bodyLarge(selectedDate != null
                        ? (isDark ? Colors.white : AppColors.lightTextPrimary)
                        : (isDark
                              ? Colors.white38
                              : AppColors.lightTextSecondary)),
                ),
                Icon(
                  Icons.calendar_today_rounded,
                  color: isDark ? Colors.white70 : AppColors.lightTextSecondary,
                  size: 20.sp,
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 20.h),
      ],
    );
  }

  int _calculateAge(DateTime dob) {
    final now = DateTime.now();
    int age = now.year - dob.year;
    if (now.month < dob.month ||
        (now.month == dob.month && now.day < dob.day)) {
      age--;
    }
    return age;
  }
}
