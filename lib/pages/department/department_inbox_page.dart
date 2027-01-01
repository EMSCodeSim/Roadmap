import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:firepath/pages/department/department_action_navigation.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/department_inbox_controller.dart';
import 'package:firepath/widgets/unread_pulse_indicator.dart';

class DepartmentInboxPage extends StatefulWidget {
  const DepartmentInboxPage({super.key, this.api});

  final ResponderRoadmapApi? api;

  @override
  State<DepartmentInboxPage> createState() => _DepartmentInboxPageState();
}

class _DepartmentInboxPageState extends State<DepartmentInboxPage> {
  late final _api = widget.api ?? ResponderRoadmapApi();
  DepartmentInboxScope? _scope;
  DepartmentInbox? _inbox;
  DepartmentWorkQueue? _queue;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  int _revision = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = DepartmentInboxScope.fromLink(context.watch<AppModeController>().departmentLink);
    if (scope != _scope || _revision == 0) {
      // Clear prior account data before rendering, including role changes.
      _scope = scope;
      _inbox = null;
      _queue = null;
      _loading = scope != null;
      _busy = false;
      _error = null;
      _revision++;
      if (scope != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scope == scope) _refresh();
        });
      }
    }
  }

  bool _isCurrent(DepartmentInboxScope scope, int revision) =>
      mounted && _revision == revision &&
      scope.matchesLink(context.read<AppModeController>().departmentLink);

  Future<void> _refresh() async {
    final scope = _scope;
    if (scope == null) return;
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
      _inbox = null;
      _queue = null;
    });
    try {
      if (!scope.matchesSession(await _api.currentSession())) {
        throw const DepartmentActionUnavailable('Your linked account changed. Reconnect or refresh.');
      }
      // Load both sources independently; an unavailable work queue must not
      // make notification history disappear or falsely report an empty queue.
      final inboxFuture = _api.getInbox().then<DepartmentInbox?>(
        (data) => data, onError: (Object _) => null,
      );
      final queueFuture = _api.getWorkQueue().then<DepartmentWorkQueue?>(
        (data) => data, onError: (Object _) => null,
      );
      final inbox = await inboxFuture;
      final queue = await queueFuture;
      final sameSession = scope.matchesSession(await _api.currentSession());
      if (!_isCurrent(scope, revision)) return;
      if (!sameSession) {
        throw const DepartmentActionUnavailable('Your linked account changed. Reconnect or refresh.');
      }
      setState(() {
        _inbox = inbox;
        _queue = queue;
        if (inbox == null || queue == null) {
          _error = 'Some department updates could not load. Retry for the complete list.';
        }
      });
    } on DepartmentActionUnavailable catch (error) {
      if (_isCurrent(scope, revision)) setState(() => _error = error.message);
    } catch (_) {
      if (_isCurrent(scope, revision)) {
        setState(() => _error = 'Could not verify your department inbox. Refresh when connected.');
      }
    } finally {
      if (_isCurrent(scope, revision)) setState(() => _loading = false);
    }
  }

  Future<void> _read(String? id) async {
    final scope = _scope;
    if (scope == null || _busy || _loading) return;
    final revision = _revision;
    setState(() => _busy = true);
    try {
      if (!scope.matchesSession(await _api.currentSession()) || !_isCurrent(scope, revision)) return;
      if (id == null) {
        await _api.markAllInboxRead();
      } else {
        await _api.markInboxRead(id);
      }
      if (!_isCurrent(scope, revision)) return;
      await _refresh();
      if (mounted && scope.matchesLink(context.read<AppModeController>().departmentLink)) {
        // Update the app-level unread count through its existing sync path.
        await context.read<DepartmentInboxController>().refreshInboxOnly();
      }
    } catch (_) {
      if (_isCurrent(scope, revision)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not mark this update read. Try again.')),
        );
      }
    } finally {
      if (mounted && _scope == scope) setState(() => _busy = false);
    }
  }

  Future<void> _open(DepartmentInboxTarget? target) async {
    final scope = _scope;
    if (_busy || _loading || scope == null) return;
    setState(() => _busy = true);
    try {
      await openDepartmentInboxTarget(context, target, api: _api, expectedScope: scope);
      if (mounted && _scope == scope &&
          scope.matchesLink(context.read<AppModeController>().departmentLink)) {
        await _refresh();
      }
    } finally {
      if (mounted && _scope == scope) setState(() => _busy = false);
    }
  }

  String _destinationLabel(DepartmentInboxTarget? target) {
    if (target == null) return 'Exact record unavailable';
    if (target.kind == DepartmentInboxTargetKind.webOnly) {
      return target.webPath == '/enrollment' ? 'Review pending requests on web' : 'Open web dashboard';
    }
    return 'Open';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final inbox = _inbox;
    final queue = _queue;
    final queueItems = queue?.items ?? const <DepartmentWorkQueueItem>[];
    final targetKeys = queueItems.map(DepartmentInboxTarget.fromWorkItem)
        .whereType<DepartmentInboxTarget>().map((item) => item.key).toSet();
    final additionalActions = (inbox?.needsAction ?? const <DepartmentActionItem>[])
        .where((item) {
      final target = DepartmentInboxTarget.fromAction(item);
      return target == null || !targetKeys.contains(target.key);
    }).toList();
    final canInteract = !_busy && !_loading;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Department Inbox'),
        actions: [
          if ((inbox?.unreadCount ?? 0) > 0)
            TextButton(onPressed: canInteract ? () => _read(null) : null, child: const Text('Read all')),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          children: [
            if (_scope == null)
              const _EmptyMessage(icon: Icons.link_off, text: 'Connect to your department to view its inbox.')
            else ...[
              if (_loading || _busy) const LinearProgressIndicator(),
              if (_error != null)
                Card(child: ListTile(
                  leading: Icon(Icons.warning_amber_rounded, color: cs.error),
                  title: Text(_error!),
                  trailing: TextButton(onPressed: canInteract ? _refresh : null, child: const Text('Retry')),
                )),
              const SizedBox(height: 8),
              Text('Needs my action', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text('Training, evaluations, deadlines, and other work assigned to you.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              if (!_loading && queue != null && inbox != null && queueItems.isEmpty && additionalActions.isEmpty)
                const _EmptyMessage(icon: Icons.task_alt_rounded, text: 'Nothing is waiting on you right now.'),
              for (final item in queueItems)
                _actionTile(
                  title: item.title,
                  description: item.reason,
                  target: DepartmentInboxTarget.fromWorkItem(item),
                  priority: item.priority,
                  icon: Icons.fact_check_outlined,
                  enabled: canInteract,
                ),
              for (final item in additionalActions)
                _actionTile(
                  title: item.title,
                  description: item.subtitle,
                  target: DepartmentInboxTarget.fromAction(item),
                  icon: item.kind == 'MEMBER_CORRECTION' ? Icons.build_circle_outlined : Icons.fact_check_outlined,
                  enabled: canInteract,
                ),
              const SizedBox(height: 22),
              Row(children: [
                Expanded(child: Text('Notifications', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
                if ((inbox?.unreadCount ?? 0) > 0) Badge(label: Text('${inbox!.unreadCount}')),
              ]),
              const SizedBox(height: 8),
              if (inbox != null && inbox.items.isEmpty)
                const _EmptyMessage(icon: Icons.notifications_none_rounded, text: 'Department updates will appear here.'),
              for (final item in inbox?.items ?? const <DepartmentInboxItem>[])
                _notificationTile(item, canInteract),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionTile({
    required String title,
    required String description,
    required DepartmentInboxTarget? target,
    required IconData icon,
    required bool enabled,
    String? priority,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Card(child: ListTile(
      onTap: enabled ? () => _open(target) : null,
      leading: Icon(icon, color: priority == 'URGENT' ? cs.error : cs.primary),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
      subtitle: Text([
        if (priority == 'URGENT') 'Urgent',
        description,
        _destinationLabel(target),
      ].where((line) => line.isNotEmpty).join('\n')),
      trailing: const Icon(Icons.chevron_right_rounded),
    ));
  }

  Widget _notificationTile(DepartmentInboxItem item, bool enabled) {
    final target = DepartmentInboxTarget.fromNotification(item);
    final unread = item.readAt == null;
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: unread ? cs.primaryContainer.withValues(alpha: .28) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            onTap: enabled && target != null ? () => _open(target) : null,
            leading: Icon(item.type == 'SUBMISSION_RETURNED' ? Icons.warning_amber_rounded : Icons.notifications_outlined),
            title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.w900)),
            subtitle: Text([
              item.body,
              _date(item.createdAt),
              if (item.actionPath != null) _destinationLabel(target),
            ].where((line) => line.isNotEmpty).join('\n')),
            trailing: unread ? const UnreadPulseIndicator(size: 14) :
                target != null ? const Icon(Icons.chevron_right_rounded) : null,
          ),
          if (unread)
            Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 4),
              child: TextButton(
                onPressed: enabled ? () => _read(item.id) : null,
                child: const Text('Mark read'),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  final IconData icon;
  final String text;
  const _EmptyMessage({required this.icon, required this.text});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .35), borderRadius: BorderRadius.circular(AppRadius.lg)),
        child: Row(children: [Icon(icon), const SizedBox(width: 10), Expanded(child: Text(text))]),
      );
}

String _date(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  return '${local.month}/${local.day}/${local.year} ${local.hour}:${local.minute.toString().padLeft(2, '0')}';
}
