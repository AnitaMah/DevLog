import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:dev_log/models/user_model.dart';
import 'package:dev_log/theme/app_theme.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';

import 'package:dev_log/helpers/image_sanitizer.dart';
import 'package:dev_log/helpers/picked_file_validation.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final Box<UserModel> usersBox = Hive.box<UserModel>('userBox');
  late UserModel _user;
  late TextEditingController _nameController;
  late TextEditingController _emailController;
  File? _selectedAvatar;

  @override
  void initState() {
    super.initState();

    // Безпечна ініціалізація
    if (usersBox.isNotEmpty) {
      _user = usersBox.getAt(0)!;
    } else {
      _user = UserModel(name: "User", email: "user@example.com");
      usersBox.add(_user);
    }

    _nameController = TextEditingController(text: _user.name);
    _emailController = TextEditingController(text: _user.email);

    // Перевірка, чи файл існує за шляхом
    _selectedAvatar = (_user.avatarPath.isNotEmpty && _user.avatarPath != 'assets/images/default_avatar.png')
        ? File(_user.avatarPath)
        : null;
  }

  Future<void> _pickAvatar() async {
    final pickedFile = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (pickedFile == null) return;

    try {
      await validatePickedImage(pickedFile);
      final sanitizedPath = await sanitizeAndStoreImage(pickedFile.path);
      if (mounted) setState(() => _selectedAvatar = File(sanitizedPath));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _saveProfile() async {
    final name = _nameController.text.trim();
    _user.name = name.isEmpty ? _user.name : name;
    _user.email = _emailController.text.trim();
    if (_selectedAvatar != null) {
      _user.avatarPath = _selectedAvatar!.path;
    }
    // Wait for the write to actually land before navigating away, instead
    // of firing it and popping immediately - matches every other save flow
    // in the app (notes, modules, theme preference).
    await _user.save();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                icon: Icon(Icons.arrow_back, color: AppColors.textPrimary),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            GestureDetector(
              onTap: _pickAvatar,
              child: CircleAvatar(
                radius: 50,
                backgroundColor: AppColors.cardBackground,
                backgroundImage: _selectedAvatar != null ? FileImage(_selectedAvatar!) : null,
                child: _selectedAvatar == null
                    ? Icon(Icons.person, size: 50, color: AppColors.textDisabled)
                    : null,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            _buildTextField(_nameController, "Name"),
            const SizedBox(height: AppSpacing.md),
            _buildTextField(_emailController, "Email"),
            const SizedBox(height: AppSpacing.xxl),
            ElevatedButton(
              onPressed: _saveProfile,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
              child: const Text(
                "Save Changes",
                style: TextStyle(color: AppColors.accentOnColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Виправлений метод (без зайвої цифри "0")
  Widget _buildTextField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      style: TextStyle(color: AppColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: AppColors.textSecondary),
        filled: true,
        fillColor: AppColors.cardBackground,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
