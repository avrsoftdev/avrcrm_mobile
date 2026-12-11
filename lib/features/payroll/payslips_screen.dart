import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth/access_control.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/app_user.dart';
import 'payroll_repository.dart';

class PayslipsScreen extends StatefulWidget {
  const PayslipsScreen({super.key});

  @override
  State<PayslipsScreen> createState() => _PayslipsScreenState();
}

class _PayslipsScreenState extends State<PayslipsScreen> {
  late final PayrollRepository _repository =
      PayrollRepository(Supabase.instance.client);
  List<Map<String, dynamic>> _payslips = const [];
  Map<String, Map<String, dynamic>> _employees = const {};
  bool _loading = true;
  String? _error;
  String? _activeDocumentId;

  String? get _tenantId =>
      AccessControl.scopedTenantId(context.read<AuthProvider>().user);

  bool _canView(AppUser? user) =>
      AccessControl.isAdmin(user) || AccessControl.isEmployee(user);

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
      final documents = await _repository.loadPayslips(tenantId);
      final isEmployee =
          context.read<AuthProvider>().user?.role == AppRole.employee;
      final employees = isEmployee
          ? <String, Map<String, dynamic>>{}
          : await _repository.loadEmployees(tenantId);
      if (!mounted) return;
      setState(() {
        _payslips = documents;
        _employees = employees;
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

  Future<void> _open(Map<String, dynamic> document) async {
    final id = document['id']?.toString();
    if (id == null) return;
    setState(() => _activeDocumentId = id);
    try {
      final bytes =
          await _repository.downloadPayslip(document['file_path'].toString());
      await Printing.layoutPdf(
        name: _fileName(document),
        onLayout: (_) async => bytes,
      );
    } catch (error) {
      _message('Could not open payslip: $error', error: true);
    } finally {
      if (mounted) setState(() => _activeDocumentId = null);
    }
  }

  Future<void> _share(Map<String, dynamic> document) async {
    final id = document['id']?.toString();
    if (id == null) return;
    setState(() => _activeDocumentId = id);
    try {
      final bytes =
          await _repository.downloadPayslip(document['file_path'].toString());
      await Printing.sharePdf(bytes: bytes, filename: _fileName(document));
    } catch (error) {
      _message('Could not share payslip: $error', error: true);
    } finally {
      if (mounted) setState(() => _activeDocumentId = null);
    }
  }

  String _fileName(Map<String, dynamic> document) {
    final period = document['period']?.toString() ?? 'payslip';
    return 'Payslip_${period.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')}.pdf';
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
    if (!_canView(user)) {
      return const Scaffold(
        body: Center(
          child: Text('Employee, HR, or administrator access is required.'),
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
        title: const Text('Payslips'),
        actions: [
          IconButton(
            tooltip: 'Refresh payslips',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorState(message: _error!, onRetry: _load)
              : _payslips.isEmpty
                  ? const _EmptyState()
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _payslips.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final document = _payslips[index];
                          final item = Map<String, dynamic>.from(
                            document['payroll_item'] as Map,
                          );
                          final employeeId =
                              document['employee_id']?.toString() ?? '';
                          final employeeName =
                              _employees[employeeId]?['name']?.toString();
                          final busy =
                              _activeDocumentId == document['id']?.toString();
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const CircleAvatar(
                                        child:
                                            Icon(Icons.receipt_long_outlined),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              document['period']?.toString() ??
                                                  'Payslip',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            if (employeeName != null)
                                              Text(employeeName),
                                            Text(
                                              document['status']?.toString() ??
                                                  'Issued',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Open payslip PDF',
                                        onPressed:
                                            busy ? null : () => _open(document),
                                        icon: busy
                                            ? const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const Icon(
                                                Icons.open_in_new_rounded,
                                              ),
                                      ),
                                      IconButton(
                                        tooltip: 'Share or download PDF',
                                        onPressed: busy
                                            ? null
                                            : () => _share(document),
                                        icon: const Icon(Icons.share_outlined),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  _ValueLine(
                                    label: 'Gross earnings',
                                    value: money.format(
                                      _number(item['gross_salary']),
                                    ),
                                  ),
                                  _ValueLine(
                                    label: 'Deductions',
                                    value: money
                                        .format(_number(item['deductions'])),
                                  ),
                                  _ValueLine(
                                    label: 'Net pay',
                                    value: money
                                        .format(_number(item['net_salary'])),
                                    bold: true,
                                  ),
                                  if (document['payment_date'] != null)
                                    _ValueLine(
                                      label: 'Payment date',
                                      value:
                                          document['payment_date'].toString(),
                                    ),
                                  if ((document['payment_reference']
                                              ?.toString() ??
                                          '')
                                      .isNotEmpty)
                                    _ValueLine(
                                      label: 'Payment reference',
                                      value: document['payment_reference']
                                          .toString(),
                                    ),
                                  _componentDetails(
                                    item['details'],
                                    money,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }

  Widget _componentDetails(Object? rawDetails, NumberFormat money) {
    if (rawDetails is! Map) return const SizedBox.shrink();
    final details = Map<String, dynamic>.from(rawDetails);
    final earnings = _components(details['earnings']);
    final deductions = _components(details['deductions']);
    if (earnings.isEmpty && deductions.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('No component breakdown is available for this payslip.'),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Earnings and deductions breakdown'),
        children: [
          for (final pair in [
            ('Earnings', earnings),
            ('Deductions', deductions),
          ])
            for (final component in pair.$2)
              _ValueLine(
                label:
                    '${pair.$1}: ${component['name'] ?? component['component_name'] ?? component['component'] ?? 'Component'}',
                value: payrollDisplayComponentAmount(
                          Map<String, dynamic>.from(component),
                        ) ==
                        null
                    ? 'Not calculated'
                    : money.format(
                        payrollDisplayComponentAmount(
                          Map<String, dynamic>.from(component),
                        )!,
                      ),
              ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _components(Object? raw) => raw is List
      ? raw
          .whereType<Map>()
          .map((component) => Map<String, dynamic>.from(component))
          .toList()
      : const [];
}

class _ValueLine extends StatelessWidget {
  const _ValueLine({
    required this.label,
    required this.value,
    this.bold = false,
  });

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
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

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.receipt_long_outlined, size: 52),
              const SizedBox(height: 12),
              Text(
                'No payslips available',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              const Text(
                'Individual payslips appear here after HR generates them '
                'from a processed payroll run.',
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
              const Text('Could not load payslips'),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      );
}

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
