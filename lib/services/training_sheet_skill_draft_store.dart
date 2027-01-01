import 'dart:convert';

import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A selected result is not an official evaluation until explicitly submitted.
class TrainingSheetSkillDraft {
  const TrainingSheetSkillDraft({
    required this.enrollmentId,
    required this.requirementId,
    required this.result,
    required this.notes,
    required this.expectedUpdatedAt,
  });

  final String enrollmentId;
  final String requirementId;
  final String result;
  final String notes;
  final String? expectedUpdatedAt;

  Map<String, dynamic> toJson() => {
    'enrollmentId': enrollmentId,
    'requirementId': requirementId,
    'result': result,
    'notes': notes,
    'expectedUpdatedAt': expectedUpdatedAt,
  };

  factory TrainingSheetSkillDraft.fromJson(Map<String, dynamic> json) =>
      TrainingSheetSkillDraft(
        enrollmentId: json['enrollmentId'] as String,
        requirementId: json['requirementId'] as String,
        result: json['result'] as String,
        notes: json['notes'] as String,
        expectedUpdatedAt: json['expectedUpdatedAt'] as String?,
      );

  bool appliesTo(DepartmentClassDetail detail) =>
      !const {'COMPLETE', 'CANCELLED'}.contains(detail.status) &&
      detail.roster.any((member) =>
          member.id == enrollmentId && member.attendance == 'PRESENT') &&
      detail.sections.expand((section) => section.skills)
          .any((skill) => skill.id == requirementId);

  bool matchesRevision(DepartmentClassDetail detail) {
    final member = detail.roster.where((row) => row.id == enrollmentId).firstOrNull;
    if (member == null) return false;
    final current = member.results
        .where((row) => row.requirementId == requirementId).firstOrNull;
    // A result without a revision must not be silently overwritten.
    return current == null
        ? expectedUpdatedAt == null
        : current.updatedAt != null && current.updatedAt == expectedUpdatedAt;
  }
}

/// Stores only unfinished skill selections and their original revisions, using
/// the same protected storage as the API's offline submission queue. A draft is
/// never permission to open or modify a server record.
class TrainingSheetSkillDraftStore {
  const TrainingSheetSkillDraftStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  final FlutterSecureStorage _storage;

  static String key(String departmentId, String userId, String classId) =>
      'fireops.trainingSheetSkillDraft.v1.${Uri.encodeComponent(departmentId)}.${Uri.encodeComponent(userId)}.${Uri.encodeComponent(classId)}';

  Future<List<TrainingSheetSkillDraft>> load(String key) async {
    final raw = await _storage.read(key: key);
    if (raw == null) return [];
    final decoded = jsonDecode(raw) as List;
    return decoded.map((row) => TrainingSheetSkillDraft.fromJson(
        Map<String, dynamic>.from(row as Map))).toList();
  }

  Future<void> save(String key, Iterable<TrainingSheetSkillDraft> drafts) async {
    if (drafts.isEmpty) {
      await _storage.delete(key: key);
      return;
    }
    await _storage.write(
      key: key,
      value: jsonEncode(drafts.map((draft) => draft.toJson()).toList()),
    );
  }
}
