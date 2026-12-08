import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class QualityWorkspace {
  const QualityWorkspace({
    required this.issues,
    required this.inspections,
    required this.actions,
    required this.customers,
    required this.statuses,
  });

  final List<Map<String, dynamic>> issues;
  final List<Map<String, dynamic>> inspections;
  final List<Map<String, dynamic>> actions;
  final List<Map<String, dynamic>> customers;
  final Map<String, List<String>> statuses;
}

class QualityAssignee {
  const QualityAssignee({
    required this.id,
    required this.name,
    required this.email,
  });

  final String id;
  final String name;
  final String email;
}

class QualityManagementRepository {
  QualityManagementRepository({SupabaseClient? client})
      : _db = client ?? Supabase.instance.client;

  static const photoBucket = 'quality-inspection-photos';
  static const defaultStatuses = <String, List<String>>{
    'issue': ['New', 'In Progress', 'On Hold', 'Resolved'],
    'inspection': ['Planned', 'In Progress', 'Completed', 'Follow-up Required'],
    'action': ['Open', 'In Progress', 'Completed', 'Verified'],
  };
  final SupabaseClient _db;
  String? _tenantId;

  Future<String> _requireTenantId() async {
    final cached = _tenantId;
    if (cached != null) return cached;

    final user = _db.auth.currentUser;
    if (user == null) throw StateError('Sign in to access Quality Management.');

    final profile = await _db
        .from('profiles')
        .select('tenant_id')
        .eq('id', user.id)
        .maybeSingle();
    final tenantId = profile?['tenant_id']?.toString().trim();
    if (tenantId == null || tenantId.isEmpty) {
      throw StateError('Your profile has no tenant assignment.');
    }

    _tenantId = tenantId;
    return tenantId;
  }

  Future<QualityWorkspace> loadWorkspace() async {
    final tenantId = await _requireTenantId();
    await _ensureStatuses(tenantId);
    final results = await Future.wait<dynamic>([
      _db
          .from('quality_issues')
          .select()
          .eq('tenant_id', tenantId)
          .isFilter('deleted_at', null)
          .order('created_at', ascending: false),
      _db
          .from('quality_inspections')
          .select()
          .eq('tenant_id', tenantId)
          .isFilter('deleted_at', null)
          .order('scheduled_date', ascending: true, nullsFirst: false),
      _db
          .from('quality_actions')
          .select()
          .eq('tenant_id', tenantId)
          .isFilter('deleted_at', null)
          .order('due_date', ascending: true, nullsFirst: false),
      _db
          .from('customers')
          .select('id, company')
          .eq('tenant_id', tenantId)
          .order('company', ascending: true),
      for (final recordType in defaultStatuses.keys)
        _db
            .from('quality_statuses')
            .select('status')
            .eq('tenant_id', tenantId)
            .eq('record_type', recordType)
            .order('sort_order', ascending: true),
    ]);

    final statuses = <String, List<String>>{};
    var statusIndex = 4;
    for (final recordType in defaultStatuses.keys) {
      statuses[recordType] = List<Map<String, dynamic>>.from(
        results[statusIndex++] as List,
      ).map((row) => row['status'].toString()).toList();
    }

    return QualityWorkspace(
      issues: _maps(results[0]),
      inspections: _maps(results[1]),
      actions: _maps(results[2]),
      customers: _maps(results[3]),
      statuses: statuses,
    );
  }

  Future<void> _ensureStatuses(String tenantId) async {
    for (final entry in defaultStatuses.entries) {
      final existing = await _db
          .from('quality_statuses')
          .select('status')
          .eq('tenant_id', tenantId)
          .eq('record_type', entry.key)
          .limit(1);
      if (existing.isNotEmpty) continue;

      await _db.from('quality_statuses').upsert(
        [
          for (var index = 0; index < entry.value.length; index++)
            {
              'tenant_id': tenantId,
              'record_type': entry.key,
              'status': entry.value[index],
              'sort_order': index,
            },
        ],
        onConflict: 'tenant_id,record_type,status',
        ignoreDuplicates: true,
      );
    }
  }

  Future<Map<String, List<String>>> loadStatuses() async {
    final tenantId = await _requireTenantId();
    final result = <String, List<String>>{};
    for (final recordType in defaultStatuses.keys) {
      final rows = await _db
          .from('quality_statuses')
          .select('status')
          .eq('tenant_id', tenantId)
          .eq('record_type', recordType)
          .order('sort_order', ascending: true);
      result[recordType] =
          _maps(rows).map((row) => row['status'].toString()).toList();
    }
    return result;
  }

  Future<void> addStatus(String recordType, String status) async {
    final tenantId = await _requireTenantId();
    final statuses = await loadStatuses();
    final values = statuses[recordType];
    if (values == null) throw ArgumentError.value(recordType, 'recordType');
    final normalized = status.trim();
    if (normalized.isEmpty) throw const FormatException('Status is required.');
    if (values
        .any((value) => value.toLowerCase() == normalized.toLowerCase())) {
      throw StateError('That status already exists.');
    }
    await _db.from('quality_statuses').insert({
      'tenant_id': tenantId,
      'record_type': recordType,
      'status': normalized,
      'sort_order': values.length,
    });
  }

  Future<void> removeStatus(String recordType, String status) async {
    final tenantId = await _requireTenantId();
    final statuses = await loadStatuses();
    final values = statuses[recordType];
    if (values == null) throw ArgumentError.value(recordType, 'recordType');
    if (values.length <= 1) {
      throw StateError('Keep at least one status for each record type.');
    }
    final requiredTerminalStatus = switch (recordType) {
      'issue' => 'Resolved',
      'inspection' => 'Completed',
      'action' => 'Verified',
      _ => '',
    };
    if (status == requiredTerminalStatus) {
      throw StateError('The $status status is required by the dashboard.');
    }
    if (defaultStatuses[recordType]!.contains(status)) {
      throw StateError('Built-in statuses cannot be removed.');
    }

    final table = switch (recordType) {
      'issue' => 'quality_issues',
      'inspection' => 'quality_inspections',
      'action' => 'quality_actions',
      _ => throw ArgumentError.value(recordType, 'recordType'),
    };
    final inUse = await _db
        .from(table)
        .select('id')
        .eq('tenant_id', tenantId)
        .eq('status', status)
        .isFilter('deleted_at', null)
        .limit(1);
    if (inUse.isNotEmpty) {
      throw StateError('This status is used by existing records.');
    }

    await _db
        .from('quality_statuses')
        .delete()
        .eq('tenant_id', tenantId)
        .eq('record_type', recordType)
        .eq('status', status);
  }

  Future<List<QualityAssignee>> loadAssignees() async {
    final tenantId = await _requireTenantId();
    final rows = await _db
        .from('profiles')
        .select('id, full_name, name, email, tenant_id')
        .limit(500);
    final assignees = <QualityAssignee>[];
    for (final row in rows) {
      final rowTenant = row['tenant_id']?.toString().trim();
      final id = row['id']?.toString();
      if (rowTenant != tenantId || id == null || id.isEmpty) continue;

      final name = [
        row['full_name'],
        row['name'],
        row['email'],
      ].map((value) => value?.toString().trim() ?? '').firstWhere(
            (value) => value.isNotEmpty,
            orElse: () => 'Team member',
          );
      assignees.add(QualityAssignee(
        id: id,
        name: name,
        email: row['email']?.toString() ?? '',
      ));
    }
    assignees
        .sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return assignees;
  }

  Future<String> create(
    String table,
    Map<String, dynamic> data,
  ) async {
    final tenantId = await _requireTenantId();
    final userId = _db.auth.currentUser?.id;
    if (userId == null)
      throw StateError('Your session has expired. Sign in again.');

    final now = DateTime.now().toUtc().toIso8601String();
    final response = await _db
        .from(table)
        .insert({
          ...data,
          'tenant_id': tenantId,
          'created_by': userId,
          'updated_by': userId,
          'created_at': now,
          'updated_at': now,
        })
        .select('id')
        .single();
    return response['id'].toString();
  }

  Future<void> update(
    String table,
    String id,
    Map<String, dynamic> data,
  ) async {
    final tenantId = await _requireTenantId();
    final userId = _db.auth.currentUser?.id;
    if (userId == null)
      throw StateError('Your session has expired. Sign in again.');

    await _db
        .from(table)
        .update({
          ...data,
          'updated_by': userId,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', id)
        .eq('tenant_id', tenantId);
  }

  Future<void> addComment({
    required String issueId,
    required String comment,
    required String authorName,
  }) async {
    final tenantId = await _requireTenantId();
    final userId = _db.auth.currentUser?.id;
    if (userId == null)
      throw StateError('Your session has expired. Sign in again.');

    await _db.from('quality_issue_comments').insert({
      'tenant_id': tenantId,
      'issue_id': issueId,
      'comment': comment.trim(),
      'created_by': userId,
      'created_by_name': authorName,
    });
  }

  Future<List<Map<String, dynamic>>> loadComments(String issueId) async {
    final tenantId = await _requireTenantId();
    final rows = await _db
        .from('quality_issue_comments')
        .select()
        .eq('tenant_id', tenantId)
        .eq('issue_id', issueId)
        .order('created_at', ascending: true);
    return _maps(rows);
  }

  Future<String> uploadInspectionPhoto(
    String inspectionId,
    PlatformFile file,
  ) async {
    final tenantId = await _requireTenantId();
    final userId = _db.auth.currentUser?.id;
    final bytes = file.bytes;
    if (userId == null)
      throw StateError('Your session has expired. Sign in again.');
    if (bytes == null || bytes.isEmpty) {
      throw FormatException(
          'Could not read ${file.name}. Please choose it again.');
    }
    if (bytes.length > 10 * 1024 * 1024) {
      throw FormatException('${file.name} is larger than the 10 MB limit.');
    }
    final extension = file.extension?.toLowerCase();
    final contentType = switch (extension) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'heic' => 'image/heic',
      _ => null,
    };
    if (contentType == null) {
      throw FormatException(
        'Unsupported image type for ${file.name}. Use JPEG, PNG, WebP, or HEIC.',
      );
    }

    final safeName = file.name
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final path =
        '$tenantId/$userId/$inspectionId/${DateTime.now().microsecondsSinceEpoch}-${safeName.isEmpty ? 'photo' : safeName}';
    await _db.storage.from(photoBucket).uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: contentType,
            upsert: false,
          ),
        );
    return path;
  }

  Future<String> inspectionPhotoUrl(String path) {
    return _db.storage.from(photoBucket).createSignedUrl(path, 60 * 60);
  }

  Future<void> deleteInspectionPhotos(List<String> paths) async {
    if (paths.isEmpty) return;
    await _db.storage.from(photoBucket).remove(paths);
  }

  Future<List<Map<String, dynamic>>> loadNotifications() async {
    final userId = _db.auth.currentUser?.id;
    if (userId == null) return const [];
    final tenantId = await _requireTenantId();
    final rows = await _db
        .from('quality_notifications')
        .select()
        .eq('tenant_id', tenantId)
        .eq('recipient_id', userId)
        .order('created_at', ascending: false)
        .limit(50);
    return _maps(rows);
  }

  Future<void> markNotificationRead(String id) async {
    final tenantId = await _requireTenantId();
    final userId = _db.auth.currentUser?.id;
    if (userId == null)
      throw StateError('Your session has expired. Sign in again.');
    await _db
        .from('quality_notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id)
        .eq('tenant_id', tenantId)
        .eq('recipient_id', userId);
  }

  Future<void> markAllNotificationsRead() async {
    final tenantId = await _requireTenantId();
    final userId = _db.auth.currentUser?.id;
    if (userId == null)
      throw StateError('Your session has expired. Sign in again.');
    await _db
        .from('quality_notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('tenant_id', tenantId)
        .eq('recipient_id', userId)
        .isFilter('read_at', null);
  }

  List<Map<String, dynamic>> _maps(dynamic value) =>
      List<Map<String, dynamic>>.from(value as List);
}
