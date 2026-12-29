import 'package:flutter_test/flutter_test.dart';
import 'package:firepath/models/certification.dart';
import 'package:firepath/models/shift_calendar.dart';
import 'package:firepath/services/responder_roadmap_api.dart';

void main() {
  test('rotations cross DST, calendar years and dates before the anchor', () {
    final rotation = PersonalShiftRotation(anchor: DateTime(2026, 12, 29), pattern: '110000');
    expect(rotation.onDuty(DateTime(2026, 12, 23)), isTrue);
    expect(rotation.onDuty(DateTime(2026, 12, 28)), isFalse);
    expect(rotation.onDuty(DateTime(2026, 12, 30)), isTrue);
    expect(rotation.nextDuty(DateTime(2026, 12, 31)), DateTime.utc(2027, 1, 4));
    final dst = PersonalShiftRotation(anchor: DateTime(2027, 3, 13), pattern: '100');
    expect(dst.onDuty(DateTime(2027, 3, 16)), isTrue);
    expect(PersonalShiftRotation.fromJson(rotation.toJson())!.pattern, '110000');
    expect(PersonalShiftRotation.validPattern('111'), isFalse);
  });

  test('active certification and incomplete assignments appear on civil deadline dates', () {
    final cert = Certification.empty(id: 'cert').copyWith(name: 'EMT', expirationDate: DateTime.utc(2027, 1, 4));
    final excluded = cert.copyWith(doesNotExpire: true);
    final deleted = cert.copyWith(deletedAt: DateTime(2026, 12, 1));
    DepartmentTaskBookAssignment assignment(String id, String status, int progress, String? due) =>
        DepartmentTaskBookAssignment.fromJson({'id': id, 'taskBookTitle': id, 'status': status, 'progress': progress, 'dueDate': due});
    final items = calendarDeadlines([cert, excluded, deleted], [
      assignment('Active', 'IN_PROGRESS', 50, '2027-01-04T00:00:00Z'),
      assignment('Complete', 'COMPLETE', 100, '2027-01-04'),
      assignment('Undated', 'IN_PROGRESS', 0, null),
    ]);
    expect(items.map((x) => x.id).toSet(), {'cert', 'Active'});
    expect(items.every((x) => x.day == DateTime.utc(2027, 1, 4)), isTrue);
  });
}
