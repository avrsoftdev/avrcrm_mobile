import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

import '../../core/auth/access_control.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/theme/app_theme.dart';
import 'company_profile_repository.dart';

class CompanyProfileScreen extends StatefulWidget {
  const CompanyProfileScreen({super.key, this.repository});

  final CompanyProfileRepository? repository;

  @override
  State<CompanyProfileScreen> createState() => _CompanyProfileScreenState();
}

class _CompanyProfileScreenState extends State<CompanyProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final CompanyProfileRepository _repository;
  late final Map<String, TextEditingController> _controllers;
  CompanyProfile _profile = const CompanyProfile();
  String? _tenantId;
  String? _loadError;
  String? _saveError;
  bool _loading = true;
  bool _saving = false;
  bool _uploadingLogo = false;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? CompanyProfileRepository();
    _controllers = {
      'companyName': TextEditingController(),
      'industry': TextEditingController(),
      'address': TextEditingController(),
      'email': TextEditingController(),
      'phone': TextEditingController(),
      'website': TextEditingController(),
      'pan': TextEditingController(),
      'gstin': TextEditingController(),
      'cin': TextEditingController(),
      'stateCode': TextEditingController(),
      'logoUrl': TextEditingController(),
    };
    _loadProfile();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadProfile() async {
    final user = context.read<AuthProvider>().user;
    if (!AccessControl.isAdmin(user)) {
      setState(() {
        _loading = false;
        _loadError = 'Company profile access is restricted to administrators.';
      });
      return;
    }

    final tenantId = user!.tenantId.trim();
    setState(() {
      _loading = true;
      _loadError = null;
      _tenantId = tenantId;
    });

    try {
      final loaded = await _repository.load(tenantId);
      if (!mounted) return;
      _setProfile(loaded);
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Unable to load the saved company profile: $error';
      });
    }
  }

  void _setProfile(CompanyProfile profile) {
    _profile = profile;
    _controllers['companyName']!.text = profile.companyName;
    _controllers['industry']!.text = profile.industry;
    _controllers['address']!.text = profile.address;
    _controllers['email']!.text = profile.email;
    _controllers['phone']!.text = profile.phone;
    _controllers['website']!.text = profile.website;
    _controllers['pan']!.text = profile.pan;
    _controllers['gstin']!.text = profile.gstin;
    _controllers['cin']!.text = profile.cin;
    _controllers['stateCode']!.text = profile.stateCode;
    _controllers['logoUrl']!.text = profile.logoUrl;
  }

  CompanyProfile _currentProfile() => CompanyProfile(
        companyName: _controllers['companyName']!.text,
        industry: _controllers['industry']!.text,
        address: _controllers['address']!.text,
        email: _controllers['email']!.text,
        phone: _controllers['phone']!.text,
        website: _controllers['website']!.text,
        pan: _controllers['pan']!.text,
        gstin: _controllers['gstin']!.text,
        cin: _controllers['cin']!.text,
        stateCode: _controllers['stateCode']!.text,
        logoUrl: _controllers['logoUrl']!.text,
        quotationTerms: _profile.quotationTerms,
        hasSavedProfile: _profile.hasSavedProfile,
      );

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;
    final profile = _currentProfile();
    final validationError = profile.validate();
    if (validationError != null) {
      setState(() => _saveError = validationError);
      return;
    }
    final tenantId = _tenantId;
    if (tenantId == null || tenantId.isEmpty) {
      setState(() => _saveError = 'No company is assigned to this account.');
      return;
    }

    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _repository.save(tenantId, profile);
      if (!mounted) return;
      setState(() {
        _profile = CompanyProfile(
          companyName: profile.companyName.trim(),
          industry: profile.industry.trim(),
          address: profile.address.trim(),
          email: profile.email.trim(),
          phone: profile.phone.trim(),
          website: profile.website.trim(),
          pan: profile.pan.trim().toUpperCase(),
          gstin: profile.gstin.trim().toUpperCase(),
          cin: profile.cin.trim().toUpperCase(),
          stateCode: profile.stateCode.trim(),
          logoUrl: profile.logoUrl.trim(),
          quotationTerms: profile.quotationTerms,
          hasSavedProfile: true,
        );
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Company profile saved to your CRM.')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save the company profile: $error';
      });
    }
  }

  Future<void> _pickLogo() async {
    if (_uploadingLogo) return;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'svg'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final extension = file.extension?.toLowerCase();
      const contentTypes = <String, String>{
        'png': 'image/png',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'webp': 'image/webp',
        'svg': 'image/svg+xml',
      };
      if (extension == null) {
        throw StateError('Select a PNG, JPG, WEBP, or SVG image.');
      }
      final contentType = contentTypes[extension];
      final bytes = file.bytes;
      if (contentType == null || bytes == null) {
        throw StateError('Select a PNG, JPG, WEBP, or SVG image.');
      }
      if (bytes.length > 2 * 1024 * 1024) {
        throw StateError('Logo image must be smaller than 2 MB.');
      }
      final tenantId = _tenantId;
      if (tenantId == null || tenantId.isEmpty) {
        throw StateError('No company is assigned to this account.');
      }

      setState(() {
        _uploadingLogo = true;
        _saveError = null;
      });
      final url = await _repository.uploadLogo(
        tenantId,
        extension,
        contentType,
        bytes,
      );
      if (!mounted) return;
      _controllers['logoUrl']!.text = url;
      setState(() {
        _uploadingLogo = false;
        _saveError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Logo uploaded. Save the profile to apply it.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _uploadingLogo = false;
        _saveError = 'Could not upload the company logo: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    if (!AccessControl.isAdmin(user)) {
      return const Scaffold(
        body: Center(
          child:
              Text('Company profile access is restricted to administrators.'),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Company Profile')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? _errorView()
              : _profileForm(),
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: AppTheme.destructive),
            const SizedBox(height: 12),
            Text(_loadError!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _loadProfile,
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileForm() {
    final canEdit = !_saving && !_uploadingLogo;
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (!_profile.hasSavedProfile)
            const _InfoMessage(
              text:
                  'No saved company profile was found. Enter the company details below and save to use them across the CRM.',
            ),
          _section(
            title: 'Company details',
            icon: Icons.business_outlined,
            children: [
              _field('companyName', 'Company name', required: true),
              _field('industry', 'Industry'),
              _field('address', 'Registered address', maxLines: 3),
              _field('email', 'Official email',
                  keyboardType: TextInputType.emailAddress),
              _field('phone', 'Contact phone'),
              _field('website', 'Website'),
            ],
          ),
          _section(
            title: 'Statutory details',
            icon: Icons.assignment_outlined,
            children: [
              _field('pan', 'PAN', upperCase: true),
              _field('gstin', 'GSTIN', upperCase: true),
              _field('cin', 'CIN', upperCase: true),
              _field('stateCode', 'GST state code and name'),
            ],
          ),
          _section(
            title: 'Company logo',
            icon: Icons.image_outlined,
            children: [
              if (_controllers['logoUrl']!.text.trim().isNotEmpty)
                Center(
                  child: Container(
                    width: 120,
                    height: 96,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: _logoImage(_controllers['logoUrl']!.text.trim()),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: canEdit ? _pickLogo : null,
                icon: _uploadingLogo
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_outlined),
                label: Text(_uploadingLogo ? 'Uploading logo…' : 'Choose logo'),
              ),
              if (_uploadingLogo)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(),
                ),
              const Text(
                'PNG, JPG, WEBP, or SVG. Maximum 2 MB. Save the profile after upload.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              _field('logoUrl', 'Logo URL'),
            ],
          ),
          if (_saveError != null) ...[
            const SizedBox(height: 8),
            Text(
              _saveError!,
              style: const TextStyle(color: AppTheme.destructive),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: canEdit ? _saveProfile : null,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(_saving ? 'Saving…' : 'Save company profile'),
          ),
        ],
      ),
    );
  }

  Widget _logoImage(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.svg')) {
      return SvgPicture.network(url, fit: BoxFit.contain);
    }
    return Image.network(
      url,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => const Icon(
        Icons.broken_image_outlined,
        color: Colors.grey,
      ),
    );
  }

  Widget _section({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppTheme.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _field(
    String key,
    String label, {
    bool required = false,
    bool upperCase = false,
    int maxLines = 1,
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _controllers[key],
        enabled: !_saving && !_uploadingLogo,
        keyboardType: keyboardType,
        maxLines: maxLines,
        textCapitalization:
            upperCase ? TextCapitalization.characters : TextCapitalization.none,
        decoration: InputDecoration(
          labelText: required ? '$label *' : label,
          alignLabelWithHint: maxLines > 1,
        ),
        validator: (value) {
          if (required && (value == null || value.trim().isEmpty)) {
            return '$label is required.';
          }
          if (key == 'email' &&
              value != null &&
              value.trim().isNotEmpty &&
              !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())) {
            return 'Enter a valid email address.';
          }
          return null;
        },
        onChanged: (_) {
          if (_saveError != null) setState(() => _saveError = null);
          if (key == 'logoUrl') setState(() {});
        },
      ),
    );
  }
}

class _InfoMessage extends StatelessWidget {
  const _InfoMessage({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.info.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text),
    );
  }
}
