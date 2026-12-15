import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

class CompanyProfile {
  const CompanyProfile({
    this.companyName = '',
    this.industry = '',
    this.address = '',
    this.email = '',
    this.phone = '',
    this.website = '',
    this.pan = '',
    this.gstin = '',
    this.cin = '',
    this.stateCode = '',
    this.logoUrl = '',
    this.quotationTerms = '',
    this.hasSavedProfile = false,
  });

  final String companyName;
  final String industry;
  final String address;
  final String email;
  final String phone;
  final String website;
  final String pan;
  final String gstin;
  final String cin;
  final String stateCode;
  final String logoUrl;
  final String quotationTerms;
  final bool hasSavedProfile;

  factory CompanyProfile.fromRows(List<Map<String, dynamic>> rows) {
    final profileRow = _rowWithId(rows, 'company-profile');
    final quotationRow = _rowWithId(rows, 'quotation-settings');
    return CompanyProfile(
      companyName: _text(profileRow, 'company_name'),
      industry: _text(profileRow, 'industry'),
      address: _text(profileRow, 'address'),
      email: _text(profileRow, 'email'),
      phone: _text(profileRow, 'phone'),
      website: _text(profileRow, 'website'),
      gstin: _text(profileRow, 'gst_number'),
      pan: _text(quotationRow, 'pan'),
      cin: _text(quotationRow, 'company_name'),
      stateCode: _text(quotationRow, 'phone'),
      logoUrl: _text(quotationRow, 'website'),
      quotationTerms: _text(quotationRow, 'address'),
      hasSavedProfile: profileRow != null || quotationRow != null,
    );
  }

  static Map<String, dynamic>? _rowWithId(
    List<Map<String, dynamic>> rows,
    String id,
  ) {
    for (final row in rows) {
      if (row['id'] == id) return row;
    }
    return null;
  }

  static String _text(Map<String, dynamic>? row, String key) {
    final value = row?[key];
    return value == null ? '' : value.toString();
  }

  String? validate() {
    if (companyName.trim().isEmpty) return 'Company name is required.';
    if (email.trim().isNotEmpty &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim())) {
      return 'Enter a valid company email address.';
    }
    if (phone.trim().isNotEmpty &&
        phone.replaceAll(RegExp(r'\D'), '').length < 7) {
      return 'Enter a valid company phone number.';
    }
    if (website.trim().isNotEmpty) {
      final value = website.trim();
      final uri = Uri.tryParse(
        value.contains('://') ? value : 'https://$value',
      );
      if (uri == null ||
          !uri.hasAuthority ||
          !uri.host.contains('.') ||
          !const ['http', 'https'].contains(uri.scheme)) {
        return 'Enter a valid company website.';
      }
    }
    if (logoUrl.trim().isNotEmpty) {
      final uri = Uri.tryParse(logoUrl.trim());
      if (uri == null ||
          !uri.hasAuthority ||
          !uri.host.contains('.') ||
          !const ['http', 'https'].contains(uri.scheme)) {
        return 'Enter a valid company logo URL.';
      }
    }
    if (pan.trim().isNotEmpty &&
        !RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$')
            .hasMatch(pan.trim().toUpperCase())) {
      return 'PAN must be 10 characters (for example, AABCA9876M).';
    }
    if (gstin.trim().isNotEmpty &&
        !RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$')
            .hasMatch(gstin.trim().toUpperCase())) {
      return 'Enter a valid 15-character GSTIN.';
    }
    if (cin.trim().isNotEmpty &&
        !RegExp(r'^[LU][0-9]{5}[A-Z]{2}[0-9]{4}[A-Z]{3}[0-9]{6}$')
            .hasMatch(cin.trim().toUpperCase())) {
      return 'Enter a valid 21-character CIN.';
    }
    if (stateCode.trim().isNotEmpty &&
        !RegExp(r'^[0-9]{2}(?:\s*[-–].*)?$').hasMatch(stateCode.trim())) {
      return 'Enter a two-digit GST state code, optionally followed by its name.';
    }
    final gstState = RegExp(r'^([0-9]{2})').firstMatch(gstin.trim());
    final profileState = RegExp(r'^([0-9]{2})').firstMatch(stateCode.trim());
    if (gstState != null &&
        profileState != null &&
        gstState.group(1) != profileState.group(1)) {
      return 'GSTIN and GST state code must match.';
    }
    return null;
  }
}

class CompanyProfileRepository {
  CompanyProfileRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<CompanyProfile> load(String tenantId) async {
    _requireTenantId(tenantId);
    final rows = await _client
        .from('company_settings')
        .select()
        .eq('tenant_id', tenantId)
        .inFilter('id', ['company-profile', 'quotation-settings']);
    return CompanyProfile.fromRows(
      List<Map<String, dynamic>>.from(rows),
    );
  }

  Future<void> save(String tenantId, CompanyProfile profile) async {
    _requireTenantId(tenantId);
    final validationError = profile.validate();
    if (validationError != null) {
      throw ArgumentError(validationError);
    }

    final now = DateTime.now().toUtc().toIso8601String();
    await _client.from('company_settings').upsert(
      {
        'id': 'company-profile',
        'tenant_id': tenantId,
        'company_name': profile.companyName.trim(),
        'address': profile.address.trim(),
        'gst_number': profile.gstin.trim().toUpperCase(),
        'email': profile.email.trim(),
        'phone': profile.phone.trim(),
        'website': profile.website.trim(),
        'industry': profile.industry.trim(),
        'currency': 'INR (₹)',
        'updated_at': now,
      },
      onConflict: 'tenant_id,id',
    );
    await _client.from('company_settings').upsert(
      {
        'id': 'quotation-settings',
        'tenant_id': tenantId,
        'company_name': profile.cin.trim().toUpperCase(),
        'pan': profile.pan.trim().toUpperCase(),
        'phone': profile.stateCode.trim(),
        'website': profile.logoUrl.trim(),
        'address': profile.quotationTerms,
        'industry': 'Quotation Terms',
        'updated_at': now,
      },
      onConflict: 'tenant_id,id',
    );
  }

  Future<String> uploadLogo(
    String tenantId,
    String extension,
    String contentType,
    Uint8List bytes,
  ) async {
    _requireTenantId(tenantId);
    if (bytes.isEmpty) throw ArgumentError('The selected logo file is empty.');
    if (bytes.length > 2 * 1024 * 1024) {
      throw ArgumentError('Logo image must be smaller than 2 MB.');
    }

    final path = '$tenantId/company-logo.$extension';
    await _client.storage.from('company-assets').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            cacheControl: '3600',
            contentType: contentType,
          ),
        );
    final url = _client.storage.from('company-assets').getPublicUrl(path);
    return '$url?v=${DateTime.now().millisecondsSinceEpoch}';
  }

  void _requireTenantId(String tenantId) {
    if (tenantId.trim().isEmpty) {
      throw StateError('No company is assigned to the signed-in user.');
    }
  }
}
