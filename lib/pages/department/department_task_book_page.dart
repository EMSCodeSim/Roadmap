import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/state/department_inbox_controller.dart';

class DepartmentTaskBookPage extends StatefulWidget {
  final DepartmentTaskBookAssignment assignment;
  final ResponderRoadmapApi? api;

  const DepartmentTaskBookPage({
    super.key,
    required this.assignment,
    this.api,
  });

  @override
  State<DepartmentTaskBookPage> createState() => _DepartmentTaskBookPageState();
}

class _DepartmentTaskBookPageState extends State<DepartmentTaskBookPage> {
  late final ResponderRoadmapApi _api = widget.api ?? ResponderRoadmapApi();
  late DepartmentTaskBookAssignment _assignment = widget.assignment;
  bool _refreshing = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final assignment = await _api.getAssignment(_assignment.id);
      if (!mounted) return;
      setState(() => _assignment = assignment);
    } on ResponderRoadmapApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openRequirement(DepartmentRequirement requirement) async {
    final updated = await showModalBottomSheet<DepartmentTaskBookAssignment>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: false,
      builder: (context) => FractionallySizedBox(
        heightFactor: .94,
        child: _RequirementSheet(
          assignment: _assignment,
          requirement: requirement,
          api: _api,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _assignment = updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final available = _assignment.sections
        .expand((section) => section.requirements)
        .where((requirement) => requirement.canSubmit);
    // Corrections first; don't send a member into an unrelated new task.
    final nextRequirement = available.where((r) => r.completionStatus == 'RETURNED').firstOrNull
        ?? available.firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(_assignment.taskBookTitle),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refreshing ? null : _refresh,
            icon: _refreshing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: .55),
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.primary.withValues(alpha: .14)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _assignment.isSingleTask
                              ? 'Single training assignment'
                              : 'Version ${_assignment.version}',
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ),
                      _StatusChip(status: _assignment.status),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${_assignment.progress}%',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${_assignment.complete} of ${_assignment.totalRequired} required items approved',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: (_assignment.progress / 100)
                        .clamp(0.0, 1.0)
                        .toDouble(),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  if (_assignment.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      _assignment.description,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45),
                    ),
                  ],
                  if (_assignment.notes.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surface.withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                      child: Text(
                        _assignment.notes,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.4),
                      ),
                    ),
                  ],
                  if (_assignment.evaluatorName != null ||
                      _assignment.supervisorName != null ||
                      _assignment.dueDate != null) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 14,
                      runSpacing: 8,
                      children: [
                        if (_assignment.evaluatorName != null)
                          _Meta(icon: Icons.fact_check_outlined, text: 'Evaluator: ${_assignment.evaluatorName}'),
                        if (_assignment.supervisorName != null)
                          _Meta(icon: Icons.supervisor_account_outlined, text: 'Supervisor: ${_assignment.supervisorName}'),
                        if (_assignment.dueDate != null)
                          _Meta(icon: Icons.event_outlined, text: 'Due ${_shortDate(_assignment.dueDate!)}'),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (nextRequirement != null) ...[
              Card(
                color: cs.secondaryContainer.withValues(alpha: .35),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Next step',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        nextRequirement.title,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                      if (nextRequirement.correctionNotes.trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Review the evaluator’s correction notes and submit updated evidence.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => _openRequirement(nextRequirement),
                        icon: const Icon(Icons.arrow_forward_rounded),
                        label: Text(nextRequirement.completionStatus == 'RETURNED'
                            ? 'Correct and resubmit'
                            : 'Work on requirement'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_assignment.pendingApproval > 0)
              _Notice(
                icon: Icons.hourglass_top_rounded,
                text: '${_assignment.pendingApproval} item${_assignment.pendingApproval == 1 ? '' : 's'} waiting for department review.',
              ),
            if (_assignment.pendingApproval > 0) const SizedBox(height: 12),
            ..._assignment.sections.map((section) {
              final approved = section.requirements.where((r) => r.isFullyApproved).length;
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  initiallyExpanded: section.requirements.any((r) => r.canSubmit),
                  title: Text(
                    section.title,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  subtitle: Text('$approved of ${section.requirements.length} complete'),
                  children: [
                    if (section.description.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            section.description,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  height: 1.4,
                                ),
                          ),
                        ),
                      ),
                    ...section.requirements.map((requirement) {
                      final status = _requirementStatus(requirement);
                      return ListTile(
                        onTap: () => _openRequirement(requirement),
                        leading: Icon(
                          requirement.isFullyApproved
                              ? Icons.check_circle_rounded
                              : requirement.isAwaitingReview
                                  ? Icons.hourglass_top_rounded
                                  : requirement.blockedByPrerequisites
                                      ? Icons.lock_outline_rounded
                                      : Icons.radio_button_unchecked_rounded,
                          color: requirement.isFullyApproved
                              ? cs.primary
                              : requirement.isAwaitingReview
                                  ? cs.tertiary
                                  : requirement.blockedByPrerequisites
                                      ? cs.onSurfaceVariant
                                      : cs.onSurfaceVariant,
                        ),
                        title: Text(
                          requirement.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(status),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      );
                    }),
                  ],
                ),
              );
            }),
            if (_assignment.sections.isEmpty)
              _Notice(
                icon: Icons.info_outline_rounded,
                text: _assignment.isSingleTask
                    ? 'This Assignment does not contain any requirements yet.'
                    : 'This assigned Task Book does not contain any requirements yet.',
              ),
          ],
        ),
      ),
    );
  }
}

class _RequirementSheet extends StatefulWidget {
  final DepartmentTaskBookAssignment assignment;
  final DepartmentRequirement requirement;
  final ResponderRoadmapApi api;

  const _RequirementSheet({
    required this.assignment,
    required this.requirement,
    required this.api,
  });

  @override
  State<_RequirementSheet> createState() => _RequirementSheetState();
}

class _RequirementSheetState extends State<_RequirementSheet> {
  late final TextEditingController _notes = TextEditingController(
    text: widget.requirement.memberNotes,
  );
  final TextEditingController _evidence = TextEditingController();
  bool _submitting = false;
  List<DepartmentEvaluator> _evaluators = const [];
  String? _evaluatorId;
  String? _evaluatorError;
  bool _loadingEvaluators = false;
  final Set<String> _checkedStepIds = <String>{};
  bool _memberAttested = false;
  List<Map<String, dynamic>> _matchingEvidence = const [];
  String? _selectedClassSkillResultId;
  bool _loadingEvidence = true;
  String? _evidenceLoadError;


  @override
  void initState() {
    super.initState();
    if (widget.requirement.evaluatorSignOffRequired) _loadEvaluators();
    _loadTrainingEvidence();
  }

  Future<void> _loadTrainingEvidence() async {
    try {
      final items = await widget.api.getTrainingEvidence(widget.assignment.id);
      if (!mounted) return;
      setState(() {
        _matchingEvidence = items.where((item) => item['requirementId'] == widget.requirement.id).toList(growable: false);
        _loadingEvidence = false;
        _evidenceLoadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingEvidence = false;
        _evidenceLoadError = 'Training Sheet evidence could not be loaded. You can still enter evidence manually.';
      });
    }
  }

  Future<void> _loadEvaluators() async {
    setState(() => _loadingEvaluators = true);
    try {
      final rows = await widget.api.listEvaluators();
      if (!mounted) return;
      setState(() {
        _evaluators = rows;
        _evaluatorId = rows.length == 1 ? rows.single.id : null;
        _evaluatorError = rows.isEmpty ? 'No approved evaluators are currently available.' : null;
      });
    } on ResponderRoadmapApiException catch (error) {
      if (mounted) setState(() => _evaluatorError = error.message);
    } finally {
      if (mounted) setState(() => _loadingEvaluators = false);
    }
  }

  bool get _allStepsChecked => widget.requirement.evaluationSteps.every(
        (step) => _checkedStepIds.contains(step.id),
      );

  bool get _readyToSubmit =>
      widget.requirement.canSubmit && _memberAttested && _allStepsChecked &&
      (!widget.requirement.evaluatorSignOffRequired || _evaluatorId != null);

  String get _nextAction {
    if (!_allStepsChecked) return 'Confirm all completed steps.';
    if (widget.requirement.evaluatorSignOffRequired && _evaluatorId == null) {
      return _loadingEvaluators ? 'Loading approved evaluators…' : 'Choose an approved evaluator.';
    }
    if (!_memberAttested) return 'Confirm your completion.';
    return 'Ready to submit.';
  }

  @override
  void dispose() {
    _notes.dispose();
    _evidence.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || !widget.requirement.canSubmit || !_readyToSubmit) return;
    setState(() => _submitting = true);
    try {
      final result = await widget.api.submitRequirement(
        assignmentId: widget.assignment.id,
        requirementId: widget.requirement.id,
        memberNotes: widget.requirement.memberNotesAllowed ? _notes.text : '',
        evidenceDescription: _evidence.text,
        evidenceType: widget.requirement.evidenceType,
        evaluatorId: _evaluatorId,
        checkedStepIds: _checkedStepIds.toList(growable: false),
        memberAttested: _memberAttested,
        classSkillResultId: _selectedClassSkillResultId,
      );
      if (!mounted) return;
      await context.read<DepartmentInboxController>().refresh(silent: true);
      if (!mounted) return;
      final recordedAt = result.receipt.recordedAt?.toLocal();
      // The server has replied. Stop the loading animation while showing
      // the receipt; the modal prevents further submission until dismissed.
      setState(() => _submitting = false);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.cloud_done_rounded),
          title: const Text('Submission received'),
          content: Text(
            'ResponderRoadmap recorded this as ${result.receipt.status.toLowerCase()}${recordedAt == null ? '' : ' on ${recordedAt.toString().split('.').first}'}.\n\nReceipt: ${result.receipt.receiptId}',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
        ),
      );
      if (mounted) Navigator.of(context).pop(result.assignment);
    } on ResponderRoadmapApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == null || e.statusCode == 408 || (e.statusCode != null && e.statusCode! >= 500)) {
        context.read<DepartmentInboxController>().submissionQueued();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.statusCode == null || (e.statusCode != null && e.statusCode! >= 500)
            ? 'Saved on this phone. Responder Roadmap will retry automatically when the connection returns.'
            : e.message)),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openReference(String raw) async {
    final uri = Uri.tryParse(raw);
    if (uri == null || !['http', 'https'].contains(uri.scheme.toLowerCase())) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  bool get _hasUnsubmittedWork =>
      _notes.text != widget.requirement.memberNotes ||
      _evidence.text.trim().isNotEmpty ||
      _memberAttested ||
      _checkedStepIds.isNotEmpty ||
      _selectedClassSkillResultId != null;

  Future<void> _closeRequirement() async {
    if (_submitting) return;
    if (_hasUnsubmittedWork) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Leave this task?'),
          content: const Text('Your unsubmitted notes and selections will not be saved.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep Working')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Leave Task')),
          ],
        ),
      ) ?? false;
      if (!discard || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final requirement = widget.requirement;
    final cs = Theme.of(context).colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final nextRep = (requirement.repetitionCount + 1)
        .clamp(1, requirement.repetitionsRequired)
        .toInt();

    final actionLabel = requirement.completionStatus == 'RETURNED'
        ? 'Resubmit Corrections'
        : requirement.evaluatorSignOffRequired || requirement.supervisorApprovalRequired
            ? 'Submit for Department Review'
            : 'Record Completion';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _closeRequirement();
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, viewInsets.bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  onPressed: _submitting ? null : _closeRequirement,
                  tooltip: 'Back to Task Book',
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      requirement.title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
              ],
            ),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
            _StatusChip(status: _requirementStatus(requirement)),
            if (requirement.repetitionsRequired > 1) ...[
              const SizedBox(height: 10),
              Text(
                '${requirement.repetitionCount} of ${requirement.repetitionsRequired} repetitions approved',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
            if (requirement.description.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(requirement.description, style: const TextStyle(height: 1.45)),
            ],
            if (requirement.instructions.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Instructions', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 6),
              Text(requirement.instructions, style: const TextStyle(height: 1.45)),
            ],
            if ((requirement.referenceDocument ?? '').trim().isNotEmpty ||
                (requirement.referenceUrl ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Reference', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              if ((requirement.referenceDocument ?? '').trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(requirement.referenceDocument!),
                ),
              if ((requirement.referenceUrl ?? '').trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: TextButton.icon(
                    onPressed: () => _openReference(requirement.referenceUrl!),
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('Open learning resource'),
                  ),
                ),
            ],
            if (requirement.isFullyApproved)
              _Notice(
                icon: Icons.verified_rounded,
                text: requirement.repetitionsRequired > 1
                    ? 'All required repetitions are approved.'
                    : 'This requirement is approved.',
              )
            else if (requirement.isAwaitingReview)
              _Notice(
                icon: requirement.reviewStage == 'SUPERVISOR'
                    ? Icons.supervisor_account_outlined
                    : Icons.hourglass_top_rounded,
                text: '${requirement.reviewLabel}. You can record the next attempt after this review is complete.',
              )
            else if (requirement.blockedByPrerequisites) ...[
              _Notice(
                icon: Icons.lock_outline_rounded,
                text: 'Complete the prerequisite${requirement.prerequisiteTitles.length == 1 ? '' : 's'} first: ${requirement.prerequisiteTitles.join(', ')}.',
              ),
            ] else if (requirement.canSubmit) ...[
              if (requirement.completionStatus == 'RETURNED') ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: cs.error.withValues(alpha: .3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Corrections required',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: cs.onErrorContainer,
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        requirement.correctionNotes.trim().isEmpty
                            ? 'Contact your evaluator for the required corrections.'
                            : requirement.correctionNotes,
                        style: TextStyle(color: cs.onErrorContainer, height: 1.4),
                      ),
                      if ((requirement.returnedByName ?? '').trim().isNotEmpty || requirement.returnedAt != null) ...[
                        const SizedBox(height: 7),
                        Text(
                          [
                            if ((requirement.returnedByName ?? '').trim().isNotEmpty)
                              'Returned by ${requirement.returnedByName}',
                            if (requirement.returnedAt != null)
                              _shortDate(requirement.returnedAt!),
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: cs.onErrorContainer,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (requirement.evaluationSteps.isNotEmpty) ...[
                Text(
                  'Confirm completed steps (${_checkedStepIds.length}/${requirement.evaluationSteps.length})',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 6),
                ...requirement.evaluationSteps.map(
                  (step) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _checkedStepIds.contains(step.id),
                    title: Text(step.text),
                    onChanged: _submitting
                        ? null
                        : (checked) => setState(() {
                              if (checked == true) {
                                _checkedStepIds.add(step.id);
                              } else {
                                _checkedStepIds.remove(step.id);
                              }
                            }),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text('Add supporting evidence', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              if (requirement.memberNotesAllowed) ...[
                TextField(
                  controller: _notes,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Member notes',
                    hintText: 'What did you complete or demonstrate?',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _evidence,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: 'Evidence / context',
                  hintText: requirement.evidenceType == 'NONE'
                      ? 'Optional context for the reviewer'
                      : 'Describe the evidence for the department reviewer',
                ),
              ),
              const SizedBox(height: 12),
              Text('Verified Training Sheet evidence', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              const Text('Use a matching instructor-approved Training Sheet result as supporting evidence. Task Book sign-off remains separate.'),
              if (_loadingEvidence) const LinearProgressIndicator(),
              if (_evidenceLoadError != null) Text(_evidenceLoadError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              if (!_loadingEvidence && _matchingEvidence.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No matching finalized Training Sheet results found.')),
              if (_matchingEvidence.isNotEmpty) ...[
                RadioListTile<String?>(
                  value: null,
                  groupValue: _selectedClassSkillResultId,
                  title: const Text('Do not attach a Training Sheet result'),
                  onChanged: _submitting ? null : (_) => setState(() => _selectedClassSkillResultId = null),
                ),
                ..._matchingEvidence.map((item) => RadioListTile<String?>(
                  value: item['id']?.toString(),
                  groupValue: _selectedClassSkillResultId,
                  title: Text(item['classTitle']?.toString() ?? 'Training Sheet'),
                  subtitle: Text(item['matchType'] == 'APPROVED_EQUIVALENCY'
                      ? 'Department-approved equivalent skill · PASS'
                      : 'Exact skill match · PASS'),
                  onChanged: _submitting ? null : (value) => setState(() => _selectedClassSkillResultId = value),
                )),
              ],
              if (requirement.evaluatorSignOffRequired) ...[
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  key: ValueKey(_evaluators.map((e) => e.id).join(',')),
                  isExpanded: true,
                  initialValue: _evaluatorId,
                  decoration: InputDecoration(
                    labelText: 'Choose approved evaluator',
                    helperText: 'This person will receive your evaluation request.',
                    errorText: _evaluatorError,
                  ),
                  items: _evaluators
                      .map((evaluator) => DropdownMenuItem(
                            value: evaluator.id,
                            child: Text('${evaluator.name} · ${_humanize(evaluator.role)}'),
                          ))
                      .toList(growable: false),
                  onChanged: _submitting || _loadingEvaluators
                      ? null
                      : (value) => setState(() => _evaluatorId = value),
                ),
                if (_loadingEvaluators) const LinearProgressIndicator(),
                if (_evaluatorError != null && !_loadingEvaluators)
                  TextButton.icon(onPressed: _submitting ? null : _loadEvaluators,
                    icon: const Icon(Icons.refresh), label: const Text('Retry evaluator list')),
              ],
              const SizedBox(height: 14),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _memberAttested,
                title: const Text('I completed this requirement'),
                subtitle: const Text('Confirm the work is ready for an evaluator to review.'),
                onChanged: _submitting
                    ? null
                    : (checked) => setState(() => _memberAttested = checked == true),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: .45),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Text(
                  requirement.evaluatorSignOffRequired || requirement.supervisorApprovalRequired
                      ? _submissionExplanation(requirement, nextRep)
                      : 'This department configured the item without a separate evaluator or supervisor sign-off. Submitting will record the repetition immediately.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.4,
                      ),
                ),
              ),
            ],
                  ],
                ),
              ),
            ),
            if (requirement.canSubmit)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(_nextAction,
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center),
                      const SizedBox(height: 6),
                      FilledButton.icon(
                        key: const Key('department-submit-requirement'),
                        onPressed: _submitting || !_readyToSubmit ? null : _submit,
                        icon: _submitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded),
                        label: Text(_submitting ? 'Submitting…' : actionLabel),
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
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
}

String _submissionExplanation(DepartmentRequirement requirement, int nextRep) {
  final repetition = requirement.repetitionsRequired > 1
      ? 'repetition $nextRep of ${requirement.repetitionsRequired}'
      : 'this requirement';
  if (requirement.evaluatorSignOffRequired && requirement.supervisorApprovalRequired) {
    return 'Submitting $repetition sends it to the evaluator first. After evaluator approval, it moves to supervisor approval. It is not counted complete until the required approval path finishes.';
  }
  if (requirement.supervisorApprovalRequired) {
    return 'Submitting $repetition sends it directly to supervisor approval.';
  }
  return 'Submitting $repetition sends it to the evaluator for approval.';
}

class _Meta extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Meta({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: cs.onSurfaceVariant),
        const SizedBox(width: 5),
        Flexible(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String status;

  const _StatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: .75),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.outline.withValues(alpha: .16)),
      ),
      child: Text(
        _humanize(status),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w900),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Notice({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.secondaryContainer.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: cs.onSecondaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

String _requirementStatus(DepartmentRequirement requirement) {
  if (requirement.isFullyApproved) return 'Approved';
  if (requirement.isAwaitingReview) return requirement.reviewLabel;
  if (requirement.completionStatus == 'RETURNED') {
    return 'Returned — ready to revise and resubmit';
  }
  if (requirement.blockedByPrerequisites) return 'Locked — prerequisite required';
  if (requirement.repetitionCount > 0 && requirement.repetitionsRequired > 1) {
    return '${requirement.repetitionCount} of ${requirement.repetitionsRequired} repetitions approved';
  }
  return 'Ready to work';
}

String _humanize(String value) {
  if (value.isEmpty) return value;
  return value
      .toLowerCase()
      .split('_')
      .map((word) => word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}')
      .join(' ');
}

String _shortDate(DateTime date) => '${date.month}/${date.day}/${date.year}';
