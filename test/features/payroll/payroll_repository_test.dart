import 'package:avrcrm/features/payroll/payroll_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('calculatePayrollDeductions', () {
    test('sums stored fixed or calculated deduction amounts', () {
      expect(
        calculatePayrollDeductions([
          {'name': 'Provident fund', 'amount': 1200},
          {
            'name': 'Tax',
            'calculation_method': 'Percentage',
            'calculated_amount': 850.50,
            'amount': 5,
          },
        ]),
        2050.50,
      );
    });

    test('does not estimate percentage or formula deductions', () {
      expect(
        () => calculatePayrollDeductions([
          {
            'name': 'Provident fund',
            'calculation_method': 'Percentage',
            'amount': 12,
          },
        ]),
        throwsStateError,
      );
    });

    test('does not display an uncalculated percentage as a salary amount', () {
      expect(
        payrollDisplayComponentAmount({
          'calculation_method': 'Percentage',
          'amount': 12,
        }),
        isNull,
      );
      expect(
        payrollDisplayComponentAmount({
          'calculation_method': 'Percentage',
          'calculated_amount': 1200,
          'amount': 12,
        }),
        1200,
      );
    });
  });
}
