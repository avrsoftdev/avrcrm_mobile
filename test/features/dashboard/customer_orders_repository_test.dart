import 'package:avrcrm/features/dashboard/customer_orders_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('loads orders using only the signed-in customer id', () async {
    final backend = _FakeCustomerOrdersBackend();
    final repository = CustomerOrdersRepository(backend: backend);

    final orders = await repository.loadForCustomer(' customer-auth-id ');

    expect(backend.requestedUserId, 'customer-auth-id');
    expect(orders, [
      {'pi_number': 'PI-CUSTOMER'}
    ]);
  });

  test('rejects a missing customer id before querying', () async {
    final backend = _FakeCustomerOrdersBackend();
    final repository = CustomerOrdersRepository(backend: backend);

    await expectLater(
      repository.loadForCustomer(' '),
      throwsA(isA<StateError>()),
    );
    expect(backend.requestedUserId, isNull);
  });
}

class _FakeCustomerOrdersBackend implements CustomerOrdersBackend {
  String? requestedUserId;

  @override
  Future<List<Map<String, dynamic>>> fetchOrdersForCustomer(
    String userId,
  ) async {
    requestedUserId = userId;
    return [
      {'pi_number': 'PI-CUSTOMER'}
    ];
  }
}
