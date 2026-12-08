import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../quality/quality_repository.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _qualityRepository = QualityManagementRepository();
  late Future<List<Map<String, dynamic>>> _qualityNotifications;

  @override
  void initState() {
    super.initState();
    _reloadQualityNotifications();
  }

  void _reloadQualityNotifications() {
    _qualityNotifications = _qualityRepository.loadNotifications();
  }

  Future<void> _markQualityRead(String id) async {
    try {
      await _qualityRepository.markNotificationRead(id);
      if (!mounted) return;
      setState(_reloadQualityNotifications);
    } catch (error) {
      if (mounted) _message('Could not update notification: $error');
    }
  }

  Future<void> _markAllQualityRead() async {
    try {
      await _qualityRepository.markAllNotificationsRead();
      if (!mounted) return;
      setState(_reloadQualityNotifications);
      _message('Quality notifications marked as read.');
    } catch (error) {
      if (mounted) _message('Could not update notifications: $error');
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = [
      {
        'type': 'success',
        'title': 'Deal Won',
        'msg': 'EduSmart Systems deal closed for ₹2.75L',
        'time': '2 hours ago',
        'read': false
      },
      {
        'type': 'warning',
        'title': 'Overdue Invoice',
        'msg': 'INV-4003 from BuildRight Infra is overdue',
        'time': '5 hours ago',
        'read': false
      },
      {
        'type': 'info',
        'title': 'New Lead Assigned',
        'msg': 'Suresh Patel from BuildRight assigned to you',
        'time': 'Yesterday',
        'read': true
      },
      {
        'type': 'success',
        'title': 'Quotation Accepted',
        'msg': 'QT-7002 for SJVN Ltd has been accepted',
        'time': 'Yesterday',
        'read': true
      },
      {
        'type': 'info',
        'title': 'Follow-up Reminder',
        'msg': 'Call scheduled with Rajesh Kumar at 3:00 PM',
        'time': '2 days ago',
        'read': true
      },
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: _markAllQualityRead,
            child: const Text('Mark quality read'),
          ),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: items.length + 1,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          if (i == items.length) {
            return FutureBuilder<List<Map<String, dynamic>>>(
              future: _qualityNotifications,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return _qualityNotice(
                    context,
                    isDark,
                    title: 'Quality notifications unavailable',
                    message:
                        'Apply the Quality Management database migration to enable these alerts. ${snapshot.error}',
                    read: true,
                    color: AppTheme.warning,
                    icon: Icons.info_outline_rounded,
                  );
                }
                final notifications = snapshot.data ?? const [];
                if (notifications.isEmpty) return const SizedBox.shrink();
                return Column(
                  children: [
                    for (final notification in notifications)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: notification['read_at'] == null
                              ? () => _markQualityRead(
                                  notification['id'].toString())
                              : null,
                          child: _qualityNotice(
                            context,
                            isDark,
                            title: notification['title']?.toString() ??
                                'Quality update',
                            message: notification['message']?.toString() ?? '',
                            read: notification['read_at'] != null,
                            color: _qualityColor(
                                notification['event_type']?.toString()),
                            icon: _qualityIcon(
                                notification['event_type']?.toString()),
                            time: notification['created_at']?.toString(),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          }
          final n = items[i];
          final type = n['type'] as String;
          final color = type == 'success'
              ? AppTheme.success
              : type == 'warning'
                  ? AppTheme.warning
                  : AppTheme.info;
          final icon = type == 'success'
              ? Icons.check_circle_rounded
              : type == 'warning'
                  ? Icons.warning_rounded
                  : Icons.info_rounded;
          final read = n['read'] as bool;

          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: !read
                  ? AppTheme.primary.withValues(alpha: 0.06)
                  : Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color:
                      isDark ? const Color(0xFF1E293B) : Colors.grey.shade200),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(n['title'] as String,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13)),
                          if (!read) ...[
                            const SizedBox(width: 6),
                            Container(
                                width: 7,
                                height: 7,
                                decoration: const BoxDecoration(
                                    color: AppTheme.primary,
                                    shape: BoxShape.circle)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(n['msg'] as String,
                          style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.color)),
                    ],
                  ),
                ),
                Text(n['time'] as String,
                    style: TextStyle(
                        fontSize: 10,
                        color: Theme.of(context).textTheme.bodySmall?.color)),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _qualityNotice(
    BuildContext context,
    bool isDark, {
    required String title,
    required String message,
    required bool read,
    required Color color,
    required IconData icon,
    String? time,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: !read
            ? AppTheme.primary.withValues(alpha: 0.06)
            : Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade200,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    if (!read)
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: AppTheme.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).textTheme.bodySmall?.color,
                  ),
                ),
              ],
            ),
          ),
          if (time != null)
            Text(
              _relativeTime(time),
              style: TextStyle(
                fontSize: 10,
                color: Theme.of(context).textTheme.bodySmall?.color,
              ),
            ),
        ],
      ),
    );
  }

  Color _qualityColor(String? event) => switch (event) {
        'assignment' => AppTheme.info,
        'due_date' => AppTheme.warning,
        'status' => AppTheme.success,
        _ => AppTheme.info,
      };

  IconData _qualityIcon(String? event) => switch (event) {
        'assignment' => Icons.assignment_ind_outlined,
        'due_date' => Icons.calendar_month_outlined,
        'status' => Icons.sync_alt_rounded,
        _ => Icons.info_outline_rounded,
      };

  String _relativeTime(String value) {
    final date = DateTime.tryParse(value);
    if (date == null) return '';
    final age = DateTime.now().difference(date);
    if (age.inMinutes < 60) return '${age.inMinutes}m';
    if (age.inHours < 24) return '${age.inHours}h';
    return '${age.inDays}d';
  }
}
