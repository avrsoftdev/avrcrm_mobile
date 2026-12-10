import 'package:flutter_test/flutter_test.dart';
import 'package:avrcrm/core/models/app_user.dart';
import 'package:avrcrm/features/donations/donation_repository.dart';

void main() {
  group('DonationRepository', () {
    test('maps donation fields to the exact create_donation RPC contract',
        () async {
      final backend = _FakeDonationsBackend()..rpcResult = 'donation-123';
      final repository = DonationRepository(backend: backend);

      final result = await repository.recordDonation(
        tenantId: 'tenant-1',
        draft: _validDonation(),
        idempotencyKey: 'key-123',
      );

      expect(result, 'donation-123');
      expect(backend.rpcParameters, {
        'p_donor_id': 'donor-1',
        'p_fund_id': 'fund-1',
        'p_campaign_id': null,
        'p_amount': 1250.5,
        'p_currency': 'INR',
        'p_donation_type': 'One-time',
        'p_payment_mode': 'UPI',
        'p_transaction_reference': null,
        'p_donation_date': '2026-03-08',
        'p_donation_purpose': 'School supplies',
        'p_remarks': null,
        'p_pledge_id': 'pledge-1',
        'p_idempotency_key': 'key-123',
      });
      expect(backend.rpcParameters!['p_amount'], isA<double>());
      expect(backend.rpcCalls, 1);
    });

    test('rejects invalid donation data and missing idempotency keys',
        () async {
      final backend = _FakeDonationsBackend();
      final repository = DonationRepository(backend: backend);

      await expectLater(
        repository.recordDonation(
          tenantId: 'tenant-1',
          draft: _validDonation().copyWithForTest(amount: 0),
          idempotencyKey: 'key-123',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        repository.recordDonation(
          tenantId: 'tenant-1',
          draft: _validDonation(),
          idempotencyKey: ' ',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        repository.recordDonation(
          tenantId: '',
          draft: _validDonation(),
          idempotencyKey: 'key-123',
        ),
        throwsA(isA<StateError>()),
      );

      expect(backend.rpcCalls, 0);
    });

    test('surfaces RPC failures and permits retry with the retained key',
        () async {
      final backend = _FakeDonationsBackend()
        ..rpcError = StateError('RLS rejected donation');
      final repository = DonationRepository(backend: backend);

      await expectLater(
        repository.recordDonation(
          tenantId: 'tenant-1',
          draft: _validDonation(),
          idempotencyKey: 'same-key',
        ),
        throwsA(isA<StateError>()),
      );
      backend.rpcError = null;
      backend.rpcResult = 'donation-123';
      await repository.recordDonation(
        tenantId: 'tenant-1',
        draft: _validDonation(),
        idempotencyKey: 'same-key',
      );

      expect(backend.rpcCalls, 2);
      expect(backend.rpcKeyHistory, ['same-key', 'same-key']);
    });

    test('uses existing donor and pledge columns and validates required data',
        () async {
      final backend = _FakeDonationsBackend();
      final repository = DonationRepository(
        backend: backend,
        clock: () => DateTime.utc(2026, 3, 8),
        tokenGenerator: () => 'ABC123',
      );

      await repository.addDonor(
        tenantId: 'tenant-1',
        userId: 'user-1',
        draft: const DonorDraft(name: 'A. Donor', email: ' '),
      );
      expect(backend.insertedTable, 'donors');
      expect(backend.insertedPayload, containsPair('tenant_id', 'tenant-1'));
      expect(backend.insertedPayload, containsPair('created_by', 'user-1'));
      expect(backend.insertedPayload, containsPair('donor_name', 'A. Donor'));
      expect(backend.insertedPayload, containsPair('email', null));
      expect(backend.insertedPayload,
          containsPair('donor_number', 'DNR-1772928000000-ABC123'));

      await repository.createPledge(
        tenantId: 'tenant-1',
        userId: 'user-1',
        draft: const PledgeDraft(
          donorId: 'donor-1',
          amount: 500,
          pledgeDate: '2026-03-08',
        ),
      );
      expect(backend.insertedTable, 'donation_pledges');
      expect(
        backend.insertedPayload,
        containsPair('received_amount', 0),
      );
      expect(backend.insertedPayload, containsPair('status', 'Pending'));

      await expectLater(
        repository.createPledge(
          tenantId: 'tenant-1',
          userId: 'user-1',
          draft: const PledgeDraft(
            donorId: '',
            amount: -1,
            pledgeDate: '2026-02-31',
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  test(
      'matches the donation module permission labels without granting unknown roles',
      () {
    expect(
      DonationPermissions.canManage(_user(AppRole.employee, 'Finance Officer')),
      isTrue,
    );
    expect(
      DonationPermissions.canManage(_user(AppRole.employee, 'Sales')),
      isFalse,
    );
    expect(
      DonationPermissions.canManage(_user(AppRole.tenantAdmin, 'Admin')),
      isTrue,
    );
  });
}

DonationDraft _validDonation() => const DonationDraft(
      donorId: 'donor-1',
      fundId: 'fund-1',
      amount: 1250.5,
      currency: 'INR',
      donationType: 'One-time',
      paymentMode: 'UPI',
      transactionReference: ' ',
      donationDate: '2026-03-08',
      donationPurpose: ' School supplies ',
      remarks: '',
      pledgeId: 'pledge-1',
    );

AppUser _user(AppRole role, String roleLabel) => AppUser(
      id: 'user-1',
      name: 'User',
      email: 'user@example.com',
      role: role,
      roleLabel: roleLabel,
      tenantId: 'tenant-1',
      dashboard: 'tenant',
    );

class _FakeDonationsBackend implements DonationsBackend {
  Map<String, dynamic>? rpcParameters;
  final List<String> rpcKeyHistory = [];
  int rpcCalls = 0;
  Object? rpcError;
  Object? rpcResult;
  String? insertedTable;
  Map<String, dynamic>? insertedPayload;

  @override
  Future<List<Map<String, dynamic>>> fetchRows(
    String table,
    String tenantId,
  ) async =>
      [];

  @override
  Future<void> insertRow(String table, Map<String, dynamic> payload) async {
    insertedTable = table;
    insertedPayload = Map<String, dynamic>.from(payload);
  }

  @override
  Future<Object?> createDonationRpc(Map<String, dynamic> parameters) async {
    rpcCalls++;
    rpcParameters = Map<String, dynamic>.from(parameters);
    rpcKeyHistory.add(parameters['p_idempotency_key'].toString());
    final error = rpcError;
    if (error != null) throw error;
    return rpcResult;
  }
}

extension on DonationDraft {
  DonationDraft copyWithForTest({double? amount}) => DonationDraft(
        donorId: donorId,
        fundId: fundId,
        campaignId: campaignId,
        amount: amount ?? this.amount,
        currency: currency,
        donationType: donationType,
        paymentMode: paymentMode,
        transactionReference: transactionReference,
        donationDate: donationDate,
        donationPurpose: donationPurpose,
        remarks: remarks,
        pledgeId: pledgeId,
      );
}
