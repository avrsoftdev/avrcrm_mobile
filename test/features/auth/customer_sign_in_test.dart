import 'package:avrcrm/core/auth/access_control.dart';
import 'package:avrcrm/core/auth/auth_provider.dart';
import 'package:avrcrm/core/models/app_user.dart';
import 'package:avrcrm/core/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('customer signs in with portal email and is assigned customer home',
      () async {
    final service = _FakeAuthService();
    final provider = AuthProvider(
      authService: service,
      emailResolver: (identifier) async => identifier.toLowerCase(),
      profileLoader: (_) async => _customerProfile(),
    );

    final result = await provider.signIn(
      ' Portal.Customer@example.com ',
      'portal-password',
    );

    expect(result.ok, isTrue);
    expect(service.lastEmail, 'portal.customer@example.com');
    expect(service.receivedExpectedPassword, isTrue);
    expect(result.user?.tenantId, 'tenant-portal');
    expect(provider.homeTarget, AuthHomeTarget.customerDashboard);
    expect(service.didSignOut, isFalse);
  });

  test('missing profile is reported and the new session is signed out',
      () async {
    final service = _FakeAuthService();
    final provider = AuthProvider(
      authService: service,
      profileLoader: (_) async => null,
    );

    final result = await provider.signIn('customer@example.com', 'password');

    expect(result.error, contains('Unable to load this account profile'));
    expect(service.didSignOut, isTrue);
  });

  test('unexpected roles are reported and signed out', () async {
    final service = _FakeAuthService();
    final provider = AuthProvider(
      authService: service,
      profileLoader: (_) async => _customerProfile(role: AppRole.unknown),
    );

    final result = await provider.signIn('user@example.com', 'password');

    expect(result.error, contains('unexpected role'));
    expect(service.didSignOut, isTrue);
  });

  test('invalid portal credentials return a clear authentication error',
      () async {
    final service = _FakeAuthService()
      ..signInError = AuthException(
        'Invalid login credentials',
      );
    final provider = AuthProvider(authService: service);

    final result =
        await provider.signIn('customer@example.com', 'incorrect-password');

    expect(result.error, 'Invalid login credentials');
    expect(result.user, isNull);
  });
}

AppUser _customerProfile({AppRole role = AppRole.customer}) => AppUser(
      id: 'auth-customer-id',
      name: 'Portal Customer',
      email: 'customer@example.com',
      role: role,
      roleLabel: resolveRoleLabel(role),
      tenantId: 'tenant-portal',
      dashboard: 'customer',
    );

class _FakeAuthService implements AuthService {
  final User _user = User.fromJson({
    'id': 'auth-customer-id',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'aud': 'authenticated',
    'created_at': '2026-10-27T00:00:00.000Z',
    'email': 'customer@example.com',
  })!;

  String? lastEmail;
  bool didSignOut = false;
  bool receivedExpectedPassword = false;
  Object? signInError;

  @override
  User? get currentUser => _user;

  @override
  Session? get currentSession => null;

  @override
  bool get isLoggedIn => true;

  @override
  Stream<AuthState> get authStateChanges => const Stream<AuthState>.empty();

  @override
  Future<AuthResponse> signIn(String email, String password) async {
    lastEmail = email;
    receivedExpectedPassword = password == 'portal-password';
    final error = signInError;
    if (error != null) throw error;
    return AuthResponse(user: _user);
  }

  @override
  Future<AuthResponse> register({
    required String email,
    required String password,
    required String name,
    required String companyName,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> resetPassword(String email) => throw UnimplementedError();

  @override
  Future<void> signOut() async {
    didSignOut = true;
  }
}
