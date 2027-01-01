import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:firepath/models/career_path.dart';
import 'package:firepath/nav.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/widgets/app_back_button.dart';
import 'package:firepath/widgets/home_screen_customization_sheet.dart';
import 'package:firepath/widgets/portfolio_backup_sheet.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _resetting = false;

  static final Uri _privacyUrl =
      Uri.parse('https://fireopssim.com/career-road-privacy.html');
  static final Uri _supportUrl =
      Uri.parse('https://fireopssim.com/career-road-support.html');

  Future<void> _openUrl(Uri url) async {
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open the page. Please try again.')),
      );
    }
  }

  Future<void> _changeCareerPath() async {
    final app = context.read<AppState>();
    final current = app.profile.effectiveCareerPath;
    final currentPrimary = app.profile.primaryTrack ?? CareerPath.fire;

    CareerPath selected = current;
    CareerPath primary =
        currentPrimary == CareerPath.ems ? CareerPath.ems : CareerPath.fire;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final bottom = MediaQuery.viewInsetsOf(context).bottom;
            return Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Personal career path',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This only changes your Personal Roadmap. Department Mode stays separate. Logs, certifications, and progress are kept.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                  ),
                  const SizedBox(height: 14),
                  for (final path in CareerPath.values) ...[
                    _PathOptionTile(
                      path: path,
                      selected: selected == path,
                      onTap: () => setModalState(() => selected = path),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (selected == CareerPath.both) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Primary path (emphasized on Home)',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<CareerPath>(
                      segments: const [
                        ButtonSegment(
                          value: CareerPath.fire,
                          label: Text('Fire'),
                        ),
                        ButtonSegment(
                          value: CareerPath.ems,
                          label: Text('EMS'),
                        ),
                      ],
                      selected: {primary},
                      onSelectionChanged: (value) {
                        setModalState(() => primary = value.first);
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Save career path'),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            );
          },
        );
      },
    );

    if (result != true || !mounted) return;
    await app.setCareerPath(
      careerPath: selected,
      primaryTrack: selected == CareerPath.both ? primary : null,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Personal path set to ${selected.shortLabel}.')),
    );
  }

  Future<void> _customizeHomeScreen() async {
    final saved = await HomeScreenCustomizationSheet.show(context);
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Home Screen updated.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final profile = context.watch<AppState>().profile;
    final path = profile.effectiveCareerPath;
    final pathSubtitle = path == CareerPath.both
        ? 'Fire & EMS · Primary: ${profile.emphasisTrack.shortLabel}'
        : path.shortLabel;

    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton.toHome(),
        title: const Text('Settings'),
        actions: [
          IconButton(
            tooltip: 'My Profile',
            icon: const Icon(Icons.person_outline_rounded),
            onPressed: () => context.push(AppRoutes.profile),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          children: [
            const _SettingsSection(
              title: 'APP',
              children: [
                ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('About Responder Roadmap'),
                  subtitle: Text('Career planning and professional record'),
                  trailing: Text('1.2.5 (35)'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsSection(
              title: 'HOME SCREEN',
              children: [
                ListTile(
                  key: const Key('settings-customize-home'),
                  leading: const Icon(Icons.dashboard_customize_outlined),
                  title: const Text('Customize Home Screen'),
                  subtitle: const Text(
                    'Choose, hide, and arrange quizzes, mapping, and other Home sections',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _customizeHomeScreen,
                ),
                const Divider(height: 1),
                ListTile(
                  key: const Key('settings-phone-notifications'),
                  leading: const Icon(Icons.notifications_active_outlined),
                  title: const Text('Phone notifications'),
                  subtitle: const Text(
                    'Task Books, Assignments, and Needs Attention alerts',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push(AppRoutes.departmentSettings),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsSection(
              title: 'PERSONAL ROADMAP',
              children: [
                ListTile(
                  leading: const Icon(Icons.route_outlined),
                  title: const Text('Career path'),
                  subtitle: Text(pathSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _changeCareerPath,
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsSection(
              title: 'PRIVACY & SUPPORT',
              children: [
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Privacy Policy'),
                  subtitle: const Text('How your local career data is handled'),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => _openUrl(_privacyUrl),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.help_outline),
                  title: const Text('Support'),
                  subtitle: const Text('Troubleshooting and help for this app'),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => _openUrl(_supportUrl),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsSection(
              title: 'BACKUP',
              children: [
                ListTile(
                  key: const Key('settings-backup-restore'),
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('Backup & restore'),
                  subtitle: const Text(
                    'Save a portfolio file, or restore one onto this device',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => PortfolioBackupSheet.show(context),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'DATA & PRIVACY',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 8),
            Material(
              color: cs.errorContainer.withValues(alpha: .34),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.xl),
                side: BorderSide(color: cs.error.withValues(alpha: .24)),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                leading: Icon(Icons.restart_alt, color: cs.error),
                title: Text(
                  'Reset app',
                  style: TextStyle(
                    color: cs.error,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                subtitle: const Text(
                  'Erase local career data and return to first-time setup.',
                ),
                trailing: _resetting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.chevron_right),
                onTap: _resetting ? null : _confirmReset,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Your Career Road, personal Task Books, Quick Log history, credentials, goals, and supporting records are stored locally on this device. Backup and export files leave the app only when you choose to save or share them. Personal activity is never an official department record unless you use the existing sharing workflow.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.45,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmReset() async {
    final first = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded),
        title: const Text('Reset Responder Roadmap?'),
        content: const Text(
          'This will permanently delete your profile, certifications, career goal, personal Task Books, progress, Quick Log history, saved apparatus, preferences, and supporting records from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;

    final finalConfirmation = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.delete_forever,
          color: Theme.of(context).colorScheme.error,
        ),
        title: const Text('Final confirmation'),
        content: const Text(
          'This action cannot be undone. The app will reopen at first-time setup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep My Data'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete Everything'),
          ),
        ],
      ),
    );
    if (finalConfirmation != true || !mounted) return;

    setState(() => _resetting = true);
    final success = await context.read<AppState>().resetApp();
    if (!mounted) return;
    if (success) {
      context.go(AppRoutes.onboarding);
      return;
    }
    setState(() => _resetting = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('The app could not be fully reset. Please try again.'),
      ),
    );
  }
}

class _PathOptionTile extends StatelessWidget {
  final CareerPath path;
  final bool selected;
  final VoidCallback onTap;

  const _PathOptionTile({
    required this.path,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.primaryContainer : cs.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: selected
                  ? cs.primary.withValues(alpha: 0.45)
                  : cs.outline.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            children: [
              Text(path.choiceEmoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      path.choiceTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                    Text(
                      path.choiceSubtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _SettingsSection({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w900,
              ),
        ),
        const SizedBox(height: 8),
        Material(
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            side: BorderSide(color: cs.outline.withValues(alpha: .14)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}
