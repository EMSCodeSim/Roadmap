import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:firepath/pages/department/department_classes_page.dart';
import 'package:firepath/pages/department/department_review_page.dart';
import 'package:firepath/pages/department/department_task_book_page.dart';
import 'package:firepath/services/department_link_store.dart';
import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/state/app_mode_controller.dart';

enum DepartmentInboxTargetKind { assignment, review, trainingSheet, webOnly }

/// Interpret only known server-owned relative paths. Never navigate to an
/// arbitrary path or treat the last path segment of an unrelated URL as an ID.
class DepartmentInboxTarget {
  const DepartmentInboxTarget(this.kind, this.id, {this.webPath, this.workItemId});

  final DepartmentInboxTargetKind kind;
  final String id;
  final String? webPath;
  final String? workItemId;

  String get key => '${kind.name}:$id';

  static bool _validId(String? id) =>
      id != null && RegExp(r'^[A-Za-z0-9_-]{1,160}$').hasMatch(id) && id != 'new';

  static DepartmentInboxTarget? fromPath(
    String? path, {
    String? expectedId,
    String? legacyReviewId,
  }) {
    if (path == null ||
        !path.startsWith('/') ||
        path.startsWith('//') ||
        path.contains(r'\') ||
        path.contains('#') ||
        path.contains('..')) return null;
    try {
      final uri = Uri.parse(path);
      if (uri.hasAuthority || uri.hasScheme || uri.hasFragment) return null;
      final segments = uri.pathSegments;
      if (segments.length == 2 && !uri.hasQuery &&
          _validId(segments[1])) {
        final id = segments[1];
        if (expectedId != null && expectedId != id) return null;
        if (segments.first == 'my-task-books' || segments.first == 'assignments') {
          return DepartmentInboxTarget(DepartmentInboxTargetKind.assignment, id);
        }
        if (segments.first == 'classes') {
          return DepartmentInboxTarget(DepartmentInboxTargetKind.trainingSheet, id);
        }
      }
      if (segments.length == 1 && segments.first == 'evaluate') {
        final query = uri.queryParametersAll;
        if (query.keys.any((key) => key != 'focus' && key != 'view') ||
            query.values.any((values) => values.length != 1)) return null;
        final id = uri.queryParameters['focus'] ?? legacyReviewId;
        if (!_validId(id) ||
            (expectedId != null && expectedId != id) ||
            (legacyReviewId != null && legacyReviewId != id)) return null;
        final view = uri.queryParameters['view'];
        if (view != null && view != 'follow_up' && view != 'needs_me' && view != 'waiting') return null;
        return DepartmentInboxTarget(DepartmentInboxTargetKind.review, id!);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  static DepartmentInboxTarget? fromWorkItem(DepartmentWorkQueueItem item) {
    final target = fromPath(item.href, expectedId: item.targetId);
    switch (item.kind) {
      case 'ASSIGNMENT':
      case 'TASK_BOOK':
        return target?.kind == DepartmentInboxTargetKind.assignment ? target : null;
      case 'EVALUATION':
        return target?.kind == DepartmentInboxTargetKind.review ? target : null;
      case 'TRAINING_SHEET':
        return target?.kind == DepartmentInboxTargetKind.trainingSheet ? target : null;
      case 'RMS_ENTRY':
        if (target?.kind == DepartmentInboxTargetKind.assignment) {
          // Department-wide Task Book RMS closeout has no mobile equivalent.
          if (item.href != '/assignments/${Uri.encodeComponent(item.targetId)}') return null;
          return DepartmentInboxTarget(DepartmentInboxTargetKind.webOnly, item.targetId, webPath: item.href, workItemId: item.id);
        }
        return target?.kind == DepartmentInboxTargetKind.trainingSheet ? target : null;
      case 'MEMBER_APPROVAL':
        // The official enrollment page lists pending requests; it does not
        // support an exact request focus parameter.
        if (item.href != '/enrollment' || !_validId(item.targetId)) return null;
        return DepartmentInboxTarget(DepartmentInboxTargetKind.webOnly, item.targetId, webPath: item.href, workItemId: item.id);
      case 'ROLE_APPROVAL':
        final ids = item.targetId.split(':');
        if (ids.length != 2 || ids.any((id) => !_validId(id))) return null;
        final expected = Uri(path: '/qualifications', queryParameters: {
          'member': ids[0], 'role': ids[1],
        }).toString();
        if (item.href != expected) return null;
        return DepartmentInboxTarget(DepartmentInboxTargetKind.webOnly, item.targetId, webPath: expected, workItemId: item.id);
      default:
        return null;
    }
  }

  static DepartmentInboxTarget? fromAction(DepartmentActionItem item) {
    if (const {'EVALUATOR_REVIEW', 'SUPERVISOR_REVIEW', 'EVALUATION_FOLLOW_UP'}.contains(item.kind)) {
      final target = fromPath(item.actionPath, expectedId: item.id, legacyReviewId: item.id);
      return target?.kind == DepartmentInboxTargetKind.review ? target : null;
    }
    if (item.kind == 'MEMBER_CORRECTION') {
      // The action ID is a completion; its path identifies the containing
      // assignment. The member-assignment endpoint enforces ownership.
      final target = fromPath(item.actionPath);
      return target?.kind == DepartmentInboxTargetKind.assignment ? target : null;
    }
    return null;
  }

  static DepartmentInboxTarget? fromNotification(DepartmentInboxItem item) {
    final isReview = const {'EVALUATION_REQUESTED', 'SUPERVISOR_APPROVAL_REQUESTED', 'EVALUATION_ESCALATED'}.contains(item.type);
    final target = fromPath(
      item.actionPath,
      expectedId: item.type == 'ASSIGNMENT_CREATED' || isReview ? item.referenceId : null,
      legacyReviewId: isReview ? item.referenceId : null,
    );
    if (target?.kind == DepartmentInboxTargetKind.review && !isReview) return null;
    return target;
  }
}

/// Screen data is valid only for the same linked user, department, and role.
class DepartmentInboxScope {
  const DepartmentInboxScope(this.departmentId, this.userId, this.role);

  final String departmentId;
  final String userId;
  final String role;

  static DepartmentInboxScope? fromLink(DepartmentLink? link) =>
      link == null ? null : DepartmentInboxScope(link.departmentId, link.userId, link.role);

  bool matchesLink(DepartmentLink? link) =>
      link != null && link.departmentId == departmentId && link.userId == userId && link.role == role;

  bool matchesSession(ResponderRoadmapSession session) =>
      session.hasDepartment && session.departmentId == departmentId &&
      session.userId == userId && session.role == role;

  bool get canReview => const {'INSTRUCTOR', 'EVALUATOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR'}.contains(role);
  bool get canManageTraining => const {'INSTRUCTOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR'}.contains(role);

  @override
  bool operator ==(Object other) =>
      other is DepartmentInboxScope && other.departmentId == departmentId &&
      other.userId == userId && other.role == role;

  @override
  int get hashCode => Object.hash(departmentId, userId, role);
}

/// Resolve from fresh authorized records, never reused IDs in a local cache.
/// Check the session again after reads so an account switch cannot present
/// another member's result while requests are in flight.
class DepartmentInboxResolution {
  const DepartmentInboxResolution({
    this.assignment,
    this.reviews,
    this.classId,
    this.webUri,
  });

  final DepartmentTaskBookAssignment? assignment;
  final List<DepartmentReviewItem>? reviews;
  final String? classId;
  final Uri? webUri;
}

class DepartmentActionUnavailable implements Exception {
  const DepartmentActionUnavailable(this.message);
  final String message;
}

Future<DepartmentInboxResolution> resolveDepartmentInboxTarget(
  DepartmentInboxTarget target,
  DepartmentInboxScope scope,
  ResponderRoadmapApi api,
) async {
  Future<void> verify() async {
    if (!scope.matchesSession(await api.currentSession())) {
      throw const DepartmentActionUnavailable('Your linked account changed. Refresh and try again.');
    }
  }

  await verify();
  late DepartmentInboxResolution result;
  switch (target.kind) {
    case DepartmentInboxTargetKind.assignment:
      final assignment = await api.getAssignment(target.id);
      if (assignment.id != target.id) {
        throw const DepartmentActionUnavailable('This assignment is no longer available to your account.');
      }
      result = DepartmentInboxResolution(assignment: assignment);
      break;
    case DepartmentInboxTargetKind.review:
      if (!scope.canReview) {
        throw const DepartmentActionUnavailable('Your current role cannot review evaluations.');
      }
      final reviews = await api.listReviewQueue();
      if (!reviews.any((review) => review.id == target.id)) {
        throw const DepartmentActionUnavailable('This evaluation is no longer in your review queue. It may be completed, reassigned, or a web-only follow-up.');
      }
      result = DepartmentInboxResolution(reviews: reviews);
      break;
    case DepartmentInboxTargetKind.trainingSheet:
      if (!scope.canManageTraining) {
        throw const DepartmentActionUnavailable('Your current role cannot manage Training Sheets.');
      }
      final detail = await api.getClass(target.id);
      if (detail.id != target.id) {
        throw const DepartmentActionUnavailable('This Training Sheet is no longer available.');
      }
      result = DepartmentInboxResolution(classId: detail.id);
      break;
    case DepartmentInboxTargetKind.webOnly:
      // Re-read the scoped queue; never launch a stale or untrusted path.
      final queue = await api.getWorkQueue();
      final current = queue.items
          .where((item) => item.id == target.workItemId)
          .map(DepartmentInboxTarget.fromWorkItem)
          .whereType<DepartmentInboxTarget>()
          .where((item) => item.key == target.key && item.webPath == target.webPath)
          .firstOrNull;
      if (current?.webPath == null) {
        throw const DepartmentActionUnavailable('This web dashboard action is no longer available. Refresh the inbox.');
      }
      final uri = Uri.parse(ResponderRoadmapApi.dashboardUrl).resolve(current!.webPath!);
      if (uri.scheme != 'https' || uri.host != 'responderroadmap.com' ||
          uri.hasPort || uri.userInfo.isNotEmpty || uri.hasFragment) {
        throw const DepartmentActionUnavailable('This web dashboard link is unavailable.');
      }
      result = DepartmentInboxResolution(webUri: uri);
      break;
  }
  await verify();
  return result;
}

Future<void> openDepartmentInboxTarget(
  BuildContext context,
  DepartmentInboxTarget? target, {
  ResponderRoadmapApi? api,
  DepartmentInboxScope? expectedScope,
}) async {
  final mode = context.read<AppModeController>();
  final scope = expectedScope ?? DepartmentInboxScope.fromLink(mode.departmentLink);
  void message(String text) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
  if (scope == null || !scope.matchesLink(mode.departmentLink)) {
    message('Your department account changed. Refresh and try again.');
    return;
  }
  if (target == null) {
    message('This exact record cannot be opened in this app. Check the web dashboard or refresh.');
    return;
  }

  try {
    final resolution = await resolveDepartmentInboxTarget(target, scope, api ?? ResponderRoadmapApi());
    if (!context.mounted || !scope.matchesLink(mode.departmentLink)) return;
    final webUri = resolution.webUri;
    if (webUri != null) {
      if (!await launchUrl(webUri, mode: LaunchMode.externalApplication)) {
        message('Could not open the web dashboard. Try again in your browser.');
      }
      return;
    }
    final Widget page;
    if (resolution.assignment != null) {
      page = DepartmentTaskBookPage(assignment: resolution.assignment!);
    } else if (resolution.reviews != null) {
      page = DepartmentReviewPage(initialReviewId: target.id, initialReviews: resolution.reviews);
    } else {
      page = DepartmentClassDetailPage(classId: resolution.classId!);
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  } on DepartmentActionUnavailable catch (error) {
    message(error.message);
  } on ResponderRoadmapApiException catch (error) {
    message(const {401, 403, 404}.contains(error.statusCode)
        ? 'This record is unavailable to your current account. Refresh and try again.'
        : 'Could not check this record. Try again when connected.');
  } catch (_) {
    message('Could not open this record. Refresh and try again.');
  }
}

Future<void> openDepartmentWorkItem(
  BuildContext context,
  DepartmentWorkQueueItem item, {
  ResponderRoadmapApi? api,
}) => openDepartmentInboxTarget(
  context,
  DepartmentInboxTarget.fromWorkItem(item),
  api: api,
);
