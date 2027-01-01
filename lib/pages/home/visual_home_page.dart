import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:firepath/models/career_record.dart';
import 'package:firepath/models/certification.dart';
import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/nav.dart';
import 'package:firepath/pages/career/quick_log_launcher.dart';
import 'package:firepath/services/career_record_store.dart';
import 'package:firepath/services/certification_urgency.dart';
import 'package:firepath/services/home_section_preferences_store.dart';
import 'package:firepath/services/home_training_recommendations.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/state/department_inbox_controller.dart';
import 'package:firepath/widgets/app_card_tile.dart';
import 'package:firepath/widgets/home_shift_calendar.dart';
import 'package:firepath/widgets/compact_page_header.dart';
import 'package:firepath/widgets/modern_motion.dart';
import 'package:firepath/widgets/public_safety_metric_tile.dart';
import 'package:firepath/widgets/unread_pulse_indicator.dart';

/// A compact daily overview. Lifelong history lives in Career Timeline.
class VisualHomePage extends StatefulWidget {
  const VisualHomePage({super.key, this.externalLauncher});

  final Future<bool> Function(Uri uri)? externalLauncher;

  @override
  State<VisualHomePage> createState() => _VisualHomePageState();
}

class _VisualHomePageState extends State<VisualHomePage> with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final CareerRecordStore _recordStore = CareerRecordStore();
  final HomeSectionPreferencesStore _homeSectionStore = HomeSectionPreferencesStore();

  List<CareerRecord> _records = const [];
  int _recordLoadRevision = 0;
  int _calendarRefreshRevision = 0;
  DateTime? _lastRecommendationDay;
  List<HomeSectionPreference> _homeSections = List<HomeSectionPreference>.from(HomeSectionPreferencesStore.defaults);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    QuickLogLauncher.recordRevision.addListener(_loadRecords);
    _loadRecords();
    _loadHomeSections();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    QuickLogLauncher.recordRevision.removeListener(_loadRecords);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_lastRecommendationDay != today) {
      // Recompute after a new local day without any timer, network, or alert.
      setState(() {});
    }
  }

  Future<void> _loadRecords() async {
    // A slower initial/manual refresh must not replace a more recent save.
    final revision = ++_recordLoadRevision;
    final records = await _recordStore.load();
    if (!mounted || revision != _recordLoadRevision) return;
    setState(() {
      _records = records;
    });
  }

  Future<void> _loadHomeSections() async {
    final sections = await _homeSectionStore.load();
    if (!mounted) return;
    setState(() => _homeSections = sections);
  }

  Future<void> _refresh() async {
    setState(() => _calendarRefreshRevision++);
    await Future.wait([_loadRecords(), _loadHomeSections()]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final app = context.watch<AppState>();
    final appMode = context.watch<AppModeController>();
    final department = context.watch<DepartmentInboxController>();
    final colors = Theme.of(context).colorScheme;

    final roadmap = app.roadmap;
    final nextStep = roadmap?.nextStep;
    final hasDepartment = appMode.departmentLink != null;

    final credentials = CertificationUrgency.urgent(app.certifications, withinDays: 90);
    final now = DateTime.now();
    _lastRecommendationDay = DateTime(now.year, now.month, now.day);
    final monthRecords = _records.where((record) => record.date.year == now.year && record.date.month == now.month).toList();
    final monthHours = monthRecords.fold<double>(0, (total, record) => total + (record.hours ?? 0));
    final currentCredentialCount = app.certifications.where((c) => c.status == CertificationStatus.current).length;

    final nextStepTitle = nextStep?.requirement.name ?? (roadmap == null ? 'Choose a goal when you are ready' : 'Your roadmap is caught up');
    void viewRoadmap() => context.go(
      roadmap == null ? AppRoutes.goalSetup : AppRoutes.careerGoals,
    );
    void openNextStep() {
      if (roadmap == null) {
        context.go(AppRoutes.goalSetup);
        return;
      }
      if (nextStep != null) {
        AppRouter.openRequirement(context, nextStep.requirement, goalId: roadmap.goal.id);
        return;
      }
      context.go(AppRoutes.careerGoals);
    }

    Widget careerCard({required bool goal, required bool next}) => _CareerPriorityCard(
      key: ValueKey('home_career_${goal}_$next'),
      showGoal: goal, showNext: next, goalTitle: app.selectedGoal?.title,
      percent: roadmap?.percentComplete, completed: roadmap?.completedCount,
      total: roadmap?.totalCount, nextTitle: nextStepTitle,
      onViewRoadmap: viewRoadmap, onOpen: openNextStep,
    );

    final sectionWidgets = <HomeSectionType, Widget>{
      HomeSectionType.shiftCalendar: HomeShiftCalendar(refreshRevision: _calendarRefreshRevision),
      HomeSectionType.goal: careerCard(goal: true, next: false),
      HomeSectionType.nextStep: careerCard(goal: false, next: true),
      HomeSectionType.needsAttention: _NeedsAttentionCard(
        urgentCredentials: credentials.length,
        departmentActions: hasDepartment ? department.actionCount : 0,
        departmentUnread: hasDepartment ? department.unreadCount : 0,
        onReviewCredentials: () => context.go(AppRoutes.certifications),
        onOpenDepartment: hasDepartment ? () => context.go(AppRoutes.department) : null,
      ),
      HomeSectionType.careerSnapshot: _CareerSnapshotRow(activities: monthRecords.length, hours: monthHours, credentials: currentCredentialCount),
      HomeSectionType.jobSearch: _SimpleHomeCard(
        title: 'Job Search Findings',
        icon: Icons.work_outline_rounded,
        bodyTitle: 'Review jobs matching your saved search',
        bodySubtitle: 'Open verified fire and EMS listings without rebuilding your filters.',
        primaryLabel: 'Open',
        onPrimary: () => context.push(AppRoutes.jobSearch),
      ),
      HomeSectionType.trainingIdeas: _TrainingIdeasCard(
        onOpenEms: () => _openExternal(Uri.parse('https://emscodesim.com/roadmap/')),
        onOpenFire: () => _openExternal(Uri.parse('https://fireopssim.com/roadmap/')),
      ),
      HomeSectionType.department: _DepartmentMiniCard(
        unread: department.unreadCount,
        actionCount: department.actionCount,
        onOpen: () => context.go(AppRoutes.department),
      ),
    };

    // Coalesce adjacent visible sections without overriding saved order.
    final visible = _homeSections.where((item) =>
      item.visible && (item.type != HomeSectionType.department || hasDepartment),
    ).map((item) => item.type).toList();
    final suggestion = HomeTrainingRecommendations.choose(
      profile: app.profile,
      goalId: visible.contains(HomeSectionType.goal) ? app.selectedGoal?.id : null,
      goalTitle: visible.contains(HomeSectionType.goal) ? app.selectedGoal?.title : null,
      goalCategory: visible.contains(HomeSectionType.goal) ? app.selectedGoal?.category : null,
      nextRequirement: visible.contains(HomeSectionType.nextStep)
          ? nextStep?.requirement.name : null,
      certifications: app.certifications,
      records: _records,
      enabled: visible,
      now: now,
    );
    final sections = <Widget>[];
    var cursor = 0;
    while (cursor < visible.length) {
      final type = visible[cursor];
      if (type == HomeSectionType.goal && cursor + 1 < visible.length &&
          visible[cursor + 1] == HomeSectionType.nextStep) {
        sections.add(careerCard(goal: true, next: true));
        cursor += 2;
      } else if (type.trainingShortcutUri != null) {
        final shortcuts = <HomeSectionType>[];
        while (cursor < visible.length && visible[cursor].trainingShortcutUri != null) {
          shortcuts.add(visible[cursor++]);
        }
        sections.add(_DailyTrainingGrid(
          key: ValueKey('home_training_group_${shortcuts.first.name}'),
          sections: shortcuts, onOpen: _openExternal,
          suggestion: suggestion != null && shortcuts.contains(suggestion.section)
              ? suggestion : null,
        ));
      } else {
        sections.add(sectionWidgets[type] ?? const SizedBox.shrink());
        cursor++;
      }
    }

    final greeting = _greetingFor(DateTime.now());
    final primaryRole = (app.profile.currentRoles.isEmpty ? 'Responder' : app.profile.currentRoles.first).trim();
    final roadmapPill = roadmap == null
        ? HeaderPill(icon: Icons.flag_outlined, label: 'Set a goal', color: colors.secondary)
        : HeaderPill(
            icon: Icons.trending_up_rounded,
            label: '${(roadmap.percentComplete * 100).round()}% goal',
            color: Theme.of(context).brightness == Brightness.dark ? DarkModeColors.growthPurple : LightModeColors.growthPurple,
          );

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          key: const PageStorageKey('visual_home_scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: LayoutBuilder(builder: (context, constraints) {
                  final stackPill = constraints.maxWidth < 340 ||
                      MediaQuery.textScalerOf(context).scale(14) > 19;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CompactPageHeader(
                        title: greeting,
                        subtitle: primaryRole.isEmpty ? null : primaryRole,
                        trailingPill: stackPill ? null : roadmapPill,
                        actions: [
                          IconButton(
                            tooltip: 'Settings',
                            onPressed: () async {
                              await context.push(AppRoutes.settings);
                              if (mounted) await _loadHomeSections();
                            },
                            icon: const Icon(Icons.settings_outlined),
                          ),
                        ],
                      ),
                      if (stackPill)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: roadmapPill,
                        ),
                    ],
                  );
                }),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  for (int i = 0; i < sections.length; i++) ...[
                    FadeSlideIn(
                      key: ValueKey('home_section_${sections[i].key ?? sections[i].runtimeType}'),
                      delay: Duration(milliseconds: 25 * i),
                      child: sections[i],
                    ),
                    const SizedBox(height: 10),
                  ],
                  // Allow content to scroll clear of the floating Quick Add.
                  const SizedBox(height: 92),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _greetingFor(DateTime now) {
    final hour = now.hour;
    if (hour < 5) return 'Good night';
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  Future<void> _openExternal(Uri uri) async {
    final opened = await (widget.externalLauncher?.call(uri) ??
        launchUrl(uri, mode: LaunchMode.externalApplication));
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to open this resource.')));
    }
  }

}

class _HomeSectionFrame extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;

  const _HomeSectionFrame({required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: LayoutBuilder(builder: (context, constraints) {
            final heading = Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.1));
            final action = trailing == null ? null : DefaultTextStyle.merge(
              style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800), child: trailing!);
            if (action == null) return heading;
            if (MediaQuery.textScalerOf(context).scale(14) > 19) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, action]);
            }
            return Row(children: [Expanded(child: heading), action]);
          }),
        ),
        child,
      ],
    );
  }
}

/// Combined compact panel, with standalone variants for independently reordered or hidden preferences.
class _CareerPriorityCard extends StatelessWidget {
  const _CareerPriorityCard({super.key, required this.showGoal, required this.showNext,
    required this.goalTitle, required this.percent, required this.completed,
    required this.total, required this.nextTitle, required this.onViewRoadmap,
    required this.onOpen});

  final bool showGoal, showNext;
  final String? goalTitle;
  final double? percent;
  final int? completed, total;
  final String nextTitle;
  final VoidCallback onViewRoadmap, onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final purple = dark ? DarkModeColors.growthPurple : LightModeColors.growthPurple;
    final blue = dark ? DarkModeColors.trainingBlue : LightModeColors.trainingBlue;
    final effectivePercent = (percent ?? 0).toDouble().clamp(0.0, 1.0);
    final hasRequirements = (total ?? 0) > 0;
    final progressLabel = hasRequirements ? '${completed ?? 0} of ${total ?? 0} complete' : 'No requirements yet';
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
    Widget percentage() => Text('${(effectivePercent * 100).round()}%',
      style: theme.textTheme.titleSmall?.copyWith(color: purple, fontWeight: FontWeight.w900));

    Widget goal() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(height: 36, width: 36, alignment: Alignment.center,
          decoration: BoxDecoration(color: purple.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Icon(Icons.flag_outlined, color: purple, size: 22)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(goalTitle ?? 'Choose your career destination',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
          Text(progressLabel, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
          if (largeText && hasRequirements) percentage(),
        ])),
        if (hasRequirements && !largeText) ...[const SizedBox(width: 6), percentage()],
      ]),
      if (hasRequirements) ...[
        const SizedBox(height: 6),
        ClipRRect(borderRadius: BorderRadius.circular(999), child: LinearProgressIndicator(
          value: effectivePercent,
          minHeight: 7, semanticsLabel: 'Career goal progress, $progressLabel',
          backgroundColor: cs.surfaceContainerHighest.withValues(alpha: 0.55),
          valueColor: AlwaysStoppedAnimation<Color>(purple),
        )),
      ],
    ]);

    Widget next() => LayoutBuilder(builder: (context, constraints) {
      final stack = largeText || constraints.maxWidth < 250;
      final button = FilledButton.icon(
        key: const Key('home_next_step_start'), onPressed: onOpen,
        icon: const Icon(Icons.play_arrow_rounded, size: 20), label: const Text('Start'),
        style: FilledButton.styleFrom(minimumSize: const Size(76, AppTouchTargets.minButtonHeight),
          backgroundColor: blue, foregroundColor: dark ? DarkModeColors.navy : Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 12)),
      );
      final text = Row(children: [
        Icon(Icons.auto_awesome_outlined, color: blue, size: 23),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showGoal) Text('Next best step', style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant)),
          Text(nextTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900)),
        ])),
      ]);
      return stack
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, const SizedBox(height: 8), button])
        : Row(children: [Expanded(child: text), const SizedBox(width: 8), button]);
    });
    return _HomeSectionFrame(
      title: showGoal ? 'Career goal' : 'Next best step',
      trailing: showGoal ? TextButton(onPressed: onViewRoadmap, style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 8)), child: const Text('View Roadmap')) : null,
      child: Card(margin: EdgeInsets.zero, child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (showGoal) goal(),
          if (showGoal && showNext) ...[
            const SizedBox(height: 6), Divider(color: cs.outline.withValues(alpha: 0.32)), const SizedBox(height: 5),
          ],
          if (showNext) next(),
        ]),
      )),
    );
  }
}

class _NeedsAttentionCard extends StatelessWidget {
  final int urgentCredentials;
  final int departmentActions;
  final int departmentUnread;
  final VoidCallback onReviewCredentials;
  final VoidCallback? onOpenDepartment;

  const _NeedsAttentionCard({
    required this.urgentCredentials,
    required this.departmentActions,
    required this.departmentUnread,
    required this.onReviewCredentials,
    required this.onOpenDepartment,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final urgent = urgentCredentials > 0;
    final attentionColor = urgent ? cs.error : (Theme.of(context).brightness == Brightness.dark ? DarkModeColors.drivingAmber : LightModeColors.drivingAmber);
    final total = urgentCredentials +
        (onOpenDepartment == null ? 0 : departmentActions);

    Widget row({required IconData icon, required String label, required int count, required VoidCallback onTap, Color? color}) {
      final c = color ?? cs.primary;
      return ListTile(
        leading: Icon(icon, color: c),
        title: Text(label),
        subtitle: Text(count == 0 ? 'None' : '$count item${count == 1 ? '' : 's'}'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      );
    }

    final summaries = <String>[
      if (urgentCredentials > 0) '$urgentCredentials credential${urgentCredentials == 1 ? '' : 's'} need review',
      if (onOpenDepartment != null && departmentActions > 0) '$departmentActions department action${departmentActions == 1 ? '' : 's'}',
      if (onOpenDepartment != null && departmentUnread > 0) '$departmentUnread unread update${departmentUnread == 1 ? '' : 's'}',
    ];
    final attention = total > 0 || summaries.isNotEmpty;
    return Card(margin: EdgeInsets.zero, child: ExpansionTile(
      key: const PageStorageKey('home_needs_attention'),
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      shape: const Border(), collapsedShape: const Border(),
      leading: Icon(attention ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded,
        color: attention ? attentionColor : FireOpsSemanticColors.green),
      title: Text('Needs attention', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
      subtitle: Text(summaries.isEmpty ? "You're caught up" : summaries.join(' · '),
        style: theme.textTheme.bodySmall?.copyWith(color: attention ? attentionColor : cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
      children: [
        row(icon: Icons.verified_outlined, label: 'Credentials', count: urgentCredentials,
          onTap: onReviewCredentials, color: urgentCredentials > 0 ? cs.error : FireOpsSemanticColors.green),
        if (onOpenDepartment != null) ...[
          const SizedBox(height: 8),
          AppCardTile(icon: Icons.apartment_rounded, title: 'Department',
            subtitle: departmentActions == 0
              ? (departmentUnread == 0 ? 'No actions waiting' : '$departmentUnread unread update${departmentUnread == 1 ? '' : 's'}')
              : '$departmentActions action${departmentActions == 1 ? '' : 's'} waiting',
            trailing: departmentUnread > 0
              ? const Row(mainAxisSize: MainAxisSize.min, children: [UnreadPulseIndicator(), SizedBox(width: 8), Icon(Icons.chevron_right_rounded)]) : null,
            onTap: onOpenDepartment),
        ],
      ],
    ));
  }
}

class _CareerSnapshotRow extends StatelessWidget {
  final int activities;
  final double hours;
  final int credentials;

  const _CareerSnapshotRow({required this.activities, required this.hours, required this.credentials});

  @override
  Widget build(BuildContext context) {
    return _HomeSectionFrame(
      title: 'Career snapshot',
      child: Row(
        children: [
          Expanded(
            child: PublicSafetyMetricTile(
              icon: Icons.auto_awesome_rounded,
              accent: Theme.of(context).brightness == Brightness.dark ? DarkModeColors.growthPurple : LightModeColors.growthPurple,
              value: '$activities',
              label: 'This month',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: PublicSafetyMetricTile(
              icon: Icons.schedule_rounded,
              accent: Theme.of(context).brightness == Brightness.dark ? DarkModeColors.trainingBlue : LightModeColors.trainingBlue,
              value: hours == 0 ? '—' : hours.toStringAsFixed(hours == hours.roundToDouble() ? 0 : 1),
              label: 'Hours',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: PublicSafetyMetricTile(
              icon: Icons.verified_rounded,
              accent: Theme.of(context).brightness == Brightness.dark ? DarkModeColors.credentialGreen : LightModeColors.credentialGreen,
              value: '$credentials',
              label: 'Current',
            ),
          ),
        ],
      ),
    );
  }
}

class _SimpleHomeCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final String bodyTitle;
  final String bodySubtitle;
  final String primaryLabel;
  final VoidCallback onPrimary;

  const _SimpleHomeCard({
    required this.title,
    required this.icon,
    required this.bodyTitle,
    required this.bodySubtitle,
    required this.primaryLabel,
    required this.onPrimary,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = cs.secondary;
    return _HomeSectionFrame(
      title: title,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 44,
                    width: 44,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      border: Border.all(color: cs.outline.withValues(alpha: AppCardTokens.subtleBorderAlpha)),
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(bodyTitle, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                        const SizedBox(height: 6),
                        Text(bodySubtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Spacer(),
                  SizedBox(height: AppTouchTargets.minButtonHeight, child: FilledButton(onPressed: onPrimary, child: Text(primaryLabel))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Adjacent shortcut preferences form a grid; individually reordered items remain in their chosen position.
class _DailyTrainingGrid extends StatelessWidget {
  const _DailyTrainingGrid({super.key, required this.sections, required this.onOpen, this.suggestion});
  final List<HomeSectionType> sections;
  final Future<void> Function(Uri) onOpen;
  final HomeTrainingSuggestion? suggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('Daily training', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900))),
        if (!largeText) Text(suggestion == null ? 'Quick picks' : "Today's pick ★",
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, constraints) {
        final columns = sections.length == 1 || constraints.maxWidth < 280 || largeText ? 1 : 2;
        final tileWidth = (constraints.maxWidth - 8 * (columns - 1)) / columns;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final section in sections)
            SizedBox(width: tileWidth, child: _HomeTrainingShortcut(
              key: ValueKey('home_training_shortcut_${section.name}'),
              section: section, onOpen: () => onOpen(section.trainingShortcutUri!),
              suggestion: suggestion?.section == section ? suggestion : null,
            )),
        ]);
      }),
    ]);
  }
}

class _HomeTrainingShortcut extends StatelessWidget {
  const _HomeTrainingShortcut({super.key, required this.section, required this.onOpen, this.suggestion});
  final HomeSectionType section;
  final VoidCallback onOpen;
  final HomeTrainingSuggestion? suggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final (title, subtitle, accent) = switch (section) {
      HomeSectionType.dailyQuiz => ('EMS Quiz', 'Daily knowledge', dark ? DarkModeColors.actionBlue : LightModeColors.actionBlue),
      HomeSectionType.fireDailyQuiz => ('Fire Quiz', 'Daily practice', dark ? DarkModeColors.opsRed : LightModeColors.opsRed),
      HomeSectionType.hazmatDailyQuiz => ('HazMat Quiz', 'Awareness & Ops', dark ? DarkModeColors.drivingAmber : LightModeColors.milestonesGold),
      HomeSectionType.districtMappingAcademy => ('District Mapping', 'Street & route drills', dark ? DarkModeColors.skillsTeal : LightModeColors.skillsTeal),
      _ => (section.label, section.description, cs.secondary),
    };
    final surface = Color.alphaBlend(accent.withValues(alpha: dark ? 0.16 : 0.09), cs.surface);
    final recommended = suggestion != null;
    return Semantics(label: recommended ? "${section.label}. Today's pick" : section.label,
      hint: recommended ? suggestion!.reason : section.description, button: true, onTap: onOpen,
      child: ExcludeSemantics(child: Card(
        margin: EdgeInsets.zero, color: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: accent.withValues(alpha: recommended ? 0.85 : (dark ? 0.55 : 0.22)),
            width: recommended ? 2 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onOpen, child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 78, minWidth: 44),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Icon(section.icon, color: accent, size: 23), const Spacer(),
                if (recommended) ...[
                  Tooltip(
                    key: const Key('home_today_training_pick'),
                    message: "Today's pick: ${suggestion!.reason}",
                    child: Icon(Icons.star_rounded, color: accent, size: 18),
                  ),
                  const SizedBox(width: 5),
                ],
                Icon(Icons.open_in_new_rounded, color: accent, size: 16)]),
              const SizedBox(height: 3),
              Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900)),
              Text(suggestion?.shortReason ?? subtitle, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        )),
      )),
    );
  }
}

class _TrainingIdeasCard extends StatelessWidget {
  const _TrainingIdeasCard({required this.onOpenFire, required this.onOpenEms});
  final VoidCallback onOpenFire, onOpenEms;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Card(margin: EdgeInsets.zero, child: ExpansionTile(
      key: const PageStorageKey('home_training_ideas'),
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      shape: const Border(), collapsedShape: const Border(),
      leading: Icon(Icons.auto_awesome_outlined, color: cs.secondary),
      title: Text('Training ideas', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
      subtitle: Text('Free fire & EMS resources', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      children: [
        ListTile(key: const Key('home_training_ideas_fire'), leading: Icon(Icons.local_fire_department_outlined, color: dark ? DarkModeColors.opsRed : LightModeColors.opsRed),
          title: const Text('FireOpsSim · Drill library'),
          subtitle: const Text('Quick scenarios you can run with a crew or solo.'),
          trailing: const Icon(Icons.open_in_new_rounded), onTap: onOpenFire),
        ListTile(key: const Key('home_training_ideas_ems'), leading: Icon(Icons.medical_services_outlined, color: dark ? DarkModeColors.skillsTeal : LightModeColors.skillsTeal),
          title: const Text('EMSCodeSim · Training library'),
          subtitle: const Text('Targeted practice for EMT and paramedic concepts.'),
          trailing: const Icon(Icons.open_in_new_rounded), onTap: onOpenEms),
      ],
    ));
  }
}

class _DepartmentMiniCard extends StatelessWidget {
  final int unread;
  final int actionCount;
  final VoidCallback onOpen;

  const _DepartmentMiniCard({required this.unread, required this.actionCount, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return _HomeSectionFrame(
      title: 'Department',
      trailing: TextButton(onPressed: onOpen, child: const Text('Open')),
      child: AppCardTile(
        icon: Icons.apartment_rounded,
        title: actionCount == 0 ? 'No department actions waiting' : '$actionCount item${actionCount == 1 ? '' : 's'} need attention',
        subtitle: unread == 0 ? 'Department requests and updates appear here.' : '$unread unread update${unread == 1 ? '' : 's'}',
        trailing: unread > 0 ? const Row(mainAxisSize: MainAxisSize.min, children: [UnreadPulseIndicator(), SizedBox(width: 8), Icon(Icons.chevron_right_rounded)]) : null,
        onTap: onOpen,
      ),
    );
  }
}
