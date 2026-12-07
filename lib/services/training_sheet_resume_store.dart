import 'package:firepath/services/department_link_store.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps only an ID. A stored ID never grants access or supplies class data.
class TrainingSheetResumeStore {
  static final revision = ValueNotifier<int>(0);

  static String scope(String departmentId, String userId) =>
      'fireops.trainingSheetResume.v1.${Uri.encodeComponent(departmentId)}.${Uri.encodeComponent(userId)}';

  static String scopeFor(DepartmentLink link) =>
      scope(link.departmentId, link.userId);

  static Future<String?> load(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> remember(String key, String classId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(key) == classId) return;
      if (await prefs.setString(key, classId)) revision.value++;
    } catch (_) {
      // A shortcut must not interfere with opening a training record.
    }
  }
}

/// Reuse the current instructor attention data, never a stale stored title.
InstructorTrainingAttention? selectTrainingSheetToResume(
  Iterable<InstructorTrainingAttention> sheets,
  String? rememberedId,
) {
  final actionable = sheets.where(
    (sheet) =>
        sheet.id.isNotEmpty &&
        !(sheet.status == 'COMPLETE' && sheet.rmsStatus == 'RMS_ENTERED'),
  );
  for (final sheet in actionable) {
    if (sheet.id == rememberedId) return sheet;
  }
  return actionable.firstOrNull;
}
