import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:firepath/pages/department/department_classes_page.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/services/assignment_grading.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/widgets/app_mode_switcher.dart';

class DepartmentReviewPage extends StatefulWidget {
  final String? initialReviewId;
  final List<DepartmentReviewItem>? initialReviews;
  final ResponderRoadmapApi? api;
  const DepartmentReviewPage({super.key, this.initialReviewId, this.initialReviews, this.api});

  @override
  State<DepartmentReviewPage> createState() => _DepartmentReviewPageState();
}

class _DepartmentReviewPageState extends State<DepartmentReviewPage> {
  late final ResponderRoadmapApi _api = widget.api ?? ResponderRoadmapApi();
  List<DepartmentReviewItem> _items = const [];
  List<DepartmentClassSummary> _classes = const [];
  bool _loading = true;
  String? _error;
  bool _initialReviewOpened = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _load(useInitialReviews: widget.initialReviews != null),
    );
  }

  Future<void> _load({bool useInitialReviews = false}) async {
    final mode = context.read<AppModeController>();
    if (!mode.canReview) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = useInitialReviews
          ? widget.initialReviews!
          : await _api.listReviewQueue();
      final classes = await _api.listClasses();
      if (!mounted) return;
      setState(() {
        _items = items;
        _classes = classes;
      });
      if (!_initialReviewOpened && widget.initialReviewId != null) {
        final matching = items.where((item) => item.id == widget.initialReviewId).firstOrNull;
        if (matching == null) {
          setState(() => _error = 'The selected evaluation is not in your pending review queue. It may already be completed, reassigned, or unavailable to your account. Return to the original Task Book or Assignment to view its progress.');
        } else {
          _initialReviewOpened = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _open(matching, openNext: false).then((_) {
              if (mounted) Navigator.of(context).pop();
            });
          });
        }
      }
    } on ResponderRoadmapApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(DepartmentReviewItem item, {bool openNext = true}) async {
    // Continue directly to the next authorized, still-pending review.
    // Refresh after every decision: a sign-off can advance to another stage
    // or disappear from this evaluator's queue.
    var nextId = item.id;
    while (mounted) {
      final current = _items.where((entry) => entry.id == nextId).firstOrNull;
      if (current == null) return;
      final changed = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => FractionallySizedBox(
          heightFactor: 0.9,
          child: _ReviewSheet(
            item: current,
            api: _api,
            remainingCount: _items.length,
          ),
        ),
      );
      if (!mounted || changed != true) return;
      if (!openNext) {
        await _load();
        return;
      }
      final previousIndex = _items.indexWhere((entry) => entry.id == nextId);
      await _load();
      if (!mounted || _error != null || _items.isEmpty) return;
      // Avoid reopening the same submission if it is still in the queue.
      final candidates = _items.where((entry) => entry.id != nextId).toList();
      if (candidates.isEmpty) return;
      nextId = candidates[previousIndex.clamp(0, candidates.length - 1).toInt()].id;
    }
  }

  Future<void> _openClass(DepartmentClassSummary item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DepartmentClassDetailPage(classId: item.id),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final mode = context.watch<AppModeController>();
    final cs = Theme.of(context).colorScheme;
    final elevatedRole = mode.role == 'TRAINING_OFFICER' ||
        mode.role == 'DEPARTMENT_ADMINISTRATOR';

    // A Needs Attention selection is a direct-detail route. Keep the queue
    // page out of the render tree while its selected review is resolved and
    // opened, so the former Department Admin screen cannot flash underneath.
    if (widget.initialReviewId != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Evaluation Review')),
        body: SafeArea(
          child: Center(
            child: _error == null
                ? const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 14),
                      Text('Opening assigned evaluation…'),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: _MessageCard(
                      icon: Icons.sync_problem_rounded,
                      title: 'Could not open evaluation',
                      message: _error!,
                    ),
                  ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(elevatedRole ? 'Department Admin' : 'Evaluations'),
        actions: [
          if (mode.canReview)
            IconButton(
              tooltip: 'Refresh review queue',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
          children: [
            const AppModeSwitcher(),
            const SizedBox(height: 18),
            if (!mode.canReview)
              _MessageCard(
                icon: Icons.shield_outlined,
                title: 'Member access',
                message:
                    'Your department role does not include evaluator or administrator approval access.',
              )
            else if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 72),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              _MessageCard(
                icon: Icons.sync_problem_rounded,
                title: 'Could not load assigned work',
                message: _error!,
              )
            else ...[
              Text(
                elevatedRole ? 'Needs department action' : 'Evaluations',
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 5),
              Text(
                elevatedRole ? 'Review department items that need approval. Day-to-day evaluator work stays here while broader configuration remains in Admin.' : 'Review submissions assigned to you. Class rosters stay with My Classes so this screen remains focused on evaluation work.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.4,
                    ),
              ),
              const SizedBox(height: 14),
              _AssignedWorkSummary(
                signOffCount: _items.length,
                urgentCount: _items.where((item) => item.escalated).length,
                rosterCount: _classes.length,
                studentCount: _classes.fold<int>(
                  0,
                  (total, item) => total + item.rosterCount,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Sign-offs assigned to you',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              Text(
                '${_items.length} waiting · Open a submission to view the complete checklist and record your decision.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.4,
                    ),
              ),
              const SizedBox(height: 12),
              if (_items.isEmpty)
                const _MessageCard(
                  icon: Icons.task_alt_rounded,
                  title: 'Sign-off queue is clear',
                  message:
                      'No Task Book or assignment submissions are waiting for your approval.',
                )
              else
                ..._items.map(
                  (item) => Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    color: item.escalated
                        ? cs.errorContainer.withValues(alpha: .35)
                        : null,
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(14),
                      onTap: () => _open(item),
                      leading: CircleAvatar(
                        child: Text(
                          item.memberName.trim().isEmpty
                              ? '?'
                              : item.memberName.trim()[0].toUpperCase(),
                        ),
                      ),
                      title: Text(
                        item.requirementTitle,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          '${item.memberName} · ${item.taskBookTitle}\n'
                          '${_stageLabel(item.reviewStage)} · '
                          '${item.evaluationSteps.length} checklist steps\n'
                          '${_waitingLabel(item)}',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
                ),
              if (elevatedRole) ...[
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Assigned checklists and rosters',
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                  Text(
                    '${_classes.length}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                'Open a roster, select a student, and record each skill result at your assigned station.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.4,
                    ),
              ),
              const SizedBox(height: 12),
              if (_classes.isEmpty)
                const _MessageCard(
                  icon: Icons.groups_outlined,
                  title: 'No assigned rosters',
                  message:
                      'Class checklists will appear here when you are assigned as a proctor.',
                )
              else
                ..._classes.map(
                  (item) => Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(14),
                      onTap: () => _openClass(item),
                      leading: const CircleAvatar(
                        child: Icon(Icons.fact_check_outlined),
                      ),
                      title: Text(
                        item.title,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          '${item.checklistTitle}\n'
                          '${item.completeCount} of ${item.rosterCount} students complete'
                          '${item.location.trim().isEmpty ? '' : ' · ${item.location}'}',
                        ),
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
                ),

              ],            ],
          ],
        ),
      ),
    );
  }
}

class _AssignedWorkSummary extends StatelessWidget {
  const _AssignedWorkSummary({
    required this.signOffCount,
    required this.urgentCount,
    required this.rosterCount,
    required this.studentCount,
  });

  final int signOffCount;
  final int urgentCount;
  final int rosterCount;
  final int studentCount;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _SummaryTile(
                icon: Icons.approval_outlined,
                value: signOffCount,
                label: 'Sign-offs',
                urgent: signOffCount > 0,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryTile(
                icon: Icons.notification_important_outlined,
                value: urgentCount,
                label: 'Escalated',
                urgent: urgentCount > 0,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _SummaryTile(
                icon: Icons.assignment_turned_in_outlined,
                value: rosterCount,
                label: 'Rosters',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryTile(
                icon: Icons.groups_outlined,
                value: studentCount,
                label: 'Students',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.icon,
    required this.value,
    required this.label,
    this.urgent = false,
  });

  final IconData icon;
  final int value;
  final String label;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 96),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: urgent
            ? cs.tertiaryContainer.withValues(alpha: .7)
            : cs.surfaceContainerHighest.withValues(alpha: .4),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 21),
          const SizedBox(height: 7),
          Text(
            '$value',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _ReviewSheet extends StatefulWidget {
  final DepartmentReviewItem item;
  final ResponderRoadmapApi api;
  final int remainingCount;

  const _ReviewSheet({
    required this.item,
    required this.api,
    required this.remainingCount,
  });

  @override
  State<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<_ReviewSheet> {
  final TextEditingController _notes = TextEditingController();
  final Map<String, String> _grades = {};
  final Set<String> _completedSteps = <String>{};
  final Set<String> _criticalFailures = <String>{};
  bool _attested = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _submit(String result) async {
    if (_saving) return;
    if (result == 'APPROVED' &&
        _completedSteps.length != widget.item.evaluationSteps.length) {
      setState(() => _error = 'Confirm every required evaluation step before approving.');
      return;
    }
    if (result == 'APPROVED' && _criticalFailures.isNotEmpty) {
      setState(() => _error = 'An item with a critical failure cannot be approved.');
      return;
    }
    if (result == 'APPROVED' && !_attested) {
      setState(() => _error = 'Confirm the evaluator attestation before approving.');
      return;
    }
    if (result == 'RETURNED' && _notes.text.trim().isEmpty) {
      setState(() => _error = 'Add a note explaining what the member must correct.');
      return;
    }

    final grading = widget.item.reviewStage == 'SUPERVISOR'
        ? null
        : widget.item.assignmentGrading;
    final values = <String, String>{};
    for (final field in grading?.fields ?? const <AssignmentGradeField>[]) {
      final value = (_grades[field.id] ?? '').trim();
      final error = field.validate(value, approving: result == 'APPROVED');
      if (error != null) {
        setState(() => _error = error);
        return;
      }
      if (value.isNotEmpty) values[field.id] = value;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.reviewSignOff(
        completionId: widget.item.id,
        result: result,
        notes: _notes.text,
        attested: result == 'APPROVED' && _attested,
        stepResults: widget.item.evaluationSteps
            .map(
              (step) => <String, String>{
                'id': step.id,
                'rating': _completedSteps.contains(step.id) ? 'PASS' : 'NOT_OBSERVED',
              },
            )
            .toList(growable: false),
        criticalFailuresTriggered: _criticalFailures.toList(growable: false),
        gradingValues: grading == null ? null : values,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ResponderRoadmapApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _gradeInput(AssignmentGradeField field) {
    final choices = field.choices;
    final minimum = field.minimum;
    final decoration = InputDecoration(
      labelText: '${field.label}${field.required ? ' (required for approval)' : ' (optional)'}',
      helperText: minimum == null ? null : 'Pass at $minimum%',
      suffixText: field.type == 'PERCENT' ? '%' : null,
    );
    if (choices != null) {
      return DropdownButtonFormField<String>(
        key: ValueKey('assignment-grade-${field.id}'),
        initialValue: _grades[field.id],
        isExpanded: true,
        decoration: decoration,
        items: [
          for (final choice in choices)
            DropdownMenuItem(value: choice, child: Text(choice)),
        ],
        onChanged: _saving
            ? null
            : (value) => setState(() => _grades[field.id] = value ?? ''),
      );
    }
    return TextFormField(
      key: ValueKey('assignment-grade-${field.id}'),
      initialValue: _grades[field.id],
      enabled: !_saving,
      maxLength: field.isNumeric ? null : 500,
      keyboardType: field.isNumeric
          ? TextInputType.numberWithOptions(
              decimal: field.type != 'SCORE_1_10',
              signed: field.type == 'NUMBER',
            )
          : TextInputType.text,
      decoration: decoration,
      onChanged: (value) => _grades[field.id] = value,
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
            Text(item.requirementTitle,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            Text('${item.memberName} · ${item.taskBookTitle}',
                style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              '${widget.remainingCount} waiting · Complete this sign-off to continue to the next.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: item.escalated
                    ? cs.errorContainer.withValues(alpha: .6)
                    : cs.surfaceContainerHighest.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                _waitingLabel(item),
                style: TextStyle(
                  color: item.escalated ? cs.error : cs.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (item.requirementDescription.trim().isNotEmpty)
              Text(item.requirementDescription, style: const TextStyle(height: 1.4)),
            if (item.instructions.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Instructions', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(item.instructions, style: const TextStyle(height: 1.4)),
            ],
            if (item.memberNotes.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('Member notes', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(item.memberNotes),
            ],
            if (item.evaluationSteps.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Observed steps', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              ...item.evaluationSteps.map(
                (step) => CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _completedSteps.contains(step.id),
                  title: Text(step.text),
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                            value == true
                                ? _completedSteps.add(step.id)
                                : _completedSteps.remove(step.id);
                          }),
                ),
              ),
            ],
            if (item.criticalFailures.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('Critical failures', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: cs.error, fontWeight: FontWeight.w900)),
              ...item.criticalFailures.map(
                (failure) => CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _criticalFailures.contains(failure.id),
                  title: Text(failure.text),
                  activeColor: cs.error,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                            value == true
                                ? _criticalFailures.add(failure.id)
                                : _criticalFailures.remove(failure.id);
                          }),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (item.assignmentGrading case final grading?) ...[
              if (item.recordedGrades.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Recorded grades'),
                  children: [
                    for (final attempt in item.recordedGrades)
                      ListTile(
                        title: Text(attempt.reviewer),
                        subtitle: Text([
                          for (final field in grading.fields)
                            if (attempt.values[field.id] case final value?)
                              '${field.label}: ${field.display(value)}',
                        ].join(' · ')),
                      ),
                  ],
                ),
              if (item.reviewStage != 'SUPERVISOR') ...[
                Text('${grading.name} grades',
                    style: Theme.of(context).textTheme.titleMedium),
                for (final field in grading.fields)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: _gradeInput(field),
                  ),
                const SizedBox(height: 12),
              ],
            ],
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'Evaluator notes'),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _attested,
              title: const Text('I verify this completion and electronic sign-off.'),
              onChanged: _saving ? null : (value) => setState(() => _attested = value == true),
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!, style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
            ],
                ],
              ),
            ),
          ),
          // The decision bar stays visible while the skill checklist scrolls.
          // Approval still runs every existing validation in _submit.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => _submit('RETURNED'),
                      child: const Text('Return'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : () => _submit('APPROVED'),
                      child: Text(_saving
                          ? 'Saving…'
                          : widget.remainingCount > 1
                              ? 'Approve & next'
                              : 'Approve'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _MessageCard({required this.icon, required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Column(
        children: [
          Icon(icon, size: 40, color: cs.primary),
          const SizedBox(height: 10),
          Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

String _waitingLabel(DepartmentReviewItem item) {
  if (item.escalated) {
    return 'Escalated · ${item.waitingHours}h waiting · ${item.escalationHours}h department target';
  }
  if (item.waitingHours <= 0) return 'Submitted less than an hour ago';
  return '${item.waitingHours}h waiting · ${item.escalationHours}h department target';
}

String _stageLabel(String stage) {
  if (stage == 'SUPERVISOR') return 'Supervisor approval';
  if (stage == 'EVALUATOR') return 'Evaluator review';
  return 'Department approval';
}
