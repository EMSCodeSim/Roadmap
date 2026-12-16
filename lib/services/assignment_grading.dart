class AssignmentGradeField {
  final String id;
  final String label;
  final String type;
  final bool required;
  final num? minimum;

  const AssignmentGradeField({
    required this.id,
    required this.label,
    required this.type,
    required this.required,
    this.minimum,
  });

  List<String>? get choices => switch (type) {
    'PASS_FAIL' => const ['PASS', 'FAIL'],
    'LETTER_GRADE' => const [
      'A+',
      'A',
      'A-',
      'B+',
      'B',
      'B-',
      'C+',
      'C',
      'C-',
      'D+',
      'D',
      'D-',
      'F',
    ],
    'CHECKBOX' => const ['YES', 'NO'],
    _ => null,
  };

  bool get isNumeric => ['NUMBER', 'PERCENT', 'SCORE_1_10'].contains(type);

  factory AssignmentGradeField.fromJson(Map<dynamic, dynamic> json) =>
      AssignmentGradeField(
        id: (json['id'] as String?) ?? '',
        label: (json['label'] as String?) ?? '',
        type: (json['type'] as String?) ?? '',
        required: json['required'] == true,
        minimum: json['minimum'] as num?,
      );

  String? validate(String input, {required bool approving}) {
    final value = input.trim();
    if (value.isEmpty) {
      return approving && required ? 'Enter $label before approving.' : null;
    }
    final score = isNumeric ? num.tryParse(value) : null;
    final validNumber =
        score != null &&
        score.isFinite &&
        (type != 'PERCENT' || (score >= 0 && score <= 100)) &&
        (type != 'SCORE_1_10' ||
            (score >= 1 && score <= 10 && score.truncate() == score));
    if (value.length > 500 ||
        (isNumeric && !validNumber) ||
        (choices?.contains(value) == false)) {
      return 'Enter a valid value for $label.';
    }
    final passMark = minimum;
    if (approving &&
        ((type == 'PASS_FAIL' && value == 'FAIL') ||
            (type == 'LETTER_GRADE' && value == 'F') ||
            (passMark != null && score != null && score < passMark))) {
      return '$label did not pass. Use Return for correction instead.';
    }
    return null;
  }

  String display(String value) => type == 'PERCENT' ? '$value%' : value;
}

class AssignmentGrading {
  final String name;
  final List<AssignmentGradeField> fields;

  const AssignmentGrading(this.name, this.fields);

  static AssignmentGrading? fromJson(Object? raw) {
    if (raw is! Map || raw['fields'] is! List) return null;
    final fields = (raw['fields'] as List)
        .whereType<Map>()
        .map(AssignmentGradeField.fromJson)
        .where((field) => field.id.isNotEmpty && field.label.isNotEmpty)
        .toList(growable: false);
    return fields.isEmpty
        ? null
        : AssignmentGrading((raw['name'] as String?) ?? 'Assignment', fields);
  }
}

class AssignmentRecordedGrade {
  final String reviewer;
  final Map<String, String> values;

  const AssignmentRecordedGrade(this.reviewer, this.values);

  static List<AssignmentRecordedGrade> fromAttempts(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((attempt) {
          final grades = attempt['gradingValues'];
          final values = <String, String>{};
          if (grades is Map) {
            for (final entry in grades.entries) {
              final key = entry.key;
              final value = entry.value;
              if (key is String && value is String) values[key] = value;
            }
          }
          return AssignmentRecordedGrade(
            (attempt['evaluatorName'] as String?) ?? 'Evaluator',
            values,
          );
        })
        .where((attempt) => attempt.values.isNotEmpty)
        .toList(growable: false);
  }
}
