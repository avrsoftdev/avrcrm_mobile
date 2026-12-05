import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class CustomerOrdersBackend {
  Future<List<Map<String, dynamic>>> fetchOrdersForCustomer(String userId);
}

class SupabaseCustomerOrdersBackend implements CustomerOrdersBackend {
  SupabaseCustomerOrdersBackend({required SupabaseClient client})
      : _client = client;

  final SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> fetchOrdersForCustomer(
    String userId,
  ) async {
    final rows = await _client
        .from('orders')
        .select()
        .eq('customer_user_id', userId)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }
}

class CustomerOrdersRepository {
  CustomerOrdersRepository({required CustomerOrdersBackend backend})
      : _backend = backend;

  final CustomerOrdersBackend _backend;

  Future<List<Map<String, dynamic>>> loadForCustomer(String userId) async {
    final normalizedId = userId.trim();
    if (normalizedId.isEmpty) {
      throw StateError('A signed-in customer is required to load orders.');
    }
    return _backend.fetchOrdersForCustomer(normalizedId);
  }
}
