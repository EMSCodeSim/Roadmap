import 'package:flutter_test/flutter_test.dart';
import 'package:firepath/models/career_path.dart';
import 'package:firepath/models/career_record.dart';
import 'package:firepath/models/certification.dart';
import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/models/user_profile.dart';
import 'package:firepath/services/home_training_recommendations.dart';

void main() {
  final now = DateTime(2027, 1, 15, 12);
  const shortcuts = [
    HomeSectionType.dailyQuiz,
    HomeSectionType.fireDailyQuiz,
    HomeSectionType.hazmatDailyQuiz,
    HomeSectionType.districtMappingAcademy,
  ];
  HomeTrainingSuggestion? choose({
    UserProfile? profile, String? goalId, String? goalTitle, String? goalCategory,
    String? nextRequirement, List<Certification> certs = const [],
    List<CareerRecord> records = const [], List<HomeSectionType> enabled = shortcuts,
    DateTime? date,
  }) => HomeTrainingRecommendations.choose(
    profile: profile ?? UserProfile.empty(),
    goalId: goalId, goalTitle: goalTitle, goalCategory: goalCategory,
    nextRequirement: nextRequirement, certifications: certs, records: records,
    enabled: enabled, now: date ?? now,
  );

  CareerRecord record(String title, DateTime day, {String type = 'training'}) =>
    CareerRecord.fromJson({'id': title, 'title': title, 'category': '', 'date': day.toIso8601String(), 'type': type});
  Certification cert(String name, DateTime? expiration, {bool deleted = false}) =>
    Certification.empty(id: name).copyWith(name: name, expirationDate: expiration,
      deletedAt: deleted ? now : null);

  test('sparse profile rotates deterministically by local day, without invented gaps', () {
    final first = choose()!;
    final later = choose(date: DateTime(2027, 1, 15, 23))!;
    final tomorrow = choose(date: DateTime(2027, 1, 16))!;
    expect(shortcuts, contains(first.section));
    expect(later.section, first.section);
    expect(tomorrow.section, isNot(first.section));
    expect(first.shortReason, 'Try a quick pick');
    expect(first.reason, contains('available daily practice'));
  });

  test('current step outranks goal, roles and path; disabled choices fall back safely', () {
    final profile = UserProfile.empty().copyWith(
      currentRoles: ['Firefighter', 'Paramedic'], careerPath: CareerPath.both,
      primaryTrack: CareerPath.ems);
    final result = choose(profile: profile, goalTitle: 'Driver / Operator',
      nextRequirement: 'Hazardous Materials Operations',
      certs: [cert('Firefighter II', DateTime(2028))])!;
    expect(result.section, HomeSectionType.hazmatDailyQuiz);
    expect(result.shortReason, 'Next step prep');
    final next = choose(profile: profile, goalTitle: 'Driver / Operator',
      nextRequirement: 'Hazardous Materials Operations',
      enabled: [HomeSectionType.dailyQuiz, HomeSectionType.districtMappingAcademy])!;
    expect(next.section, HomeSectionType.districtMappingAcademy);
    expect(next.shortReason, 'For your goal');
    expect(next.section.trainingShortcutUri.toString(),
      'https://fireopssim.com/district-mapping-academy.html');
  });

  test('goal category/id and explicit path cover sparse terminology', () {
    expect(choose(goalId: 'ems_fto', goalTitle: 'Field Training Officer')!.section,
      HomeSectionType.dailyQuiz);
    final path = UserProfile.empty().copyWith(careerPath: CareerPath.ems);
    expect(choose(profile: path)!.section, HomeSectionType.dailyQuiz);
    expect(choose(profile: path)!.shortReason, 'For your path');
    expect(choose(profile: path, enabled: [HomeSectionType.fireDailyQuiz])!.shortReason,
      'Try a quick pick');
    expect(choose(profile: path, enabled: []) , isNull);
  });

  test('logged recent training varies relevant practice but incidents and future entries do not', () {
    final profile = UserProfile.empty().copyWith(currentRoles: ['Firefighter / Paramedic']);
    final result = choose(profile: profile, records: [
      record('EMS patient assessment', now),
      record('Fireground incident', now, type: 'operationalExperience'),
      record('Firefighter practice', now.add(const Duration(days: 2))),
    ])!;
    expect(result.section, HomeSectionType.fireDailyQuiz);
    expect(result.shortReason, 'For your role');
    final focused = choose(profile: profile, nextRequirement: 'EMT clinical skills',
      records: [record('EMS practice', now)], enabled: [HomeSectionType.dailyQuiz])!;
    expect(focused.section, HomeSectionType.dailyQuiz);
    expect(focused.reason, contains('Roadmap step'));
  });

  test('only active nondeleted credentials supply a credential reason', () {
    final result = choose(certs: [cert('HazMat Operations', DateTime(2027, 2))])!;
    expect(result.section, HomeSectionType.hazmatDailyQuiz);
    expect(result.shortReason, 'Cert-related');
    expect(result.reason, contains('not a renewal or CE'));
    final unverified = choose(certs: [
      cert('HazMat Operations', now.subtract(const Duration(days: 1))),
      cert('Paramedic', null),
      cert('Driver Operator', DateTime(2028), deleted: true),
    ])!;
    expect(unverified.shortReason, 'Try a quick pick');
  });

  test('fallback varies logged topics without claiming unrecorded means untrained', () {
    final result = choose(records: [record('Firefighter study', now)])!;
    expect(result.section, isNot(HomeSectionType.fireDailyQuiz));
    expect(result.shortReason, 'Try a quick pick');
    expect(result.reason, isNot(contains('missing')));
    expect(choose(enabled: [HomeSectionType.goal, HomeSectionType.needsAttention]), isNull);
  });
}
