import 'package:avrcrm/core/auth/module_catalog.dart';
import 'package:avrcrm/features/modules/product_modules_screen.dart';
import 'package:avrcrm/features/payroll/payroll_management_screen.dart';
import 'package:avrcrm/features/payroll/payslips_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('HR & Marketing routes open the payroll screens', () {
    const modules = ProductModulesScreen();

    expect(
      modules.sidebarScreenFor('HR & Marketing', 'Payroll Management'),
      isA<PayrollManagementScreen>(),
    );
    expect(
      modules.sidebarScreenFor('HR & Marketing', 'Payslips'),
      isA<PayslipsScreen>(),
    );
  });

  test('employee module shortcuts resolve to payroll screens', () {
    expect(buildModuleScreen('payroll'), isA<PayrollManagementScreen>());
    expect(buildModuleScreen('payslips'), isA<PayslipsScreen>());
  });
}
