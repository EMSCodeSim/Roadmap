import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:firepath/pages/department/department_review_page.dart';
import 'package:firepath/pages/department/department_task_book_page.dart';
import 'package:firepath/services/department_link_store.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/department_inbox_controller.dart';

Map<String, dynamic> requirement(String id, String title, {String? status, bool blocked = false}) =>
    <String, dynamic>{
      'id': id,
      'title': title,
      'memberNotesAllowed': true,
      'evaluatorSignOffRequired': true,
      'supervisorApprovalRequired': true,
      'blockedByPrerequisites': blocked,
      'prerequisiteTitles': ['Orientation'],
      'evaluationSteps': [
        {'id': 'step-1', 'text': 'Demonstrate sequence'},
      ],
      if (status != null)
        'completion': {
          'status': status,
          'repetitionCount': status == 'APPROVED' ? 1 : 0,
          if (status == 'RETURNED') 'correction': {'notes': 'Repeat the demonstration'},
        },
    };

DepartmentTaskBookAssignment book(List<Map<String, dynamic>> requirements) =>
    DepartmentTaskBookAssignment.fromJson({
      'id': 'book-1',
      'taskBookTitle': 'Training book',
      'totalRequired': requirements.length,
      'pendingApproval': requirements.where((r) => (r['completion'] as Map?)?['status'] == 'SUBMITTED').length,
      'sections': [
        {'id': 'section', 'title': 'Practice', 'requirements': requirements},
      ],
    });

class FakeApi extends ResponderRoadmapApi {
  Map<String, dynamic>? submission;
  Map<String, dynamic>? decision;
  int classReads = 0;
  final review = DepartmentReviewItem.fromJson({
    'id': 'completion-1',
    'memberName': 'Test Member',
    'taskBookTitle': 'Training book',
    'requirementTitle': 'Observe demonstration',
    'evaluationSteps': [{'id': 'step-1', 'text': 'Demonstrate sequence'}],
    'criticalFailures': [{'id': 'critical-1', 'text': 'Required safety check omitted'}],
  });

  @override
  Future<List<DepartmentEvaluator>> listEvaluators() async => const [
    DepartmentEvaluator(id: 'evaluator-1', name: 'Test Evaluator', role: 'EVALUATOR'),
  ];

  @override
  Future<List<Map<String, dynamic>>> getTrainingEvidence(String assignmentId) async => [
    {'id': 'evidence-1', 'requirementId': 'returned', 'classTitle': 'Training result'},
  ];

  @override
  Future<DepartmentSubmissionResult> submitRequirement({
    required String assignmentId,
    required String requirementId,
    String memberNotes = '',
    String evidenceDescription = '',
    String? evidenceType,
    String? clientRequestId,
    String? evaluatorId,
    List<String> checkedStepIds = const [],
    bool memberAttested = false,
    String? classSkillResultId,
  }) async {
    submission = {
      'assignment': assignmentId,
      'requirement': requirementId,
      'notes': memberNotes,
      'evidence': evidenceDescription,
      'evaluator': evaluatorId,
      'steps': checkedStepIds,
      'attested': memberAttested,
      'classResult': classSkillResultId,
    };
    return DepartmentSubmissionResult(
      assignment: book([requirement('returned', 'Returned requirement', status: 'SUBMITTED')]),
      receipt: DepartmentSubmissionReceipt.fromJson({
        'receiptId': 'receipt-1', 'status': 'SUBMITTED',
      }),
    );
  }

  @override
  Future<List<DepartmentReviewItem>> listReviewQueue() async =>
      decision == null ? [review] : [];

  @override
  Future<List<DepartmentClassSummary>> listClasses() async {
    classReads++;
    throw const ResponderRoadmapApiException('Roster unavailable', statusCode: 403);
  }

  @override
  Future<void> reviewSignOff({
    required String completionId,
    required String result,
    required String notes,
    required bool attested,
    List<Map<String, String>> stepResults = const [],
    List<String> criticalFailuresTriggered = const [],
  }) async {
    decision = {
      'id': completionId, 'result': result, 'notes': notes,
      'attested': attested, 'steps': stepResults, 'failures': criticalFailuresTriggered,
    };
  }
}

class QuietInbox extends DepartmentInboxController {
  @override
  Future<void> refresh({bool silent = false}) async {}
}

Future<void> phone(WidgetTester tester, {Size size = const Size(390, 844)}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> seeAndTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<AppModeController> role(String value) async {
  final controller = AppModeController();
  await controller.setDepartmentLink(DepartmentLink(
    departmentId: 'test-dept', departmentName: 'Test Department',
    userId: 'user-1', userName: 'Test User', email: 'test@example.com',
    role: value, rank: null, linkedAt: DateTime(2026),
  ));
  return controller;
}

void main() {
  testWidgets('member correction has one pinned action and preserves evidence and approval requirements', (tester) async {
    await phone(tester);
    final api = FakeApi();
    final inbox = QuietInbox();
    addTearDown(inbox.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<DepartmentInboxController>.value(
      value: inbox,
      child: MaterialApp(home: DepartmentTaskBookPage(api: api, assignment: book([
        requirement('new', 'New requirement'),
        requirement('returned', 'Returned requirement', status: 'RETURNED'),
      ]))),
    ));
    await tester.pumpAndSettle();
    await seeAndTap(tester, find.text('Correct and resubmit'));
    final submit = find.byKey(const Key('department-submit-requirement'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(find.text('Confirm all completed steps.'), findsOneWidget);
    expect(tester.getBottomRight(submit).dy, lessThanOrEqualTo(844));
    await seeAndTap(tester, find.text('Demonstrate sequence'));
    expect(find.text('Confirm your completion.'), findsOneWidget);
    await seeAndTap(tester, find.text('Training result'));
    await seeAndTap(tester, find.text('I completed this requirement'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    expect(find.text('Ready to submit.'), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Submission received'), findsOneWidget);
    expect(api.submission, containsPair('requirement', 'returned'));
    expect(api.submission, containsPair('evaluator', 'evaluator-1'));
    expect(api.submission, containsPair('steps', ['step-1']));
    expect(api.submission, containsPair('attested', true));
    expect(api.submission, containsPair('classResult', 'evidence-1'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Correct and resubmit'), findsNothing);
    expect(find.textContaining('waiting for department review'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('locked prerequisite stays read only on narrow screen', (tester) async {
    await phone(tester, size: const Size(320, 568));
    await tester.pumpWidget(MaterialApp(home: DepartmentTaskBookPage(
      api: FakeApi(), assignment: book([requirement('locked', 'Locked requirement', blocked: true)]),
    )));
    await tester.pumpAndSettle();
    await seeAndTap(tester, find.text('Practice'));
    await seeAndTap(tester, find.text('Locked requirement'));
    expect(find.byKey(const Key('department-submit-requirement')), findsNothing);
    expect(find.textContaining('Complete the prerequisite'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to Task Book'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back to Task Book'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final deniedRole in ['MEMBER', 'COMPANY_OFFICER', 'ACTING_OFFICER']) {
    testWidgets('direct evaluation denies $deniedRole without loading a review', (tester) async {
      final mode = await role(deniedRole);
      addTearDown(mode.dispose);
      final api = FakeApi();
      await tester.pumpWidget(ChangeNotifierProvider<AppModeController>.value(
        value: mode,
        child: MaterialApp(home: DepartmentReviewPage(
          initialReviewId: api.review.id, initialReviews: [api.review], api: api,
        )),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Could not open evaluation'), findsOneWidget);
      expect(find.textContaining('does not have evaluator'), findsOneWidget);
      expect(api.decision, isNull);
      expect(api.classReads, 0);
    });
  }

  for (final reviewerRole in ['EVALUATOR', 'INSTRUCTOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR']) {
  testWidgets('authorized $reviewerRole deep link opens specific evaluation without unrelated roster access', (tester) async {
    await phone(tester);
    final mode = await role(reviewerRole);
    addTearDown(mode.dispose);
    final api = FakeApi();
    await tester.pumpWidget(ChangeNotifierProvider<AppModeController>.value(
      value: mode,
      child: MaterialApp(home: Builder(builder: (context) => Scaffold(
        body: TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => DepartmentReviewPage(
            initialReviewId: api.review.id, api: api,
          ),
        )), child: const Text('Open evaluation')),
      ))),
    ));
    await tester.tap(find.text('Open evaluation'));
    await tester.pumpAndSettle();
    expect(find.text('Observe demonstration'), findsOneWidget);
    expect(api.classReads, 0);
    // Return needs a correction; approve needs all steps and attestation.
    await tester.tap(find.text('Return'));
    await tester.pumpAndSettle();
    expect(api.decision, isNull);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(api.decision, isNull);
    await seeAndTap(tester, find.text('Demonstrate sequence'));
    await seeAndTap(tester, find.text('I verify this completion and electronic sign-off.'));
    await seeAndTap(tester, find.text('Required safety check omitted'));
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(api.decision, isNull);
    await seeAndTap(tester, find.text('Required safety check omitted'));
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(api.decision, containsPair('id', 'completion-1'));
    expect(api.decision, containsPair('attested', true));
    expect(api.decision, containsPair('steps', [{'id': 'step-1', 'rating': 'PASS'}]));
    expect(api.classReads, 0);
    expect(find.text('Open evaluation'), findsOneWidget);
  });
  }
}
