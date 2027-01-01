import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firepath/pages/department/department_training_home_page.dart';
import 'package:firepath/services/department_link_store.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/state/department_inbox_controller.dart';

class _Mode extends AppModeController {
  @override
  Future<void> refreshFromSession(ResponderRoadmapSession session) =>
      setDepartmentLink(DepartmentLink.fromSession(session));
}
class _Inbox extends DepartmentInboxController {
  @override
  Future<void> refreshInboxOnly() async {}
}
class _Api extends ResponderRoadmapApi {
  _Api(this.role, {this.wrongAccount = false, this.queueFails = false});
  final String role;
  final bool wrongAccount;
  final bool queueFails;
  int instructorReads = 0;

  ResponderRoadmapSession get session => ResponderRoadmapSession(
    userId: wrongAccount ? 'another' : 'test-member', email: 'fictional@example.invalid',
    name: 'Sample Member', departmentId: 'test-department',
    departmentName: 'Sample Department', membershipId: 'test-membership',
    role: role, rank: null,
  );
  @override
  Future<ResponderRoadmapSession> currentSession() async => session;
  @override
  Future<List<DepartmentTaskBookAssignment>> listAssignments() async =>
      [DepartmentTaskBookAssignment.fromJson({
        'id': 'personal-task', 'taskBookTitle': 'Fictional assignment',
        'dueDate': '2099-01-01', 'assignmentKind': 'TRAINING_TASK',
      })];
  @override
  Future<DepartmentWorkQueue> getWorkQueue() async {
    if (queueFails) throw StateError('Offline test');
    return DepartmentWorkQueue.fromJson({'items': [], 'count': 0});
  }
  @override
  Future<List<InstructorTrainingAttention>> listInstructorTrainingAttention() async {
    instructorReads++;
    return [InstructorTrainingAttention.fromJson({'id': 'sheet', 'title': 'Fictional unfinished sheet', 'status': 'DRAFT'})];
  }
  @override
  Future<List<DepartmentClassDetail>> listRmsActionTrainingSheets() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mount(WidgetTester tester, _Api api, {double width = 390}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final mode = _Mode();
    final link = DepartmentLink(
      departmentId: 'test-department', departmentName: 'Sample Department',
      userId: 'test-member', userName: 'Sample Member', email: 'fictional@example.invalid',
      role: api.role, rank: null, linkedAt: DateTime(2027),
    );
    await mode.setDepartmentLink(link);
    final app = AppState();
    final inbox = _Inbox();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppModeController>.value(value: mode),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<DepartmentInboxController>.value(value: inbox),
      ],
      child: MaterialApp(home: DepartmentTrainingHomePage(api: api)),
    ));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      mode.dispose();
      app.dispose();
      inbox.dispose();
    });
  }

  testWidgets('officer home puts actions and readiness first', (tester) async {
    final api = _Api('TRAINING_OFFICER');
    await mount(tester, api);
    expect(find.text('Needs Attention'), findsOneWidget);
    expect(find.text('Member readiness'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Needs Attention')).dy,
      lessThan(tester.getTopLeft(find.text('Member readiness')).dy));
    expect(api.instructorReads, 1);
  });

  testWidgets('instructor sees the resumable sheet and direct attendance control first', (tester) async {
    final api = _Api('INSTRUCTOR');
    await mount(tester, api);
    expect(find.text('Training Sheets'), findsOneWidget);
    expect(find.text('Start Training Sheet'), findsOneWidget);
    expect(find.textContaining('Fictional unfinished sheet'), findsOneWidget);
    expect(find.text('Attendance & roster'), findsOneWidget);
  });

  testWidgets('member starts with own training and deadline; no instructor reads', (tester) async {
    final api = _Api('MEMBER');
    await mount(tester, api);
    expect(find.text('My training'), findsOneWidget);
    expect(find.text('Next deadline'), findsOneWidget);
    expect(find.text('Start Training Sheet'), findsNothing);
    expect(api.instructorReads, 0);
  });

  testWidgets('company officer has readiness view but no instructor tools', (tester) async {
    final api = _Api('COMPANY_OFFICER');
    await mount(tester, api);
    expect(find.text('Member readiness'), findsOneWidget);
    expect(find.text('Start Training Sheet'), findsNothing);
    expect(api.instructorReads, 0);
  });

  testWidgets('failed queue does not display false all-clear', (tester) async {
    final api = _Api('TRAINING_OFFICER', queueFails: true);
    await mount(tester, api);
    expect(find.text('Actions unavailable'), findsOneWidget);
    expect(find.text('You’re caught up'), findsNothing);
  });

  testWidgets('different session cannot display assignments or load instructor records', (tester) async {
    final api = _Api('TRAINING_OFFICER', wrongAccount: true);
    await mount(tester, api);
    expect(find.textContaining('Department session could not be verified'), findsOneWidget);
    expect(find.textContaining('Fictional assignment'), findsNothing);
    expect(find.text('Start Training Sheet'), findsNothing);
    expect(api.instructorReads, 0);
  });
}
