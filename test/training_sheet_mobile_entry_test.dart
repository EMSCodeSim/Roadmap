import 'package:firepath/pages/department/department_classes_page.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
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
  _TrainingApi({this.failTemplates = false});
  final bool failTemplates;
  int templateReads = 0;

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
