import 'package:flutter/material.dart';

enum HomeSectionType {
  shiftCalendar,
  goal,
  nextStep,
  needsAttention,
  careerSnapshot,
  jobSearch,
  dailyQuiz,
  fireDailyQuiz,
  hazmatDailyQuiz,
  districtMappingAcademy,
  trainingIdeas,
  department,
}

extension HomeSectionTypeX on HomeSectionType {
  String get label => switch (this) {
        HomeSectionType.shiftCalendar => 'Shift calendar',
        HomeSectionType.goal => 'Career goal',
        HomeSectionType.nextStep => 'Next best step',
        HomeSectionType.needsAttention => 'Needs attention',
        HomeSectionType.careerSnapshot => 'Career snapshot',
        HomeSectionType.jobSearch => 'Job search findings',
        HomeSectionType.dailyQuiz => 'EMS Daily Quiz',
        HomeSectionType.fireDailyQuiz => 'Fire Daily Quiz',
        HomeSectionType.hazmatDailyQuiz => 'HazMat Daily Quiz',
        HomeSectionType.districtMappingAcademy => 'District Mapping Academy',
        HomeSectionType.trainingIdeas => 'Training ideas',
        HomeSectionType.department => 'Department',
      };

  String get description => switch (this) {
        HomeSectionType.shiftCalendar => 'Personal work rotation, certification expirations and assignment deadlines',
        HomeSectionType.goal => 'Your current career destination and plan',
        HomeSectionType.nextStep => 'The most useful action to take next',
        HomeSectionType.needsAttention =>
          'Credential renewals and unfinished follow-ups',
        HomeSectionType.careerSnapshot =>
          'Monthly activity, training hours, and credentials',
        HomeSectionType.jobSearch =>
          'Verified jobs matching your saved requirements',
        HomeSectionType.dailyQuiz => 'Daily EMT and paramedic knowledge practice',
        HomeSectionType.fireDailyQuiz => 'Daily firefighter knowledge practice',
        HomeSectionType.hazmatDailyQuiz => 'Awareness and Operations knowledge practice',
        HomeSectionType.districtMappingAcademy => 'Practice local streets and response routes',
        HomeSectionType.trainingIdeas =>
          'Fire and EMS drills, scenarios, and practice',
        HomeSectionType.department =>
          'Department actions and unread updates when connected',
      };

  /// External destinations for the four optional Home training shortcuts.
  /// Keep the legacy dailyQuiz identifier so existing saved preferences survive.
  Uri? get trainingShortcutUri => switch (this) {
        HomeSectionType.dailyQuiz => Uri.parse('https://emscodesim.com/quiz/'),
        HomeSectionType.fireDailyQuiz =>
          Uri.parse('https://fireopssim.com/daily-fire-quiz.html'),
        HomeSectionType.hazmatDailyQuiz =>
          Uri.parse('https://fireopssim.com/daily-hazmat-quiz.html'),
        HomeSectionType.districtMappingAcademy =>
          Uri.parse('https://fireopssim.com/district-mapping-academy.html'),
        _ => null,
      };

  IconData get icon => switch (this) {
        HomeSectionType.shiftCalendar => Icons.calendar_month_outlined,
        HomeSectionType.goal => Icons.flag_outlined,
        HomeSectionType.nextStep => Icons.auto_awesome_outlined,
        HomeSectionType.needsAttention => Icons.notifications_active_outlined,
        HomeSectionType.careerSnapshot => Icons.insights_outlined,
        HomeSectionType.jobSearch => Icons.work_outline_rounded,
        HomeSectionType.dailyQuiz => Icons.medical_services_outlined,
        HomeSectionType.fireDailyQuiz => Icons.local_fire_department_outlined,
        HomeSectionType.hazmatDailyQuiz => Icons.warning_amber_rounded,
        HomeSectionType.districtMappingAcademy => Icons.map_outlined,
        HomeSectionType.trainingIdeas => Icons.school_outlined,
        HomeSectionType.department => Icons.apartment_outlined,
      };
}

class HomeSectionPreference {
  final HomeSectionType type;
  final bool visible;

  const HomeSectionPreference({required this.type, required this.visible});

  HomeSectionPreference copyWith({bool? visible}) => HomeSectionPreference(
        type: type,
        visible: visible ?? this.visible,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'visible': visible,
      };

  static HomeSectionPreference? fromJson(Map<String, dynamic> json) {
    final rawType = json['type'] as String?;
    if (rawType == null) return null;
    HomeSectionType type;
    try {
      type = HomeSectionType.values.byName(rawType);
    } catch (_) {
      return null;
    }
    return HomeSectionPreference(
      type: type,
      visible: json['visible'] is bool ? json['visible'] as bool : true,
    );
  }
}
