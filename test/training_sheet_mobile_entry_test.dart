import 'package:firepath/pages/department/department_classes_page.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/services/department_link_store.dart';
import 'package:firepath/services/training_sheet_skill_draft_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:firepath/services/training_sheet_resume_store.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InstructorMode extends AppModeController {
  @override
  String get role => 'INSTRUCTOR';
}

class _TrainingApi extends ResponderRoadmapApi {
  _TrainingApi({this.failTemplates = false, this.role = 'INSTRUCTOR', this.pendingMutations = 0});
  final int pendingMutations;
  final String role;
  final bool failTemplates;
  int templateReads = 0;

  @override
  Future<int> pendingClassMutationCountForClass(String classId) async => pendingMutations;

  @override
  Future<ResponderRoadmapSession> currentSession() async => ResponderRoadmapSession(
    userId: 'instructor-a', email: 'example@example.invalid', name: 'Instructor',
    departmentId: 'department-a', departmentName: 'Example department', membershipId: 'instructor-membership',
    role: role, rank: null,
  );

  @override
  Future<DepartmentClassDetail> getClass(String classId) async => detailFixture(classId);

  @override
  Future<DepartmentClassDetail> getTrainingSheet(String classId) async => detailFixture(classId);


  @override
  Future<List<DepartmentClassSummary>> listClasses() async => [];

  @override
  Future<DepartmentClassSetup> getClassSetup() async =>
      const DepartmentClassSetup(
        checklists: [],
        members: [],
        proctors: [],
        requiredFields: [],
      );

  @override
  Future<List<DepartmentTrainingSheetTemplate>> listTrainingSheetTemplates({
    bool includeArchived = false,
  }) async {
    templateReads++;
    if (failTemplates) throw const ResponderRoadmapApiException('Offline');
    return [];
  }

  @override
  Future<List<DepartmentTrainingSheetComponentTemplate>>
  listTrainingSheetComponents() async => [];
}

InstructorTrainingAttention sheet(
  String id, {
  String status = 'DRAFT',
  String rmsStatus = 'NOT_READY',
}) => InstructorTrainingAttention(
  id: id,
  title: 'Class $id',
  status: status,
  rmsStatus: rmsStatus,
  instructorApprovedAt: null,
);

DepartmentClassDetail detailFixture(String id, {String? revision, String attendance = 'PRESENT'}) =>
    DepartmentClassDetail.fromJson({
      'id': id,
      'title': 'Practice class',
      'status': 'ACTIVE',
      'roster': [
        {'id': 'member-a', 'name': 'Practice student', 'attendance': attendance,
          'results': revision == null ? [] : [
            {'requirementId': 'skill-a', 'result': 'PASS', 'updatedAt': revision},
          ]},
      ],
      'sections': [
        {'id': 'section-a', 'title': 'Skills', 'skills': [
          {'id': 'skill-a', 'title': 'Practice skill', 'required': true},
        ]},
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('resume remembers one sheet per department and member', () async {
    SharedPreferences.setMockInitialValues({});
    final a = TrainingSheetResumeStore.scope('department-a', 'instructor-a');
    final b = TrainingSheetResumeStore.scope('department-b', 'instructor-a');
    final c = TrainingSheetResumeStore.scope('department-a', 'instructor-b');
    await TrainingSheetResumeStore.remember(a, 'last');
    expect(await TrainingSheetResumeStore.load(b), isNull);
    expect(await TrainingSheetResumeStore.load(c), isNull);
    expect(
      selectTrainingSheetToResume([
        sheet('first'),
        sheet('last'),
      ], await TrainingSheetResumeStore.load(a))?.id,
      'last',
    );
  });

  test(
    'resume falls back to a visible sheet and excludes closed RMS records',
    () {
      final closed = sheet(
        'closed',
        status: 'COMPLETE',
        rmsStatus: 'RMS_ENTERED',
      );
      expect(
        selectTrainingSheetToResume([closed, sheet('next')], 'closed')?.id,
        'next',
      );
      expect(selectTrainingSheetToResume([closed], 'closed'), isNull);
      expect(
        selectTrainingSheetToResume([sheet('next')], 'not-visible')?.id,
        'next',
      );
      final readyForApproval = sheet('approval', status: 'COMPLETE');
      expect(
        selectTrainingSheetToResume([readyForApproval], 'approval')?.nextStep,
        'Instructor approval needed',
      );
    },
  );

  test('unfinished results are scoped and preserve their original revision', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const store = TrainingSheetSkillDraftStore();
    final key = TrainingSheetSkillDraftStore.key('department-a', 'instructor-a', 'class-a');
    const draft = TrainingSheetSkillDraft(
      enrollmentId: 'member-a', requirementId: 'skill-a', result: 'FAIL',
      notes: 'Review observed result', expectedUpdatedAt: 'first-revision',
    );
    await store.save(key, [draft]);
    expect(await store.load(TrainingSheetSkillDraftStore.key('department-b', 'instructor-a', 'class-a')), isEmpty);
    expect(await store.load(TrainingSheetSkillDraftStore.key('department-a', 'instructor-b', 'class-a')), isEmpty);
    expect(await store.load(TrainingSheetSkillDraftStore.key('department-a', 'instructor-a', 'class-b')), isEmpty);
    final restored = (await store.load(key)).single;
    expect(restored.notes, draft.notes);
    expect(restored.matchesRevision(detailFixture('class-a', revision: 'first-revision')), isTrue);
    expect(restored.matchesRevision(detailFixture('class-a', revision: 'newer-revision')), isFalse);
    expect(restored.appliesTo(detailFixture('class-a', attendance: 'ABSENT')), isFalse);
    await store.save(key, []);
    expect(await store.load(key), isEmpty);
  });

  testWidgets('direct roster opens attendance and continues to individual evaluation on phone', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final api = _TrainingApi();
    final mode = _InstructorMode();
    await mode.setDepartmentLink(DepartmentLink.fromSession(await api.currentSession()));
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ChangeNotifierProvider<AppModeController>.value(
      value: mode,
      child: MaterialApp(home: DepartmentClassDetailPage(classId: 'class-a', api: api, showRosterOnOpen: true)),
    ));
    await tester.pumpAndSettle();
    final next = find.text('Continue to skills & evaluations');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Grade individual students'), findsOneWidget);
    expect(find.text('Practice student'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening a sheet restores drafts, blocks review and allows explicit discard', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final api = _TrainingApi();
    final mode = AppModeController();
    await mode.setDepartmentLink(DepartmentLink.fromSession(await api.currentSession()));
    const store = TrainingSheetSkillDraftStore();
    final key = TrainingSheetSkillDraftStore.key('department-a', 'instructor-a', 'class-a');
    await store.save(key, [const TrainingSheetSkillDraft(
      enrollmentId: 'member-a', requirementId: 'skill-a', result: 'PASS',
      notes: '', expectedUpdatedAt: null,
    )]);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ChangeNotifierProvider<AppModeController>.value(
      value: mode,
      child: MaterialApp(home: DepartmentClassDetailPage(classId: 'class-a', api: api)),
    ));
    await tester.pumpAndSettle();
    expect(await store.load(key), hasLength(1));
    await tester.tap(find.text('Review & instructor approval'));
    await tester.pumpAndSettle();
    expect(find.text('Submit or discard unfinished skill selections before reviewing the sheet.'), findsOneWidget);
    final discard = find.text('Discard unfinished selections');
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.ensureVisible(discard);
    await tester.pumpAndSettle();
    expect(discard.hitTestable(), findsOneWidget);
    await tester.tap(discard.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard selections'));
    await tester.pumpAndSettle();
    expect(await store.load(key), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved offline changes block review of an otherwise usable class', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final api = _TrainingApi(pendingMutations: 1);
    final mode = AppModeController();
    await mode.setDepartmentLink(DepartmentLink.fromSession(await api.currentSession()));
    await tester.pumpWidget(ChangeNotifierProvider<AppModeController>.value(
      value: mode,
      child: MaterialApp(home: DepartmentClassDetailPage(classId: 'class-a', api: api)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review & instructor approval'));
    await tester.pumpAndSettle();
    expect(find.text('This sheet has saved changes waiting to sync or review. Resolve them before approval.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final role in ['COMPANY_OFFICER', 'EVALUATOR']) {
    testWidgets('$role does not see training leadership actions', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final api = _TrainingApi(role: role);
      final mode = AppModeController();
      await mode.setDepartmentLink(DepartmentLink.fromSession(await api.currentSession()));
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ChangeNotifierProvider<AppModeController>.value(
        value: mode,
        child: MaterialApp(home: DepartmentClassDetailPage(classId: 'class-a', api: api, showRosterOnOpen: true)),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Continue to skills & evaluations'), findsNothing);
      expect(find.text('Review & instructor approval'), findsNothing);
      if (role == 'COMPANY_OFFICER') {
        expect(find.text('Read-only Training Sheet'), findsOneWidget);
        expect(find.text('Open skills & evaluations'), findsNothing);
      } else {
        expect(find.text('Assigned proctor evaluations'), findsOneWidget);
        await tester.tap(find.text('Open skills & evaluations'));
        await tester.pumpAndSettle();
        expect(find.text('Grade individual students'), findsOneWidget);
        expect(find.text('Add or change evaluation setup'), findsNothing);
        expect(find.text('Continue to review'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final failTemplates in [false, true]) {
    testWidgets(
      'Cancel and dismiss never open a blank Training Sheet (templates error: $failTemplates)',
      (tester) async {
        final api = _TrainingApi(failTemplates: failTemplates);
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ChangeNotifierProvider<AppModeController>(
            create: (_) => _InstructorMode(),
            child: MaterialApp(
              home: DepartmentClassesPage(api: api, openCreateTraining: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Blank Training Sheet'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Training title *'), findsNothing);
        expect(find.text('Blank Training Sheet?'), findsNothing);
        expect(api.templateReads, 1);

        await tester.tap(find.byTooltip('Create Training Sheet'));
        await tester.pumpAndSettle();
        await tester.tapAt(
          const Offset(12, 140),
        ); // Outside the template sheet.
        await tester.pumpAndSettle();
        expect(find.text('Blank Training Sheet'), findsNothing);
        expect(find.text('Training title *'), findsNothing);

        await tester.tap(find.byTooltip('Create Training Sheet'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Blank Training Sheet'));
        await tester.pumpAndSettle();
        expect(find.text('Training title *'), findsOneWidget);
        expect(find.text('Blank Training Sheet?'), findsNothing);
        expect(api.templateReads, 3);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
