import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:firepath/models/certification.dart';
import 'package:firepath/models/shift_calendar.dart';
import 'package:firepath/services/responder_roadmap_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('calendar assignment requests are member-scoped and refuse mismatched sessions', () async {
    FlutterSecureStorage.setMockInitialValues({'fireops.responderRoadmap.token.v1': 'test-token'});
    var assignmentCalls = 0;
    final api = ResponderRoadmapApi(client: MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer test-token');
      if (request.url.path.endsWith('/auth/me')) {
        return http.Response(jsonEncode({'data': {'userId': 'member-a', 'departmentId': 'department-a', 'membershipId': 'membership-a'}}), 200);
      }
      assignmentCalls++;
      return http.Response(jsonEncode({'data': [{'id': 'assignment-a', 'taskBookTitle': 'Pump operator', 'dueDate': '2027-01-04'}]}), 200);
    }));
    expect((await api.listCalendarAssignments(userId: 'member-a', departmentId: 'department-a')).single.id, 'assignment-a');
    await expectLater(api.listCalendarAssignments(userId: 'member-b', departmentId: 'department-a'), throwsA(isA<ResponderRoadmapApiException>()));
    expect(assignmentCalls, 1);
  });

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
