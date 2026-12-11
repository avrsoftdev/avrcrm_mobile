import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth/access_control.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/auth/employee_roles.dart';
import '../../core/models/app_user.dart';
import 'payroll_repository.dart';

class PayrollManagementScreen extends StatefulWidget {
  const PayrollManagementScreen({super.key});

  @override
  State<PayrollManagementScreen> createState() =>
      _PayrollManagementScreenState();
}

class _PayrollManagementScreenState extends State<PayrollManagementScreen> {
  late final PayrollRepository _repository =
      PayrollRepository(Supabase.instance.client);
  List<Map<String, dynamic>> _runs = const [];
  bool _loading = true;
  String? _error;

  String? get _tenantId {
    final user = context.read<AuthProvider>().user;
    return AccessControl.scopedTenantId(user);
  }

  bool _canManage(AppUser? user) =>
      AccessControl.isAdmin(user) ||
      (AccessControl.isEmployee(user) && employeeDepartment(user) == 'hr');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final tenantId = _tenantId;
    if (tenantId == null) {
      if (!mounted) return;
      setState(() {
        _error = 'Your account is missing a tenant assignment.';
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final runs = await _repository.loadRuns(tenantId);
      if (!mounted) return;
      setState(() {
        _runs = runs;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _createRun() async {
    final selection = await showDialog<_PayrollPeriod>(
      context: context,
      builder: (_) => const _CreatePayrollRunDialog(),
    );
    if (selection == null) return;
    final tenantId = _tenantId;
    if (tenantId == null) {
      _message('Your account is missing a tenant assignment.', error: true);
      return;
    }

    try {
      await _repository.createDraftRun(
        tenantId: tenantId,
        month: selection.month,
        year: selection.year,
      );
      _message('Draft payroll run created.');
      await _load();
    } on PayrollAttendanceUnavailable catch (error) {
      if (!mounted) return;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Attendance unavailable'),
          content: Text(
            'Attendance could not be loaded:\n${error.cause}\n\n'
            'Create the draft using saved salary structures only? '
            'No attendance-based salary adjustment will be applied.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue without attendance'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
      try {
        await _repository.createDraftRun(
          tenantId: tenantId,
          month: selection.month,
          year: selection.year,
          includeAttendance: false,
        );
        _message('Draft created without attendance data.');
        await _load();
      } catch (retryError) {
        _message('Could not create payroll run: $retryError', error: true);
      }
    } catch (error) {
      _message('Could not create payroll run: $error', error: true);
    }
  }

  Future<void> _changeStatus(
    Map<String, dynamic> run,
    String status,
  ) async {
    final tenantId = _tenantId;
    if (tenantId == null) return;
    DateTime? paymentDate;
    String? paymentReference;
    if (status == 'Paid') {
      final payment = await showDialog<_PaymentDetails>(
        context: context,
        builder: (_) => const _PaymentDetailsDialog(),
      );
      if (payment == null) return;
      paymentDate = payment.date;
      paymentReference = payment.reference;
    }
    try {
      await _repository.updateRunStatus(
        tenantId: tenantId,
        runId: run['id'].toString(),
        status: status,
        paymentDate: paymentDate,
        paymentReference: paymentReference,
      );
      if (status == 'Paid') {
        try {
          final refreshed = await _repository.refreshPayslipsIfPresent(
            tenantId: tenantId,
            runId: run['id'].toString(),
          );
          _message(
            refreshed == 0
                ? 'Payroll run marked paid.'
                : 'Payroll run marked paid; $refreshed payslips refreshed.',
          );
        } catch (error) {
          _message(
            'Payroll run marked paid, but existing payslips could not be '
            'refreshed: $error',
            error: true,
          );
        }
      } else {
        _message('Payroll run updated to $status.');
      }
      await _load();
    } catch (error) {
      _message('Could not update payroll run: $error', error: true);
    }
  }

  Future<void> _generatePayslips(Map<String, dynamic> run) async {
    final tenantId = _tenantId;
    if (tenantId == null) return;
    try {
      final count = await _repository.generatePayslips(
        tenantId: tenantId,
        run: run,
      );
      if (mounted) {
        Navigator.of(context).pop();
        _message('$count payslips saved securely.');
      }
    } catch (error) {
      _message('Could not generate payslips: $error', error: true);
    }
  }

  Future<void> _showRunDetails(Map<String, dynamic> run) async {
    final tenantId = _tenantId;
    if (tenantId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _PayrollRunDetails(
        repository: _repository,
        tenantId: tenantId,
        run: run,
        onGeneratePayslips: () => _generatePayslips(run),
      ),
    );
  }

  List<String> _availableActions(String status) {
    switch (status.toLowerCase()) {
      case 'draft':
        return const ['Submit for processing', 'Cancel'];
      case 'submitted':
      case 'processed':
        return const ['Mark as Paid'];
      default:
        return const [];
    }
  }

  void _message(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        backgroundColor: error ? Colors.red.shade700 : null,
        behavior: SnackBarBehavior.floating,
      ));
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    if (!_canManage(user)) {
      return const Scaffold(
        body: Center(
          child: Text(
            'HR or administrator access is required.',
          ),
        ),
      );
    }
    final money = NumberFormat.currency(
      locale: 'en_IN',
      name: 'INR',
      symbol: '₹',
      decimalDigits: 0,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Payroll Management'),
        actions: [
          IconButton(
            tooltip: 'Refresh payroll runs',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _createRun,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Create payroll run'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorState(message: _error!, onRetry: _load)
              : _runs.isEmpty
                  ? const _EmptyState()
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                        itemCount: _runs.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final run = _runs[index];
                          final status = run['status']?.toString() ?? 'Draft';
                          final period =
                              '${run['payroll_month'] ?? '—'} ${run['payroll_year'] ?? ''}';
                          final actions = _availableActions(status);
                          return Card(
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              contentPadding: const EdgeInsets.fromLTRB(
                                16,
                                8,
                                8,
                                8,
                              ),
                              leading: const CircleAvatar(
                                child:
                                    Icon(Icons.account_balance_wallet_outlined),
                              ),
                              title: Text(
                                period,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${run['employee_count'] ?? 0} employees'
                                      ' · Gross ${money.format(_number(run['gross_salary']))}'
                                      ' · Deductions ${money.format(_number(run['deductions']))}',
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Net ${money.format(_number(run['net_salary']))}'
                                      '${run['payment_date'] == null ? '' : ' · Paid ${run['payment_date']}'}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    _StatusLabel(status: status),
                                  ],
                                ),
                              ),
                              isThreeLine: true,
                              trailing: PopupMenuButton<String>(
                                tooltip: 'Payroll run actions',
                                enabled: actions.isNotEmpty,
                                onSelected: (action) => _changeStatus(
                                  run,
                                  switch (action) {
                                    'Mark as Paid' => 'Paid',
                                    'Submit for processing' => 'Submitted',
                                    _ => action,
                                  },
                                ),
                                itemBuilder: (_) => actions
                                    .map(
                                      (action) => PopupMenuItem(
                                        value: action,
                                        child: Text(action),
                                      ),
                                    )
                                    .toList(),
                              ),
                              onTap: () => _showRunDetails(run),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}

class _PayrollRunDetails extends StatefulWidget {
  const _PayrollRunDetails({
    required this.repository,
    required this.tenantId,
    required this.run,
    required this.onGeneratePayslips,
  });

  final PayrollRepository repository;
  final String tenantId;
  final Map<String, dynamic> run;
  final VoidCallback onGeneratePayslips;

  @override
  State<_PayrollRunDetails> createState() => _PayrollRunDetailsState();
}

class _PayrollRunDetailsState extends State<_PayrollRunDetails> {
  late Future<_RunData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_RunData> _load() async {
    final results = await Future.wait([
      widget.repository.loadRunEmployees(
        widget.tenantId,
        widget.run['id'].toString(),
      ),
      widget.repository.loadEmployees(widget.tenantId),
    ]);
    return _RunData(
      employees: results[0] as List<Map<String, dynamic>>,
      names: results[1] as Map<String, Map<String, dynamic>>,
    );
  }

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(
      locale: 'en_IN',
      name: 'INR',
      symbol: '₹',
      decimalDigits: 0,
    );
    final period =
        '${widget.run['payroll_month']} ${widget.run['payroll_year']}';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.78,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$period payroll details',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                '${widget.run['employee_count']} employees · '
                '${widget.run['status']}',
              ),
              const SizedBox(height: 12),
              if (const {'Submitted', 'Processed', 'Paid'}
                  .contains(widget.run['status']))
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: widget.onGeneratePayslips,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Generate / refresh payslips'),
                  ),
                ),
              Expanded(
                child: FutureBuilder<_RunData>(
                  future: _data,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Text(
                          'Could not load employee payroll details:\n'
                          '${snapshot.error}',
                          textAlign: TextAlign.center,
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final data = snapshot.data!;
                    if (data.employees.isEmpty) {
                      return const Center(
                        child: Text('No employee-level payroll data exists.'),
                      );
                    }
                    return ListView.separated(
                      itemCount: data.employees.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final row = data.employees[index];
                        final employeeId = row['employee_id'].toString();
                        final employee = data.names[employeeId];
                        final detail = row['details'] is Map
                            ? Map<String, dynamic>.from(row['details'] as Map)
                            : const <String, dynamic>{};
                        final attendance = detail['attendance_status_counts'];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            employee?['name']?.toString() ?? employeeId,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            'Gross ${money.format(_number(row['gross_salary']))}'
                            ' · Deductions ${money.format(_number(row['deductions']))}'
                            ' · Net ${money.format(_number(row['net_salary']))}'
                            '${attendance is Map ? '\nAttendance records: ${attendance.entries.map((entry) => '${entry.key}: ${entry.value}').join(', ')}' : ''}',
                          ),
                          isThreeLine: true,
                          onTap: () => _showEmployeeBreakdown(
                            context,
                            row,
                            employee?['name']?.toString() ?? employeeId,
                            money,
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showEmployeeBreakdown(
    BuildContext context,
    Map<String, dynamic> row,
    String employeeName,
    NumberFormat money,
  ) {
    final details = row['details'] is Map
        ? Map<String, dynamic>.from(row['details'] as Map)
        : const <String, dynamic>{};
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  employeeName,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                _BreakdownLine(
                  label: 'Gross salary',
                  value: money.format(_number(row['gross_salary'])),
                ),
                _BreakdownLine(
                  label: 'Deductions',
                  value: money.format(_number(row['deductions'])),
                ),
                _BreakdownLine(
                  label: 'Net pay',
                  value: money.format(_number(row['net_salary'])),
                  bold: true,
                ),
                if (details['payment_mode'] != null)
                  _BreakdownLine(
                    label: 'Payment mode',
                    value: details['payment_mode'].toString(),
                  ),
                const SizedBox(height: 12),
                _componentSection('Earnings', details['earnings'], money),
                _componentSection('Deductions', details['deductions'], money),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _componentSection(
    String title,
    Object? rawComponents,
    NumberFormat money,
  ) {
    final components = rawComponents is List
        ? rawComponents.whereType<Map>().toList()
        : const <Map>[];
    if (components.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text('$title: no component breakdown saved.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        for (final component in components)
          Builder(
            builder: (context) {
              final amount = payrollDisplayComponentAmount(
                Map<String, dynamic>.from(component),
              );
              return _BreakdownLine(
                label: (component['name'] ??
                        component['component_name'] ??
                        component['component'] ??
                        'Component')
                    .toString(),
                value: amount == null ? 'Not calculated' : money.format(amount),
              );
            },
          ),
      ],
    );
  }
}

class _RunData {
  const _RunData({required this.employees, required this.names});

  final List<Map<String, dynamic>> employees;
  final Map<String, Map<String, dynamic>> names;
}

class _BreakdownLine extends StatelessWidget {
  const _BreakdownLine({
    required this.label,
    required this.value,
    this.bold = false,
  });

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
              ),
            ),
          ],
        ),
      );
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final lower = status.toLowerCase();
    final color = lower == 'paid'
        ? Colors.green
        : lower == 'cancelled'
            ? Colors.red
            : lower == 'processed'
                ? Colors.blue
                : Colors.orange;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        child: Text(
          status,
          style: TextStyle(
            color: color.shade700,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.account_balance_wallet_outlined, size: 52),
              const SizedBox(height: 12),
              Text(
                'No payroll runs yet',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              const Text(
                'Create a draft from active employee salary structures to '
                'review the employee-level payroll details.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined, size: 44),
              const SizedBox(height: 12),
              const Text('Could not load payroll runs'),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      );
}

class _PayrollPeriod {
  const _PayrollPeriod(this.month, this.year);

  final String month;
  final int year;
}

class _CreatePayrollRunDialog extends StatefulWidget {
  const _CreatePayrollRunDialog();

  @override
  State<_CreatePayrollRunDialog> createState() =>
      _CreatePayrollRunDialogState();
}

class _CreatePayrollRunDialogState extends State<_CreatePayrollRunDialog> {
  final _yearController = TextEditingController(
    text: DateTime.now().year.toString(),
  );
  late String _month = DateFormat('MMMM').format(DateTime.now());
  String? _yearError;
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  void dispose() {
    _yearController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Create draft payroll run'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _month,
              decoration: const InputDecoration(labelText: 'Payroll month'),
              items: _months
                  .map((month) =>
                      DropdownMenuItem(value: month, child: Text(month)))
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _month = value);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _yearController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Payroll year',
                errorText: _yearError,
              ),
              onChanged: (_) {
                if (_yearError != null) {
                  setState(() => _yearError = null);
                }
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Only saved salary structures are used. Missing salary data or '
              'unsupported deduction formulas prevent run creation.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final year = int.tryParse(_yearController.text.trim());
              if (year == null || year < 2000 || year > 2200) {
                setState(() => _yearError = 'Enter a year from 2000 to 2200.');
                return;
              }
              Navigator.pop(context, _PayrollPeriod(_month, year));
            },
            child: const Text('Create draft'),
          ),
        ],
      );
}

class _PaymentDetails {
  const _PaymentDetails(this.date, this.reference);

  final DateTime date;
  final String reference;
}

class _PaymentDetailsDialog extends StatefulWidget {
  const _PaymentDetailsDialog();

  @override
  State<_PaymentDetailsDialog> createState() => _PaymentDetailsDialogState();
}

class _PaymentDetailsDialogState extends State<_PaymentDetailsDialog> {
  final _referenceController = TextEditingController();
  DateTime _date = DateTime.now();
  String? _referenceError;

  @override
  void dispose() {
    _referenceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Confirm payroll payment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Payment date'),
              subtitle: Text(DateFormat.yMMMd().format(_date)),
              trailing: const Icon(Icons.calendar_month_outlined),
              onTap: () async {
                final selected = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2200),
                );
                if (selected != null) setState(() => _date = selected);
              },
            ),
            TextField(
              controller: _referenceController,
              decoration: InputDecoration(
                labelText: 'Payment reference',
                hintText: 'Bank transfer / transaction reference',
                errorText: _referenceError,
              ),
              onChanged: (_) {
                if (_referenceError != null) {
                  setState(() => _referenceError = null);
                }
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final reference = _referenceController.text.trim();
              if (reference.isEmpty) {
                setState(
                    () => _referenceError = 'Payment reference is required.');
                return;
              }
              Navigator.pop(context, _PaymentDetails(_date, reference));
            },
            child: const Text('Mark as paid'),
          ),
        ],
      );
}

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
