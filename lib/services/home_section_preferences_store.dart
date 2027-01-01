import 'package:flutter/foundation.dart';

import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/services/local_store.dart';

class HomeSectionPreferencesStore {
  static const String _storageKey = 'fireops.homeSections.v1';
  final LocalStore _store;

  HomeSectionPreferencesStore({LocalStore? store})
      : _store = store ?? LocalStore();

  static const List<HomeSectionPreference> defaults = [
    HomeSectionPreference(type: HomeSectionType.shiftCalendar, visible: true),
    HomeSectionPreference(type: HomeSectionType.goal, visible: true),
    HomeSectionPreference(type: HomeSectionType.nextStep, visible: true),
    HomeSectionPreference(type: HomeSectionType.dailyQuiz, visible: true),
    HomeSectionPreference(type: HomeSectionType.fireDailyQuiz, visible: true),
    HomeSectionPreference(type: HomeSectionType.hazmatDailyQuiz, visible: true),
    HomeSectionPreference(type: HomeSectionType.districtMappingAcademy, visible: true),
    HomeSectionPreference(
      type: HomeSectionType.needsAttention,
      visible: true,
    ),
    HomeSectionPreference(
      type: HomeSectionType.careerSnapshot,
      visible: false,
    ),
    HomeSectionPreference(type: HomeSectionType.jobSearch, visible: false),
    HomeSectionPreference(type: HomeSectionType.trainingIdeas, visible: true),
    HomeSectionPreference(type: HomeSectionType.department, visible: false),
  ];

  // Only migrate untouched prior defaults. Custom visibility or order is preserved.
  static const _previousDefaultOrder = [
    HomeSectionType.shiftCalendar,
    HomeSectionType.goal,
    HomeSectionType.nextStep,
    HomeSectionType.needsAttention,
    HomeSectionType.careerSnapshot,
    HomeSectionType.jobSearch,
    HomeSectionType.dailyQuiz,
    HomeSectionType.fireDailyQuiz,
    HomeSectionType.hazmatDailyQuiz,
    HomeSectionType.districtMappingAcademy,
    HomeSectionType.trainingIdeas,
    HomeSectionType.department,
  ];

  static bool _wasUntouchedDefault(List<HomeSectionPreference> items) {
    final visibility = {for (final item in defaults) item.type: item.visible};
    // Exact untouched historical defaults before either shift calendar (#230)
    // or the additional shortcuts (#231) are safe to migrate too.
    const additions = {
      HomeSectionType.fireDailyQuiz,
      HomeSectionType.hazmatDailyQuiz,
      HomeSectionType.districtMappingAcademy,
    };
    for (final includesShift in [true, false]) {
      for (final includesShortcuts in [true, false]) {
        final order = _previousDefaultOrder.where((type) =>
          (includesShift || type != HomeSectionType.shiftCalendar) &&
          (includesShortcuts || !additions.contains(type)),
        ).toList();
        if (items.length != order.length) continue;
        var matches = true;
        for (var i = 0; i < items.length; i++) {
          if (items[i].type != order[i] || items[i].visible != visibility[items[i].type]) {
            matches = false;
            break;
          }
        }
        if (matches) return true;
      }
    }
    return false;
  }

  Future<List<HomeSectionPreference>> load() async {
    try {
      final raw = await _store.loadJsonList(_storageKey);
      if (raw.isEmpty) return List<HomeSectionPreference>.from(defaults);

      final parsed = <HomeSectionPreference>[];
      final seen = <HomeSectionType>{};
      for (final item in raw) {
        final preference = HomeSectionPreference.fromJson(item);
        if (preference != null && seen.add(preference.type)) {
          parsed.add(preference);
        }
      }
      if (_wasUntouchedDefault(parsed)) return List<HomeSectionPreference>.from(defaults);
      for (final fallback in defaults) {
        if (!seen.add(fallback.type)) continue;
        if (fallback.type == HomeSectionType.shiftCalendar) {
          parsed.insert(0, fallback);
          continue;
        }
        // Insert new training shortcuts immediately after the previous
        // shortcut if present, without reordering any existing preferences.
        final previous = switch (fallback.type) {
          HomeSectionType.fireDailyQuiz => HomeSectionType.dailyQuiz,
          HomeSectionType.hazmatDailyQuiz => HomeSectionType.fireDailyQuiz,
          HomeSectionType.districtMappingAcademy => HomeSectionType.hazmatDailyQuiz,
          _ => null,
        };
        final previousIndex = parsed.indexWhere((item) => item.type == previous);
        if (previous != null && previousIndex >= 0) {
          parsed.insert(previousIndex + 1, fallback);
        } else {
          parsed.add(fallback);
        }
      }
      return parsed;
    } catch (error) {
      debugPrint('HomeSectionPreferencesStore.load failed: $error');
      return List<HomeSectionPreference>.from(defaults);
    }
  }

  Future<bool> save(List<HomeSectionPreference> preferences) async {
    try {
      return await _store.saveJsonChecked(
        _storageKey,
        preferences.map((item) => item.toJson()).toList(),
      );
    } catch (error) {
      debugPrint('HomeSectionPreferencesStore.save failed: $error');
      return false;
    }
  }
}
