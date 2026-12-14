import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:firepath/services/responder_roadmap_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{
      'fireops.responderRoadmap.token.v1': 'qa-isolated-token',
    });
  });

  final observedBatch = <Map<String, dynamic>>[
    for (var index = 0; index < 10; index++)
      <String, dynamic>{
        'enrollmentId': 'member-${index + 1}',
        'result': index < 8 ? 'PASS' : (index == 8 ? 'FAIL' : 'NEEDS_REMEDIATION'),
        'notes': index < 8 ? '' : 'Individual remediation',
        'expectedUpdatedAt': null,
      },
  ];

  test('closeout sends PATCH with actual times and narrative', () async {
    String? method;
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      method = request.method;
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      expect(request.url.path, '/api/v1/app/training-sheets/class-10/documentation');
      return http.Response(jsonEncode(<String, dynamic>{
        'data': <String, dynamic>{
          'id': 'class-10',
          'startsAt': '2026-10-23T14:00:00.000Z',
          'endsAt': '2026-10-23T16:00:00.000Z',
          'trainingCategory': 'EMS',
          'trainingSheetTemplateId': 'ems-template-1',
          'ceComponentId': 'ce-component-1',
          'templateName': 'EMS Continuing Education',
          'creditHours': 2.0,
          'ceCredits': [{'category': 'Patient Assessment', 'hours': 1.5}],
          'notes': 'Ten-member training. RMS code EMS-TRAIN',
          'location': 'Training station',
          'status': 'ACTIVE',
        },
      }), 200);
    });
    final api = ResponderRoadmapApi(client: client);
    final result = await api.updateTrainingSheetDocumentation(
      'class-10',
      startsAt: DateTime.utc(2026, 10, 23, 14),
      endsAt: DateTime.utc(2026, 10, 23, 16),
      notes: 'Ten-member training. RMS code EMS-TRAIN',
      location: 'Training station',
      trainingCategory: 'EMS',
      trainingSheetTemplateId: 'ems-template-1',
      creditHours: 2.0,
      ceCredits: const {'Patient Assessment': 1.5},
    );
    expect(method, 'PATCH');
    expect(sent?['creditHours'], 2.0);
    expect(sent?['endsAt'], '2026-10-23T16:00:00.000Z');
    expect(sent?['trainingCategory'], 'EMS');
    expect(sent?['trainingSheetTemplateId'], 'ems-template-1');
    expect(result.trainingCategory, 'EMS');
    expect(result.trainingSheetTemplateId, 'ems-template-1');
    expect(result.ceComponentId, 'ce-component-1');
    expect(result.templateName, 'EMS Continuing Education');
    expect(result.ceCredits.single['category'], 'Patient Assessment');
    expect(result.endsAt, isNotNull);
    expect(result.notes, contains('EMS-TRAIN'));
  });

  test('closeout reloads and verifies fields after a partial PATCH response', () async {
    final methods = <String>[];
    final client = MockClient((request) async {
      methods.add(request.method);
      if (request.method == 'PATCH') {
        expect(request.url.path,
            '/api/v1/app/training-sheets/class-11/documentation');
        return http.Response('{"data":{"saved":true}}', 200);
      }
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/app/training-sheets/class-11');
      return http.Response(jsonEncode(<String, dynamic>{
        'data': <String, dynamic>{
          'id': 'class-11',
          'startsAt': '2026-10-23T14:00:00.000Z',
          'endsAt': '2026-10-23T15:30:00.000Z',
          'trainingCategory': 'EMS',
          'creditHours': 1.5,
          'ceCredits': [{'category': 'Patient Assessment', 'hours': 1.5}],
          'notes': 'Class description',
          'location': 'Station 181',
          'status': 'ACTIVE',
        },
      }), 200);
    });

    final api = ResponderRoadmapApi(client: client);
    final result = await api.updateTrainingSheetDocumentation(
      'class-11',
      startsAt: DateTime.utc(2026, 10, 23, 14),
      endsAt: DateTime.utc(2026, 10, 23, 15, 30),
      notes: 'Class description',
      location: 'Station 181',
      trainingCategory: 'EMS',
      creditHours: 1.5,
      ceCredits: const {'Patient Assessment': 1.5},
    );

    expect(methods, ['PATCH', 'GET']);
    expect(result.endsAt, DateTime.utc(2026, 10, 23, 15, 30));
    expect(result.notes, 'Class description');
    expect(result.location, 'Station 181');
    expect(result.trainingCategory, 'EMS');
    expect(result.ceCredits.single['category'], 'Patient Assessment');
    expect(result.creditHours, 1.5);
  });

  test('a mismatched category response reloads the saved canonical record', () async {
    final methods = <String>[];
    final client = MockClient((request) async {
      methods.add(request.method);
      if (request.method == 'PATCH') {
        return http.Response(jsonEncode(<String, dynamic>{
          'data': <String, dynamic>{
            'id': 'class-12',
            'startsAt': '2026-10-23T14:00:00.000Z',
            'endsAt': '2026-10-23T15:30:00.000Z',
            'trainingCategory': 'COMPANY',
            'creditHours': 1.5,
            'ceCredits': [{'category': 'Patient Assessment', 'hours': 1.5}],
            'notes': 'Class description',
            'location': 'Station 181',
          },
        }), 200);
      }
      return http.Response(jsonEncode(<String, dynamic>{
        'data': <String, dynamic>{
          'id': 'class-12',
          'startsAt': '2026-10-23T14:00:00.000Z',
          'endsAt': '2026-10-23T15:30:00.000Z',
          'trainingCategory': 'EMS',
          'creditHours': 1.5,
          'ceCredits': [{'category': 'Patient Assessment', 'hours': 1.5}],
          'notes': 'Class description',
          'location': 'Station 181',
        },
      }), 200);
    });

    final result = await ResponderRoadmapApi(client: client)
        .updateTrainingSheetDocumentation(
      'class-12',
      startsAt: DateTime.utc(2026, 10, 23, 14),
      endsAt: DateTime.utc(2026, 10, 23, 15, 30),
      notes: 'Class description',
      location: 'Station 181',
      trainingCategory: 'EMS',
      creditHours: 1.5,
      ceCredits: const {'Patient Assessment': 1.5},
    );

    expect(methods, ['PATCH', 'GET']);
    expect(result.trainingCategory, 'EMS');
    expect(result.ceCredits.single['category'], 'Patient Assessment');
  });

  test('evaluation setup sends a saved dashboard grading system', () async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/app/training-sheets/class-13/evaluation-setup');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode(<String, dynamic>{
        'data': <String, dynamic>{
          'id': 'class-13',
          'title': 'Call Review Training',
          'status': 'ACTIVE',
          'gradingConfig': <String, dynamic>{},
          'customFields': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'result',
              'label': 'Student result',
              'type': 'PASS_FAIL',
              'required': true,
            },
          ],
        },
      }), 200);
    });

    final result = await ResponderRoadmapApi(client: client).updateClassEvaluationSetup(
      classId: 'class-13',
      gradingComponentId: 'grading-pass-fail',
    );

    expect(sent, <String, dynamic>{'gradingComponentId': 'grading-pass-fail'});
    expect(result.customFields.single['type'], 'PASS_FAIL');
  });

  test('evaluation setup sends a prebuilt training system as grading', () async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/app/training-sheets/class-13/evaluation-setup');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode(<String, dynamic>{
        'data': <String, dynamic>{
          'id': 'class-13',
          'title': 'Call Review Training',
          'status': 'ACTIVE',
          'gradingConfig': <String, dynamic>{},
          'customFields': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'grade-letter_grade',
              'label': 'Letter Grade',
              'type': 'LETTER_GRADE',
              'required': true,
            },
          ],
        },
      }), 200);
    });

    final result = await ResponderRoadmapApi(client: client).updateClassEvaluationSetup(
      classId: 'class-13',
      prebuiltTrainingSystemId: 'LETTER_GRADE',
    );

    expect(sent, <String, dynamic>{'prebuiltTrainingSystemId': 'LETTER_GRADE'});
    expect(result.customFields.single['type'], 'LETTER_GRADE');
  });

  test('ten-member offline batch is stored and replayed with expected revisions', () async {
    var online = false;
    var submitted = 0;
    final client = MockClient((request) async {
      if (!online) throw const SocketException('offline');
      submitted++;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/app/training-sheets/class-10/skills/batch');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final results = body['results'] as List<dynamic>;
      expect(results.length, 10);
      expect(results.every((value) =>
          (value as Map<String, dynamic>).containsKey('expectedUpdatedAt')), isTrue);
      expect(results.where((value) => (value as Map)['result'] == 'PASS').length, 8);
      expect(results.where((value) => (value as Map)['result'] == 'FAIL').length, 1);
      return http.Response('{"data":{"id":"class-10","status":"ACTIVE"}}', 200);
    });
    final api = ResponderRoadmapApi(client: client);
    final queued = await api.recordClassSkillBatchDurable(
      classId: 'class-10', requirementId: 'skill-1', results: observedBatch,
    );
    expect(queued.queued, isTrue);
    expect(queued.detail, isNull);
    expect(await api.pendingSkillMutationCountForClass('class-10'), 1);
    online = true;
    expect(await api.retryPendingClassMutations(), 1);
    expect(submitted, 1);
    expect(await api.pendingSkillMutationCountForClass('class-10'), 0);
    expect(await api.retryPendingClassMutations(), 0);
    expect(submitted, 1);
  });

  test('offline conflict is preserved for instructor review, never auto-overwritten', () async {
    var online = false;
    var attempts = 0;
    final client = MockClient((request) async {
      if (!online) throw const SocketException('offline');
      attempts++;
      return http.Response('{"error":"Skill results have changed. Refresh and reconcile."}', 409);
    });
    final api = ResponderRoadmapApi(client: client);
    final queued = await api.recordClassSkillBatchDurable(
      classId: 'class-10', requirementId: 'skill-1', results: observedBatch,
    );
    expect(queued.queued, isTrue);
    online = true;
    expect(await api.retryPendingClassMutations(), 0);
    expect(attempts, 1);
    expect(await api.pendingSkillConflictCountForClass('class-10'), 1);
    expect(await api.retryPendingClassMutations(), 0);
    expect(attempts, 1, reason: '409 conflict must not replay repeatedly');
    final rows = await api.pendingSkillMutationsForClass('class-10');
    expect(rows.single['syncStatus'], 'CONFLICT');
    expect((rows.single['results'] as List).length, 10);
    await api.discardReviewedSkillMutation('class-10', rows.single['key'] as String);
    expect(await api.pendingSkillMutationCountForClass('class-10'), 0);
  });

  test('unversioned skill batch is rejected before any network request', () async {
    var requests = 0;
    final api = ResponderRoadmapApi(client: MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    }));
    await expectLater(
      api.recordClassSkillBatchDurable(
        classId: 'class-10',
        results: <Map<String, dynamic>>[
          <String, dynamic>{'enrollmentId': 'member-1', 'result': 'PASS'},
        ],
      ),
      throwsA(isA<ResponderRoadmapApiException>()),
    );
    expect(requests, 0);
    expect(await api.pendingSkillMutationCountForClass('class-10'), 0);
  });

  group('Repeat Training drafts', () {
    final repeatStart = DateTime.parse('2026-12-08T13:30:00-07:00');

    test('copies known setup only and opens the draft returned by the server', () async {
      final source = DepartmentClassDetail.fromJson({
        'id': 'old-sheet',
        'title': 'CPR practical',
        'classType': 'CPR',
        'trainingCategory': 'EMS',
        'checklistVersionId': 'source-checklist',
        'trainingSheetTemplateId': 'sheet-template',
        'gradingComponentId': 'grading-component',
        'ceComponentId': 'ce-component',
        'creditHours': 2.5,
        'location': 'Station 181',
        'station': '181',
        'shift': 'A',
        'notes': 'Old closeout narrative and signatures',
        'startsAt': '2026-11-01T13:30:00.000Z',
        'endsAt': '2026-11-01T16:00:00.000Z',
        'status': 'COMPLETE',
        'rmsStatus': 'RMS_ENTERED',
        'rmsReference': 'old-signature',
        'registrationEnabled': true,
        'registrationToken': 'old-qr',
        'instructorApprovedAt': '2026-11-01T16:15:00.000Z',
        'proctors': [{'userId': 'staff-1', 'name': 'Instructor'}],
        'roster': [{'id': 'old-student', 'attendance': 'PRESENT', 'writtenScore': 100}],
        'stations': [{
          'id': 'old-station',
          'checklistVersionId': 'station-checklist',
          'title': 'Infant CPR',
          'proctorUserId': 'staff-2',
          'proctorName': 'Evaluator',
          'results': [{'id': 'old-grade', 'status': 'PASS'}],
        }],
      });
      var requests = 0;
      final api = ResponderRoadmapApi(client: MockClient((request) async {
        requests++;
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/classes/quick-draft');
        expect(jsonDecode(request.body), {
          'title': 'CPR practical',
          'startsAt': '2026-12-08T20:30:00.000Z',
          'classType': 'CPR',
          'trainingCategory': 'EMS',
          'checklistVersionId': 'source-checklist',
          'trainingSheetTemplateId': 'sheet-template',
          'gradingComponentId': 'grading-component',
          'ceComponentId': 'ce-component',
          'creditHours': 2.5,
          'location': 'Station 181',
          'station': '181',
          'shift': 'A',
          'proctorUserIds': ['staff-1'],
          'selfRegistration': false,
          'stations': [{
            'checklistVersionId': 'station-checklist',
            'title': 'Infant CPR',
            'proctorUserId': 'staff-2',
          }],
        });
        return http.Response('{"data":{"id":"new-sheet","status":"DRAFT"}}', 201);
      }));
      final draft = await api.repeatTrainingSheet(source, startsAt: repeatStart);
      expect(draft.id, 'new-sheet');
      expect(draft.status, 'DRAFT');
      expect(requests, 1, reason: 'The successful POST already returns the draft');
    });

    test('resolves the exact published checklist when detail omits its ID', () async {
      final source = DepartmentClassDetail.fromJson({
        'title': 'Driver skills',
        'checklistTitle': 'Driver Operator',
        'checklistVersion': '2.0',
      });
      final paths = <String>[];
      final api = ResponderRoadmapApi(client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.method == 'GET') {
          expect(request.url.path, '/api/v1/classes/setup');
          return http.Response(jsonEncode({'data': {'checklists': [
            {'id': 'never-choose-newest', 'title': 'Driver Operator', 'version': '3.0'},
            {'id': 'same-title-and-version', 'title': 'Driver Operator', 'version': '2.0'},
          ]}}), 200);
        }
        expect(jsonDecode(request.body)['checklistVersionId'], 'same-title-and-version');
        return http.Response('{"data":{"id":"new-sheet"}}', 201);
      }));
      await api.repeatTrainingSheet(source, startsAt: repeatStart);
      expect(paths, ['/api/v1/classes/setup', '/api/v1/classes/quick-draft']);
    });

    test('does not silently drop an unavailable source checklist', () async {
      final source = DepartmentClassDetail.fromJson({
        'title': 'Driver skills',
        'checklistTitle': 'Driver Operator',
        'checklistVersion': '2.0',
      });
      var posted = false;
      final api = ResponderRoadmapApi(client: MockClient((request) async {
        if (request.method == 'POST') posted = true;
        return http.Response('{"data":{"checklists":[]}}', 200);
      }));
      await expectLater(
        api.repeatTrainingSheet(source, startsAt: repeatStart),
        throwsA(isA<ResponderRoadmapApiException>().having(
          (error) => error.toString(), 'message', contains('original checklist'),
        )),
      );
      expect(posted, isFalse);
    });

    test('rejects a skills repeat when the original version is missing', () async {
      final source = DepartmentClassDetail.fromJson({
        'title': 'Driver skills',
        'checklistTitle': 'Driver Operator',
      });
      var requests = 0;
      final api = ResponderRoadmapApi(client: MockClient((request) async {
        requests++;
        return http.Response('{"data":{"id":"unexpected"}}', 201);
      }));
      await expectLater(
        api.repeatTrainingSheet(source, startsAt: repeatStart),
        throwsA(isA<ResponderRoadmapApiException>().having(
          (error) => error.toString(), 'message', contains('version is missing'),
        )),
      );
      expect(requests, 0);
    });

    test('attendance-only repeats keep the roster empty and QR off without a lookup', () async {
      final source = DepartmentClassDetail.fromJson({
        'title': 'Company drill',
        'checklistTitle': 'Attendance-only training',
        'checklistVersion': '1.0',
      });
      final api = ResponderRoadmapApi(client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/classes/quick-draft');
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload.containsKey('checklistVersionId'), isFalse);
        expect(payload.containsKey('membershipIds'), isFalse);
        expect(payload['proctorUserIds'], isEmpty);
        expect(payload['selfRegistration'], isFalse);
        return http.Response('{"data":{"id":"new-sheet"}}', 201);
      }));
      expect((await api.repeatTrainingSheet(source, startsAt: repeatStart)).id, 'new-sheet');
    });

    test('ordinary creation still uses the standard route and selected roster', () async {
      final paths = <String>[];
      final api = ResponderRoadmapApi(client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.method == 'POST') {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          expect(payload['membershipIds'], ['member-1']);
          expect(payload['selfRegistration'], isTrue);
          return http.Response('{"data":{"id":"normal-sheet"}}', 201);
        }
        expect(request.url.queryParameters['view'], 'mine');
        return http.Response('{"data":[{"id":"normal-sheet"}]}', 200);
      }));
      final sheet = await api.createTrainingSheet(
        title: 'Ordinary class',
        startsAt: repeatStart.toUtc().toIso8601String(),
        membershipIds: ['member-1'],
      );
      expect(sheet.id, 'normal-sheet');
      expect(paths, ['/api/v1/classes', '/api/v1/classes']);
    });
  });
}
