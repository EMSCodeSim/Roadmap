import 'package:firepath/models/career_path.dart';
import 'package:firepath/models/career_record.dart';
import 'package:firepath/models/certification.dart';
import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/models/user_profile.dart';

/// An optional practice suggestion for an existing visible Home shortcut.
/// This is not a proficiency, renewal, CE, or competency decision.
class HomeTrainingSuggestion {
  const HomeTrainingSuggestion({
    required this.section,
    required this.shortReason,
    required this.reason,
  });

  final HomeSectionType section;
  final String shortReason;
  final String reason;
}

class HomeTrainingRecommendations {
  HomeTrainingRecommendations._();

  static const _shortcutOrder = [
    HomeSectionType.dailyQuiz,
    HomeSectionType.fireDailyQuiz,
    HomeSectionType.hazmatDailyQuiz,
    HomeSectionType.districtMappingAcademy,
  ];

  /// Ranks only shortcuts the user has enabled. The recommendation is computed
  /// entirely on-device; none of the profile, credential or record context is
  /// added to the existing external destination URLs.
  ///
  /// Stronger context (the current Roadmap step, goal, role, explicit path,
  /// active credential) takes precedence. A recently recorded practice topic
  /// can make another *relevant* topic preferable. Unrelated fallback topics
  /// never outrank an enabled, relevant topic.
  static HomeTrainingSuggestion? choose({
    required UserProfile profile,
    String? goalId,
    String? goalTitle,
    String? goalCategory,
    String? nextRequirement,
    required Iterable<Certification> certifications,
    required Iterable<CareerRecord> records,
    required Iterable<HomeSectionType> enabled,
    required DateTime now,
  }) {
    final enabledSet = enabled.toSet();
    final available = _shortcutOrder.where(enabledSet.contains).toList();
    if (available.isEmpty) return null;

    final candidates = <HomeSectionType, _Candidate>{};
    void consider(Set<HomeSectionType> sections, int priority, String short, String reason) {
      for (final section in sections) {
        if (!enabledSet.contains(section)) continue;
        final previous = candidates[section];
        if (previous == null || priority > previous.priority) {
          candidates[section] = _Candidate(
            priority,
            HomeTrainingSuggestion(section: section, shortReason: short, reason: reason),
          );
        }
      }
    }

    consider(_topics(nextRequirement), 60, 'Next step prep',
      'This practice is related to your current Roadmap step.');

    final goal = <HomeSectionType>{..._topics(goalTitle)};
    if (goal.isEmpty) {
      goal.addAll(_topics(goalCategory));
      if (CareerPathCopy.isEmsGoalId(goalId)) {
        goal.add(HomeSectionType.dailyQuiz);
      } else if (CareerPathCopy.isFireGoalId(goalId)) {
        goal.add(HomeSectionType.fireDailyQuiz);
      }
    }
    consider(goal, 45, 'For your goal', 'This practice relates to your selected career goal.');

    final roles = <HomeSectionType>{
      for (final role in profile.currentRoles) ..._topics(role),
    };
    consider(roles, 32, 'For your role', 'This practice relates to a role in your personal profile.');

    // Do not treat an unconfigured/legacy null path as an explicit Fire choice.
    final path = profile.careerPath;
    if (path != null) {
      final emphasis = path == CareerPath.both ? profile.primaryTrack : path;
      if (emphasis == CareerPath.ems) {
        consider({HomeSectionType.dailyQuiz}, 26, 'For your path',
          'Your personal career path emphasizes EMS.');
      } else if (emphasis == CareerPath.fire) {
        consider({HomeSectionType.fireDailyQuiz}, 26, 'For your path',
          'Your personal career path emphasizes Fire.');
      }
      if (path == CareerPath.both) {
        consider({HomeSectionType.dailyQuiz, HomeSectionType.fireDailyQuiz}, 24, 'For your path',
          'Your personal career path includes Fire and EMS.');
      }
    }

    final today = _civilDay(now);
    final certTopics = <HomeSectionType>{};
    for (final cert in certifications) {
      if (cert.isDeleted) continue;
      final expiration = cert.expirationDate;
      // Unknown and expired credentials do not drive a credential-based pick.
      if (!cert.doesNotExpire &&
          (expiration == null || _civilDay(expiration).isBefore(today))) continue;
      certTopics.addAll(_topics(cert.name));
      certTopics.addAll(_topics(cert.certificationDefinitionId));
    }
    consider(certTopics, 22, 'Cert-related', 'This practice relates to a recorded active credential. It is not a renewal or CE determination.');

    // Training/skill/education records alone can provide recent practice context.
    // Never use incident summaries, patient details, department records or notes.
    final mostRecent = <HomeSectionType, DateTime>{};
    for (final record in records) {
      if (record.type != CareerRecordType.training &&
          record.type != CareerRecordType.skill &&
          record.type != CareerRecordType.education) continue;
      final date = _civilDay(record.date);
      if (date.isAfter(today)) continue;
      final topics = <HomeSectionType>{
        ..._topics(record.title),
        ..._topics(record.category),
        for (final tag in record.tags) ..._topics(tag),
      };
      for (final topic in topics) {
        final saved = mostRecent[topic];
        if (saved == null || date.isAfter(saved)) mostRecent[topic] = date;
      }
    }

    if (candidates.isEmpty) {
      // No personalized match: state that it is a generic pick, not an inferred
      // skill gap. Rotate among the enabled choices on the user's local date.
      for (final section in available) {
        candidates[section] = _Candidate(0, HomeTrainingSuggestion(
          section: section, shortReason: 'Try a quick pick',
          reason: 'An available daily practice option. Choose any enabled shortcut.',
        ));
      }
    }

    int age(HomeSectionType section) => mostRecent[section] == null
        ? 100000
        : today.difference(mostRecent[section]!).inDays;
    int score(HomeSectionType section) {
      final days = age(section);
      final penalty = days <= 1 ? 30 : days <= 7 ? 15 : 0;
      return candidates[section]!.priority - penalty;
    }

    final ranked = available.where(candidates.containsKey).toList()
      ..sort((a, b) {
        final rank = score(b).compareTo(score(a));
        if (rank != 0) return rank;
        final recency = age(b).compareTo(age(a));
        if (recency != 0) return recency;
        return _shortcutOrder.indexOf(a).compareTo(_shortcutOrder.indexOf(b));
      });
    final best = ranked.first;
    final tied = ranked.where((section) => score(section) == score(best) &&
      age(section) == age(best)).toList();
    final day = today.difference(DateTime.utc(2020)).inDays;
    return candidates[tied[day % tied.length]]!.suggestion;
  }

  static DateTime _civilDay(DateTime time) => DateTime.utc(time.year, time.month, time.day);

  static Set<HomeSectionType> _topics(String? value) {
    final normalized = (value ?? '').toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    if (normalized.isEmpty) return {};
    final text = ' $normalized ';
    bool has(List<String> terms) => terms.any((term) => text.contains(' $term '));
    final matches = <HomeSectionType>{};
    final hazmat = has(['hazmat', 'haz mat', 'hazardous material', 'hazardous materials',
      'hm ops', 'hazmat ops']);
    final mapping = has(['district mapping', 'mapping', 'street', 'streets', 'route',
      'routes', 'driver operator', 'apparatus operator', 'apparatus engineer',
      'pump operator', 'pumper', 'driver', 'fire engineer']);
    if (hazmat) matches.add(HomeSectionType.hazmatDailyQuiz);
    if (mapping) matches.add(HomeSectionType.districtMappingAcademy);
    if (has(['ems', 'emt', 'aemt', 'paramedic', 'paramedics', 'emergency medical',
      'patient assessment', 'medical assessment', 'trauma assessment', 'airway',
      'cardiac', 'acls', 'pals', 'bls', 'nremt', 'emr'])) {
      matches.add(HomeSectionType.dailyQuiz);
    }
    if (!hazmat && !mapping && has(['fire', 'firefighter', 'fire fighter', 'fireground',
      'ff i', 'ff ii', 'ff1', 'ff2', 'fo1', 'fire officer', 'fire instructor',
      'fire suppression', 'structural fire', 'wildland fire'])) {
      matches.add(HomeSectionType.fireDailyQuiz);
    }
    return matches;
  }
}

class _Candidate {
  const _Candidate(this.priority, this.suggestion);
  final int priority;
  final HomeTrainingSuggestion suggestion;
}
