import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:firepath/pages/department/department_action_navigation.dart';
import 'package:firepath/pages/department/department_inbox_page.dart';
import 'package:firepath/pages/department/department_task_book_page.dart';
import 'package:firepath/services/department_link_store.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/pages/department/department_training_home_page.dart';
import 'package:firepath/services/responder_roadmap_api.dart';

DepartmentReviewItem review(String id) => DepartmentReviewItem(
      id: id,
      memberName: 'Member',
      taskBookTitle: 'Task Book',
      sectionTitle: 'Section',
      requirementTitle: 'Requirement',
      requirementDescription: '',
      instructions: '',
      memberNotes: '',
      reviewStage: 'EVALUATOR',
      submittedAt: null,
      waitingHours: 0,
      escalationHours: 48,
      escalated: false,
      approvedRepetitions: 0,
      repetitionsRequired: 1,
      evaluationSteps: const [],
      criticalFailures: const [],
    );

ResponderRoadmapSession session(String role, {String user = 'user-1'}) =>
    ResponderRoadmapSession(
      userId: user, email: 'test@example.invalid', name: 'Test member',
      departmentId: 'dept-1', departmentName: 'Test department',
      membershipId: 'membership-$user', role: role, rank: null,
    );

DepartmentWorkQueueItem work(String kind, String path, String targetId) =>
    DepartmentWorkQueueItem(
      id: '$kind:$targetId', kind: kind, priority: 'HIGH',
      title: 'Work $targetId', reason: 'Assigned to you', owner: 'You',
      actionLabel: 'Open', href: path, targetId: targetId, dueAt: null,
    );

class _InboxApi extends ResponderRoadmapApi {
  ResponderRoadmapSession activeSession = session('MEMBER');
  ResponderRoadmapSession? sessionAfterRecord;
  String? requestedAssignment;
  String? requestedClass;
  String? returnedAssignmentId;
  bool reviewFetched = false;
  bool deny = false;
  List<DepartmentReviewItem> reviews = [];
  List<DepartmentWorkQueueItem> actions = [];
  DepartmentInbox inbox = const DepartmentInbox(
    unreadCount: 0, serverTime: null, items: [], needsAction: [],
  );

  @override
  Future<ResponderRoadmapSession> currentSession() async => activeSession;
  @override
  Future<DepartmentInbox> getInbox() async => inbox;
  @override
  Future<DepartmentWorkQueue> getWorkQueue() async =>
      DepartmentWorkQueue(items: actions, count: actions.length, serverTime: null);
  @override
  Future<DepartmentTaskBookAssignment> getAssignment(String assignmentId) async {
    requestedAssignment = assignmentId;
    if (deny) throw const ResponderRoadmapApiException('Denied', statusCode: 403);
    if (sessionAfterRecord != null) activeSession = sessionAfterRecord!;
    return DepartmentTaskBookAssignment.fromJson({
      'id': returnedAssignmentId ?? assignmentId,
      'taskBookTitle': 'Selected assignment detail',
    });
  }
  @override
  Future<List<DepartmentReviewItem>> listReviewQueue() async {
    reviewFetched = true;
    return reviews;
  }
  @override
  Future<DepartmentClassDetail> getClass(String classId) async {
    requestedClass = classId;
    return DepartmentClassDetail.fromJson({'id': classId});
  }
}

void main() {
  test('department Home prioritizes each role without granting edit controls', () {
    for (final role in ['TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR']) {
      final sections = departmentHomeSections(role);
      expect(sections.take(2), [DepartmentHomeSection.attention, DepartmentHomeSection.readiness]);
      expect(sections, contains(DepartmentHomeSection.training));
    }
    expect(departmentHomeSections('INSTRUCTOR').first, DepartmentHomeSection.training);
    expect(departmentHomeSections('EVALUATOR').first, DepartmentHomeSection.attention);
    expect(departmentHomeSections('ACTING_OFFICER').first, DepartmentHomeSection.readiness);
    expect(departmentHomeSections('COMPANY_OFFICER').first, DepartmentHomeSection.readiness);
    expect(departmentHomeSections('MEMBER').first, DepartmentHomeSection.personal);
    for (final role in ['MEMBER', 'COMPANY_OFFICER', 'ACTING_OFFICER', 'EVALUATOR', 'UNKNOWN']) {
      final sections = departmentHomeSections(role);
      expect(sections, isNot(contains(DepartmentHomeSection.training)));
      expect(sections.toSet().length, sections.length);
      expect(sections, contains(DepartmentHomeSection.complete));
    }
  });

  test('status preserves current supervisor, returned, and completion states', () {
    DepartmentTaskBookAssignment item(String status, String completion, {int overdue = 0, int progress = 0}) =>
        DepartmentTaskBookAssignment.fromJson({
          'id': 'assigned', 'status': status, 'progress': progress, 'overdue': overdue,
          'sections': [{'requirements': [{'id': 'requirement', 'reviewStage': 'SUPERVISOR',
            'completion': {'status': completion, 'correction': {'notes': 'Old correction'}}}]}],
        });
    expect(departmentAssignmentStatus(item('IN_PROGRESS', 'SUBMITTED')), 'Waiting for supervisor approval');
    expect(departmentAssignmentStatus(item('IN_PROGRESS', 'RETURNED')), 'Returned — correction needed');
    expect(departmentAssignmentStatus(item('IN_PROGRESS', 'APPROVED', progress: 25)), 'In progress');
    expect(departmentAssignmentStatus(item('COMPLETED', 'APPROVED', overdue: 1, progress: 100)), 'Complete');
  });

  group('Needs Attention evaluation routing', () {
    test('resolves the work queue review ID, not an assignment ID', () {
      final selected = review('completion-123');
      final result = resolveDepartmentReviewTarget(
        'completion-123',
        [review('another-completion'), selected],
      );

      expect(result, same(selected));
    });

    test('does not resolve a missing evaluation to another record', () {
      final result = resolveDepartmentReviewTarget(
        'stale-completion',
        [review('different-completion')],
      );

      expect(result, isNull);
    });
  });
  group('Unified inbox paths', () {
    test('maps canonical mobile and legacy web paths to exact records', () {
      expect(DepartmentInboxTarget.fromWorkItem(
        work('ASSIGNMENT', '/my-task-books/book-1', 'book-1'),
      )?.key, 'assignment:book-1');
      expect(DepartmentInboxTarget.fromWorkItem(
        work('EVALUATION', '/evaluate?focus=review-1', 'review-1'),
      )?.key, 'review:review-1');
      expect(DepartmentInboxTarget.fromWorkItem(
        work('RMS_ENTRY', '/classes/class-1', 'class-1'),
      )?.key, 'trainingSheet:class-1');
      expect(DepartmentInboxTarget.fromWorkItem(
        work('RMS_ENTRY', '/assignments/book-1', 'book-1'),
      )?.key, 'webOnly:book-1');
      final notice = DepartmentInboxItem.fromJson({
        'id': 'notice', 'type': 'EVALUATION_REQUESTED',
        'referenceId': 'completion-1', 'actionPath': '/evaluate',
      });
      expect(DepartmentInboxTarget.fromNotification(notice)?.key, 'review:completion-1');
      expect(DepartmentInboxTarget.fromNotification(DepartmentInboxItem.fromJson({
        'id': 'notice', 'type': 'SUBMISSION_RETURNED',
        'referenceId': 'completion-1', 'actionPath': '/assignments/book-1',
      }))?.key, 'assignment:book-1');
    });

    test('rejects unrelated, mismatched and ambiguous destinations', () {
      for (final path in [
        'https://example.invalid/assignments/book-1',
        '//example.invalid/assignments/book-1',
        '/unrelated/book-1',
        '/assignments/book-1/extra',
        '/assignments/%2Fbook-1',
        '/evaluate',
        '/evaluate?focus=a&focus=b',
        '/evaluate?focus=one&redirect=/other',
        '/assignments/book-1#other',
      ]) {
        expect(DepartmentInboxTarget.fromPath(path), isNull, reason: path);
      }
      expect(DepartmentInboxTarget.fromWorkItem(
        work('EVALUATION', '/evaluate?focus=wrong', 'review-1'),
      ), isNull);
      expect(DepartmentInboxTarget.fromWorkItem(
        work('ASSIGNMENT', '/classes/book-1', 'book-1'),
      ), isNull);
      expect(DepartmentInboxTarget.fromNotification(DepartmentInboxItem.fromJson({
        'type': 'EVALUATION_REQUESTED', 'referenceId': 'review-1',
        'actionPath': '/evaluate?focus=wrong',
      })), isNull);
    });

    test('exact member assignment is fetched; denied and mismatched records do not open', () async {
      final api = _InboxApi();
      const scope = DepartmentInboxScope('dept-1', 'user-1', 'MEMBER');
      const target = DepartmentInboxTarget(DepartmentInboxTargetKind.assignment, 'book-1');
      final result = await resolveDepartmentInboxTarget(target, scope, api);
      expect(api.requestedAssignment, 'book-1');
      expect(result.assignment?.id, 'book-1');
      api.returnedAssignmentId = 'other';
      await expectLater(resolveDepartmentInboxTarget(target, scope, api), throwsA(isA<DepartmentActionUnavailable>()));
      api.deny = true;
      await expectLater(resolveDepartmentInboxTarget(target, scope, api), throwsA(isA<ResponderRoadmapApiException>()));
    });

    test('review and training sheet permissions mirror native roles', () async {
      for (final role in [
        'MEMBER', 'COMPANY_OFFICER', 'ACTING_OFFICER', 'INSTRUCTOR', 'EVALUATOR',
        'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR',
      ]) {
        final api = _InboxApi()..activeSession = session(role)..reviews = [review('completion-1')];
        final scope = DepartmentInboxScope('dept-1', 'user-1', role);
        const evaluation = DepartmentInboxTarget(DepartmentInboxTargetKind.review, 'completion-1');
        if (const {'INSTRUCTOR', 'EVALUATOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR'}.contains(role)) {
          expect((await resolveDepartmentInboxTarget(evaluation, scope, api)).reviews?.single.id, 'completion-1');
        } else {
          await expectLater(resolveDepartmentInboxTarget(evaluation, scope, api), throwsA(isA<DepartmentActionUnavailable>()));
          expect(api.reviewFetched, isFalse);
        }
        const sheet = DepartmentInboxTarget(DepartmentInboxTargetKind.trainingSheet, 'class-1');
        if (const {'INSTRUCTOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR'}.contains(role)) {
          expect((await resolveDepartmentInboxTarget(sheet, scope, api)).classId, 'class-1');
        } else {
          await expectLater(resolveDepartmentInboxTarget(sheet, scope, api), throwsA(isA<DepartmentActionUnavailable>()));
          expect(api.requestedClass, isNull);
        }
      }
    });

    test('review missing from needs_me never opens a different evaluation', () async {
      final api = _InboxApi()
        ..activeSession = session('EVALUATOR')
        ..reviews = [review('unrelated')];
      await expectLater(resolveDepartmentInboxTarget(
        const DepartmentInboxTarget(DepartmentInboxTargetKind.review, 'missing'),
        const DepartmentInboxScope('dept-1', 'user-1', 'EVALUATOR'), api,
      ), throwsA(isA<DepartmentActionUnavailable>()));
    });

    test('web-only work must still exist in the authorized scoped queue', () async {
      final api = _InboxApi()..activeSession = session('TRAINING_OFFICER');
      const scope = DepartmentInboxScope('dept-1', 'user-1', 'TRAINING_OFFICER');
      final role = work('ROLE_APPROVAL', '/qualifications?member=member-1&role=role-1', 'member-1:role-1');
      final target = DepartmentInboxTarget.fromWorkItem(role)!;
      api.actions = [role];
      expect((await resolveDepartmentInboxTarget(target, scope, api)).webUri.toString(),
          'https://responderroadmap.com/qualifications?member=member-1&role=role-1');
      expect(DepartmentInboxTarget.fromWorkItem(
        work('ROLE_APPROVAL', '/qualifications?member=member-2&role=role-1', 'member-1:role-1'),
      ), isNull);
      expect(DepartmentInboxTarget.fromWorkItem(
        work('MEMBER_APPROVAL', '//example.invalid/enrollment', 'member-1'),
      ), isNull);
      api.actions = [];
      await expectLater(resolveDepartmentInboxTarget(target, scope, api),
          throwsA(isA<DepartmentActionUnavailable>()));
    });

    test('account switch during exact record retrieval invalidates result', () async {
      final api = _InboxApi()..sessionAfterRecord = session('MEMBER', user: 'other-user');
      await expectLater(resolveDepartmentInboxTarget(
        const DepartmentInboxTarget(DepartmentInboxTargetKind.assignment, 'book-1'),
        const DepartmentInboxScope('dept-1', 'user-1', 'MEMBER'), api,
      ), throwsA(isA<DepartmentActionUnavailable>()));
    });

    testWidgets('already-read notification opens exact assignment and scope change clears former inbox', (tester) async {
      final api = _InboxApi()
        ..actions = [work('ASSIGNMENT', '/my-task-books/book-1', 'book-1')]
        ..inbox = DepartmentInbox.fromJson({
          'items': [{
            'id': 'notice-1', 'type': 'ASSIGNMENT_CREATED',
            'title': 'Read notification', 'body': 'New assigned task',
            'actionPath': '/assignments/book-1', 'referenceId': 'book-1',
            'readAt': '2027-01-01T00:00:00Z',
          }],
          'needsAction': [{
            'id': 'completion-1', 'kind': 'MEMBER_CORRECTION',
            'title': 'Duplicate correction', 'actionPath': '/assignments/book-1',
          }],
        });
      final mode = AppModeController();
      addTearDown(mode.dispose);
      await mode.setDepartmentLink(DepartmentLink.fromSession(api.activeSession));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: mode,
        child: MaterialApp(home: DepartmentInboxPage(api: api)),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Work book-1'), findsOneWidget);
      expect(find.text('Duplicate correction'), findsNothing);
      await tester.tap(find.text('Read notification'));
      await tester.pumpAndSettle();
      expect(api.requestedAssignment, 'book-1');
      expect(find.byType(DepartmentTaskBookPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      api.activeSession = session('MEMBER', user: 'other-user');
      api.actions = [];
      api.inbox = const DepartmentInbox(
        unreadCount: 0, serverTime: null, items: [], needsAction: [],
      );
      await mode.setDepartmentLink(DepartmentLink.fromSession(api.activeSession));
      await tester.pump();
      expect(find.text('Read notification'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Nothing is waiting on you right now.'), findsOneWidget);
    });
  });
}
