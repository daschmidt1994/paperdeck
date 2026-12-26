import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/widgets/common.dart';
import 'hosted_manager.dart';

/// Message for a failed hosted-push action.
String hostedErrorText(BuildContext context, Object error) {
  final l = context.l10n;
  if (error is HostedException) {
    return switch (error.problem) {
      HostedProblem.oldServer => l.hostedpushErrorOldServer,
      HostedProblem.noViewWorkflow => l.hostedpushErrorViewWorkflow,
      HostedProblem.noAddWorkflow => l.hostedpushErrorAddWorkflow,
      HostedProblem.noChangeWorkflow => l.hostedpushErrorChangeWorkflow,
      HostedProblem.noUsername => l.hostedpushErrorUsername,
      HostedProblem.duplicateAccount => l.hostedpushErrorDuplicate,
      HostedProblem.notificationsDenied => l.hostedpushErrorPermission,
      HostedProblem.integrity => l.hostedpushErrorIntegrity,
      HostedProblem.fcm => l.pushRegistrationError,
      HostedProblem.testTimeout => l.hostedpushErrorTest,
    };
  }
  if (error is ApiException) {
    if (error.message == 'integrity_failed') return l.hostedpushErrorIntegrity;
    final known = switch (error.message) {
      'instance_full' => l.hostedpushErrorFull,
      'instance_limit' => l.hostedpushErrorInstanceLimit,
      'reminder_limit' => l.hostedpushErrorReminderLimit,
      'token_gone' => l.pushRegistrationError,
      'blocked' => l.hostedpushErrorBlocked,
      'integrity_unavailable' => l.hostedpushErrorUnavailable,
      _ => null,
    };
    if (known != null) return known;
    if (error.statusCode == 429) return l.hostedpushErrorRate;
  }
  return errorMessage(context, error);
}
