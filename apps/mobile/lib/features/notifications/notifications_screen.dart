import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/async_view.dart';
import 'notifications_repository.dart';

/// Bell with an unread badge, for the dashboard and home app bars.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key, required this.path});

  /// Route of the inbox for this role, e.g. /owner/dashboard/notifications.
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider).value ?? 0;
    return IconButton(
      tooltip: unread > 0 ? 'Notifications, $unread unread' : 'Notifications',
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 99 ? '99+' : '$unread'),
        child: const Icon(Icons.notifications_outlined),
      ),
      onPressed: () async {
        await context.push(path);
        ref.invalidate(unreadCountProvider);
      },
    );
  }
}

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key, required this.owner});
  final bool owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(notificationsProvider);
    final repo = ref.read(notificationsRepositoryProvider);
    final hasUnread = (page.value?.unread ?? 0) > 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (hasUnread)
            TextButton(
              onPressed: () async {
                try {
                  await repo.markAllRead();
                  ref.invalidate(notificationsProvider);
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
              child: const Text('Mark all read'),
            ),
        ],
      ),
      body: AsyncView(
        value: page,
        onRetry: () => ref.invalidate(notificationsProvider),
        builder: (p) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(notificationsProvider);
            await ref.read(notificationsProvider.future);
          },
          child: p.items.isEmpty
              ? ListView(
                  children: const [
                    SizedBox(height: 120),
                    Icon(Icons.notifications_none, size: 48),
                    SizedBox(height: 12),
                    Center(child: Text("You're all caught up")),
                  ],
                )
              : ListView.separated(
                  itemCount: p.items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => _NotificationTile(
                    n: p.items[i],
                    onTap: () async {
                      final n = p.items[i];
                      if (!n.read) {
                        await repo.markRead(n.id).catchError((_) {});
                        ref.invalidate(notificationsProvider);
                      }
                      final to = n.target(owner: owner);
                      if (to != null && context.mounted) context.go(to);
                    },
                  ),
                ),
        ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({required this.n, required this.onTap});
  final AppNotification n;
  final VoidCallback onTap;

  static IconData _icon(String type) => switch (type) {
    'payment.confirmed' || 'payment.recorded' => Icons.check_circle_outline,
    'payment.rejected' => Icons.error_outline,
    'payment.awaiting_confirmation' ||
    'payments.pending_reminder' => Icons.hourglass_top,
    'invoice.overdue' => Icons.warning_amber,
    _ when type.startsWith('invoice.') => Icons.receipt_long_outlined,
    _ when type.startsWith('tenant.') => Icons.person_outline,
    _ => Icons.notifications_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final sameDay =
        n.createdAt.year == now.year &&
        n.createdAt.month == now.month &&
        n.createdAt.day == now.day;
    final when = sameDay
        ? DateFormat.jm().format(n.createdAt)
        : DateFormat('d MMM').format(n.createdAt);
    return ListTile(
      onTap: onTap,
      leading: Icon(
        _icon(n.type),
        color: n.type == 'payment.rejected' || n.type == 'invoice.overdue'
            ? scheme.error
            : scheme.primary,
      ),
      title: Text(
        n.title,
        style: TextStyle(
          fontWeight: n.read ? FontWeight.normal : FontWeight.w600,
        ),
      ),
      subtitle: Text(n.body),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(when, style: Theme.of(context).textTheme.bodySmall),
          if (!n.read) ...[
            const SizedBox(height: 6),
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
      isThreeLine: n.body.length > 60,
    );
  }
}
