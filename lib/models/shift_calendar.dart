import 'package:firepath/models/certification.dart';
import 'package:firepath/services/responder_roadmap_api.dart';

/// Calendar-day values are civil dates, not instants. UTC is used solely for
/// arithmetic so daylight-saving transitions cannot move a rotation by a day.
DateTime shiftDay(DateTime value) => DateTime.utc(value.year, value.month, value.day);

class PersonalShiftRotation {
  static const patterns = <String, String>{
    '24/48': '100',
    '48/96': '110000',
    '24/72': '1000',
    'Kelly (3/4)': '101010000',
    '12-hour 2-2-3': '11001110011000',
  };
  final DateTime anchor;
  final String pattern;
  const PersonalShiftRotation({required this.anchor, required this.pattern});

  static bool validPattern(String value) =>
      RegExp(r'^[01]{2,60}$').hasMatch(value) && value.contains('0') && value.contains('1');

  bool onDuty(DateTime date) {
    if (!validPattern(pattern)) return false;
    final offset = shiftDay(date).difference(shiftDay(anchor)).inDays;
    return pattern[offset % pattern.length] == '1';
  }

  DateTime? nextDuty(DateTime from) {
    if (!validPattern(pattern)) return null;
    for (var i = 0; i < pattern.length; i++) {
      final date = shiftDay(from).add(Duration(days: i));
      if (onDuty(date)) return date;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {'anchor': shiftDay(anchor).toIso8601String(), 'pattern': pattern};

  static PersonalShiftRotation? fromJson(Map<String, dynamic>? json) {
    final anchor = DateTime.tryParse(json?['anchor']?.toString() ?? '');
    final pattern = json?['pattern']?.toString() ?? '';
    return anchor == null || !validPattern(pattern)
        ? null
        : PersonalShiftRotation(anchor: shiftDay(anchor), pattern: pattern);
  }
}

enum CalendarDeadlineKind { credential, assignment }

class CalendarDeadline {
  final DateTime day;
  final String title;
  final CalendarDeadlineKind kind;
  final String id;
  final DepartmentTaskBookAssignment? assignment;
  const CalendarDeadline({required this.day, required this.title, required this.kind,
    required this.id, this.assignment});
}

List<CalendarDeadline> calendarDeadlines(
  Iterable<Certification> certifications,
  Iterable<DepartmentTaskBookAssignment> assignments,
) {
  final items = <CalendarDeadline>[
    for (final cert in certifications)
      if (!cert.isDeleted && !cert.doesNotExpire && cert.expirationDate != null)
        CalendarDeadline(day: shiftDay(cert.expirationDate!), title: cert.name,
          kind: CalendarDeadlineKind.credential, id: cert.id),
    for (final assignment in assignments)
      if (assignment.dueDate != null &&
          !const {'COMPLETE', 'COMPLETED', 'CANCELLED', 'CANCELED', 'ARCHIVED'}
              .contains(assignment.status.toUpperCase()) &&
          (assignment.progress < 100 || assignment.pendingApproval > 0))
        CalendarDeadline(day: shiftDay(assignment.dueDate!), title: assignment.taskBookTitle,
          kind: CalendarDeadlineKind.assignment, id: assignment.id, assignment: assignment),
  ];
  items.sort((a, b) => a.day.compareTo(b.day));
  return items;
}
