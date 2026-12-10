import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/auth/access_control.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/theme/app_theme.dart';
import 'donation_receipt_pdf_service.dart';
import 'donation_repository.dart';

class DonationsScreen extends StatefulWidget {
  const DonationsScreen({super.key});

  @override
  State<DonationsScreen> createState() => _DonationsScreenState();
}

class _DonationsScreenState extends State<DonationsScreen>
    with SingleTickerProviderStateMixin {
  final DonationRepository _repository = DonationRepository();
  final DonationReceiptPdfService _pdfService = DonationReceiptPdfService();
  final TextEditingController _donationSearchController =
      TextEditingController();
  final TextEditingController _donorSearchController = TextEditingController();
  late final TabController _tabs;

  DonationWorkspace? _workspace;
  bool _loading = true;
  String? _error;
  String _donationSearch = '';
  String _donorSearch = '';
  String _dateFilter = 'all';
  DateTimeRange? _customRange;
  final Set<String> _sharingReceiptIds = {};

  static const _tabNames = [
    'Overview',
    'Donations',
    'Donors',
    'Funds',
    'Campaigns',
    'Pledges',
    'Receipts',
  ];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _tabNames.length, vsync: this);
    _tabs.addListener(_handleTabChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadWorkspace();
    });
  }

  void _handleTabChange() {
    if (!_tabs.indexIsChanging && mounted) setState(() {});
  }

  @override
  void dispose() {
    _tabs.removeListener(_handleTabChange);
    _tabs.dispose();
    _donationSearchController.dispose();
    _donorSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadWorkspace() async {
    final user = context.read<AuthProvider>().user;
    final tenantId = user?.tenantId.trim() ?? '';
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final workspace = await _repository.loadWorkspace(tenantId);
      if (!mounted) return;
      setState(() {
        _workspace = workspace;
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

  Future<void> _openDonationForm() async {
    final workspace = _workspace;
    final user = context.read<AuthProvider>().user;
    if (workspace == null || user == null) return;
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DonationFormScreen(
          repository: _repository,
          tenantId: user.tenantId,
          donors: workspace.donors,
          funds: workspace.funds,
          campaigns: workspace.campaigns,
          pledges: workspace.pledges,
        ),
      ),
    );
    if (created == true && mounted) {
      await _loadWorkspace();
      if (mounted)
        _showMessage('Donation recorded. Receipt and ledger entry created.');
    }
  }

  Future<void> _openDonorForm() async {
    final user = context.read<AuthProvider>().user;
    if (user == null) return;
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DonorFormScreen(
          repository: _repository,
          tenantId: user.tenantId,
          userId: user.id,
        ),
      ),
    );
    if (created == true && mounted) {
      await _loadWorkspace();
      if (mounted) _showMessage('Donor added.');
    }
  }

  Future<void> _openPledgeForm() async {
    final workspace = _workspace;
    final user = context.read<AuthProvider>().user;
    if (workspace == null || user == null) return;
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PledgeFormScreen(
          repository: _repository,
          tenantId: user.tenantId,
          userId: user.id,
          donors: workspace.donors,
          funds: workspace.funds,
          campaigns: workspace.campaigns,
        ),
      ),
    );
    if (created == true && mounted) {
      await _loadWorkspace();
      if (mounted) _showMessage('Pledge added.');
    }
  }

  void _showMessage(String message, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: error ? Colors.red.shade700 : null,
        ),
      );
  }

  Future<void> _selectDateFilter(String value) async {
    if (value == 'custom') {
      final now = DateTime.now();
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(now.year + 2),
        initialDateRange: _customRange,
      );
      if (!mounted || range == null) return;
      setState(() {
        _dateFilter = value;
        _customRange = range;
      });
      return;
    }
    setState(() {
      _dateFilter = value;
      _customRange = null;
    });
  }

  bool _inDateRange(Map<String, dynamic> donation) {
    if (_dateFilter == 'all') return true;
    final parsed =
        DateTime.tryParse(donation['donation_date']?.toString() ?? '');
    if (parsed == null) return false;
    final date = DateTime(parsed.year, parsed.month, parsed.day);
    final now = DateTime.now();
    switch (_dateFilter) {
      case 'month':
        return date.year == now.year && date.month == now.month;
      case 'quarter':
        return date.year == now.year && date.month ~/ 3 == now.month ~/ 3;
      case 'financialYear':
        final startYear = now.month >= 4 ? now.year : now.year - 1;
        final start = DateTime(startYear, 4);
        final end = DateTime(startYear + 1, 4);
        return !date.isBefore(start) && date.isBefore(end);
      case 'custom':
        final range = _customRange;
        if (range == null) return true;
        final start =
            DateTime(range.start.year, range.start.month, range.start.day);
        final end =
            DateTime(range.end.year, range.end.month, range.end.day + 1);
        return !date.isBefore(start) && date.isBefore(end);
      default:
        return true;
    }
  }

  List<Map<String, dynamic>> _filteredDonations(
    DonationWorkspace data, {
    String query = '',
  }) {
    final normalizedQuery = query.trim().toLowerCase();
    final rows = data.donations.where((donation) {
      if (!_inDateRange(donation)) return false;
      if (normalizedQuery.isEmpty) return true;
      final donor = _findById(data.donors, donation['donor_id']);
      final values = [
        donation['donation_number'],
        donation['transaction_reference'],
        donation['payment_mode'],
        donation['payment_status'],
        donation['amount'],
        donor?['donor_name'],
      ];
      return values.any(
        (value) =>
            value?.toString().toLowerCase().contains(normalizedQuery) ?? false,
      );
    }).toList();
    rows.sort(
      (a, b) => (b['donation_date']?.toString() ?? '')
          .compareTo(a['donation_date']?.toString() ?? ''),
    );
    return rows;
  }

  Map<String, dynamic>? _findById(List<Map<String, dynamic>> rows, Object? id) {
    if (id == null) return null;
    for (final row in rows) {
      if (row['id']?.toString() == id.toString()) return row;
    }
    return null;
  }

  Map<String, dynamic>? _receiptFor(
    DonationWorkspace data,
    Object? donationId,
  ) {
    if (donationId == null) return null;
    for (final receipt in data.receipts) {
      if (receipt['donation_id']?.toString() == donationId.toString()) {
        return receipt;
      }
    }
    return null;
  }

  Future<void> _shareReceipt(
    DonationWorkspace data,
    Map<String, dynamic> receipt,
  ) async {
    final receiptId = receipt['id']?.toString() ?? '';
    final donation = _findById(data.donations, receipt['donation_id']);
    if (donation == null) {
      _showMessage('The donation linked to this receipt could not be found.',
          error: true);
      return;
    }
    final donor = _findById(data.donors, donation['donor_id']);
    if (donor == null) {
      _showMessage('The donor linked to this receipt could not be found.',
          error: true);
      return;
    }

    setState(() => _sharingReceiptIds.add(receiptId));
    try {
      await _pdfService.share(
        receipt: receipt,
        donation: donation,
        donor: donor,
        fund: _findById(data.funds, donation['fund_id']),
      );
    } catch (error) {
      if (mounted) {
        _showMessage('Could not open the receipt PDF: $error', error: true);
      }
    } finally {
      if (mounted) setState(() => _sharingReceiptIds.remove(receiptId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    if (!AccessControl.canAccessModule(user, 'donations')) {
      return const Scaffold(
        body: SafeArea(
          child: Center(child: Text('Your role does not include Donations.')),
        ),
      );
    }
    final canManage = DonationPermissions.canManage(user);
    final data = _workspace;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Contributors & Donations'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Filter donation dates',
            icon: const Icon(Icons.date_range_rounded),
            onSelected: _selectDateFilter,
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'all', child: Text('All dates')),
              PopupMenuItem(value: 'month', child: Text('This month')),
              PopupMenuItem(value: 'quarter', child: Text('This quarter')),
              PopupMenuItem(
                value: 'financialYear',
                child: Text('This financial year'),
              ),
              PopupMenuItem(value: 'custom', child: Text('Custom range')),
            ],
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadWorkspace,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: _tabNames.map((name) => Tab(text: name)).toList(),
        ),
      ),
      floatingActionButton: _buildFab(canManage),
      body: _loading && data == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _loadErrorView()
              : data == null
                  ? _loadErrorView()
                  : TabBarView(
                      controller: _tabs,
                      children: [
                        _overviewTab(data),
                        _donationsTab(data),
                        _donorsTab(data),
                        _fundsTab(data),
                        _campaignsTab(data),
                        _pledgesTab(data),
                        _receiptsTab(data),
                      ],
                    ),
    );
  }

  Widget? _buildFab(bool canManage) {
    if (!canManage) return null;
    switch (_tabs.index) {
      case 1:
        return FloatingActionButton.extended(
          heroTag: 'donations-record-fab',
          onPressed: _loading ? null : _openDonationForm,
          icon: const Icon(Icons.add),
          label: const Text('Record donation'),
        );
      case 2:
        return FloatingActionButton.extended(
          heroTag: 'donations-add-donor-fab',
          onPressed: _loading ? null : _openDonorForm,
          icon: const Icon(Icons.person_add_alt_1),
          label: const Text('Add donor'),
        );
      case 5:
        return FloatingActionButton.extended(
          heroTag: 'donations-add-pledge-fab',
          onPressed: _loading ? null : _openPledgeForm,
          icon: const Icon(Icons.add),
          label: const Text('Add pledge'),
        );
      default:
        return null;
    }
  }

  Widget _loadErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 44),
            const SizedBox(height: 12),
            const Text(
              'Could not load Donations',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              _error ?? 'Donation data is not available.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _loading ? null : _loadWorkspace,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overviewTab(DonationWorkspace data) {
    final donations = _filteredDonations(data);
    final received =
        donations.where((row) => _isReceived(row['payment_status'])).toList();
    final total =
        received.fold<double>(0, (sum, row) => sum + _number(row['amount']));
    final activeDonors =
        data.donors.where((row) => row['status'] == 'Active').length;
    final pendingPledges = data.pledges
        .where((row) => !['Fulfilled', 'Cancelled'].contains(row['status']));
    final outstanding = pendingPledges.fold<double>(
      0,
      (sum, row) =>
          sum +
          (_number(row['pledged_amount']) - _number(row['received_amount'])),
    );
    final activeRecurring = data.recurringDonations
        .where((row) => row['status'] == 'Active')
        .length;
    final thisMonth = data.donations.where((row) {
      final date = DateTime.tryParse(row['donation_date']?.toString() ?? '');
      final now = DateTime.now();
      return date != null &&
          _isReceived(row['payment_status']) &&
          date.year == now.year &&
          date.month == now.month;
    }).fold<double>(0, (sum, row) => sum + _number(row['amount']));

    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          _dateRangeLabel(),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.65,
            children: [
              _metricCard(
                'Received',
                _money(total),
                Icons.volunteer_activism_outlined,
                '${received.length} donations',
              ),
              _metricCard(
                'This month',
                _money(thisMonth),
                Icons.calendar_month_outlined,
                'Current month',
              ),
              _metricCard(
                'Donors',
                '${data.donors.length}',
                Icons.people_outline,
                '$activeDonors active',
              ),
              _metricCard(
                'Outstanding pledges',
                _money(outstanding),
                Icons.handshake_outlined,
                '${pendingPledges.length} open',
              ),
              _metricCard(
                'Active recurring',
                '$activeRecurring',
                Icons.autorenew_rounded,
                'Recurring plans',
              ),
              _metricCard(
                'Receipts',
                '${data.receipts.length}',
                Icons.receipt_long_outlined,
                'Recorded',
              ),
            ],
          ),
          const SizedBox(height: 20),
          _sectionTitle('Recent donations'),
          if (donations.isEmpty)
            _emptyMessage('No donations in this date range.')
          else
            ...donations.take(5).map((row) => _donationCard(data, row)),
        ],
      ),
    );
  }

  Widget _donationsTab(DonationWorkspace data) {
    final donations = _filteredDonations(data, query: _donationSearch);
    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          _searchField(
            controller: _donationSearchController,
            query: _donationSearch,
            hint: 'Search donation number, donor, payment, status',
            onChanged: (value) => setState(() => _donationSearch = value),
          ),
          const SizedBox(height: 8),
          _dateRangeLabel(),
          const SizedBox(height: 8),
          if (donations.isEmpty)
            _emptyMessage(
              _donationSearch.isEmpty
                  ? 'No donations match this date range.'
                  : 'No donations match your search.',
            )
          else
            ...donations.map((row) => _donationCard(data, row)),
        ],
      ),
    );
  }

  Widget _donorsTab(DonationWorkspace data) {
    final query = _donorSearch.trim().toLowerCase();
    final donors = data.donors.where((donor) {
      if (query.isEmpty) return true;
      return [
        donor['donor_number'],
        donor['donor_name'],
        donor['organization_name'],
        donor['email'],
        donor['mobile'],
      ].any(
          (value) => value?.toString().toLowerCase().contains(query) ?? false);
    }).toList();
    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          _searchField(
            controller: _donorSearchController,
            query: _donorSearch,
            hint: 'Search donors',
            onChanged: (value) => setState(() => _donorSearch = value),
          ),
          const SizedBox(height: 8),
          if (donors.isEmpty)
            _emptyMessage(
              data.donors.isEmpty
                  ? 'No donors yet. Add a donor to get started.'
                  : 'No donors match your search.',
            )
          else
            ...donors.map(
              (donor) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  leading: CircleAvatar(
                    backgroundColor:
                        Theme.of(context).colorScheme.primaryContainer,
                    child: Icon(
                      Icons.person_outline,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  title: Text(
                    _text(donor, 'donor_name', 'Unnamed donor'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      [
                        _text(donor, 'donor_number'),
                        _text(donor, 'donor_type'),
                        if (_text(donor, 'mobile').isNotEmpty)
                          _text(donor, 'mobile'),
                        if (_text(donor, 'email').isNotEmpty)
                          _text(donor, 'email'),
                      ].where((value) => value.isNotEmpty).join(' · '),
                    ),
                  ),
                  trailing: _statusChip(_text(donor, 'status', 'Active')),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _fundsTab(DonationWorkspace data) {
    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (data.funds.isEmpty)
            _emptyMessage('No funds have been added.')
          else
            ...data.funds.map((fund) {
              final goal = _number(fund['fundraising_goal']);
              final collected = _number(fund['amount_collected']);
              final progress = goal <= 0 ? 0.0 : (collected / goal).clamp(0, 1);
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              _text(fund, 'fund_name', 'Unnamed fund'),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          _statusChip(_text(fund, 'status', 'Active')),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          _text(fund, 'fund_code'),
                          _text(fund, 'category'),
                          _text(fund, 'restriction_type'),
                        ].where((value) => value.isNotEmpty).join(' · '),
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: progress.toDouble()),
                      const SizedBox(height: 8),
                      Text('${_money(collected)} collected of ${_money(goal)}'),
                      if (_text(fund, 'description').isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_text(fund, 'description')),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _campaignsTab(DonationWorkspace data) {
    final received = _filteredDonations(data)
        .where((row) => _isReceived(row['payment_status']));
    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (data.campaigns.isEmpty)
            _emptyMessage('No campaigns have been added.')
          else
            ...data.campaigns.map((campaign) {
              final collected = received
                  .where((row) =>
                      row['campaign_id']?.toString() ==
                      campaign['id']?.toString())
                  .fold<double>(0, (sum, row) => sum + _number(row['amount']));
              final goal = _number(campaign['campaign_goal']);
              final progress = goal <= 0 ? 0.0 : (collected / goal).clamp(0, 1);
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _text(campaign, 'campaign_name', 'Campaign'),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          _statusChip(_text(campaign, 'status', 'Active')),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          _text(campaign, 'campaign_code'),
                          _dateText(campaign['start_date']),
                          _dateText(campaign['end_date']),
                        ].where((value) => value.isNotEmpty).join(' · '),
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: progress.toDouble()),
                      const SizedBox(height: 8),
                      Text(
                        '${_money(collected)} collected of ${_money(goal)}',
                      ),
                      if (_text(campaign, 'description').isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_text(campaign, 'description')),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _pledgesTab(DonationWorkspace data) {
    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (data.pledges.isEmpty)
            _emptyMessage('No pledges have been recorded.')
          else
            ...data.pledges.map((pledge) {
              final donor = _findById(data.donors, pledge['donor_id']);
              final amount = _number(pledge['pledged_amount']);
              final received = _number(pledge['received_amount']);
              final outstanding = amount - received;
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _text(pledge, 'pledge_number', 'Pledge'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          _statusChip(_text(pledge, 'status', 'Pending')),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(_text(
                          donor ?? const {}, 'donor_name', 'Unknown donor')),
                      const SizedBox(height: 8),
                      Text(
                        'Pledged ${_money(amount)} · Received ${_money(received)}',
                      ),
                      Text(
                        'Outstanding ${_money(outstanding)} · '
                        'Due ${_dateText(pledge['expected_payment_date']).isEmpty ? 'not set' : _dateText(pledge['expected_payment_date'])}',
                      ),
                      if (_text(pledge, 'notes').isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(_text(pledge, 'notes')),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _receiptsTab(DonationWorkspace data) {
    return _refreshable(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (data.receipts.isEmpty)
            _emptyMessage('No receipts are available yet.')
          else
            ...data.receipts.map((receipt) {
              final donation =
                  _findById(data.donations, receipt['donation_id']);
              final donor = donation == null
                  ? null
                  : _findById(data.donors, donation['donor_id']);
              final emailedAt = receipt['emailed_at'];
              final receiptId = receipt['id']?.toString() ?? '';
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  leading: const CircleAvatar(
                    child: Icon(Icons.receipt_long_outlined),
                  ),
                  title: Text(
                    _text(receipt, 'receipt_number', 'Receipt'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      [
                        _dateText(receipt['receipt_date']),
                        _text(donor ?? const {}, 'donor_name', 'Unknown donor'),
                        emailedAt == null
                            ? 'Not emailed'
                            : 'Email recorded ${_dateText(emailedAt)}',
                      ].join(' · '),
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Share receipt PDF',
                    onPressed: donation == null ||
                            donor == null ||
                            _sharingReceiptIds.contains(receiptId)
                        ? null
                        : () => _shareReceipt(data, receipt),
                    icon: _sharingReceiptIds.contains(receiptId)
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.ios_share_rounded),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _donationCard(
    DonationWorkspace data,
    Map<String, dynamic> donation,
  ) {
    final donor = _findById(data.donors, donation['donor_id']);
    final receipt = _receiptFor(data, donation['id']);
    final donationId = donation['id']?.toString() ?? '';
    final busy = receipt != null &&
        _sharingReceiptIds.contains(receipt['id']?.toString());
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    _text(donation, 'donation_number', 'Donation'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  _money(donation['amount']),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(_text(donor ?? const {}, 'donor_name', 'Unknown donor')),
            const SizedBox(height: 5),
            Wrap(
              spacing: 8,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(_dateText(donation['donation_date'])),
                Text(_text(donation, 'payment_mode', 'Payment mode not set')),
                _statusChip(_text(donation, 'payment_status', 'Unknown')),
              ],
            ),
            if (_text(donation, 'transaction_reference').isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                'Reference: ${_text(donation, 'transaction_reference')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (receipt != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: busy || donor == null
                      ? null
                      : () => _shareReceipt(data, receipt),
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.picture_as_pdf_outlined),
                  label: Text(
                    'Receipt ${_text(receipt, 'receipt_number', '')}'.trim(),
                  ),
                ),
              ),
            ] else if (donationId.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                'No receipt record is linked to this donation.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _dateRangeLabel() {
    final label = switch (_dateFilter) {
      'month' => 'This month',
      'quarter' => 'This quarter',
      'financialYear' => 'This financial year',
      'custom' when _customRange != null =>
        '${_dateText(_customRange!.start.toIso8601String())} – '
            '${_dateText(_customRange!.end.toIso8601String())}',
      'custom' => 'Custom date range',
      _ => 'All dates',
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: Chip(
        avatar: const Icon(Icons.filter_list_rounded, size: 17),
        label: Text(label),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _metricCard(String title, String value, IconData icon, String detail) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, color: theme.colorScheme.primary, size: 21),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(detail, style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchField({
    required TextEditingController controller,
    required String query,
    required String hint,
    required ValueChanged<String> onChanged,
  }) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search_rounded),
        hintText: hint,
        suffixIcon: query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
                icon: const Icon(Icons.close),
              ),
      ),
    );
  }

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          title,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
      );

  Widget _emptyMessage(String message) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 18),
        child: Column(
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 38,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 10),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      );

  Widget _statusChip(String status) => Chip(
        label: Text(status),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      );

  Widget _refreshable({required Widget child}) => RefreshIndicator(
        onRefresh: _loadWorkspace,
        child: child,
      );

  String _money(Object? value) => NumberFormat.currency(
        locale: 'en_IN',
        symbol: '₹',
        decimalDigits: 2,
      ).format(_number(value));

  String _dateText(Object? value) {
    if (value == null || value.toString().trim().isEmpty) return '';
    final parsed = DateTime.tryParse(value.toString());
    if (parsed == null) return value.toString();
    return DateFormat('dd MMM yyyy').format(parsed);
  }

  String _text(Map<String, dynamic> row, String key, [String fallback = '']) {
    final value = row[key]?.toString().trim() ?? '';
    return value.isEmpty ? fallback : value;
  }

  double _number(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString().replaceAll(',', '') ?? '') ?? 0;
  }

  bool _isReceived(Object? status) =>
      status?.toString().toLowerCase() == 'received';
}

class DonationFormScreen extends StatefulWidget {
  const DonationFormScreen({
    required this.repository,
    required this.tenantId,
    required this.donors,
    required this.funds,
    required this.campaigns,
    required this.pledges,
    super.key,
  });

  final DonationRepository repository;
  final String tenantId;
  final List<Map<String, dynamic>> donors;
  final List<Map<String, dynamic>> funds;
  final List<Map<String, dynamic>> campaigns;
  final List<Map<String, dynamic>> pledges;

  @override
  State<DonationFormScreen> createState() => _DonationFormScreenState();
}

class _DonationFormScreenState extends State<DonationFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _purpose = TextEditingController();
  final _remarks = TextEditingController();
  String? _donorId;
  String? _fundId;
  String? _campaignId;
  String? _pledgeId;
  String _donationType = 'One-time';
  String _paymentMode = 'UPI';
  DateTime _donationDate = DateTime.now();
  String? _idempotencyKey;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _purpose.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _donationDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (picked != null) setState(() => _donationDate = picked);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final draft = DonationDraft(
      donorId: _donorId ?? '',
      fundId: _fundId,
      campaignId: _campaignId,
      amount: double.tryParse(_amount.text.trim()) ?? double.nan,
      currency: 'INR',
      donationType: _donationType,
      paymentMode: _paymentMode,
      transactionReference: _reference.text,
      donationDate: DateFormat('yyyy-MM-dd').format(_donationDate),
      donationPurpose: _purpose.text,
      remarks: _remarks.text,
      pledgeId: _pledgeId,
    );
    _idempotencyKey ??= DonationRepository.newIdempotencyKey();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.recordDonation(
        tenantId: widget.tenantId,
        draft: draft,
        idempotencyKey: _idempotencyKey!,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Record donation')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (widget.donors.isEmpty)
              const _FormNotice(
                message: 'Add a donor before recording a donation.',
              ),
            _selectField(
              label: 'Donor *',
              value: _donorId,
              rows: widget.donors,
              idKey: 'id',
              nameKey: 'donor_name',
              onChanged: (value) => setState(() => _donorId = value),
              validator: (value) => value == null ? 'Select a donor.' : null,
            ),
            const SizedBox(height: 14),
            _selectField(
              label: 'Fund (optional)',
              value: _fundId,
              rows: widget.funds,
              idKey: 'id',
              nameKey: 'fund_name',
              optional: true,
              onChanged: (value) => setState(() => _fundId = value),
            ),
            const SizedBox(height: 14),
            _selectField(
              label: 'Campaign (optional)',
              value: _campaignId,
              rows: widget.campaigns,
              idKey: 'id',
              nameKey: 'campaign_name',
              optional: true,
              onChanged: (value) => setState(() => _campaignId = value),
            ),
            const SizedBox(height: 14),
            _selectField(
              label: 'Pledge (optional)',
              value: _pledgeId,
              rows: widget.pledges
                  .where((row) => row['status'] != 'Fulfilled')
                  .toList(),
              idKey: 'id',
              nameKey: 'pledge_number',
              optional: true,
              onChanged: (value) => setState(() => _pledgeId = value),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _amount,
              decoration: const InputDecoration(
                labelText: 'Amount *',
                prefixText: '₹ ',
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              validator: (value) {
                final amount = double.tryParse(value?.trim() ?? '');
                if (amount == null || !amount.isFinite || amount <= 0) {
                  return 'Enter an amount greater than zero.';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text('Donation date *'),
              subtitle: Text(DateFormat('dd MMM yyyy').format(_donationDate)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickDate,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            const SizedBox(height: 14),
            _choiceField(
              label: 'Donation type *',
              value: _donationType,
              options: const ['One-time', 'Recurring', 'Pledge', 'In-kind'],
              onChanged: (value) => setState(() => _donationType = value),
            ),
            const SizedBox(height: 14),
            _choiceField(
              label: 'Payment mode *',
              value: _paymentMode,
              options: const [
                'Cash',
                'UPI',
                'Bank Transfer',
                'Cheque',
                'Credit/Debit Card',
                'Payment Gateway',
              ],
              onChanged: (value) => setState(() => _paymentMode = value),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _reference,
              decoration:
                  const InputDecoration(labelText: 'Transaction reference'),
              textCapitalization: TextCapitalization.characters,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _purpose,
              decoration: const InputDecoration(labelText: 'Donation purpose'),
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _remarks,
              decoration: const InputDecoration(labelText: 'Remarks'),
              textCapitalization: TextCapitalization.sentences,
              maxLines: 3,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _FormNotice(message: _error!, isError: true),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _saving ? null : _submit,
              icon: _saving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_circle_outline),
              label: Text(_saving ? 'Recording…' : 'Record donation'),
            ),
          ],
        ),
      ),
    );
  }
}

class DonorFormScreen extends StatefulWidget {
  const DonorFormScreen({
    required this.repository,
    required this.tenantId,
    required this.userId,
    super.key,
  });

  final DonationRepository repository;
  final String tenantId;
  final String userId;

  @override
  State<DonorFormScreen> createState() => _DonorFormScreenState();
}

class _DonorFormScreenState extends State<DonorFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{
    for (final key in [
      'name',
      'organization',
      'email',
      'mobile',
      'address',
      'city',
      'state',
      'country',
      'pan',
      'gstin',
      'category',
      'notes',
    ])
      key: TextEditingController(text: key == 'country' ? 'India' : ''),
  };
  String _type = 'Individual';
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.addDonor(
        tenantId: widget.tenantId,
        userId: widget.userId,
        draft: DonorDraft(
          name: _controllers['name']!.text,
          type: _type,
          organizationName: _controllers['organization']!.text,
          email: _controllers['email']!.text,
          mobile: _controllers['mobile']!.text,
          address: _controllers['address']!.text,
          city: _controllers['city']!.text,
          state: _controllers['state']!.text,
          country: _controllers['country']!.text,
          panNumber: _controllers['pan']!.text,
          gstin: _controllers['gstin']!.text,
          category: _controllers['category']!.text,
          notes: _controllers['notes']!.text,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add donor')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _controllers['name'],
              decoration: const InputDecoration(labelText: 'Donor name *'),
              textCapitalization: TextCapitalization.words,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Donor name is required.'
                  : null,
            ),
            const SizedBox(height: 14),
            _choiceField(
              label: 'Donor type',
              value: _type,
              options: const ['Individual', 'Company', 'Organization', 'Trust'],
              onChanged: (value) => setState(() => _type = value),
            ),
            const SizedBox(height: 14),
            _textField('organization', 'Organization name'),
            const SizedBox(height: 14),
            _textField(
              'email',
              'Email address',
              keyboardType: TextInputType.emailAddress,
              validator: (value) {
                if (value != null &&
                    value.trim().isNotEmpty &&
                    !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                        .hasMatch(value.trim())) {
                  return 'Enter a valid email address.';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            _textField('mobile', 'Mobile number',
                keyboardType: TextInputType.phone),
            const SizedBox(height: 14),
            _textField('address', 'Address', maxLines: 2),
            const SizedBox(height: 14),
            _textField('city', 'City'),
            const SizedBox(height: 14),
            _textField('state', 'State'),
            const SizedBox(height: 14),
            _textField('country', 'Country'),
            const SizedBox(height: 14),
            _textField('pan', 'PAN number'),
            const SizedBox(height: 14),
            _textField('gstin', 'GSTIN'),
            const SizedBox(height: 14),
            _textField('category', 'Donor category'),
            const SizedBox(height: 14),
            _textField('notes', 'Notes', maxLines: 3),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _FormNotice(message: _error!, isError: true),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(_saving ? 'Saving…' : 'Save donor'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _textField(
    String key,
    String label, {
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    int maxLines = 1,
  }) =>
      TextFormField(
        controller: _controllers[key],
        decoration: InputDecoration(labelText: label),
        keyboardType: keyboardType,
        validator: validator,
        maxLines: maxLines,
      );
}

class PledgeFormScreen extends StatefulWidget {
  const PledgeFormScreen({
    required this.repository,
    required this.tenantId,
    required this.userId,
    required this.donors,
    required this.funds,
    required this.campaigns,
    super.key,
  });

  final DonationRepository repository;
  final String tenantId;
  final String userId;
  final List<Map<String, dynamic>> donors;
  final List<Map<String, dynamic>> funds;
  final List<Map<String, dynamic>> campaigns;

  @override
  State<PledgeFormScreen> createState() => _PledgeFormScreenState();
}

class _PledgeFormScreenState extends State<PledgeFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _notes = TextEditingController();
  String? _donorId;
  String? _fundId;
  String? _campaignId;
  DateTime _pledgeDate = DateTime.now();
  DateTime? _expectedDate;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool expected}) async {
    final initial = expected ? _expectedDate ?? DateTime.now() : _pledgeDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
    );
    if (picked == null) return;
    setState(() {
      if (expected) {
        _expectedDate = picked;
      } else {
        _pledgeDate = picked;
      }
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.createPledge(
        tenantId: widget.tenantId,
        userId: widget.userId,
        draft: PledgeDraft(
          donorId: _donorId ?? '',
          amount: double.tryParse(_amount.text.trim()) ?? double.nan,
          pledgeDate: DateFormat('yyyy-MM-dd').format(_pledgeDate),
          expectedPaymentDate: _expectedDate == null
              ? null
              : DateFormat('yyyy-MM-dd').format(_expectedDate!),
          fundId: _fundId,
          campaignId: _campaignId,
          notes: _notes.text,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add pledge')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.donors.isEmpty)
              const _FormNotice(
                message: 'Add a donor before creating a pledge.',
              ),
            _selectField(
              label: 'Donor *',
              value: _donorId,
              rows: widget.donors,
              idKey: 'id',
              nameKey: 'donor_name',
              onChanged: (value) => setState(() => _donorId = value),
              validator: (value) => value == null ? 'Select a donor.' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _amount,
              decoration: const InputDecoration(
                labelText: 'Pledged amount *',
                prefixText: '₹ ',
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              validator: (value) {
                final amount = double.tryParse(value?.trim() ?? '');
                if (amount == null || !amount.isFinite || amount <= 0) {
                  return 'Enter an amount greater than zero.';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            _dateTile(
              'Pledge date *',
              _pledgeDate,
              () => _pickDate(expected: false),
            ),
            const SizedBox(height: 14),
            _dateTile(
              'Expected payment date (optional)',
              _expectedDate,
              () => _pickDate(expected: true),
              emptyText: 'Choose a date',
            ),
            const SizedBox(height: 14),
            _selectField(
              label: 'Fund (optional)',
              value: _fundId,
              rows: widget.funds,
              idKey: 'id',
              nameKey: 'fund_name',
              optional: true,
              onChanged: (value) => setState(() => _fundId = value),
            ),
            const SizedBox(height: 14),
            _selectField(
              label: 'Campaign (optional)',
              value: _campaignId,
              rows: widget.campaigns,
              idKey: 'id',
              nameKey: 'campaign_name',
              optional: true,
              onChanged: (value) => setState(() => _campaignId = value),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _notes,
              decoration: const InputDecoration(labelText: 'Notes'),
              maxLines: 3,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _FormNotice(message: _error!, isError: true),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(_saving ? 'Saving…' : 'Save pledge'),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _choiceField({
  required String label,
  required String value,
  required List<String> options,
  required ValueChanged<String> onChanged,
}) =>
    DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: options
          .map((option) => DropdownMenuItem(value: option, child: Text(option)))
          .toList(),
      onChanged: (next) {
        if (next != null) onChanged(next);
      },
    );

Widget _selectField({
  required String label,
  required String? value,
  required List<Map<String, dynamic>> rows,
  required String idKey,
  required String nameKey,
  required ValueChanged<String?> onChanged,
  String? Function(String?)? validator,
  bool optional = false,
}) {
  final ids = rows.map((row) => row[idKey]?.toString() ?? '').toSet();
  final selectedValue = value != null && ids.contains(value) ? value : '';
  return DropdownButtonFormField<String>(
    initialValue: selectedValue.isEmpty && !optional ? null : selectedValue,
    decoration: InputDecoration(labelText: label),
    validator: validator,
    items: [
      if (optional) const DropdownMenuItem(value: '', child: Text('None')),
      ...rows.map(
        (row) => DropdownMenuItem(
          value: row[idKey].toString(),
          child: Text(
            row[nameKey]?.toString() ?? '',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ],
    onChanged: (next) => onChanged(next == null || next.isEmpty ? null : next),
  );
}

Widget _dateTile(String title, DateTime? value, VoidCallback onTap,
        {String emptyText = ''}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(title),
      subtitle: Text(
        value == null ? emptyText : DateFormat('dd MMM yyyy').format(value),
      ),
      trailing: const Icon(Icons.calendar_today_outlined),
      onTap: onTap,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.25)),
      ),
    );

class _FormNotice extends StatelessWidget {
  const _FormNotice({required this.message, this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(isError ? Icons.error_outline : Icons.info_outline,
              color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}
