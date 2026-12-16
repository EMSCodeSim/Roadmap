import 'dart:convert';

import 'package:firepath/pages/department/department_review_page.dart';
import 'package:firepath/services/assignment_grading.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firepath/services/responder_roadmap_api.dart';

void main() {
  test('Assignment rubric requires grades and matches web score rules', () {
    final rubric = AssignmentGrading.fromJson({
      'fields': [
        {
          'id': 'a',
          'label': 'Letter',
          'type': 'LETTER_GRADE',
          'required': true,
        },
        {'id': 'b', 'label': 'Score', 'type': 'SCORE_1_10', 'required': true},
        {
          'id': 'c',
          'label': 'Quiz',
          'type': 'PERCENT',
          'required': true,
          'minimum': 80,
        },
        {'id': 'd', 'label': 'CCF', 'type': 'PERCENT', 'required': false},
      ],
    })!;
    expect(rubric.fields[0].validate('B+', approving: true), isNull);
    expect(rubric.fields[0].validate('F', approving: true), isNotNull);
    expect(rubric.fields[0].validate('F', approving: false), isNull);
    expect(rubric.fields[1].validate('7.5', approving: false), isNotNull);
    expect(rubric.fields[1].validate('', approving: true), isNotNull);
    expect(rubric.fields[2].validate('79', approving: true), isNotNull);
    expect(rubric.fields[2].validate('80', approving: true), isNull);
    expect(rubric.fields[3].validate('', approving: true), isNull);
    expect(AssignmentGrading.fromJson(null), isNull);
  });

  testWidgets(
    'Eval review records Assignment grades and blocks a failing grade',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'fireops.responderRoadmap.token.v1': 'fixture-token',
      });
      final posts = <Map<String, dynamic>>[];
      final api = ResponderRoadmapApi(
        client: MockClient((request) async {
          if (request.method == 'POST') {
            posts.add(jsonDecode(request.body) as Map<String, dynamic>);
          }
          return http.Response(
            jsonEncode({
              'data': request.url.path.endsWith('/classes')
                  ? []
                  : {'items': []},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final item = DepartmentReviewItem.fromJson({
        'id': 'grade-fixture',
        'memberName': 'QA Member',
        'requirementTitle': 'Grade fixture',
        'assignmentGrading': {
          'name': 'Percentage',
          'fields': [
            {
              'id': 'score',
              'label': 'Percent',
              'type': 'PERCENT',
              'required': true,
            },
            {
              'id': 'result',
              'label': 'Result',
              'type': 'PASS_FAIL',
              'required': true,
            },
          ],
        },
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<AppModeController>(
          create: (_) => _EvaluatorMode(),
          child: MaterialApp(
            home: DepartmentReviewPage(api: api, initialReviews: [item]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grade fixture').first);
      await tester.pumpAndSettle();
      expect(find.text('Percentage grades'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('assignment-grade-score')),
        '89',
      );
      final result = find.byKey(const ValueKey('assignment-grade-result'));
      Future<void> choose(String value) async {
        await tester.ensureVisible(result);
        await tester.tap(result);
        await tester.pumpAndSettle();
        await tester.tap(find.text(value).last);
        await tester.pumpAndSettle();
      }

      await choose('FAIL');
      final attest = find.text(
        'I verify this completion and electronic sign-off.',
      );
      await tester.ensureVisible(attest);
      await tester.tap(attest);
      final approve = find.text('Approve');
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(posts, isEmpty);
      expect(find.textContaining('Result did not pass.'), findsOneWidget);
      await choose('PASS');
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(posts.single['gradingValues'], {'score': '89', 'result': 'PASS'});
      expect(posts.single['attested'], true);
      expect(posts.single['stepResults'], []);
    },
  );

  group('ResponderRoadmap department task flow', () {
    test('parses accepted department join codes', () {
      final result = DepartmentCodeValidation.fromJson({
        'departmentName': 'North Metro Fire Rescue',
        'joinCode': 'NFR-4821',
        'approvalRequired': true,
      });

      expect(result.departmentName, 'North Metro Fire Rescue');
      expect(result.joinCode, 'NFR-4821');
    });

    test('parses pending account registration', () {
      final result = DepartmentRegistrationResult.fromJson({
        'departmentName': 'North Metro Fire Rescue',
        'approvalPending': true,
      });

      expect(result.departmentName, 'North Metro Fire Rescue');
      expect(result.approvalPending, isTrue);
    });

    test('parses evaluator review steps and critical failures', () {
      final item = DepartmentReviewItem.fromJson({
        'id': 'completion-1',
        'memberName': 'Taylor Member',
        'taskBookTitle': 'Firefighter I',
        'requirementTitle': 'Deploy attack line',
        'reviewStage': 'EVALUATOR',
        'evaluationSteps': [
          {'id': 'step-1', 'text': 'Select the correct hose line'},
        ],
        'criticalFailures': [
          {'id': 'failure-1', 'text': 'Fails to use required PPE'},
        ],
      });

      expect(item.memberName, 'Taylor Member');
      expect(item.evaluationSteps.single.text, 'Select the correct hose line');
      expect(item.criticalFailures.single.id, 'failure-1');
    });

    test('shows supervisor approval as a distinct pending stage', () {
      final requirement = DepartmentRequirement.fromJson({
        'id': 'req-1',
        'title': 'Pump Operations',
        'evaluatorSignOffRequired': true,
        'supervisorApprovalRequired': true,
        'repetitionsRequired': 1,
        'reviewStage': 'SUPERVISOR',
        'completion': {
          'status': 'SUBMITTED',
          'repetitionCount': 0,
          'memberNotes': 'Completed evolution',
        },
      });

      expect(requirement.isAwaitingReview, isTrue);
      expect(requirement.canSubmit, isFalse);
      expect(requirement.reviewLabel, 'Waiting for supervisor approval');
    });

    test('blocks submission and names unmet prerequisites', () {
      final requirement = DepartmentRequirement.fromJson({
        'id': 'req-2',
        'title': 'Emergency Driving',
        'repetitionsRequired': 1,
        'blockedByPrerequisites': true,
        'prerequisites': ['req-1'],
        'prerequisiteTitles': ['Apparatus Orientation'],
      });

      expect(requirement.blockedByPrerequisites, isTrue);
      expect(requirement.prerequisiteTitles, ['Apparatus Orientation']);
      expect(requirement.canSubmit, isFalse);
    });

    test('respects department setting that disables member notes', () {
      final requirement = DepartmentRequirement.fromJson({
        'id': 'req-3',
        'title': 'Knowledge Check',
        'memberNotesAllowed': false,
        'repetitionsRequired': 1,
      });

      expect(requirement.memberNotesAllowed, isFalse);
    });

    test(
      'partial approved repetitions remain available for the next attempt',
      () {
        final requirement = DepartmentRequirement.fromJson({
          'id': 'req-4',
          'title': 'Hydrant Evolution',
          'repetitionsRequired': 5,
          'completion': {
            'status': 'APPROVED',
            'repetitionCount': 2,
            'memberNotes': '',
          },
        });

        expect(requirement.repetitionCount, 2);
        expect(requirement.isFullyApproved, isFalse);
        expect(requirement.canSubmit, isTrue);
      },
    );

    test('final approved repetition closes the requirement', () {
      final requirement = DepartmentRequirement.fromJson({
        'id': 'req-5',
        'title': 'Hydrant Evolution',
        'repetitionsRequired': 5,
        'completion': {
          'status': 'APPROVED',
          'repetitionCount': 5,
          'memberNotes': '',
        },
      });

      expect(requirement.isFullyApproved, isTrue);
      expect(requirement.canSubmit, isFalse);
    });

    test(
      'returned work preserves correction instructions and reviewer identity',
      () {
        final requirement = DepartmentRequirement.fromJson({
          'id': 'req-6',
          'title': 'Patient Assessment',
          'repetitionsRequired': 1,
          'completion': {
            'status': 'RETURNED',
            'repetitionCount': 0,
            'correction': {
              'notes': 'Document a complete set of repeat vital signs.',
              'returnedByName': 'Jordan Evaluator',
              'returnedAt': '2026-09-04T16:30:00.000Z',
            },
          },
        });

        expect(requirement.canSubmit, isTrue);
        expect(
          requirement.correctionNotes,
          'Document a complete set of repeat vital signs.',
        );
        expect(requirement.returnedByName, 'Jordan Evaluator');
        expect(requirement.returnedAt, isNotNull);
      },
    );

    test('identifies a standalone training assignment', () {
      final assignment = DepartmentTaskBookAssignment.fromJson({
        'id': 'assignment-1',
        'taskBookTitle': 'Review airway protocol update',
        'assignmentKind': 'TRAINING_TASK',
      });

      expect(assignment.isSingleTask, isTrue);
    });

    test('parses durable inbox, action count, and server timestamp', () {
      final inbox = DepartmentInbox.fromJson({
        'unreadCount': 2,
        'serverTime': '2026-09-04T18:30:00.000Z',
        'items': [
          {
            'id': 'notice-1',
            'type': 'SUBMISSION_RETURNED',
            'title': 'Corrections required',
            'body': 'Repeat the hose deployment.',
            'createdAt': '2026-09-04T18:29:00.000Z',
            'pushStatus': 'SENT',
          },
        ],
        'needsAction': [
          {
            'id': 'completion-1',
            'kind': 'MEMBER_CORRECTION',
            'title': 'Deploy attack line',
            'subtitle': 'Firefighter I',
          },
        ],
      });

      expect(inbox.unreadCount, 2);
      expect(inbox.items.single.pushStatus, 'SENT');
      expect(inbox.needsAction.single.kind, 'MEMBER_CORRECTION');
      expect(inbox.serverTime, isNotNull);
    });

    test('parses the canonical department work queue', () {
      final queue = DepartmentWorkQueue.fromJson({
        'count': 1,
        'serverTime': '2026-10-14T01:00:00.000Z',
        'items': [
          {
            'id': 'evaluation:review-1',
            'kind': 'EVALUATION',
            'priority': 'HIGH',
            'title': 'Adult CPR',
            'reason': 'Taylor Member · Evaluator review required',
            'owner': 'Jordan Evaluator',
            'actionLabel': 'Review evaluation',
            'href': '/evaluate?focus=review-1',
            'targetId': 'review-1',
            'dueAt': '2026-10-13T18:00:00.000Z',
          },
        ],
      });

      expect(queue.count, 1);
      expect(queue.items.single.kind, 'EVALUATION');
      expect(queue.items.single.targetId, 'review-1');
      expect(queue.items.single.dueAt, isNotNull);
      expect(queue.serverTime, isNotNull);
    });

    test('parses the server-recorded submission receipt', () {
      final receipt = DepartmentSubmissionReceipt.fromJson({
        'receiptId': 'completion-1',
        'clientRequestId': 'submission-phone-1',
        'status': 'SUBMITTED',
        'recordedAt': '2026-09-04T18:30:00.000Z',
        'recordedByName': 'Taylor Member',
      });

      expect(receipt.clientRequestId, 'submission-phone-1');
      expect(receipt.recordedAt, isNotNull);
      expect(receipt.recordedByName, 'Taylor Member');
    });

    test('parses member-controlled certification sharing state', () {
      final sharing = DepartmentCertificationSharing.fromJson({
        'sharedSourceIds': ['cert-1', 'cert-2'],
        'serverTime': '2026-09-05T12:00:00.000Z',
      });

      expect(sharing.sharedSourceIds, {'cert-1', 'cert-2'});
      expect(sharing.serverTime, isNotNull);
    });

    test('ten-member Training Sheet preserves per-member outcomes and revisions across RMS stages', () {
      Map<String, dynamic> makeSheet(String rmsStatus) => <String, dynamic>{
        'id': 'qa-ten-member-class',
        'title': 'EMS Ten Member Training',
        'trainingCategory': 'EMS',
        'classType': 'GENERAL',
        'status': 'COMPLETE',
        'rmsStatus': rmsStatus,
        'startsAt': '2026-10-23T14:00:00.000Z',
        'endsAt': '2026-10-23T15:30:00.000Z',
        'creditHours': 1.5,
        'notes': 'Training narrative, RMS EMS-TRAIN',
        'instructorApprovedAt': '2026-10-23T16:00:00.000Z',
        'rmsEnteredAt': rmsStatus == 'RMS_ENTERED'
            ? '2026-10-23T16:30:00.000Z'
            : null,
        'sections': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'section-1',
            'title': 'Patient assessment',
            'skills': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'skill-1',
                'title': 'Primary assessment',
                'required': true,
              },
            ],
          },
        ],
        'roster': List<Map<String, dynamic>>.generate(
          10,
          (index) => <String, dynamic>{
            'id': 'enrollment-${index + 1}',
            'name': 'QA Member ${index + 1}',
            'attendance': 'PRESENT',
            'finalResult': index < 8
                ? 'PASS'
                : (index == 8 ? 'FAIL' : 'NEEDS_REMEDIATION'),
            'results': <Map<String, dynamic>>[
              <String, dynamic>{
                'requirementId': 'skill-1',
                'result': index < 8
                    ? 'PASS'
                    : (index == 8 ? 'FAIL' : 'NEEDS_REMEDIATION'),
                'notes': index >= 8 ? 'Individual remediation' : '',
                'updatedAt': '2026-10-23T15:15:00.000Z',
              },
            ],
          },
        ),
      };

      final awaiting = DepartmentClassDetail.fromJson(
        makeSheet('AWAITING_ENTRY'),
      );
      expect(awaiting.roster.length, 10);
      expect(awaiting.roster.map((member) => member.id).toSet().length, 10);
      expect(
        awaiting.roster.every((member) => member.attendance == 'PRESENT'),
        isTrue,
      );
      expect(
        awaiting.roster
            .where((member) => member.results.single.result == 'PASS')
            .length,
        8,
      );
      expect(
        awaiting.roster
            .where((member) => member.results.single.result == 'FAIL')
            .length,
        1,
      );
      expect(
        awaiting.roster
            .where(
              (member) => member.results.single.result == 'NEEDS_REMEDIATION',
            )
            .length,
        1,
      );
      expect(
        awaiting.roster.every(
          (member) => member.results.single.updatedAt != null,
        ),
        isTrue,
      );
      expect(awaiting.startsAt, isNotNull);
      expect(awaiting.endsAt, isNotNull);
      expect(awaiting.creditHours, 1.5);
      expect(awaiting.rmsStatus, 'AWAITING_ENTRY');
      expect(awaiting.rmsEnteredAt, isNull);
      expect(awaiting.instructorApprovedAt, isNotNull);

      final entered = DepartmentClassDetail.fromJson(makeSheet('RMS_ENTERED'));
      expect(entered.rmsStatus, 'RMS_ENTERED');
      expect(entered.rmsEnteredAt, isNotNull);
      expect(
        entered.roster.map((member) => member.results.single.result).toList(),
        awaiting.roster.map((member) => member.results.single.result).toList(),
      );
    });

    test('parses a proctor class roster and recorded skill result', () {
      final detail = DepartmentClassDetail.fromJson({
        'id': 'class-1',
        'title': 'CPR Skills Day',
        'classType': 'CPR',
        'checklistTitle': 'BLS Provider',
        'status': 'ACTIVE',
        'sections': [
          {
            'id': 'adult',
            'title': 'Adult CPR',
            'skills': [
              {
                'id': 'compressions',
                'title': 'Adult compressions',
                'required': true,
              },
            ],
          },
        ],
        'roster': [
          {
            'id': 'enrollment-1',
            'name': 'Taylor Member',
            'email': 'taylor@example.com',
            'attendance': 'PRESENT',
            'finalResult': 'PENDING',
            'results': [
              {
                'requirementId': 'compressions',
                'result': 'PASS',
                'evaluatorName': 'Jordan Proctor',
                'evaluatedAt': '2026-09-05T18:00:00.000Z',
              },
            ],
          },
        ],
      });

      expect(detail.sections.single.skills.single.required, isTrue);
      expect(detail.roster.single.attendance, 'PRESENT');
      expect(
        detail.roster.single.results.single.evaluatorName,
        'Jordan Proctor',
      );
    });
  });
}

class _EvaluatorMode extends AppModeController {
  @override
  String get role => 'EVALUATOR';
}
