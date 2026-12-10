import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/app_user.dart';

abstract interface class DonationsBackend {
  Future<List<Map<String, dynamic>>> fetchRows(
    String table,
    String tenantId,
  );

  Future<void> insertRow(String table, Map<String, dynamic> payload);

  Future<Object?> createDonationRpc(Map<String, dynamic> parameters);
}

class SupabaseDonationsBackend implements DonationsBackend {
  SupabaseDonationsBackend({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> fetchRows(
    String table,
    String tenantId,
  ) async {
    final rows = await _client
        .from(table)
        .select()
        .eq('tenant_id', tenantId)
        .order('created_at', ascending: false)
        .limit(1000);
    return List<Map<String, dynamic>>.from(rows);
  }

  @override
  Future<void> insertRow(String table, Map<String, dynamic> payload) async {
    await _client.from(table).insert(payload);
  }

  @override
  Future<Object?> createDonationRpc(Map<String, dynamic> parameters) async {
    return _client.rpc('create_donation', params: parameters);
  }
}

class DonationWorkspace {
  const DonationWorkspace({
    required this.donors,
    required this.funds,
    required this.campaigns,
    required this.donations,
    required this.pledges,
    required this.recurringDonations,
    required this.receipts,
  });

  final List<Map<String, dynamic>> donors;
  final List<Map<String, dynamic>> funds;
  final List<Map<String, dynamic>> campaigns;
  final List<Map<String, dynamic>> donations;
  final List<Map<String, dynamic>> pledges;
  final List<Map<String, dynamic>> recurringDonations;
  final List<Map<String, dynamic>> receipts;

  factory DonationWorkspace.fromRows(List<List<Map<String, dynamic>>> rows) {
    if (rows.length != 7) {
      throw ArgumentError.value(rows.length, 'rows', 'Expected seven tables.');
    }
    return DonationWorkspace(
      donors: rows[0],
      funds: rows[1],
      campaigns: rows[2],
      donations: rows[3],
      pledges: rows[4],
      recurringDonations: rows[5],
      receipts: rows[6],
    );
  }
}

class DonorDraft {
  const DonorDraft({
    required this.name,
    this.type = 'Individual',
    this.organizationName,
    this.email,
    this.mobile,
    this.address,
    this.city,
    this.state,
    this.country = 'India',
    this.panNumber,
    this.gstin,
    this.category,
    this.notes,
  });

  final String name;
  final String type;
  final String? organizationName;
  final String? email;
  final String? mobile;
  final String? address;
  final String? city;
  final String? state;
  final String country;
  final String? panNumber;
  final String? gstin;
  final String? category;
  final String? notes;

  String? get validationError {
    if (name.trim().isEmpty) return 'Donor name is required.';
    if (email != null &&
        email!.trim().isNotEmpty &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email!.trim())) {
      return 'Enter a valid email address.';
    }
    return null;
  }
}

class PledgeDraft {
  const PledgeDraft({
    required this.donorId,
    required this.amount,
    required this.pledgeDate,
    this.expectedPaymentDate,
    this.fundId,
    this.campaignId,
    this.notes,
  });

  final String donorId;
  final double amount;
  final String pledgeDate;
  final String? expectedPaymentDate;
  final String? fundId;
  final String? campaignId;
  final String? notes;

  String? get validationError {
    if (donorId.trim().isEmpty) return 'Select a donor.';
    if (!amount.isFinite || amount <= 0) {
      return 'Pledged amount must be greater than zero.';
    }
    if (!_isIsoDate(pledgeDate)) return 'Enter a valid pledge date.';
    final expectedDate = _optionalText(expectedPaymentDate);
    if (expectedDate != null && !_isIsoDate(expectedDate)) {
      return 'Enter a valid expected payment date.';
    }
    return null;
  }
}

class DonationDraft {
  const DonationDraft({
    required this.donorId,
    required this.amount,
    required this.donationDate,
    required this.donationType,
    required this.paymentMode,
    this.fundId,
    this.campaignId,
    this.transactionReference,
    this.donationPurpose,
    this.remarks,
    this.pledgeId,
    this.currency = 'INR',
  });

  final String donorId;
  final String? fundId;
  final String? campaignId;
  final double amount;
  final String currency;
  final String donationType;
  final String paymentMode;
  final String? transactionReference;
  final String donationDate;
  final String? donationPurpose;
  final String? remarks;
  final String? pledgeId;

  String? get validationError {
    if (donorId.trim().isEmpty) return 'Select a donor.';
    if (!amount.isFinite || amount <= 0) {
      return 'Donation amount must be greater than zero.';
    }
    if (currency.trim().isEmpty) return 'Currency is required.';
    if (donationType.trim().isEmpty) return 'Select a donation type.';
    if (paymentMode.trim().isEmpty) return 'Select a payment mode.';
    if (!_isIsoDate(donationDate)) return 'Enter a valid donation date.';
    return null;
  }

  Map<String, dynamic> toRpcParameters(String idempotencyKey) {
    final error = validationError;
    if (error != null) throw FormatException(error);
    if (idempotencyKey.trim().isEmpty) {
      throw const FormatException('Donation submission key is required.');
    }
    return {
      'p_donor_id': donorId.trim(),
      'p_fund_id': _optionalText(fundId),
      'p_campaign_id': _optionalText(campaignId),
      'p_amount': amount,
      'p_currency': currency.trim(),
      'p_donation_type': donationType.trim(),
      'p_payment_mode': paymentMode.trim(),
      'p_transaction_reference': _optionalText(transactionReference),
      'p_donation_date': donationDate,
      'p_donation_purpose': _optionalText(donationPurpose),
      'p_remarks': _optionalText(remarks),
      'p_pledge_id': _optionalText(pledgeId),
      'p_idempotency_key': idempotencyKey.trim(),
    };
  }
}

class DonationRepository {
  DonationRepository({
    DonationsBackend? backend,
    DateTime Function()? clock,
    String Function()? tokenGenerator,
  })  : _backend = backend ?? SupabaseDonationsBackend(),
        _clock = clock ?? DateTime.now,
        _tokenGenerator = tokenGenerator ?? _randomToken;

  static const tableNames = [
    'donors',
    'donation_funds',
    'donation_campaigns',
    'donations',
    'donation_pledges',
    'recurring_donations',
    'donation_receipts',
  ];

  final DonationsBackend _backend;
  final DateTime Function() _clock;
  final String Function() _tokenGenerator;

  Future<DonationWorkspace> loadWorkspace(String tenantId) async {
    _requireTenant(tenantId);
    final rows = await Future.wait(
      tableNames.map((table) => _backend.fetchRows(table, tenantId)),
    );
    return DonationWorkspace.fromRows(rows);
  }

  Future<String> recordDonation({
    required String tenantId,
    required DonationDraft draft,
    required String idempotencyKey,
  }) async {
    _requireTenant(tenantId);
    final parameters = draft.toRpcParameters(idempotencyKey);
    final result = await _backend.createDonationRpc(parameters);
    if (result == null || result.toString().trim().isEmpty) {
      throw StateError('The donation service returned no donation ID.');
    }
    return result.toString();
  }

  Future<void> addDonor({
    required String tenantId,
    required String userId,
    required DonorDraft draft,
  }) async {
    _requireIdentity(tenantId, userId);
    final error = draft.validationError;
    if (error != null) throw FormatException(error);

    await _backend.insertRow('donors', {
      'tenant_id': tenantId,
      'created_by': userId,
      'donor_number': _generatedNumber('DNR'),
      'donor_type': draft.type.trim(),
      'donor_name': draft.name.trim(),
      'organization_name': _optionalText(draft.organizationName),
      'email': _optionalText(draft.email),
      'mobile': _optionalText(draft.mobile),
      'address': _optionalText(draft.address),
      'city': _optionalText(draft.city),
      'state': _optionalText(draft.state),
      'country': draft.country.trim().isEmpty ? 'India' : draft.country.trim(),
      'pan_number': _optionalText(draft.panNumber),
      'gstin': _optionalText(draft.gstin),
      'category': _optionalText(draft.category),
      'notes': _optionalText(draft.notes),
      'status': 'Active',
    });
  }

  Future<void> createPledge({
    required String tenantId,
    required String userId,
    required PledgeDraft draft,
  }) async {
    _requireIdentity(tenantId, userId);
    final error = draft.validationError;
    if (error != null) throw FormatException(error);

    await _backend.insertRow('donation_pledges', {
      'tenant_id': tenantId,
      'created_by': userId,
      'pledge_number': _generatedNumber('PLG'),
      'donor_id': draft.donorId.trim(),
      'pledged_amount': draft.amount,
      'received_amount': 0,
      'pledge_date': draft.pledgeDate,
      'expected_payment_date': _optionalText(draft.expectedPaymentDate),
      'fund_id': _optionalText(draft.fundId),
      'campaign_id': _optionalText(draft.campaignId),
      'status': 'Pending',
      'notes': _optionalText(draft.notes),
    });
  }

  static String newIdempotencyKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }

  String _generatedNumber(String prefix) =>
      '$prefix-${_clock().millisecondsSinceEpoch}-${_tokenGenerator()}';

  static String _randomToken() {
    final random = Random.secure();
    return List.generate(6, (_) => random.nextInt(16).toRadixString(16))
        .join()
        .toUpperCase();
  }

  static void _requireTenant(String tenantId) {
    if (tenantId.trim().isEmpty) {
      throw StateError('Your workspace assignment could not be verified.');
    }
  }

  static void _requireIdentity(String tenantId, String userId) {
    _requireTenant(tenantId);
    if (userId.trim().isEmpty) {
      throw StateError('Your session has expired. Sign in again.');
    }
  }
}

class DonationPermissions {
  DonationPermissions._();

  static bool canManage(AppUser? user) {
    if (user == null || !user.active) return false;
    if (user.role.isAdmin) return true;
    return RegExp(r'donation|finance|fundraising', caseSensitive: false)
        .hasMatch(user.roleLabel);
  }
}

String? _optionalText(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

bool _isIsoDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value.trim());
  if (match == null) return false;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}
