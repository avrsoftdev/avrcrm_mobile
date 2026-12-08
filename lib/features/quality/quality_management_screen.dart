import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/auth/access_control.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/app_user.dart';
import 'quality_repository.dart';

class QualityManagementScreen extends StatefulWidget {
  const QualityManagementScreen({super.key});

  @override
  State<QualityManagementScreen> createState() =>
      _QualityManagementScreenState();
}

class _QualityManagementScreenState extends State<QualityManagementScreen> {
  final _repository = QualityManagementRepository();
  final _searchController = TextEditingController();
  QualityWorkspace? _workspace;
  List<QualityAssignee> _assignees = const [];
  bool _loading = true;
  String? _error;
  String? _assigneeWarning;
  String _statusFilter = 'All';
  String _priorityFilter = 'All';
  String _assigneeFilter = 'All';
  String _relatedFilter = '';
  DateTime? _dateFrom;
  DateTime? _dateTo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _assigneeWarning = null;
    });
    try {
      final workspace = await _repository.loadWorkspace();
      List<QualityAssignee> assignees = const [];
      String? assigneeWarning;
      try {
        assignees = await _repository.loadAssignees();
      } catch (error) {
        assigneeWarning =
            'Team directory is unavailable; assignment options may be limited. $error';
      }
      if (!mounted) return;
      setState(() {
        _workspace = workspace;
        _assignees = assignees;
        _assigneeWarning = assigneeWarning;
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

  Future<void> _create(String kind) async {
    final workspace = _workspace;
    if (workspace == null) return;
    final user = context.read<AuthProvider>().user;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _QualityRecordForm(
        kind: kind,
        repository: _repository,
        currentUser: user,
        assignees: _assignees,
        issues: workspace.issues,
        inspections: workspace.inspections,
        customers: workspace.customers,
        statuses: workspace.statuses[_recordType(kind)] ??
            QualityManagementRepository.defaultStatuses[_recordType(kind)]!,
      ),
    );
    if (saved == true) {
      _message('$kind saved successfully.');
      await _load();
    }
  }

  Future<void> _edit(String kind, Map<String, dynamic> record) async {
    final workspace = _workspace;
    if (workspace == null) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _QualityRecordForm(
        kind: kind,
        initial: record,
        repository: _repository,
        currentUser: context.read<AuthProvider>().user,
        assignees: _assignees,
        issues: workspace.issues,
        inspections: workspace.inspections,
        customers: workspace.customers,
        statuses: workspace.statuses[_recordType(kind)] ??
            QualityManagementRepository.defaultStatuses[_recordType(kind)]!,
      ),
    );
    if (saved == true) {
      _message('$kind updated.');
      await _load();
    }
  }

  Future<void> _changeStatus(
    String kind,
    Map<String, dynamic> record,
    List<String> statuses,
  ) async {
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Update status'),
        children: [
          for (final status in statuses)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, status),
              child: Text(status),
            ),
        ],
      ),
    );
    if (selected == null || selected == record['status']) return;
    if (kind == 'CAPA' &&
        selected == 'Verified' &&
        record['status'] != 'Completed' &&
        record['status'] != 'Verified') {
      _message('Mark this action Completed before verifying it.');
      return;
    }
    try {
      final payload = <String, dynamic>{'status': selected};
      if (kind == 'Issue' && selected == 'Resolved') {
        payload['resolved_at'] = DateTime.now().toUtc().toIso8601String();
      }
      if (kind == 'CAPA' && selected == 'Verified') {
        payload['verified_by'] = context.read<AuthProvider>().user?.id;
        payload['verified_at'] = DateTime.now().toUtc().toIso8601String();
      }
      if (kind == 'CAPA' && selected != 'Verified') {
        payload['verified_by'] = null;
        payload['verified_at'] = null;
      }
      await _repository.update(
          _tableFor(kind), record['id'].toString(), payload);
      if (!mounted) return;
      _message('Status updated.');
      await _load();
    } catch (error) {
      _message('Could not update status: $error', error: true);
    }
  }

  Future<void> _delete(String kind, Map<String, dynamic> record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Archive $kind?'),
        content:
            const Text('This record will be hidden from the active lists.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _repository.update(
        _tableFor(kind),
        record['id'].toString(),
        {'deleted_at': DateTime.now().toUtc().toIso8601String()},
      );
      if (!mounted) return;
      _message('$kind archived.');
      await _load();
    } catch (error) {
      _message('Could not archive $kind: $error', error: true);
    }
  }

  Future<void> _showIssue(Map<String, dynamic> issue) async {
    final commentsController = TextEditingController();
    var comments = <Map<String, dynamic>>[];
    var loading = true;
    var started = false;
    String? loadError;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          if (!started) {
            started = true;
            _repository.loadComments(issue['id'].toString()).then((rows) {
              if (sheetContext.mounted) {
                setSheetState(() {
                  comments = rows;
                  loading = false;
                });
              }
            }).catchError((Object error) {
              if (sheetContext.mounted) {
                setSheetState(() {
                  loadError = error.toString();
                  loading = false;
                });
              }
            });
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              MediaQuery.viewInsetsOf(context).bottom + 24,
            ),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.78,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(issue['title']?.toString() ?? 'Quality issue',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text(issue['description']?.toString() ?? ''),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _StatusChip(label: issue['status']?.toString() ?? 'New'),
                      _StatusChip(
                        label: issue['priority']?.toString() ?? 'Medium',
                        priority: true,
                      ),
                      if ((issue['assigned_to']?.toString() ?? '').isNotEmpty)
                        _StatusChip(label: 'Assigned: ${issue['assigned_to']}'),
                    ],
                  ),
                  const Divider(height: 24),
                  const Text('Comments',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: loading
                        ? const Center(child: CircularProgressIndicator())
                        : loadError != null
                            ? Center(
                                child:
                                    Text('Could not load comments: $loadError'))
                            : comments.isEmpty
                                ? const Center(child: Text('No comments yet.'))
                                : ListView.separated(
                                    itemCount: comments.length,
                                    separatorBuilder: (_, __) =>
                                        const Divider(height: 12),
                                    itemBuilder: (_, index) {
                                      final comment = comments[index];
                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(
                                          comment['created_by_name']
                                                  ?.toString() ??
                                              'Team member',
                                        ),
                                        subtitle: Text(
                                          comment['comment']?.toString() ?? '',
                                        ),
                                        trailing: Text(
                                          _shortDate(comment['created_at']),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      );
                                    },
                                  ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: commentsController,
                          minLines: 1,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            hintText: 'Add a comment...',
                          ),
                        ),
                      ),
                      IconButton.filled(
                        tooltip: 'Send comment',
                        onPressed: () async {
                          final text = commentsController.text.trim();
                          if (text.isEmpty) return;
                          try {
                            final user = context.read<AuthProvider>().user;
                            await _repository.addComment(
                              issueId: issue['id'].toString(),
                              comment: text,
                              authorName: user?.name ?? 'Team member',
                            );
                            commentsController.clear();
                            final rows = await _repository
                                .loadComments(issue['id'].toString());
                            if (sheetContext.mounted) {
                              setSheetState(() => comments = rows);
                            }
                          } catch (error) {
                            if (sheetContext.mounted) {
                              ScaffoldMessenger.of(sheetContext).showSnackBar(
                                SnackBar(
                                    content: Text('Comment failed: $error')),
                              );
                            }
                          }
                        },
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    commentsController.dispose();
  }

  Future<void> _showDetails(
    String kind,
    Map<String, dynamic> record,
  ) async {
    final checklist = record['checklist'];
    final photos = record['photo_paths'];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.84,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text(
              record['title']?.toString() ?? kind,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _StatusChip(label: record['status']?.toString() ?? ''),
                if (record['priority'] != null)
                  _StatusChip(
                    label: record['priority'].toString(),
                    priority: true,
                  ),
              ],
            ),
            const SizedBox(height: 16),
            for (final entry in <String, String?>{
              'Description': record['description']?.toString(),
              'Notes': record['notes']?.toString(),
              'Completion notes': record['completion_notes']?.toString(),
              'Assignee':
                  (record['assigned_to'] ?? record['owner'])?.toString(),
              'Customer': record['customer_name']?.toString(),
              'Project': record['project_name']?.toString(),
              'Related record': record['related_record']?.toString(),
              'Due date': _shortDate(record['due_date']),
              'Scheduled date': _shortDate(record['scheduled_date']),
            }.entries)
              if (entry.value != null &&
                  entry.value!.isNotEmpty &&
                  entry.value != '—')
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.key,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(entry.value!),
                    ],
                  ),
                ),
            if (checklist is List && checklist.isNotEmpty) ...[
              const Divider(height: 24),
              const Text('Inspection checklist',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              for (final item in checklist.whereType<Map>())
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    switch (item['result']) {
                      'Pass' => Icons.check_circle_outline,
                      'Fail' => Icons.cancel_outlined,
                      'N/A' => Icons.remove_circle_outline,
                      _ => Icons.radio_button_unchecked,
                    },
                  ),
                  title: Text(item['item']?.toString() ?? ''),
                  subtitle: Text([
                    item['result']?.toString() ?? 'Pending',
                    if ((item['note']?.toString() ?? '').isNotEmpty)
                      item['note'].toString(),
                  ].join(' · ')),
                ),
            ],
            if (photos is List && photos.isNotEmpty) ...[
              const Divider(height: 24),
              const Text('Inspection photos',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final path in photos.map((value) => value.toString()))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: FutureBuilder<String>(
                    future: _repository.inspectionPhotoUrl(path),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Text('Could not load photo: ${snapshot.error}');
                      }
                      if (!snapshot.hasData) {
                        return const SizedBox(
                          height: 100,
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.network(
                          snapshot.data!,
                          height: 190,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (_, error, __) => Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('Photo could not be displayed: $error'),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _manageStatuses() async {
    if (!AccessControl.isAdmin(context.read<AuthProvider>().user)) return;
    final currentStatuses = _workspace?.statuses;
    if (currentStatuses == null) return;
    final controller = TextEditingController();
    var statusType = 'issue';
    var statuses = {
      for (final entry in currentStatuses.entries)
        entry.key: List<String>.from(entry.value),
    };
    var dialogError = '';
    var changed = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final values = statuses[statusType] ?? const <String>[];
          final label = switch (statusType) {
            'issue' => 'Issue',
            'inspection' => 'Inspection',
            _ => 'CAPA',
          };
          return AlertDialog(
            title: const Text('Configure quality statuses'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: statusType,
                      decoration:
                          const InputDecoration(labelText: 'Record type'),
                      items: const [
                        DropdownMenuItem(
                            value: 'issue', child: Text('Quality issue')),
                        DropdownMenuItem(
                            value: 'inspection', child: Text('Inspection')),
                        DropdownMenuItem(value: 'action', child: Text('CAPA')),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => statusType = value ?? 'issue'),
                    ),
                    const SizedBox(height: 8),
                    for (final status in values)
                      ListTile(
                        dense: true,
                        title: Text(status),
                        trailing: IconButton(
                          tooltip: 'Remove $status',
                          onPressed: () async {
                            try {
                              await _repository.removeStatus(
                                  statusType, status);
                              statuses = await _repository.loadStatuses();
                              changed = true;
                              setDialogState(() => dialogError = '');
                            } catch (error) {
                              setDialogState(
                                  () => dialogError = error.toString());
                            }
                          },
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: controller,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: 'Add $label status',
                        hintText: 'For example: Awaiting review',
                      ),
                      onSubmitted: (_) async {
                        final value = controller.text.trim();
                        try {
                          await _repository.addStatus(statusType, value);
                          controller.clear();
                          statuses = await _repository.loadStatuses();
                          changed = true;
                          setDialogState(() => dialogError = '');
                        } catch (error) {
                          setDialogState(() => dialogError = error.toString());
                        }
                      },
                    ),
                    if (dialogError.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          dialogError,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: () async {
                          final value = controller.text.trim();
                          try {
                            await _repository.addStatus(statusType, value);
                            controller.clear();
                            statuses = await _repository.loadStatuses();
                            changed = true;
                            setDialogState(() => dialogError = '');
                          } catch (error) {
                            setDialogState(
                                () => dialogError = error.toString());
                          }
                        },
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add status'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
    if (changed) await _load();
  }

  void _message(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Quality Management'),
          actions: [
            IconButton(
              tooltip: 'Filters',
              onPressed: _loading ? null : _showFilters,
              icon: const Icon(Icons.tune_rounded),
            ),
            if (AccessControl.isAdmin(context.watch<AuthProvider>().user))
              IconButton(
                tooltip: 'Configure statuses',
                onPressed: _loading ? null : _manageStatuses,
                icon: const Icon(Icons.settings_suggest_outlined),
              ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Issues'),
              Tab(text: 'Inspections'),
              Tab(text: 'CAPA'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? _ErrorState(message: _error!, onRetry: _load)
                : _workspace == null
                    ? _ErrorState(
                        message: 'Quality data is unavailable.',
                        onRetry: _load,
                      )
                    : Column(
                        children: [
                          if (_assigneeWarning != null)
                            MaterialBanner(
                              content: Text(_assigneeWarning!),
                              leading: const Icon(Icons.info_outline),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _assigneeWarning = null),
                                  child: const Text('Dismiss'),
                                ),
                              ],
                            ),
                          Expanded(
                            child: TabBarView(
                              children: [
                                _buildDashboard(_workspace!),
                                _buildRecordList(
                                  'Issue',
                                  _workspace!.issues,
                                  _workspace!.statuses['issue'] ??
                                      QualityManagementRepository
                                          .defaultStatuses['issue']!,
                                ),
                                _buildRecordList(
                                  'Inspection',
                                  _workspace!.inspections,
                                  _workspace!.statuses['inspection'] ??
                                      QualityManagementRepository
                                          .defaultStatuses['inspection']!,
                                ),
                                _buildRecordList(
                                  'CAPA',
                                  _workspace!.actions,
                                  _workspace!.statuses['action'] ??
                                      QualityManagementRepository
                                          .defaultStatuses['action']!,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
      ),
    );
  }

  Widget _buildDashboard(QualityWorkspace workspace) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final openIssues =
        workspace.issues.where((row) => row['status'] != 'Resolved').length;
    final overdueIssues = workspace.issues.where((row) {
      final due = _asDate(row['due_date']);
      return row['status'] != 'Resolved' && due != null && due.isBefore(today);
    }).length;
    final overdueActions = workspace.actions.where((row) {
      final due = _asDate(row['due_date']);
      return row['status'] != 'Verified' &&
          row['status'] != 'Completed' &&
          due != null &&
          due.isBefore(today);
    }).length;
    final dueInspections = workspace.inspections.where((row) {
      final due = _asDate(row['scheduled_date']);
      return row['status'] != 'Completed' &&
          due != null &&
          !due.isBefore(today) &&
          !due.isAfter(now.add(const Duration(days: 7)));
    }).length;
    final overdueInspections = workspace.inspections.where((row) {
      final due = _asDate(row['scheduled_date']);
      return row['status'] != 'Completed' && due != null && due.isBefore(today);
    }).length;
    final resolvedRecently = workspace.issues.where((row) {
      final resolved = _asDate(row['resolved_at']);
      return row['status'] == 'Resolved' &&
          resolved != null &&
          resolved.isAfter(now.subtract(const Duration(days: 7)));
    }).length;
    final cards = [
      _Metric('Open issues', '$openIssues', Icons.report_gmailerrorred_outlined,
          const Color(0xFF2563EB)),
      _Metric(
          'Overdue',
          '${overdueIssues + overdueActions + overdueInspections}',
          Icons.alarm_rounded,
          const Color(0xFFDC2626)),
      _Metric('Inspections due', '$dueInspections', Icons.fact_check_outlined,
          const Color(0xFFD97706)),
      _Metric('Resolved this week', '$resolvedRecently', Icons.task_alt_rounded,
          const Color(0xFF16A34A)),
    ];
    final recent = [...workspace.issues]
      ..sort((a, b) => _dateValue(b['updated_at']).compareTo(
            _dateValue(a['updated_at']),
          ));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Quality at a glance',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Issues, audits, and follow-up actions in your workspace.',
              style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: cards.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.65,
            ),
            itemBuilder: (_, index) => _MetricCard(metric: cards[index]),
          ),
          if (overdueIssues + overdueActions + overdueInspections > 0) ...[
            const SizedBox(height: 16),
            _DashboardCallout(
              icon: Icons.priority_high_rounded,
              title: 'Overdue follow-up',
              message:
                  '$overdueIssues issue(s), $overdueActions CAPA item(s), and $overdueInspections inspection(s) are past due.',
            ),
          ],
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: Text('Recent issues',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        )),
              ),
              TextButton(
                onPressed: () => DefaultTabController.of(context).animateTo(1),
                child: const Text('View all'),
              ),
            ],
          ),
          if (recent.isEmpty)
            const _EmptyState(
              icon: Icons.verified_outlined,
              title: 'No quality issues yet',
              subtitle: 'Create an issue to start tracking quality work.',
            )
          else
            for (final issue in recent.take(4))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _RecordCard(
                  kind: 'Issue',
                  record: issue,
                  onTap: () => _showIssue(issue),
                  onEdit: () => _edit('Issue', issue),
                  onStatus: () => _changeStatus(
                      'Issue',
                      issue,
                      workspace.statuses['issue'] ??
                          QualityManagementRepository
                              .defaultStatuses['issue']!),
                  onArchive: () => _delete('Issue', issue),
                ),
              ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _create('Issue'),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Report a quality issue'),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordList(
    String kind,
    List<Map<String, dynamic>> records,
    List<String> statuses,
  ) {
    final filtered = _filter(records);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search ${kind.toLowerCase()}s...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        SizedBox(
          height: 42,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            children: [
              for (final status in ['All', ...statuses])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(status),
                    selected: _statusFilter == status,
                    onSelected: (_) => setState(() => _statusFilter = status),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? _EmptyState(
                  icon: _iconFor(kind),
                  title: 'No ${kind.toLowerCase()}s found',
                  subtitle: _hasFilters
                      ? 'Try changing your search or filters.'
                      : 'Create a ${kind.toLowerCase()} to begin tracking it.',
                  actionLabel: _hasFilters ? 'Clear filters' : 'Create $kind',
                  onAction: _hasFilters ? _clearFilters : () => _create(kind),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final record = filtered[index];
                      return _RecordCard(
                        kind: kind,
                        record: record,
                        onTap: kind == 'Issue'
                            ? () => _showIssue(record)
                            : () => _showDetails(kind, record),
                        onEdit: () => _edit(kind, record),
                        onStatus: () => _changeStatus(kind, record, statuses),
                        onArchive: () => _delete(kind, record),
                      );
                    },
                  ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _create(kind),
                icon: const Icon(Icons.add_rounded),
                label: Text('New $kind'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Map<String, dynamic>> _filter(List<Map<String, dynamic>> records) {
    final query = _searchController.text.trim().toLowerCase();
    return records.where((record) {
      final statusMatch =
          _statusFilter == 'All' || record['status'] == _statusFilter;
      final priority = record['priority']?.toString() ?? '';
      final priorityMatch =
          _priorityFilter == 'All' || priority == _priorityFilter;
      final assignee =
          (record['assigned_to'] ?? record['owner'])?.toString() ?? '';
      final assigneeMatch =
          _assigneeFilter == 'All' || assignee == _assigneeFilter;
      final related =
          '${record['customer_name'] ?? ''} ${record['project_name'] ?? ''} ${record['related_record'] ?? ''}'
              .toLowerCase();
      final relatedMatch = _relatedFilter.isEmpty ||
          related.contains(_relatedFilter.toLowerCase());
      final date = _asDate(record['due_date'] ?? record['scheduled_date']);
      final fromMatch = _dateFrom == null ||
          (date != null && !date.isBefore(_dateOnly(_dateFrom!)));
      final toMatch = _dateTo == null ||
          (date != null && !date.isAfter(_dateOnly(_dateTo!)));
      final queryMatch = query.isEmpty ||
          record.values.any(
            (value) => value?.toString().toLowerCase().contains(query) ?? false,
          );
      return statusMatch &&
          priorityMatch &&
          assigneeMatch &&
          relatedMatch &&
          fromMatch &&
          toMatch &&
          queryMatch;
    }).toList();
  }

  bool get _hasFilters =>
      _statusFilter != 'All' ||
      _priorityFilter != 'All' ||
      _assigneeFilter != 'All' ||
      _relatedFilter.isNotEmpty ||
      _dateFrom != null ||
      _dateTo != null ||
      _searchController.text.isNotEmpty;

  Future<void> _showFilters() async {
    final workspace = _workspace;
    if (workspace == null) return;
    final rows = [
      ...workspace.issues,
      ...workspace.inspections,
      ...workspace.actions,
    ];
    final assignees = rows
        .map((row) => (row['assigned_to'] ?? row['owner'])?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final controller = TextEditingController(text: _relatedFilter);
    var priority = _priorityFilter;
    var assignee = _assigneeFilter;
    var from = _dateFrom;
    var to = _dateTo;
    final selected = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Filter quality records'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: priority,
                  decoration: const InputDecoration(labelText: 'Priority'),
                  items: [
                    'All',
                    'Low',
                    'Medium',
                    'High',
                    'Critical',
                  ]
                      .map((value) => DropdownMenuItem(
                            value: value,
                            child: Text(value),
                          ))
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => priority = value ?? 'All'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: assignee,
                  decoration: const InputDecoration(labelText: 'Assignee'),
                  items: [
                    'All',
                    ...assignees.where((name) => name != 'All'),
                  ]
                      .map((value) => DropdownMenuItem(
                            value: value,
                            child: Text(value),
                          ))
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => assignee = value ?? 'All'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: 'Customer, project, or related record',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          final value = await showDatePicker(
                            context: dialogContext,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                            initialDate: from ?? DateTime.now(),
                          );
                          if (value != null) {
                            setDialogState(() => from = value);
                          }
                        },
                        child: Text(from == null
                            ? 'From date'
                            : DateFormat.yMMMd().format(from!)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          final value = await showDatePicker(
                            context: dialogContext,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                            initialDate: to ?? DateTime.now(),
                          );
                          if (value != null) setDialogState(() => to = value);
                        },
                        child: Text(to == null
                            ? 'To date'
                            : DateFormat.yMMMd().format(to!)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, null),
              child: const Text('Clear'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (selected == true) {
      setState(() {
        _priorityFilter = priority;
        _assigneeFilter = assignee;
        _relatedFilter = controller.text.trim();
        _dateFrom = from;
        _dateTo = to;
      });
    } else if (selected == null) {
      _clearFilters();
    }
    controller.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _statusFilter = 'All';
      _priorityFilter = 'All';
      _assigneeFilter = 'All';
      _relatedFilter = '';
      _dateFrom = null;
      _dateTo = null;
    });
  }
}

class _QualityRecordForm extends StatefulWidget {
  const _QualityRecordForm({
    required this.kind,
    required this.repository,
    required this.currentUser,
    required this.assignees,
    required this.issues,
    required this.inspections,
    required this.customers,
    required this.statuses,
    this.initial,
  });

  final String kind;
  final Map<String, dynamic>? initial;
  final QualityManagementRepository repository;
  final AppUser? currentUser;
  final List<QualityAssignee> assignees;
  final List<Map<String, dynamic>> issues;
  final List<Map<String, dynamic>> inspections;
  final List<Map<String, dynamic>> customers;
  final List<String> statuses;

  @override
  State<_QualityRecordForm> createState() => _QualityRecordFormState();
}

class _QualityRecordFormState extends State<_QualityRecordForm> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};
  final List<_ChecklistItemState> _checklist = [];
  final List<PlatformFile> _newPhotos = [];
  final List<String> _existingPhotos = [];
  bool _saving = false;
  String _status = '';
  String _priority = 'Medium';
  String _actionType = 'Corrective';
  String _assigneeId = '';
  String _customerId = '';
  String _issueId = '';
  String _inspectionId = '';
  DateTime? _date;

  bool get _editing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial ?? const <String, dynamic>{};
    final fields = switch (widget.kind) {
      'Issue' => const [
          'title',
          'description',
          'project_name',
          'related_record',
        ],
      'Inspection' => const [
          'title',
          'inspection_type',
          'project_name',
          'notes',
        ],
      _ => const ['title', 'description', 'completion_notes'],
    };
    for (final field in fields) {
      _controllers[field] =
          TextEditingController(text: initial[field]?.toString() ?? '');
    }
    _status = initial['status']?.toString() ?? _defaultStatus;
    _priority = initial['priority']?.toString() ?? 'Medium';
    _actionType = initial['action_type']?.toString() ?? 'Corrective';
    _assigneeId = (initial['assignee_id'] ?? initial['owner_id'])?.toString() ??
        widget.currentUser?.id ??
        '';
    _customerId = initial['customer_id']?.toString() ?? '';
    _issueId = initial['issue_id']?.toString() ?? '';
    _inspectionId = initial['inspection_id']?.toString() ?? '';
    _date = _asDate(
      initial[widget.kind == 'Inspection' ? 'scheduled_date' : 'due_date'],
    );
    final photos = initial['photo_paths'];
    if (photos is List) _existingPhotos.addAll(photos.map((e) => e.toString()));
    final checklist = initial['checklist'];
    if (checklist is List) {
      for (final entry in checklist.whereType<Map>()) {
        _checklist.add(_ChecklistItemState(
          entry['item']?.toString() ?? '',
          entry['result']?.toString() ?? 'Pending',
          entry['note']?.toString() ?? '',
        ));
      }
    }
    if (widget.kind == 'Inspection' && _checklist.isEmpty) {
      _checklist.add(_ChecklistItemState('', 'Pending', ''));
    }
  }

  String get _defaultStatus {
    final preferred = switch (widget.kind) {
      'Issue' => 'New',
      'Inspection' => 'Planned',
      _ => 'Open',
    };
    return widget.statuses.contains(preferred)
        ? preferred
        : widget.statuses.first;
  }

  List<String> get _statuses => widget.statuses;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final item in _checklist) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null) setState(() => _date = selected);
  }

  Future<void> _pickPhotos() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (result == null) return;
      setState(() => _newPhotos.addAll(result.files));
    } catch (error) {
      _message('Could not select photos: $error');
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    if (widget.kind == 'CAPA' && _issueId.isEmpty && _inspectionId.isEmpty) {
      _message('Link this action to an issue or inspection.');
      return;
    }
    if (widget.kind == 'CAPA' &&
        _status == 'Verified' &&
        widget.initial?['status'] != 'Completed' &&
        widget.initial?['status'] != 'Verified') {
      _message('Mark this action Completed before verifying it.');
      return;
    }
    setState(() => _saving = true);
    final now = DateTime.now().toUtc().toIso8601String();
    QualityAssignee? selectedAssignee;
    for (final person in widget.assignees) {
      if (person.id == _assigneeId) {
        selectedAssignee = person;
        break;
      }
    }
    final payload = <String, dynamic>{
      'title': _controllers['title']!.text.trim(),
      'status': _status,
      'priority': _priority,
    };
    if (widget.kind == 'Issue') {
      payload.addAll({
        'description': _controllers['description']!.text.trim(),
        'assigned_to': selectedAssignee?.name,
        'assignee_id': _assigneeId.isEmpty ? null : _assigneeId,
        'customer_id': _customerId.isEmpty ? null : _customerId,
        'customer_name': _customerName,
        'project_name': _nullIfBlank(_controllers['project_name']!.text),
        'related_record': _nullIfBlank(_controllers['related_record']!.text),
        'due_date': _date == null ? null : _dateOnly(_date!).toIso8601String(),
        if (_status == 'Resolved')
          'resolved_at': widget.initial?['resolved_at'] ?? now,
        if (_status != 'Resolved') 'resolved_at': null,
      });
    } else if (widget.kind == 'Inspection') {
      payload
        ..remove('priority')
        ..addAll({
          'inspection_type': _controllers['inspection_type']!.text.trim(),
          'assigned_to': selectedAssignee?.name,
          'assignee_id': _assigneeId.isEmpty ? null : _assigneeId,
          'customer_id': _customerId.isEmpty ? null : _customerId,
          'customer_name': _customerName,
          'project_name': _nullIfBlank(_controllers['project_name']!.text),
          'scheduled_date':
              _date == null ? null : _dateOnly(_date!).toIso8601String(),
          'notes': _controllers['notes']!.text.trim(),
          'checklist': [
            for (final item in _checklist)
              if (item.name.text.trim().isNotEmpty)
                {
                  'item': item.name.text.trim(),
                  'result': item.result,
                  'note': item.note.text.trim(),
                },
          ],
          'photo_paths': _existingPhotos,
        });
    } else {
      final linkedRecord = _linkedRecord;
      payload
        ..remove('status')
        ..remove('priority')
        ..addAll({
          'description': _controllers['description']!.text.trim(),
          'completion_notes': _controllers['completion_notes']!.text.trim(),
          'action_type': _actionType,
          'status': _status,
          'priority': _priority,
          'owner': selectedAssignee?.name,
          'owner_id': _assigneeId.isEmpty ? null : _assigneeId,
          'due_date':
              _date == null ? null : _dateOnly(_date!).toIso8601String(),
          'issue_id': _issueId.isEmpty ? null : _issueId,
          'inspection_id': _inspectionId.isEmpty ? null : _inspectionId,
          'customer_name': linkedRecord?['customer_name'],
          'project_name': linkedRecord?['project_name'],
          'related_record': linkedRecord?['title'],
          if (_status == 'Verified') ...{
            'verified_by': widget.currentUser?.id,
            'verified_at': widget.initial?['verified_at'] ?? now,
          },
          if (_status != 'Verified') ...{
            'verified_by': null,
            'verified_at': null,
          },
        });
    }

    String? createdId;
    final uploaded = <String>[];
    try {
      final table = _tableFor(widget.kind);
      final recordId = _editing
          ? widget.initial!['id'].toString()
          : await widget.repository.create(table, payload);
      createdId = recordId;
      if (_editing) await widget.repository.update(table, recordId, payload);

      if (widget.kind == 'Inspection' && _newPhotos.isNotEmpty) {
        for (final photo in _newPhotos) {
          uploaded.add(
            await widget.repository.uploadInspectionPhoto(recordId, photo),
          );
        }
        await widget.repository.update(
          table,
          recordId,
          {
            'photo_paths': [..._existingPhotos, ...uploaded]
          },
        );
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      final cleanupErrors = <String>[];
      if (uploaded.isNotEmpty) {
        try {
          await widget.repository.deleteInspectionPhotos(uploaded);
        } catch (cleanupError) {
          cleanupErrors.add('Photo cleanup failed: $cleanupError');
        }
      }
      if (!_editing && createdId != null) {
        try {
          await widget.repository.update(
            _tableFor(widget.kind),
            createdId,
            {'deleted_at': now},
          );
        } catch (cleanupError) {
          cleanupErrors.add('Record cleanup failed: $cleanupError');
        }
      }
      if (mounted) {
        _message(
          cleanupErrors.isEmpty
              ? 'Save failed: $error'
              : 'Save failed: $error. ${cleanupErrors.join(' ')}',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _nullIfBlank(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String? get _customerName {
    for (final customer in widget.customers) {
      if (customer['id']?.toString() == _customerId) {
        return customer['company']?.toString();
      }
    }
    return null;
  }

  Map<String, dynamic>? get _linkedRecord {
    for (final record in [...widget.issues, ...widget.inspections]) {
      if (record['id']?.toString() == _issueId ||
          record['id']?.toString() == _inspectionId) {
        return record;
      }
    }
    return null;
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final title = _editing ? 'Edit ${widget.kind}' : 'New ${widget.kind}';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.92,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title,
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  children: [
                    _textField('title', 'Title', required: true),
                    if (widget.kind != 'Inspection')
                      _textField('description', 'Description', multiline: true),
                    if (widget.kind == 'Inspection')
                      _textField('inspection_type', 'Inspection type'),
                    if (widget.kind == 'CAPA') ...[
                      DropdownButtonFormField<String>(
                        initialValue: _actionType,
                        decoration:
                            const InputDecoration(labelText: 'Action type'),
                        items: const ['Corrective', 'Preventive']
                            .map((value) => DropdownMenuItem(
                                  value: value,
                                  child: Text(value),
                                ))
                            .toList(),
                        onChanged: (value) =>
                            setState(() => _actionType = value ?? 'Corrective'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    DropdownButtonFormField<String>(
                      initialValue: _status,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: _statuses
                          .map((value) => DropdownMenuItem(
                                value: value,
                                child: Text(value),
                              ))
                          .toList(),
                      onChanged: (value) =>
                          setState(() => _status = value ?? _defaultStatus),
                    ),
                    const SizedBox(height: 12),
                    if (widget.kind != 'Inspection')
                      DropdownButtonFormField<String>(
                        initialValue: _priority,
                        decoration:
                            const InputDecoration(labelText: 'Priority'),
                        items: const ['Low', 'Medium', 'High', 'Critical']
                            .map((value) => DropdownMenuItem(
                                  value: value,
                                  child: Text(value),
                                ))
                            .toList(),
                        onChanged: (value) =>
                            setState(() => _priority = value ?? 'Medium'),
                      ),
                    if (widget.kind != 'Inspection') const SizedBox(height: 12),
                    _assigneeField(),
                    const SizedBox(height: 12),
                    if (widget.kind != 'CAPA') ...[
                      _customerDropdown(),
                      _textField('project_name', 'Project'),
                    ],
                    if (widget.kind == 'Issue')
                      _textField('related_record', 'Related record'),
                    if (widget.kind == 'CAPA') ...[
                      _sourceDropdown(
                        label: 'Related issue',
                        rows: widget.issues,
                        value: _issueId,
                        onChanged: (value) => setState(() {
                          _issueId = value ?? '';
                          if (_issueId.isNotEmpty) _inspectionId = '';
                        }),
                      ),
                      const SizedBox(height: 12),
                      _sourceDropdown(
                        label: 'Related inspection',
                        rows: widget.inspections,
                        value: _inspectionId,
                        onChanged: (value) => setState(() {
                          _inspectionId = value ?? '';
                          if (_inspectionId.isNotEmpty) _issueId = '';
                        }),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (widget.kind == 'CAPA')
                      _textField('completion_notes', 'Completion notes',
                          multiline: true),
                    if (widget.kind == 'Inspection')
                      _textField('notes', 'Inspection notes', multiline: true),
                    OutlinedButton.icon(
                      onPressed: _chooseDate,
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(_date == null
                          ? widget.kind == 'Inspection'
                              ? 'Choose inspection date'
                              : 'Choose due date'
                          : '${widget.kind == 'Inspection' ? 'Scheduled' : 'Due'} ${DateFormat.yMMMd().format(_date!)}'),
                    ),
                    if (widget.kind == 'Inspection') ...[
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          const Expanded(
                            child: Text('Checklist',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 16)),
                          ),
                          TextButton.icon(
                            onPressed: () => setState(() => _checklist
                                .add(_ChecklistItemState('', 'Pending', ''))),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add item'),
                          ),
                        ],
                      ),
                      for (var index = 0; index < _checklist.length; index++)
                        _checklistRow(index),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _pickPhotos,
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: Text(
                          'Attach photos (${_existingPhotos.length + _newPhotos.length})',
                        ),
                      ),
                      for (final photo in _newPhotos)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.image_outlined),
                          title: Text(photo.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            onPressed: () =>
                                setState(() => _newPhotos.remove(photo)),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ),
                      if (_existingPhotos.isNotEmpty)
                        Text(
                          '${_existingPhotos.length} saved photo(s) attached',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            _saving ? null : () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(_saving ? 'Saving...' : 'Save'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _textField(
    String name,
    String label, {
    bool required = false,
    bool multiline = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _controllers[name],
        minLines: multiline ? 3 : 1,
        maxLines: multiline ? 5 : 1,
        validator: required
            ? (value) => value == null || value.trim().isEmpty
                ? '$label is required'
                : null
            : null,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  Widget _assigneeField() {
    final people = [...widget.assignees];
    final currentId = widget.currentUser?.id;
    if (currentId != null && people.every((person) => person.id != currentId)) {
      people.add(QualityAssignee(
        id: currentId,
        name: widget.currentUser!.name,
        email: widget.currentUser!.email,
      ));
    }
    if (_assigneeId.isNotEmpty &&
        people.every((person) => person.id != _assigneeId)) {
      people.add(QualityAssignee(
        id: _assigneeId,
        name: widget.initial?['assigned_to']?.toString() ??
            widget.initial?['owner']?.toString() ??
            'Assigned team member',
        email: '',
      ));
    }
    final selectedValue =
        people.any((person) => person.id == _assigneeId) ? _assigneeId : '';
    return DropdownButtonFormField<String>(
      initialValue: selectedValue,
      decoration: const InputDecoration(labelText: 'Assignee'),
      items: [
        const DropdownMenuItem(value: '', child: Text('Unassigned')),
        for (final person in people)
          DropdownMenuItem(
            value: person.id,
            child: Text(person.name, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) => setState(() => _assigneeId = value ?? ''),
    );
  }

  Widget _customerDropdown() {
    final customers = [...widget.customers];
    if (_customerId.isNotEmpty &&
        customers
            .every((customer) => customer['id']?.toString() != _customerId)) {
      customers.add({
        'id': _customerId,
        'company': widget.initial?['customer_name']?.toString() ??
            'Previously linked customer',
      });
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String>(
        initialValue: customers
                .any((customer) => customer['id']?.toString() == _customerId)
            ? _customerId
            : '',
        decoration: const InputDecoration(labelText: 'Related customer'),
        items: [
          const DropdownMenuItem(value: '', child: Text('No customer')),
          for (final customer in customers)
            DropdownMenuItem(
              value: customer['id'].toString(),
              child: Text(
                customer['company']?.toString() ?? 'Customer',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) => setState(() => _customerId = value ?? ''),
      ),
    );
  }

  Widget _sourceDropdown({
    required String label,
    required List<Map<String, dynamic>> rows,
    required String value,
    required ValueChanged<String?> onChanged,
  }) {
    final validValue =
        rows.any((row) => row['id']?.toString() == value) ? value : '';
    return DropdownButtonFormField<String>(
      initialValue: validValue,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: '', child: Text('None')),
        for (final row in rows)
          DropdownMenuItem(
            value: row['id'].toString(),
            child: Text(
              row['title']?.toString() ?? 'Quality record',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: onChanged,
    );
  }

  Widget _checklistRow(int index) {
    final item = _checklist[index];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: item.name,
                    decoration: InputDecoration(
                      labelText: 'Checklist item ${index + 1}',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove checklist item',
                  onPressed: () => setState(() {
                    _checklist.removeAt(index).dispose();
                  }),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: item.result,
              decoration: const InputDecoration(labelText: 'Result'),
              items: const ['Pending', 'Pass', 'Fail', 'N/A']
                  .map((value) => DropdownMenuItem(
                        value: value,
                        child: Text(value),
                      ))
                  .toList(),
              onChanged: (value) =>
                  setState(() => item.result = value ?? 'Pending'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: item.note,
              decoration: const InputDecoration(labelText: 'Item notes'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChecklistItemState {
  _ChecklistItemState(String name, this.result, String note)
      : name = TextEditingController(text: name),
        note = TextEditingController(text: note);

  final TextEditingController name;
  String result;
  final TextEditingController note;

  void dispose() {
    name.dispose();
    note.dispose();
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.kind,
    required this.record,
    required this.onEdit,
    required this.onStatus,
    required this.onArchive,
    this.onTap,
  });

  final String kind;
  final Map<String, dynamic> record;
  final VoidCallback? onTap;
  final VoidCallback onEdit;
  final VoidCallback onStatus;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) {
    final subtitle = <String>[
      if (record['customer_name']?.toString().isNotEmpty == true)
        record['customer_name'].toString(),
      if (record['project_name']?.toString().isNotEmpty == true)
        record['project_name'].toString(),
      if ((record['assigned_to'] ?? record['owner'])?.toString().isNotEmpty ==
          true)
        'Owner: ${record['assigned_to'] ?? record['owner']}',
      if ((record['due_date'] ?? record['scheduled_date']) != null)
        '${kind == 'Inspection' ? 'Scheduled' : 'Due'} ${_shortDate(record['due_date'] ?? record['scheduled_date'])}',
    ];
    return Card(
      child: ListTile(
        onTap: onTap ?? onEdit,
        leading: CircleAvatar(
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          child: Icon(_iconFor(kind),
              color: Theme.of(context).colorScheme.primary),
        ),
        title: Text(
          record['title']?.toString() ?? '$kind record',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(subtitle.join(' · '),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                _StatusChip(label: record['status']?.toString() ?? ''),
                if (record['priority'] != null)
                  _StatusChip(
                    label: record['priority'].toString(),
                    priority: true,
                  ),
              ],
            ),
          ],
        ),
        isThreeLine: true,
        trailing: PopupMenuButton<String>(
          onSelected: (action) {
            if (action == 'edit') onEdit();
            if (action == 'status') onStatus();
            if (action == 'archive') onArchive();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'status', child: Text('Update status')),
            PopupMenuItem(value: 'archive', child: Text('Archive')),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, this.priority = false});

  final String label;
  final bool priority;

  @override
  Widget build(BuildContext context) {
    final color = priority
        ? switch (label) {
            'Critical' || 'High' => const Color(0xFFDC2626),
            'Medium' => const Color(0xFFD97706),
            _ => const Color(0xFF16A34A),
          }
        : Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _Metric {
  const _Metric(this.title, this.value, this.icon, this.color);

  final String title;
  final String value;
  final IconData icon;
  final Color color;
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.metric});

  final _Metric metric;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(metric.icon, color: metric.color, size: 22),
            Text(metric.value,
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w800)),
            Text(metric.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _DashboardCallout extends StatelessWidget {
  const _DashboardCallout({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(message),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(subtitle, textAlign: TextAlign.center),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 48),
            const SizedBox(height: 12),
            const Text('Could not load Quality Management',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _iconFor(String kind) => switch (kind) {
      'Issue' => Icons.report_problem_outlined,
      'Inspection' => Icons.fact_check_outlined,
      _ => Icons.playlist_add_check_circle_outlined,
    };

String _tableFor(String kind) => switch (kind) {
      'Issue' => 'quality_issues',
      'Inspection' => 'quality_inspections',
      _ => 'quality_actions',
    };

String _recordType(String kind) => switch (kind) {
      'Issue' => 'issue',
      'Inspection' => 'inspection',
      _ => 'action',
    };

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

DateTime? _asDate(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}

DateTime _dateValue(Object? value) =>
    _asDate(value) ?? DateTime.fromMillisecondsSinceEpoch(0);

String _shortDate(Object? value) {
  final date = _asDate(value);
  return date == null ? '—' : DateFormat.yMMMd().format(date);
}
