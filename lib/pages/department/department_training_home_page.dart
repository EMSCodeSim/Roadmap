import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:firepath/nav.dart';
import 'package:firepath/pages/department/department_inbox_page.dart';
import 'package:firepath/pages/department/department_action_navigation.dart';
import 'package:firepath/pages/department/department_qualifications_page.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/services/career_record_store.dart';
import 'package:firepath/services/competency_evidence_bridge.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/services/training_sheet_resume_store.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/department_inbox_controller.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/widgets/firefighter_roadmap_app_bar.dart';
import 'package:firepath/widgets/compact_page_header.dart';
import 'package:firepath/widgets/modern_motion.dart';

DepartmentReviewItem? resolveDepartmentReviewTarget(
  String targetId,
  Iterable<DepartmentReviewItem> reviews,
) {
  for (final review in reviews) {
    if (review.id == targetId) return review;
  }
  return null;
}

/// Canonical department home for members. Official department records are read
/// from responderroadmap.com; no local department database is used here.
enum DepartmentHomeSection { attention, training, readiness, personal, complete }

/// The role controls placement, never server authorization. Unknown roles have
/// the member/read-only layout and never see instructor controls by inference.
List<DepartmentHomeSection> departmentHomeSections(String role) {
  switch (role) {
    case 'TRAINING_OFFICER':
    case 'DEPARTMENT_ADMINISTRATOR':
      return const [DepartmentHomeSection.attention, DepartmentHomeSection.readiness, DepartmentHomeSection.training, DepartmentHomeSection.personal, DepartmentHomeSection.complete];
    case 'INSTRUCTOR':
      return const [DepartmentHomeSection.training, DepartmentHomeSection.attention, DepartmentHomeSection.personal, DepartmentHomeSection.readiness, DepartmentHomeSection.complete];
    case 'EVALUATOR':
      return const [DepartmentHomeSection.attention, DepartmentHomeSection.personal, DepartmentHomeSection.readiness, DepartmentHomeSection.complete];
    case 'COMPANY_OFFICER':
    case 'ACTING_OFFICER':
      return const [DepartmentHomeSection.readiness, DepartmentHomeSection.personal, DepartmentHomeSection.attention, DepartmentHomeSection.complete];
    default:
      return const [DepartmentHomeSection.personal, DepartmentHomeSection.attention, DepartmentHomeSection.readiness, DepartmentHomeSection.complete];
  }
}

/// Use the server's completion and review stage, not old correction notes,
/// to describe the current assignment status.
String departmentAssignmentStatus(DepartmentTaskBookAssignment item, {DateTime? now}) {
  if (item.progress >= 100 || const {'COMPLETE', 'COMPLETED'}.contains(item.status)) return 'Complete';
  final requirements = item.sections.expand((section) => section.requirements);
  if (requirements.any((r) => r.completionStatus == 'RETURNED')) return 'Returned — correction needed';
  if (item.overdue > 0 || (item.dueDate?.isBefore(now ?? DateTime.now()) ?? false)) return 'Overdue';
  final stages = requirements.where((r) => r.isAwaitingReview).map((r) => r.reviewStage).toSet();
  if (stages.length == 1 && stages.contains('SUPERVISOR')) return 'Waiting for supervisor approval';
  if (stages.length == 1 && stages.contains('EVALUATOR')) return 'Waiting for evaluator review';
  if (item.pendingApproval > 0 || stages.isNotEmpty) return 'Waiting for department review';
  if (item.progress > 0 || item.status == 'IN_PROGRESS') return 'In progress';
  return 'Ready to do';
}

class DepartmentTrainingHomePage extends StatefulWidget {
  const DepartmentTrainingHomePage({super.key, this.api});
  final ResponderRoadmapApi? api;

  @override
  State<DepartmentTrainingHomePage> createState() => _DepartmentTrainingHomePageState();
}

class _DepartmentTrainingHomePageState extends State<DepartmentTrainingHomePage>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  late final _api = widget.api ?? ResponderRoadmapApi();
  final _careerRecordStore = CareerRecordStore();
  List<DepartmentTaskBookAssignment> _assignments = const [];
  List<DepartmentClassDetail> _rmsActions = const [];
  List<InstructorTrainingAttention> _instructorTraining = const [];
  String? _rememberedTrainingSheet;
  int _instructorLoadRevision = 0;
  List<DepartmentWorkQueueItem> _workQueue = const [];
  bool _loading = true;
  bool _assignmentsAvailable = false;
  bool _verifiedAccount = false;
  bool _queueAvailable = false;
  bool _instructorAvailable = false;
  bool _refreshing = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TrainingSheetResumeStore.revision.addListener(_refreshSheetShortcut);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TrainingSheetResumeStore.revision.removeListener(_refreshSheetShortcut);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(silent: true);
  }

  Future<void> _refresh({bool silent = false}) async {
    if (_refreshing) return;
    final timer = Stopwatch()..start();
    if (mounted) setState(() {
      _refreshing = true;
      if (!silent && _assignments.isEmpty && _workQueue.isEmpty) _loading = true;
    });
    try {
      // Read the sources concurrently, but do not render department records
      // until the active account and department match the verified session.
      final mode = context.read<AppModeController>();
      final requestedLink = mode.departmentLink;
      String? backgroundError;
      final assignmentsFuture = _api.listAssignments().then<List<DepartmentTaskBookAssignment>?>((items) => items, onError: (Object error) {
        backgroundError ??= error is ResponderRoadmapApiException
            ? error.message
            : 'Could not load department assignments.';
        return null;
      });
      final queueFuture = _api.getWorkQueue().then<DepartmentWorkQueue?>((queue) => queue, onError: (Object error) {
        backgroundError ??= error is ResponderRoadmapApiException
            ? error.message
            : 'Could not load Needs Attention.';
        return null;
      });
      final sessionFuture = _api.currentSession().then<ResponderRoadmapSession?>((session) => session, onError: (Object error) {
        backgroundError ??= error is ResponderRoadmapApiException
            ? error.message
            : 'Could not verify your department session.';
        return null;
      });
      final session = await sessionFuture;
      if (!mounted) return;
      bool sessionApplied = false;
      bool currentScope() => requestedLink != null && session != null &&
          session.hasDepartment && session.departmentId == requestedLink.departmentId &&
          session.userId == requestedLink.userId &&
          mode.departmentLink?.departmentId == requestedLink.departmentId &&
          mode.departmentLink?.userId == requestedLink.userId &&
          (!sessionApplied || mode.role == (session.role ?? 'MEMBER'));
      if (session == null || !currentScope()) {
        setState(() {
          _verifiedAccount = false;
          _assignments = const [];
          _workQueue = const [];
          _rmsActions = const [];
          _instructorTraining = const [];
          _assignmentsAvailable = _queueAvailable = _instructorAvailable = false;
          _loading = false;
          _error = backgroundError ?? 'Department session could not be verified. Refresh or reconnect.';
        });
        return;
      }
      if (mode.role != (session.role ?? 'MEMBER').toUpperCase()) {
        setState(() {
          _assignments = const [];
          _workQueue = const [];
          _instructorTraining = const [];
          _rmsActions = const [];
          _assignmentsAvailable = _queueAvailable = _instructorAvailable = false;
        });
      }
      await mode.refreshFromSession(session);
      sessionApplied = true;
      if (!mounted || !currentScope()) return;
      setState(() => _verifiedAccount = true);
      final items = await assignmentsFuture;
      if (!mounted || !currentScope()) return;
      if (items != null) {
        items.sort(_priorityCompare);
        setState(() { _assignments = items; _assignmentsAvailable = true; _error = backgroundError; _loading = false; });
        debugPrint('Department: assignments visible after ${timer.elapsedMilliseconds}ms');
      } else {
        setState(() { _error = backgroundError; _loading = false; });
      }
      final workQueue = await queueFuture;
      if (!mounted || !currentScope()) return;
      if (workQueue != null) {
        setState(() { _workQueue = workQueue.items; _queueAvailable = true; _error = backgroundError; });
        debugPrint('Department: work queue visible after ${timer.elapsedMilliseconds}ms');
      }
      if (backgroundError != null) setState(() => _error = backgroundError);
      final app = context.read<AppState>();
      final inbox = context.read<DepartmentInboxController>();
      _loadSecondaryData(
        role: (session.role ?? '').toUpperCase(),
        departmentName: session.departmentName ?? 'Department',
        items: items ?? _assignments,
        app: app,
        inbox: inbox,
        session: session,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e is ResponderRoadmapApiException ? e.message : 'Could not refresh department data.'; _loading = false; _verifiedAccount = false; });
    } finally {
      if (mounted) setState(() => _refreshing = false);
      debugPrint('Department: primary refresh completed after ${timer.elapsedMilliseconds}ms');
    }
  }

  Future<void> _loadSecondaryData({
    required String role,
    required String departmentName,
    required List<DepartmentTaskBookAssignment> items,
    required AppState app,
    required DepartmentInboxController inbox,
    required ResponderRoadmapSession session,
  }) async {
    // Keep all secondary requests off the first-render path and run independent
    // work concurrently. The inbox-only refresh avoids repeating assignments
    // and queued offline writes that the app-level controller already handles.
    final tasks = <Future<void>>[
      inbox.refreshInboxOnly(),
      _bridgePersonalEvidence(items: items, departmentName: departmentName, app: app),
    ];
    if (session.hasDepartment && const {'INSTRUCTOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR'}.contains(role)) {
      tasks.add(_loadInstructorSecondaryData(TrainingSheetResumeStore.scope(session.departmentId!, session.userId)));
    }
    unawaited(Future.wait<void>(tasks).then<void>((_) {}));
  }

  void _refreshSheetShortcut() {
    final mode = context.read<AppModeController>();
    final link = mode.departmentLink;
    if (link == null || !(mode.isInstructor || mode.isAdmin)) return;
    unawaited(_loadInstructorSecondaryData(TrainingSheetResumeStore.scopeFor(link)));
  }

  Future<void> _loadInstructorSecondaryData(String scope) async {
    final requestRevision = ++_instructorLoadRevision;
    final rmsFuture = _api.listRmsActionTrainingSheets().then<List<DepartmentClassDetail>?>((value) => value, onError: (_) => null);
    final instructorFuture = _api.listInstructorTrainingAttention().then<List<InstructorTrainingAttention>?>((value) => value, onError: (_) => null);
    final results = await Future.wait<Object?>([
      rmsFuture, instructorFuture, TrainingSheetResumeStore.load(scope),
    ]);
    if (!mounted || requestRevision != _instructorLoadRevision) return;
    final mode = context.read<AppModeController>();
    final link = mode.departmentLink;
    if (link == null || TrainingSheetResumeStore.scopeFor(link) != scope ||
        !(mode.isInstructor || mode.isAdmin)) return;
    setState(() {
      if (results[0] != null) _rmsActions = results[0]! as List<DepartmentClassDetail>;
      if (results[1] != null) {
        _instructorTraining = results[1]! as List<InstructorTrainingAttention>;
        _instructorAvailable = results[0] != null;
      }
      _rememberedTrainingSheet = results[2] as String?;
    });
  }

  Future<void> _bridgePersonalEvidence({
    required List<DepartmentTaskBookAssignment> items,
    required String departmentName,
    required AppState app,
  }) async {
    if (!items.any((a) => a.progress >= 100 || const {'COMPLETE', 'COMPLETED'}.contains(a.status))) return;
    final timer = Stopwatch()..start();
    try {
      final existing = await _careerRecordStore.load();
      var importedAny = false;
      for (final assignment in items.where((a) =>
          a.progress >= 100 || a.status == 'COMPLETE' || a.status == 'COMPLETED')) {
        if (CompetencyEvidenceBridge.isImported(existing, assignment)) continue;
        final match = CompetencyEvidenceBridge.matchAssignment(assignment, app.roadmap);
        final record = CompetencyEvidenceBridge.toVerifiedCareerRecord(
          assignment: assignment,
          departmentName: departmentName,
          relatedGoalId: app.roadmap?.goal.id,
          match: match,
        );
        if (await _careerRecordStore.upsert(record)) {
          existing.add(record);
          importedAny = true;
          await app.applyLogToRequirementProgress(record);
        }
      }
      if (importedAny) {
        app.roadmapEvidenceChanged(
          reason: 'Completed department training was added as verified evidence. Your Personal Roadmap was recalculated.',
        );
      }
    } catch (_) {
      // Personal evidence failures must not block department access.
    } finally {
      if (kDebugMode) {
        debugPrint('Department: personal evidence sync completed after ${timer.elapsedMilliseconds}ms');
      }
    }
  }

  static int _priorityCompare(DepartmentTaskBookAssignment a, DepartmentTaskBookAssignment b) {
    int score(DepartmentTaskBookAssignment item) {
      final status = departmentAssignmentStatus(item);
      if (status.startsWith('Returned')) return 0;
      if (status == 'Overdue') return 1;
      if (status.startsWith('Waiting')) return 3;
      if (status == 'Complete') return 4;
      return 2;
    }
    final byPriority = score(a).compareTo(score(b));
    if (byPriority != 0) return byPriority;
    return (a.dueDate ?? DateTime(9999)).compareTo(b.dueDate ?? DateTime(9999));
  }

  String _status(DepartmentTaskBookAssignment item) => departmentAssignmentStatus(item);

  Future<void> _open(DepartmentTaskBookAssignment item) async {
    await openDepartmentInboxTarget(
      context,
      DepartmentInboxTarget.fromPath('/assignments/${Uri.encodeComponent(item.id)}', expectedId: item.id),
      api: _api,
    );
    if (mounted) await _refresh(silent: true);
  }

  Future<bool> _verifyTrainingAccess() async {
    final mode = context.read<AppModeController>();
    final scope = DepartmentInboxScope.fromLink(mode.departmentLink);
    if (scope == null || !scope.canManageTraining) return false;
    try {
      final session = await _api.currentSession();
      if (mounted && scope.matchesLink(mode.departmentLink) && scope.matchesSession(session)) return true;
    } catch (_) {
      // Fail closed when the session or role cannot be verified.
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Training Sheet access could not be verified. Refresh and try again.')));
    return false;
  }

  Future<void> _openClasses() async {
    if (!await _verifyTrainingAccess() || !mounted) return;
    await context.push('${AppRoutes.departmentTrainingSheets}?create=1');
    if (mounted) await _refresh(silent: true);
  }

  Future<void> _openClass(String id, {bool roster = false}) async {
    if (!await _verifyTrainingAccess() || !mounted) return;
    try {
      final detail = await _api.getClass(id);
      if (!mounted || detail.id != id || !await _verifyTrainingAccess() || !mounted) return;
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This Training Sheet is no longer available. Refresh and try again.')));
      return;
    }
    await context.push('${AppRoutes.departmentTrainingSheets}/${Uri.encodeComponent(id)}${roster ? '?roster=1' : ''}');
    if (mounted) await _refresh(silent: true);
  }

  Future<void> _openWorkItem(DepartmentWorkQueueItem item) async {
    await openDepartmentWorkItem(context, item, api: _api);
    if (mounted) await _refresh(silent: true);
  }

  Widget _dashboardBox({
    required String id,
    required String title,
    required IconData icon,
    required int? count,
    required Widget child,
    String? subtitle,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    Color accent;
    switch (id) {
      case 'attention':
        accent = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.opsRed : LightModeColors.opsRed;
        break;
      case 'assignments':
        accent = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.trainingBlue : LightModeColors.trainingBlue;
        break;
      case 'taskbooks':
        accent = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.growthPurple : LightModeColors.growthPurple;
        break;
      case 'trainingsheets':
        accent = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.exposureOrange : LightModeColors.exposureOrange;
        break;
      case 'qualifications':
        accent = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.skillsTeal : LightModeColors.skillsTeal;
        break;
      case 'complete':
        accent = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.credentialGreen : LightModeColors.credentialGreen;
        break;
      default:
        accent = cs.primary;
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cs.outline.withValues(alpha: AppCardTokens.subtleBorderAlpha)),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, color: accent, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25, fontWeight: FontWeight.w600)),
                      ],
                    ],
                  ),
                ),
                if (count != null) HeaderPill(icon: Icons.layers_outlined, label: '$count', color: accent),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Future<void> _showDashboardSection({
    required String title,
    required IconData icon,
    required int count,
    required Widget child,
    required Color accent,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.86,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(icon, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(sheetContext)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                  Container(
                    constraints: const BoxConstraints(minWidth: 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$count',
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final mode = context.watch<AppModeController>();
    final inbox = context.watch<DepartmentInboxController>();
    final active = _assignments.where((a) => _status(a) != 'Complete').toList();
    final oneOffAssignments = active.where((a) => a.isSingleTask).toList();
    final assignedTaskBooks = active.where((a) => !a.isSingleTask).toList();
    final canManageTrainingSheets = mode.isInstructor || mode.isAdmin;
    final resumeSheet = canManageTrainingSheets
        ? selectTrainingSheetToResume(_instructorTraining, _rememberedTrainingSheet)
        : null;
    final cs = Theme.of(context).colorScheme;
    final deptName = (mode.departmentLink?.departmentName ?? '').trim().isNotEmpty
        ? mode.departmentLink!.departmentName
        : 'Department';
    final roleLabel = mode.role == 'TRAINING_OFFICER'
        ? 'Training officer'
        : const {'COMPANY_OFFICER', 'ACTING_OFFICER'}.contains(mode.role)
        ? 'Officer · department view'
        : mode.isAdmin
        ? 'Department administrator'
        : mode.isInstructor
            ? 'Instructor'
            : mode.isEvaluator
                ? 'Evaluator'
                : 'Member';

    final overdueItems = _assignments.where((a) => _status(a) == 'Overdue').toList();
    final dueItems = active.where((a) => a.dueDate != null && a.dueDate!.isAfter(DateTime.now())).toList()
      ..sort((a,b) => a.dueDate!.compareTo(b.dueDate!));
    final waitingItems = _assignments.where((a) => _status(a).toLowerCase().contains('waiting')).toList();
    final returnedItems = _assignments.where((a) => _status(a).toLowerCase().contains('returned')).toList();

    void openOverview(String title, IconData icon, Color accent, List<DepartmentTaskBookAssignment> items) {
      _showDashboardSection(
        title: title, icon: icon, count: items.length, accent: accent,
        child: _Section(title: title, items: items, status: _status, onTap: (item) async {
          Navigator.of(context).pop();
          await _open(item);
        }),
      );
    }

    final personalSection = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (dueItems.isNotEmpty)
        Card(child: ListTile(
          leading: const Icon(Icons.event_outlined),
          title: const Text('Next deadline'),
          subtitle: Text('${dueItems.first.taskBookTitle} · ${MaterialLocalizations.of(context).formatCompactDate(dueItems.first.dueDate!.toLocal())}'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _open(dueItems.first),
        )),
      FadeSlideIn(
                    delay: const Duration(milliseconds: 100),
                    child: _OverviewMetricsRow(
                      heading: 'My training',
                      available: _assignmentsAvailable,
                      activeTaskBooks: assignedTaskBooks.length,
                      activeAssignments: oneOffAssignments.length,
                      overdue: overdueItems.length,
                      waiting: waitingItems.length,
                      returned: returnedItems.length,
                      onTaskBooks: () => openOverview('Task Books', Icons.menu_book_outlined, cs.primary, assignedTaskBooks),
                      onAssignments: () => openOverview('Assignments', Icons.assignment_outlined, cs.primary, oneOffAssignments),
                      onOverdue: () => openOverview('Overdue', Icons.assignment_late_outlined, FireOpsSemanticColors.red, overdueItems),
                      onWaiting: () => openOverview('Waiting', Icons.hourglass_bottom_rounded, FireOpsSemanticColors.amber, waitingItems),
                      onReturned: () => openOverview('Returned', Icons.undo_rounded, FireOpsSemanticColors.red, returnedItems),
                    ),
                  ),
    ]);
    final attentionSection = FadeSlideIn(
                    delay: const Duration(milliseconds: 130),
                    child: _dashboardBox(
                      id: 'attention',
                      title: 'Needs Attention',
                      icon: Icons.notification_important_outlined,
                      count: _queueAvailable ? _workQueue.length : null,
                      subtitle: mode.isAdmin ? 'Approvals, overdue work and training follow-up.' : mode.isEvaluator ? 'Evaluations assigned to you and other pending work.' : 'Pending work that needs your next step.',
                      child: !_queueAvailable && _workQueue.isEmpty
                          ? ListTile(title: Text(_loading || _refreshing ? 'Loading actions…' : 'Actions unavailable'), subtitle: const Text('Refresh to check current department work.'))
                          : _CanonicalWorkQueue(items: _workQueue, onTap: _openWorkItem),
                    ),
                  );
    final trainingSection = FadeSlideIn(
                      delay: const Duration(milliseconds: 220),
                      child: _dashboardBox(
                        id: 'instructors',
                        title: 'Training Sheets',
                        icon: Icons.school_outlined,
                        count: _instructorAvailable ? _instructorTraining.length + _rmsActions.where((item) => !_instructorTraining.any((mine) => mine.id == item.id)).length : null,
                        subtitle: 'Start a class, resume unfinished work, or finalize a sheet.',
                        child: Column(children: [
                          if (resumeSheet != null) ...[
                            ListTile(
                              key: const Key('resume-last-training-sheet'),
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.play_circle_outline_rounded),
                              title: Text(
                                resumeSheet.id == _rememberedTrainingSheet
                                    ? 'Resume last sheet'
                                    : 'Resume Training Sheet',
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                              subtitle: Text('${resumeSheet.title}\n${resumeSheet.nextStep}'),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => _openClass(resumeSheet.id),
                            ),
                            const Divider(height: 12),
                          ],
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.tonalIcon(
                              onPressed: _openClasses,
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Start Training Sheet'),
                            ),
                          ),
                          if (resumeSheet != null && resumeSheet.status != 'COMPLETE')
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: () => _openClass(resumeSheet.id, roster: true),
                                icon: const Icon(Icons.qr_code_2_rounded),
                                label: const Text('Attendance & roster'),
                              ),
                            ),
                          const SizedBox(height: 8),
                          for (final item in _instructorTraining.where((sheet) => sheet.id != resumeSheet?.id))
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(item.title, maxLines: 3),
                              subtitle: Text(item.nextStep, maxLines: 4),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => _openClass(item.id),
                            ),
                          for (final item in _rmsActions.where((item) => !_instructorTraining.any((mine) => mine.id == item.id)))
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(item.title, maxLines: 3),
                              subtitle: const Text('Not yet entered into RMS'),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => _openClass(item.id),
                            ),
                          if (_instructorTraining.isEmpty && _rmsActions.isEmpty)
                            ListTile(contentPadding: EdgeInsets.zero, title: Text(_instructorAvailable ? 'No classes awaiting action' : 'Unfinished sheets not yet verified'), subtitle: _instructorAvailable ? null : const Text('Refresh to check current sheets.')),
                        ]),
                      ),
                    );
    final readinessSection = FadeSlideIn(
                    delay: const Duration(milliseconds: 250),
                    child: _dashboardBox(
                      id: 'eligibility',
                      title: 'Member readiness',
                      icon: Icons.verified_user_outlined,
                      count: null,
                      child: ListTile(
                        title: const Text('Look up member qualifications'),
                        subtitle: const Text('Check who is approved to drive, act as officer, or perform another department role.'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const DepartmentQualificationsPage(focusLookup: true)),
                        ),
                      ),
                    ),
                  );
    final completeSection = FadeSlideIn(
                    delay: const Duration(milliseconds: 280),
                    child: _dashboardBox(
                      id: 'complete',
                      title: 'Complete',
                      icon: Icons.check_circle_outline_rounded,
                      count: _assignmentsAvailable ? _assignments.where((a) => _status(a) == 'Complete').length : null,
                      subtitle: 'Finished items (kept for reference).',
                      child: !_assignmentsAvailable
                          ? const Text('Refresh to check completed items.')
                          : _Section(
                        title: 'Completed items',
                        items: _assignments.where((a) => _status(a) == 'Complete').toList(),
                        status: _status,
                        onTap: _open,
                      ),
                    ),
                  );

    return Scaffold(
      appBar: FirefighterRoadmapAppBar(
        subtitle: deptName,
        actions: [
          IconButton(
            tooltip: 'Department action inbox',
            icon: Badge(isLabelVisible: inbox.unreadCount > 0, label: Text('${inbox.unreadCount}'), child: const Icon(Icons.inbox_outlined)),
            onPressed: _verifiedAccount ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DepartmentInboxPage())) : null,
          ),
          IconButton(
            tooltip: 'Department settings',
            onPressed: () => context.push(AppRoutes.departmentSettings),
            icon: const Icon(Icons.settings_outlined),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refreshing ? null : () => _refresh(),
            icon: _refreshing
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          key: const PageStorageKey('department_training_home_scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading) const LinearProgressIndicator(),
                  SafeArea(
                    bottom: false,
                    child: CompactPageHeader(
                      title: deptName,
                      subtitle: '$roleLabel • ${inbox.unreadCount > 0 ? '${inbox.unreadCount} update${inbox.unreadCount == 1 ? '' : 's'}' : 'No new updates'}',
                      trailingPill: HeaderPill(
                        icon: inbox.syncState == DepartmentSyncState.synced ? Icons.cloud_done_outlined : Icons.cloud_sync_outlined,
                        label: inbox.syncState == DepartmentSyncState.synced ? 'Synced' : 'Sync',
                        color: inbox.syncState == DepartmentSyncState.synced ? FireOpsSemanticColors.green : FireOpsSemanticColors.amber,
                      ),
                    ),
                  ),
                  // (conflict resolved) Keep the modern, sectioned dashboard below.
                ],
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (_error != null)
                    FadeSlideIn(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.warning_amber_rounded, color: cs.error),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.error, fontWeight: FontWeight.w800, height: 1.3),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  if (!_verifiedAccount && _loading)
                    const Padding(padding: EdgeInsets.all(16), child: Text('Verifying department access…')),
                  if (_verifiedAccount)
                    for (final section in departmentHomeSections(mode.role))
                    // The existing server APIs still authorize every destination.
                    switch (section) {
                      DepartmentHomeSection.personal => personalSection,
                      DepartmentHomeSection.attention => attentionSection,
                      DepartmentHomeSection.training => trainingSection,
                      DepartmentHomeSection.readiness => readinessSection,
                      DepartmentHomeSection.complete => completeSection,
                    },

                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverviewMetricsRow extends StatelessWidget {
  final String heading;
  final bool available;
  final int activeTaskBooks;
  final int activeAssignments;
  final int overdue;
  final int waiting;
  final int returned;
  final VoidCallback onTaskBooks, onAssignments, onOverdue, onWaiting, onReturned;

  const _OverviewMetricsRow({
    required this.heading,
    required this.available,
    required this.activeTaskBooks,
    required this.activeAssignments,
    required this.overdue,
    required this.waiting,
    required this.returned,
    required this.onTaskBooks,
    required this.onAssignments,
    required this.onOverdue,
    required this.onWaiting,
    required this.onReturned,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final trainingBlue = Theme.of(context).brightness == Brightness.dark ? DarkModeColors.trainingBlue : LightModeColors.trainingBlue;

    Widget metric({required String label, required String value, required IconData icon, required Color color, required VoidCallback onTap}) {
      return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: available ? onTap : null,
          child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Container(
              height: 34,
              width: 34,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.md)),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 1),
                Text(label, maxLines: 3, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w800)),
              ]),
            ),
          ]),
        ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(heading, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: metric(onTap: onTaskBooks, label: 'Task books', value: available ? '$activeTaskBooks' : '—', icon: Icons.menu_book_outlined, color: trainingBlue)),
          const SizedBox(width: 12),
          Expanded(child: metric(onTap: onAssignments, label: 'Assignments', value: available ? '$activeAssignments' : '—', icon: Icons.assignment_outlined, color: cs.primary)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: metric(onTap: onOverdue, label: 'Overdue', value: available ? '$overdue' : '—', icon: Icons.assignment_late_outlined, color: FireOpsSemanticColors.red)),
          const SizedBox(width: 12),
          Expanded(child: metric(onTap: onWaiting, label: 'Waiting', value: available ? '$waiting' : '—', icon: Icons.hourglass_bottom_rounded, color: FireOpsSemanticColors.amber)),
        ]),
        const SizedBox(height: 12),
        metric(onTap: onReturned, label: 'Returned', value: available ? '$returned' : '—', icon: Icons.undo_rounded, color: FireOpsSemanticColors.red),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<DepartmentTaskBookAssignment> items;
  final String Function(DepartmentTaskBookAssignment) status;
  final Future<void> Function(DepartmentTaskBookAssignment) onTap;
  const _Section({required this.title, required this.items, required this.status, required this.onTap});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
    const SizedBox(height: 8),
    if (items.isEmpty)
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .35),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Text('Nothing here right now.', style: Theme.of(context).textTheme.bodyMedium),
      )
    else ...items.map((item) => Card(
      child: ListTile(
        title: Text(item.taskBookTitle),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Row(
            children: [
              _DepartmentStatusPill(label: status(item), compact: true),
              const SizedBox(width: 8),
              Text(
                '${item.progress}%',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ],
          ),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => onTap(item),
      ),
    )),
  ]);
}


class _DepartmentStatusPill extends StatelessWidget {
  const _DepartmentStatusPill({
    required this.label,
    this.compact = false,
  });

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final lower = label.toLowerCase();
    final hint = () {
      if (lower.contains('return')) {
        return 'Returned means corrections are needed. Open it, fix issues, then resubmit.';
      }
      if (lower.contains('in progress')) {
        return 'In Progress means work has started but isn’t submitted yet. Open it to continue.';
      }
      if (lower.contains('waiting')) {
        return 'Waiting means it’s pending someone else’s action (review or RMS entry).';
      }
      if (lower.contains('complete')) {
        return 'Complete means it’s finished. You can open it to review details.';
      }
      return null;
    }();
    final color = lower.contains('return') || lower.contains('overdue')
        ? FireOpsSemanticColors.red
        : lower.contains('waiting')
            ? FireOpsSemanticColors.blue
            : lower.contains('complete')
                ? FireOpsSemanticColors.green
                : FireOpsSemanticColors.amber;

    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        maxLines: 2,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
            ),
      ),
    );

    if ((hint ?? '').trim().isEmpty) return pill;
    return Tooltip(message: hint!, child: Semantics(label: '$label. $hint', child: pill));
  }
}

class _CanonicalWorkQueue extends StatelessWidget {
  final List<DepartmentWorkQueueItem> items;
  final Future<void> Function(DepartmentWorkQueueItem) onTap;
  const _CanonicalWorkQueue({required this.items, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (items.isEmpty) {
      return const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.check_circle_outline_rounded),
        title: Text("You’re caught up"),
        subtitle: Text("No department actions need your attention."),
      );
    }
    return Column(
      children: [
        for (final item in items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              switch (item.kind) {
              "EVALUATION" => Icons.fact_check_outlined,
              "TRAINING_SHEET" => Icons.school_outlined,
              "RMS_ENTRY" => Icons.assignment_late_outlined,
              _ => item.priority == "URGENT"
                  ? Icons.notification_important_outlined
                  : Icons.assignment_outlined,
              },
              color: item.priority == 'URGENT' ? FireOpsSemanticColors.red : cs.primary,
            ),
            title: Text(item.title),
            subtitle: Text('${item.reason}\nNext: ${item.actionLabel} · Owner: ${item.owner}'),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => onTap(item),
          ),
      ],
    );
  }
}
