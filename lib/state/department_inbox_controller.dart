import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:firepath/services/local_store.dart';
import 'package:firepath/services/push_notification_service.dart';
import 'package:firepath/services/responder_roadmap_api.dart';

enum DepartmentSyncState { disconnected, synced, waitingToUpload, failed, syncing }

class DepartmentInboxController extends ChangeNotifier {
  DepartmentInboxController({ResponderRoadmapApi? api, LocalStore? store})
      : _api = api ?? ResponderRoadmapApi(),
        _store = store ?? LocalStore();

  static const _stateKey = 'fireops.departmentSync.v1';
  final ResponderRoadmapApi _api;
  final LocalStore _store;
  Timer? _timer;
  DepartmentInbox? _inbox;
  List<DepartmentTaskBookAssignment> _urgentAssignments = const [];
  int? _workQueueActionCount;
  DepartmentSyncState _syncState = DepartmentSyncState.disconnected;
  DateTime? _lastSyncedAt;
  String? _lastError;
  bool _disposed = false;

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  DepartmentInbox? get inbox => _inbox;
  int get unreadCount => _inbox?.unreadCount ?? 0;
  int get actionCount => _workQueueActionCount ??
      ((_inbox?.needsAction.length ?? 0) + _urgentAssignments.length);
  List<DepartmentTaskBookAssignment> get urgentAssignments => _urgentAssignments;
  DepartmentSyncState get syncState => _syncState;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  String? get lastError => _lastError;

  Future<void> bootstrap() async {
    final saved = await _store.loadJsonMap(_stateKey);
    _lastSyncedAt = DateTime.tryParse((saved?['lastSyncedAt'] as String?) ?? '');
    _lastError = saved?['lastError'] as String?;
    if (await _api.hasStoredToken) await refresh(silent: true);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh(silent: true));
    _safeNotify();
  }

  Future<void> refresh({bool silent = false}) async {
    if (_syncState == DepartmentSyncState.syncing) return;
    if (!await _api.hasStoredToken) {
      _syncState = DepartmentSyncState.disconnected;
      _safeNotify();
      return;
    }
    _syncState = DepartmentSyncState.syncing;
    if (!silent) _safeNotify();
    try {
      await _api.retryPendingSubmissions();
      await _api.retryPendingClassMutations();
      final pending = await _api.pendingSubmissionCount() + await _api.pendingClassMutationCount();
      _inbox = await _api.getInbox();
      // The Department tab's Needs Attention card is driven by the canonical
      // work queue, which also contains training-sheet follow-ups. Keep Home's
      // summary aligned with that same source instead of only counting inbox
      // actions and overdue assignments.
      try {
        _workQueueActionCount = (await _api.getWorkQueue()).items.length;
      } catch (_) {
        // Preserve the inbox/assignment fallback if the work queue is offline.
      }
      List<DepartmentTaskBookAssignment>? allAssignments;
      try {
        final assignments = await _api.listAssignments();
        allAssignments = assignments;
        final now = DateTime.now();
        _urgentAssignments = assignments.where((assignment) {
          final returned = assignment.sections
              .expand((section) => section.requirements)
              .any((requirement) =>
                  requirement.correctionNotes.trim().isNotEmpty &&
                  !requirement.isFullyApproved);
          final overdue = assignment.overdue > 0 ||
              (assignment.dueDate != null &&
                  assignment.dueDate!.isBefore(now) &&
                  assignment.progress < 100);
          return returned || overdue;
        }).toList()
          ..sort((a, b) {
            bool returned(DepartmentTaskBookAssignment assignment) =>
                assignment.sections
                    .expand((section) => section.requirements)
                    .any((requirement) =>
                        requirement.correctionNotes.trim().isNotEmpty &&
                        !requirement.isFullyApproved);
            final ar = returned(a);
            final br = returned(b);
            if (ar != br) return ar ? -1 : 1;
            return (a.dueDate ?? DateTime(9999))
                .compareTo(b.dueDate ?? DateTime(9999));
          });
      } catch (_) {
        _urgentAssignments = const [];
      }
      _lastSyncedAt = _inbox?.serverTime ?? DateTime.now();
      _lastError = null;
      _syncState = pending > 0 ? DepartmentSyncState.waitingToUpload : DepartmentSyncState.synced;
      if (_inbox != null) {
        try {
          await PushNotificationService.processDepartmentUpdates(
            inbox: _inbox!,
            assignments: allAssignments,
          );
        } catch (_) {
          // Phone alert failures must not prevent the inbox from updating.
          debugPrint('Department phone alert could not be displayed.');
        }
      }
    } on ResponderRoadmapApiException catch (error) {
      final pending = await _api.pendingSubmissionCount() + await _api.pendingClassMutationCount();
      _lastError = error.message;
      _syncState = pending > 0 ? DepartmentSyncState.waitingToUpload : DepartmentSyncState.failed;
    }
    await _store.saveJson(_stateKey, {
      'lastSyncedAt': _lastSyncedAt?.toIso8601String(),
      'lastError': _lastError,
      'state': _syncState.name,
    });
    _safeNotify();
  }

  /// Refreshes only inbox data for the Department dashboard. Offline mutation
  /// uploads and assignment reads are handled by the normal background sync
  /// and must not be repeated as part of the dashboard's secondary rendering.
  Future<void> refreshInboxOnly() async {
    if (_syncState == DepartmentSyncState.syncing || !await _api.hasStoredToken) {
      return;
    }
    try {
      _inbox = await _api.getInbox();
      try {
        _workQueueActionCount = (await _api.getWorkQueue()).items.length;
      } catch (_) {
        // Keep the last known work-queue count if this refresh is partial.
      }
      _lastSyncedAt = _inbox?.serverTime ?? DateTime.now();
      _lastError = null;
      await _store.saveJson(_stateKey, {
        'lastSyncedAt': _lastSyncedAt?.toIso8601String(),
        'lastError': _lastError,
        'state': _syncState.name,
      });
      _safeNotify();
    } on ResponderRoadmapApiException catch (error) {
      _lastError = error.message;
      _safeNotify();
    }
  }

  Future<void> markRead(String id) async {
    await _api.markInboxRead(id);
    await refresh(silent: true);
  }

  Future<void> markAllRead() async {
    await _api.markAllInboxRead();
    await refresh(silent: true);
  }

  void submissionQueued() {
    _syncState = DepartmentSyncState.waitingToUpload;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
