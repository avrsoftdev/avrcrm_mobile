import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';

const payrollDocumentsBucket = 'payroll-documents';

class PayrollAttendanceUnavailable implements Exception {
  const PayrollAttendanceUnavailable(this.cause);

  final Object cause;

  @override
  String toString() => cause.toString();
}

class PayrollRepository {
  PayrollRepository(this._db);

  final SupabaseClient _db;

  Future<List<Map<String, dynamic>>> loadRuns(String tenantId) async {
    final rows = await _db
        .from('payroll_runs')
        .select()
        .eq('tenant_id', tenantId)
        .order('payroll_year', ascending: false)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> loadRunEmployees(
    String tenantId,
    String runId,
  ) async {
    final rows = await _db
        .from('payroll_run_employees')
        .select()
        .eq('tenant_id', tenantId)
        .eq('payroll_run_id', runId)
        .order('employee_id');
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<Map<String, Map<String, dynamic>>> loadEmployees(
    String tenantId,
  ) async {
    final rows = await _db
        .from('employees')
        .select('id, name, department, role, status')
        .eq('tenant_id', tenantId);
    return {
      for (final row in List<Map<String, dynamic>>.from(rows))
        row['id'].toString(): row,
    };
  }

  Future<String> createDraftRun({
    required String tenantId,
    required String month,
    required int year,
    bool includeAttendance = true,
  }) async {
    final existing = await _db
        .from('payroll_runs')
        .select('id')
        .eq('tenant_id', tenantId)
        .eq('payroll_month', month)
        .eq('payroll_year', year)
        .maybeSingle();
    if (existing != null) {
      throw StateError('A payroll run already exists for $month $year.');
    }

    final periodStart = DateTime(year, _monthNumber(month), 1);
    final periodEnd = DateTime(year, _monthNumber(month) + 1, 0);
    final employeesResult = await _db
        .from('employees')
        .select('id, name, status')
        .eq('tenant_id', tenantId);
    final employees =
        List<Map<String, dynamic>>.from(employeesResult).where((employee) {
      final status = employee['status']?.toString().toLowerCase();
      return status != 'inactive' && status != 'terminated';
    }).toList();
    if (employees.isEmpty) {
      throw StateError('There are no active employees in this workspace.');
    }

    final structuresResult = await _db
        .from('employee_salary_structures')
        .select()
        .eq('tenant_id', tenantId)
        .eq('status', 'Active');
    final structures = List<Map<String, dynamic>>.from(structuresResult);
    final activeEmployeeIds =
        employees.map((row) => row['id'].toString()).toSet();
    final latestStructures = <String, Map<String, dynamic>>{};
    for (final structure in structures) {
      final employeeId = structure['employee_id']?.toString();
      if (employeeId == null || !activeEmployeeIds.contains(employeeId)) {
        continue;
      }
      final effectiveDate = _date(structure['effective_date']);
      if (effectiveDate != null && effectiveDate.isAfter(periodEnd)) continue;
      final current = latestStructures[employeeId];
      final currentDate = _date(current?['effective_date']);
      if (current == null ||
          (effectiveDate != null &&
              (currentDate == null || effectiveDate.isAfter(currentDate)))) {
        latestStructures[employeeId] = structure;
      } else if (effectiveDate == currentDate) {
        throw StateError(
          'Multiple active salary structures have the same effective date for '
          '${employeeId}. Review the employee salary history.',
        );
      }
    }

    for (final employee in employees) {
      final employeeId = employee['id'].toString();
      final effectiveDate =
          _date(latestStructures[employeeId]?['effective_date']);
      if (effectiveDate != null && effectiveDate.isAfter(periodStart)) {
        throw StateError(
          'The salary structure for ${employee['name'] ?? employeeId} changes '
          'during $month $year. A prorated payroll rule is not configured.',
        );
      }
    }

    final missingSalary = employees.where((employee) {
      final id = employee['id'].toString();
      final structure = latestStructures[id];
      return structure == null || _number(structure['monthly_gross']) <= 0;
    }).toList();
    if (missingSalary.isNotEmpty) {
      final names = missingSalary
          .take(3)
          .map((employee) => employee['name']?.toString() ?? employee['id'])
          .join(', ');
      final more = missingSalary.length > 3 ? ' and others' : '';
      throw StateError(
        'An active salary structure with monthly gross is required for every '
        'active employee. Missing: $names$more.',
      );
    }

    final attendance = includeAttendance
        ? await _loadAttendance(
            tenantId: tenantId,
            from: periodStart,
            to: periodEnd,
          )
        : <String, _AttendanceSummary>{};

    final employeeRows = <Map<String, dynamic>>[];
    var grossTotal = 0.0;
    var deductionsTotal = 0.0;
    for (final employee in employees) {
      final employeeId = employee['id'].toString();
      final structure = latestStructures[employeeId]!;
      final gross = _number(structure['monthly_gross']);
      final earnings = _componentList(structure['earnings']);
      final rawDeductions = structure['deductions'];
      if (rawDeductions != null &&
          (rawDeductions is! List ||
              rawDeductions.any((item) => item is! Map))) {
        throw StateError(
          'Deduction details for ${employee['name'] ?? employeeId} have an '
          'unsupported format. Review the salary structure.',
        );
      }
      final deductions = _componentList(structure['deductions']);
      final deductionTotal = calculatePayrollDeductions(deductions);
      if (deductionTotal > gross) {
        throw StateError(
          'Deductions exceed gross salary for '
          '${employee['name'] ?? employeeId}. Review the salary structure.',
        );
      }

      final attendanceSummary = attendance[employeeId];
      final details = <String, dynamic>{
        'earnings': earnings,
        'deductions': deductions,
        'payment_mode': structure['payment_mode'],
        if (attendanceSummary != null)
          'attendance_status_counts': attendanceSummary.statusCounts,
      };
      employeeRows.add({
        'tenant_id': tenantId,
        'employee_id': employeeId,
        'gross_salary': gross,
        'deductions': deductionTotal,
        'net_salary': gross - deductionTotal,
        'details': details,
      });
      grossTotal += gross;
      deductionsTotal += deductionTotal;
    }

    String? runId;
    try {
      final run = await _db
          .from('payroll_runs')
          .insert({
            'tenant_id': tenantId,
            'payroll_month': month,
            'payroll_year': year,
            'employee_count': employeeRows.length,
            'gross_salary': grossTotal,
            'deductions': deductionsTotal,
            'net_salary': grossTotal - deductionsTotal,
            'status': 'Draft',
          })
          .select('id')
          .single();
      runId = run['id'].toString();

      await _db.from('payroll_run_employees').insert([
        for (final row in employeeRows) {...row, 'payroll_run_id': runId},
      ]);
      return runId;
    } catch (error) {
      if (runId != null) {
        try {
          await _db
              .from('payroll_runs')
              .delete()
              .eq('tenant_id', tenantId)
              .eq('id', runId);
        } catch (rollbackError) {
          throw StateError(
            'Payroll run creation failed: $error. Cleanup also failed: '
            '$rollbackError',
          );
        }
      }
      rethrow;
    }
  }

  Future<void> updateRunStatus({
    required String tenantId,
    required String runId,
    required String status,
    DateTime? paymentDate,
    String? paymentReference,
  }) async {
    final current = await _db
        .from('payroll_runs')
        .select('status')
        .eq('tenant_id', tenantId)
        .eq('id', runId)
        .maybeSingle();
    if (current == null)
      throw StateError('Payroll run is no longer available.');
    final currentStatus = current['status']?.toString().toLowerCase();
    final allowed = switch (currentStatus) {
      'draft' => {'submitted', 'cancelled'},
      'submitted' || 'processed' => {'paid'},
      _ => <String>{},
    };
    if (!allowed.contains(status.toLowerCase())) {
      throw StateError(
          'Cannot change a $currentStatus payroll run to $status.');
    }

    final update = <String, dynamic>{
      'status': status,
      'updated_at': DateTime.now().toIso8601String(),
    };
    if (status == 'Paid') {
      if (paymentDate == null ||
          paymentReference == null ||
          paymentReference.trim().isEmpty) {
        throw ArgumentError(
          'Payment date and payment reference are required to mark a run paid.',
        );
      }
      update['payment_date'] = DateFormat('yyyy-MM-dd').format(paymentDate);
      update['payment_reference'] = paymentReference.trim();
    }
    final updated = await _db
        .from('payroll_runs')
        .update(update)
        .eq('tenant_id', tenantId)
        .eq('id', runId)
        .select('id')
        .maybeSingle();
    if (updated == null) throw StateError('Payroll run could not be updated.');
  }

  Future<int> generatePayslips({
    required String tenantId,
    required Map<String, dynamic> run,
  }) async {
    final status = run['status']?.toString().toLowerCase();
    if (!{'submitted', 'processed', 'paid'}.contains(status)) {
      throw StateError(
        'Only submitted, processed, or paid payroll runs can generate payslips.',
      );
    }
    final runId = run['id'].toString();
    final rows = await loadRunEmployees(tenantId, runId);
    if (rows.isEmpty) {
      throw StateError('This payroll run has no employee-level payroll data.');
    }
    final employees = await loadEmployees(tenantId);

    for (final row in rows) {
      final employeeId = row['employee_id'].toString();
      if (tenantId.contains('/') ||
          tenantId.contains(r'\') ||
          employeeId.contains('/') ||
          employeeId.contains(r'\')) {
        throw StateError(
          'Tenant or employee ID cannot be used in a secure document path.',
        );
      }
      final path = '$tenantId/$employeeId/$runId/payslip.pdf';
      final bytes = await _buildPayslipPdf(
        run: run,
        employeeRow: row,
        employeeName: employees[employeeId]?['name']?.toString() ?? employeeId,
      );
      await _db.storage.from(payrollDocumentsBucket).uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/pdf',
              upsert: true,
            ),
          );

      final existing = await _db
          .from('payroll_documents')
          .select('id')
          .eq('tenant_id', tenantId)
          .eq('payroll_run_id', runId)
          .eq('employee_id', employeeId)
          .eq('document_type', 'Payslip')
          .maybeSingle();
      final document = <String, dynamic>{
        'tenant_id': tenantId,
        'employee_id': employeeId,
        'payroll_run_id': runId,
        'document_type': 'Payslip',
        'period': '${run['payroll_month']} ${run['payroll_year']}',
        'file_path': path,
        'status': run['status'] == 'Paid' ? 'Paid' : 'Issued',
        'payment_date': run['payment_date'],
        'payment_reference': run['payment_reference'],
      };
      if (existing == null) {
        await _db.from('payroll_documents').insert(document);
      } else {
        await _db
            .from('payroll_documents')
            .update(document)
            .eq('tenant_id', tenantId)
            .eq('id', existing['id']);
      }
    }
    return rows.length;
  }

  Future<int> refreshPayslipsIfPresent({
    required String tenantId,
    required String runId,
  }) async {
    final documents = await _db
        .from('payroll_documents')
        .select('id')
        .eq('tenant_id', tenantId)
        .eq('payroll_run_id', runId)
        .eq('document_type', 'Payslip');
    if (List<Map<String, dynamic>>.from(documents).isEmpty) return 0;
    final run = await _db
        .from('payroll_runs')
        .select()
        .eq('tenant_id', tenantId)
        .eq('id', runId)
        .single();
    return generatePayslips(
      tenantId: tenantId,
      run: Map<String, dynamic>.from(run),
    );
  }

  Future<List<Map<String, dynamic>>> loadPayslips(String tenantId) async {
    final result = await _db
        .from('payroll_documents')
        .select()
        .eq('tenant_id', tenantId)
        .eq('document_type', 'Payslip')
        .order('created_at', ascending: false);
    final documents = List<Map<String, dynamic>>.from(result);
    final payslips = <Map<String, dynamic>>[];
    for (final document in documents) {
      final path = document['file_path']?.toString();
      final runId = document['payroll_run_id']?.toString();
      final status = document['status']?.toString().toLowerCase();
      final employeeId = document['employee_id']?.toString();
      if (path == null ||
          path.isEmpty ||
          runId == null ||
          runId.isEmpty ||
          employeeId == null ||
          employeeId.isEmpty ||
          !{'issued', 'generated', 'paid'}.contains(status)) {
        continue;
      }
      final item = await _db
          .from('payroll_run_employees')
          .select()
          .eq('tenant_id', tenantId)
          .eq('payroll_run_id', runId)
          .eq('employee_id', employeeId)
          .maybeSingle();
      if (item != null) {
        payslips.add({...document, 'payroll_item': item});
      }
    }
    return payslips;
  }

  Future<Uint8List> downloadPayslip(String path) =>
      _db.storage.from(payrollDocumentsBucket).download(path);

  Future<Map<String, _AttendanceSummary>> _loadAttendance({
    required String tenantId,
    required DateTime from,
    required DateTime to,
  }) async {
    try {
      final rows = await _db
          .from('employee_attendance')
          .select('employee_id, date, status')
          .eq('tenant_id', tenantId)
          .gte('date', DateFormat('yyyy-MM-dd').format(from))
          .lte('date', DateFormat('yyyy-MM-dd').format(to));
      final grouped = <String, List<String>>{};
      for (final row in List<Map<String, dynamic>>.from(rows)) {
        final employeeId = row['employee_id']?.toString();
        if (employeeId == null || employeeId.isEmpty) continue;
        grouped.putIfAbsent(employeeId, () => []).add(
              row['status']?.toString() ?? 'Unknown',
            );
      }
      return {
        for (final entry in grouped.entries)
          entry.key: _AttendanceSummary.fromStatuses(entry.value),
      };
    } catch (error) {
      throw PayrollAttendanceUnavailable(error);
    }
  }

  Future<Uint8List> _buildPayslipPdf({
    required Map<String, dynamic> run,
    required Map<String, dynamic> employeeRow,
    required String employeeName,
  }) async {
    final details = _map(employeeRow['details']);
    final earnings = _componentList(details['earnings']);
    final deductions = _componentList(details['deductions']);
    final gross = _number(employeeRow['gross_salary']);
    final deductionTotal = _number(employeeRow['deductions']);
    final net = _number(employeeRow['net_salary']);
    final number = NumberFormat('#,##0.00', 'en_IN');
    final document = pw.Document();
    document.addPage(
      pw.Page(
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'Payslip',
              style: pw.TextStyle(
                fontSize: 24,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Text('Period: ${run['payroll_month']} ${run['payroll_year']}'),
            pw.Text('Employee: $employeeName'),
            pw.Text('Employee ID: ${employeeRow['employee_id']}'),
            pw.Text('Status: ${run['status']}'),
            pw.Text('Amounts are in INR'),
            if (details['payment_mode'] != null)
              pw.Text('Payment mode: ${details['payment_mode']}'),
            if (run['payment_date'] != null)
              pw.Text('Payment date: ${run['payment_date']}'),
            if ((run['payment_reference']?.toString() ?? '').isNotEmpty)
              pw.Text('Payment reference: ${run['payment_reference']}'),
            pw.SizedBox(height: 24),
            pw.Text(
              'Earnings',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            if (earnings.isEmpty)
              _pdfAmountRow('Gross salary', number.format(gross))
            else
              ...earnings.map(
                (component) => _pdfComponentRow(component, number),
              ),
            _pdfAmountRow('Gross salary', number.format(gross), bold: true),
            pw.SizedBox(height: 16),
            pw.Text(
              'Deductions',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            if (deductions.isEmpty)
              _pdfAmountRow('Deductions', number.format(deductionTotal))
            else
              ...deductions.map(
                (component) => _pdfComponentRow(component, number),
              ),
            _pdfAmountRow('Total deductions', number.format(deductionTotal),
                bold: true),
            pw.Divider(),
            _pdfAmountRow('Net pay', 'INR ${number.format(net)}', bold: true),
          ],
        ),
      ),
    );
    return Uint8List.fromList(await document.save());
  }

  static pw.Widget _pdfComponentRow(
    Map<String, dynamic> component,
    NumberFormat number,
  ) {
    final name = component['name']?.toString() ??
        component['component_name']?.toString() ??
        component['component']?.toString() ??
        'Component';
    final value = payrollDisplayComponentAmount(component);
    return _pdfAmountRow(
      name,
      value == null ? 'Not calculated' : 'INR ${number.format(value)}',
    );
  }

  static pw.Widget _pdfAmountRow(
    String label,
    String value, {
    bool bold = false,
  }) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              label,
              style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null,
            ),
            pw.Text(
              value,
              style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null,
            ),
          ],
        ),
      );

  static List<Map<String, dynamic>> _componentList(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};

  static double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  static DateTime? _date(Object? value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }

  static int _monthNumber(String month) {
    for (var value = 1; value <= 12; value++) {
      if (DateFormat('MMMM').format(DateTime(2000, value)) == month) {
        return value;
      }
    }
    throw ArgumentError.value(month, 'month', 'Unknown month');
  }
}

double calculatePayrollDeductions(List<Map<String, dynamic>> components) {
  var total = 0.0;
  for (final component in components) {
    final amount = payrollComponentAmount(component);
    final method =
        (component['calculation_method'] ?? component['calculationMethod'])
            ?.toString()
            .toLowerCase();
    final calculatedAmount =
        component['calculated_amount'] ?? component['calculatedAmount'];
    if (amount == null ||
        ((method == 'percentage' || method == 'formula') &&
            calculatedAmount == null)) {
      throw StateError(
        'A deduction component is missing a stored calculated amount. '
        'Review the salary structure before creating this run.',
      );
    }
    total += amount;
  }
  return total;
}

double? payrollComponentAmount(Map<String, dynamic> component) {
  final raw = component['calculated_amount'] ??
      component['calculatedAmount'] ??
      component['amount'];
  if (raw is num) return raw.toDouble();
  return raw == null ? null : double.tryParse(raw.toString());
}

double? payrollDisplayComponentAmount(Map<String, dynamic> component) {
  final calculatedAmount =
      component['calculated_amount'] ?? component['calculatedAmount'];
  final method =
      (component['calculation_method'] ?? component['calculationMethod'])
          ?.toString()
          .toLowerCase();
  if ((method == 'percentage' || method == 'formula') &&
      calculatedAmount == null) {
    return null;
  }
  return payrollComponentAmount(component);
}

class _AttendanceSummary {
  const _AttendanceSummary({required this.statusCounts});

  final Map<String, int> statusCounts;

  factory _AttendanceSummary.fromStatuses(List<String> statuses) {
    final counts = <String, int>{};
    for (final status in statuses) {
      counts.update(status, (count) => count + 1, ifAbsent: () => 1);
    }
    return _AttendanceSummary(statusCounts: counts);
  }
}
