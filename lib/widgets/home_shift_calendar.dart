import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:firepath/models/shift_calendar.dart';
import 'package:firepath/pages/certifications/certification_detail_page.dart';
import 'package:firepath/pages/department/department_task_book_page.dart';
import 'package:firepath/services/local_store.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/app_state.dart';

/// Private personal rotation and read-only, member-scoped deadlines.
class HomeShiftCalendar extends StatefulWidget {
  const HomeShiftCalendar({super.key, this.expanded = false, this.refreshRevision = 0});
  final bool expanded;
  final int refreshRevision;

  @override
  State<HomeShiftCalendar> createState() => _HomeShiftCalendarState();
}

class _HomeShiftCalendarState extends State<HomeShiftCalendar> with WidgetsBindingObserver {
  static const _storageKey = 'fireops.shiftCalendar.v1';
  final _store = LocalStore();
  final _api = ResponderRoadmapApi();
  PersonalShiftRotation? _rotation;
  List<DepartmentTaskBookAssignment> _assignments = const [];
  bool _loading = false;
  bool _failed = false;
  bool _ready = false;
  String? _scope;
  int _revision = 0;
  late DateTime _selected = shiftDay(DateTime.now());
  late DateTime _month = DateTime.utc(_selected.year, _selected.month);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadRotation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = context.watch<AppModeController>().departmentLink;
    final scope = link == null ? null : '${link.departmentId}/${link.userId}';
    if (scope != _scope) {
      _scope = scope;
      _assignments = const [];
      _failed = false;
      _revision++;
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadAssignments();
      });
    }
  }

  @override
  void didUpdateWidget(covariant HomeShiftCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshRevision != oldWidget.refreshRevision) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) { _loadRotation(); _loadAssignments(); }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadRotation();
      _loadAssignments();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadRotation() async {
    final rotation = PersonalShiftRotation.fromJson(await _store.loadJsonMap(_storageKey));
    if (mounted) setState(() { _rotation = rotation; _ready = true; });
  }

  Future<void> _loadAssignments() async {
    final link = context.read<AppModeController>().departmentLink;
    final scope = _scope;
    final revision = ++_revision;
    if (link == null || scope == null) return;
    setState(() { _loading = true; _failed = false; });
    try {
      final items = await _api.listCalendarAssignments(
        userId: link.userId, departmentId: link.departmentId,
      );
      if (!mounted || revision != _revision || scope != _scope) return;
      setState(() => _assignments = items);
    } catch (_) {
      if (!mounted || revision != _revision || scope != _scope) return;
      // Never imply an empty calendar is a verified absence of deadlines.
      setState(() { _assignments = const []; _failed = true; });
    } finally {
      if (mounted && revision == _revision && scope == _scope) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openCalendar() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const HomeShiftCalendar(expanded: true),
    ));
    if (!mounted) return;
    await _loadRotation();
    if (mounted) await _loadAssignments();
  }

  Future<void> _editRotation() async {
    final result = await showDialog<PersonalShiftRotation>(
      context: context,
      builder: (_) => _RotationDialog(initial: _rotation),
    );
    if (result == null || !mounted) return;
    final saved = await _store.saveJsonChecked(_storageKey, result.toJson());
    if (!mounted) return;
    if (saved) setState(() => _rotation = result);
    else ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not save your shift rotation.')),
    );
  }

  Future<void> _clearRotation() async {
    final saved = await _store.removeKey(_storageKey);
    if (!mounted) return;
    if (saved) setState(() => _rotation = null);
    else ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not remove your shift rotation.')),
    );
  }

  Future<void> _openDeadline(CalendarDeadline item) async {
    if (item.kind == CalendarDeadlineKind.credential) {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CertificationDetailPage(certId: item.id, extra: null),
      ));
    } else if (item.assignment != null && _scope != null) {
      // Opening the existing assignment page does not change the assignment.
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => DepartmentTaskBookPage(assignment: item.assignment!),
      ));
    }
    if (mounted) await _loadAssignments();
  }

  Color _color(BuildContext context, CalendarDeadlineKind kind) {
    final cs = Theme.of(context).colorScheme;
    return kind == CalendarDeadlineKind.credential ? cs.error : cs.tertiary;
  }

  String _shortDate(BuildContext context, DateTime date) =>
      MaterialLocalizations.of(context).formatShortMonthDay(date);

  Widget _deadlineTile(CalendarDeadline item, DateTime today) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(item.kind == CalendarDeadlineKind.credential
        ? Icons.verified_outlined : Icons.assignment_outlined,
        color: _color(context, item.kind)),
    title: Text(item.title),
    subtitle: Text('${item.kind == CalendarDeadlineKind.credential ? "Certification expires" : "Assignment due"} · ${_shortDate(context, item.day)}${item.day.isBefore(today) ? " · Overdue" : ""}'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _openDeadline(item),
  );

  Widget _dayCell(DateTime day, List<CalendarDeadline> deadlines, {required bool opensCalendar}) {
    final cs = Theme.of(context).colorScheme;
    final onDuty = _rotation?.onDuty(day) ?? false;
    final credential = deadlines.any((x) => x.day == day && x.kind == CalendarDeadlineKind.credential);
    final assignment = deadlines.any((x) => x.day == day && x.kind == CalendarDeadlineKind.assignment);
    final today = day == shiftDay(DateTime.now());
    final selected = day == _selected && !opensCalendar;
    final states = [if (onDuty) 'On duty', if (credential) 'Certification expires', if (assignment) 'Assignment due'];
    return Semantics(
      label: '${MaterialLocalizations.of(context).formatFullDate(day)}${states.isEmpty ? "" : ": ${states.join(", ")}"}',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: opensCalendar ? _openCalendar : () => setState(() => _selected = day),
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: onDuty ? cs.primaryContainer : null,
            border: selected || today ? Border.all(color: cs.primary, width: selected ? 2 : 1) : null,
            borderRadius: BorderRadius.circular(8),
          ),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('${day.day}', style: TextStyle(color: onDuty ? cs.onPrimaryContainer : cs.onSurface, fontWeight: today ? FontWeight.bold : FontWeight.normal)),
              const SizedBox(height: 3),
              SizedBox(height: 6, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                if (credential) Icon(Icons.circle, size: 6, color: cs.error),
                if (credential && assignment) const SizedBox(width: 3),
                if (assignment) Icon(Icons.circle, size: 6, color: cs.tertiary),
              ])),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compactWeekDay(DateTime day, List<CalendarDeadline> deadlines) {
    final cs = Theme.of(context).colorScheme;
    final onDuty = _rotation?.onDuty(day) ?? false;
    final credential = deadlines.any((x) => x.day == day && x.kind == CalendarDeadlineKind.credential);
    final assignment = deadlines.any((x) => x.day == day && x.kind == CalendarDeadlineKind.assignment);
    final today = day == shiftDay(DateTime.now());
    final states = [if (onDuty) 'On duty', if (credential) 'Certification expires', if (assignment) 'Assignment due'];
    return Semantics(
      label: '${MaterialLocalizations.of(context).formatFullDate(day)}${states.isEmpty ? "" : ": ${states.join(", ")}"}',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.all(1.5),
        constraints: const BoxConstraints(minHeight: 36),
        decoration: BoxDecoration(
          color: onDuty ? cs.primaryContainer : null,
          border: today ? Border.all(color: cs.primary, width: 1.5) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('${day.day}', style: TextStyle(color: onDuty ? cs.onPrimaryContainer : cs.onSurface,
            fontWeight: today ? FontWeight.bold : FontWeight.normal)),
          SizedBox(height: 6, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (credential) Icon(Icons.circle, size: 5, color: cs.error),
            if (credential && assignment) const SizedBox(width: 2),
            if (assignment) Icon(Icons.circle, size: 5, color: cs.tertiary),
          ])),
        ]),
      ),
    );
  }

  Widget _legend(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Wrap(spacing: 12, runSpacing: 5, children: [
      _Legend(color: cs.primary, label: 'On duty'),
      _Legend(color: cs.error, label: 'Certification'),
      _Legend(color: cs.tertiary, label: 'Assignment'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final link = context.watch<AppModeController>().departmentLink;
    final currentScope = link == null ? null : '${link.departmentId}/${link.userId}';
    final deadlines = calendarDeadlines(app.certifications,
        currentScope != null && currentScope == _scope ? _assignments : const []);
    final today = shiftDay(DateTime.now());
    final overdue = deadlines.where((x) => x.day.isBefore(today)).toList();
    final upcoming = deadlines.where((x) => !x.day.isBefore(today)).toList();
    final start = today.subtract(Duration(days: today.weekday % 7));
    final nextDuty = _rotation?.nextDuty(today);
    final assignmentStatus = link == null ? null : _loading
        ? 'Refreshing department due dates…'
        : _failed ? 'Department dates unavailable. Refresh to retry.' : null;
    if (!widget.expanded) {
      final theme = Theme.of(context);
      final cs = theme.colorScheme;
      final status = !_ready ? 'Loading schedule…' : nextDuty == null
          ? 'Set your work rotation' : nextDuty == today
          ? 'On duty today' : 'Next shift: ${_shortDate(context, nextDuty)}';
      final statusText = _ready && _rotation == null
          ? TextButton(onPressed: _editRotation,
              style: TextButton.styleFrom(alignment: Alignment.centerLeft,
                minimumSize: const Size(44, 44), padding: EdgeInsets.zero),
              child: const Text('Set shift rotation'))
          : Text(status, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800));
      final nextDeadline = upcoming.isEmpty ? null : upcoming.first;
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
      Widget? makeDeadlineButton() {
        if (nextDeadline == null) return null;
        final color = _color(context, nextDeadline.kind);
        return TextButton(
          onPressed: () => _openDeadline(nextDeadline),
          style: TextButton.styleFrom(foregroundColor: color,
            minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 4)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.circle, color: color, size: 8),
            const SizedBox(width: 5),
            Flexible(child: Text('${nextDeadline.title} due ${_shortDate(context, nextDeadline.day)}',
              style: theme.textTheme.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w700))),
          ]),
        );
      }
      final deadlineButton = makeDeadlineButton();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, constraints) {
          final heading = Text('Shift calendar', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800));
          final action = TextButton(onPressed: _openCalendar,
            style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: const Text('View calendar'));
          if (largeText) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, action]);
          return Row(children: [Expanded(child: heading), action]);
        }),
        Card(margin: EdgeInsets.zero, child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            LayoutBuilder(builder: (context, constraints) {
              if (deadlineButton == null) return statusText;
              if (largeText || constraints.maxWidth < 260) return Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [statusText, deadlineButton]);
              return Row(children: [
                Expanded(child: statusText),
                Flexible(child: deadlineButton),
              ]);
            }),
            const SizedBox(height: 4),
            // The whole compact week opens the full calendar, avoiding seven
            // undersized touch targets on narrow devices. Full-day status
            // remains readable in the accessible summary.
            Semantics(
              button: true,
              label: 'Open weekly shift calendar',
              onTap: _openCalendar,
              child: InkWell(
                onTap: _openCalendar, borderRadius: BorderRadius.circular(8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var i = 0; i < 7; i++) Expanded(child: Column(children: [
                    Text(const ['S','M','T','W','T','F','S'][i], style: theme.textTheme.bodySmall),
                    _compactWeekDay(start.add(Duration(days: i)), deadlines),
                  ])),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            _legend(context),
            if (overdue.isNotEmpty)
              Text('${overdue.length} overdue deadline(s)', style: TextStyle(color: cs.error)),
            if (assignmentStatus != null) Text(assignmentStatus),
          ]),
        )),
      ]);
    }
    final count = DateTime.utc(_month.year, _month.month + 1, 0).day;
    final leading = _month.weekday % 7;
    final selectedItems = deadlines.where((x) => x.day == _selected).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Shift calendar'), actions: [
        IconButton(tooltip: 'Refresh due dates', onPressed: _loading ? null : _loadAssignments, icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          Row(children: [
            IconButton(tooltip: 'Previous month', onPressed: () => setState(() => _month = DateTime.utc(_month.year, _month.month - 1)), icon: const Icon(Icons.chevron_left)),
            Expanded(child: Text(MaterialLocalizations.of(context).formatMonthYear(_month), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium)),
            IconButton(tooltip: 'Next month', onPressed: () => setState(() => _month = DateTime.utc(_month.year, _month.month + 1)), icon: const Icon(Icons.chevron_right)),
          ]),
          TextButton(onPressed: () => setState(() { _selected = today; _month = DateTime.utc(today.year, today.month); }), child: const Text('Today')),
          Row(children: [for (final name in const ['S','M','T','W','T','F','S']) Expanded(child: Center(child: Text(name)))]),
          GridView.count(crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisExtent: 48,
            children: [
              for (var i = 0; i < leading; i++) const SizedBox.shrink(),
              for (var i = 1; i <= count; i++) _dayCell(DateTime.utc(_month.year, _month.month, i), deadlines, opensCalendar: false),
            ]),
          _legend(context),
        ]))),
        Wrap(spacing: 8, children: [
          FilledButton.tonalIcon(onPressed: _ready ? _editRotation : null, icon: const Icon(Icons.edit_calendar), label: Text(_rotation == null ? 'Set shift rotation' : 'Edit rotation')),
          if (_rotation != null) TextButton(onPressed: _clearRotation, child: const Text('Remove rotation')),
        ]),
        const Text('Personal rotation · not an official department staffing schedule.'),
        if (assignmentStatus != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(assignmentStatus)),
        const SizedBox(height: 16),
        Text(MaterialLocalizations.of(context).formatFullDate(_selected), style: Theme.of(context).textTheme.titleLarge),
        if (_rotation != null) Text(_rotation!.onDuty(_selected) ? 'On duty' : 'Off duty'),
        if (selectedItems.isEmpty) const Text('No recorded deadlines for this day.'),
        for (final item in selectedItems) _deadlineTile(item, today),
        if (overdue.isNotEmpty) ...[
          const Divider(), Text('Overdue', style: Theme.of(context).textTheme.titleLarge),
          for (final item in overdue) _deadlineTile(item, today),
        ],
        if (upcoming.isNotEmpty) ...[
          const Divider(), Text('Upcoming deadlines', style: Theme.of(context).textTheme.titleLarge),
          for (final item in upcoming) _deadlineTile(item, today),
        ],
      ])),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(Icons.circle, color: color, size: 10), const SizedBox(width: 4), Flexible(child: Text(label, style: Theme.of(context).textTheme.labelSmall)),
  ]);
}

class _RotationDialog extends StatefulWidget {
  const _RotationDialog({this.initial});
  final PersonalShiftRotation? initial;
  @override
  State<_RotationDialog> createState() => _RotationDialogState();
}

class _RotationDialogState extends State<_RotationDialog> {
  late DateTime _anchor = widget.initial?.anchor ?? shiftDay(DateTime.now());
  late String _pattern = widget.initial?.pattern ?? '110000';
  late String _preset = PersonalShiftRotation.patterns.keys.firstWhere(
      (key) => PersonalShiftRotation.patterns[key] == _pattern, orElse: () => 'Custom');
  late final _custom = TextEditingController(text: _pattern);

  @override
  void dispose() { _custom.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Set shift rotation'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
        initialValue: _preset,
        decoration: const InputDecoration(labelText: 'Rotation'),
        items: [for (final label in [...PersonalShiftRotation.patterns.keys, 'Custom']) DropdownMenuItem(value: label, child: Text(label))],
        onChanged: (value) => setState(() {
          if (value == null) return;
          _preset = value;
          _pattern = PersonalShiftRotation.patterns[value] ?? _custom.text.trim();
        }),
      ),
      if (_preset == 'Custom') TextField(controller: _custom, decoration: const InputDecoration(labelText: 'Pattern (1 = on, 0 = off)'), keyboardType: TextInputType.number, onChanged: (value) => setState(() => _pattern = value.trim())),
      const SizedBox(height: 12),
      OutlinedButton.icon(icon: const Icon(Icons.calendar_today), label: Text(MaterialLocalizations.of(context).formatShortDate(_anchor)), onPressed: () async {
        final date = await showDatePicker(context: context, initialDate: DateTime(_anchor.year, _anchor.month, _anchor.day), firstDate: DateTime(1900), lastDate: DateTime(2200));
        if (date != null && mounted) setState(() => _anchor = shiftDay(date));
      }),
      const Text('Select the date that matches the first day of the rotation. Verify the pattern against your actual schedule.'),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: PersonalShiftRotation.validPattern(_pattern)
          ? () => Navigator.pop(context, PersonalShiftRotation(anchor: _anchor, pattern: _pattern)) : null,
          child: const Text('Save')),
    ],
  );
}
