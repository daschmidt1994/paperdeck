import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/accounts/session.dart';
import '../../reminders/hosted_reminder_sync.dart';
import 'hosted_manager.dart';
import 'hosted_platform.dart';

enum HostedStep { requirements, permission, register, workflow, subscribe, test }

enum HostedStepState { pending, running, done, failed }

class HostedSetupState {
  const HostedSetupState({this.steps = const {}, this.error});
  final Map<HostedStep, HostedStepState> steps;

  /// Why the failed step failed.
  final Object? error;

  HostedStepState of(HostedStep step) => steps[step] ?? HostedStepState.pending;
  bool get started => steps.isNotEmpty;
  bool get running => steps.values.contains(HostedStepState.running);
  bool get finished => of(HostedStep.test) == HostedStepState.done;

  /// Push is set up; only the delivery check is missing.
  bool get subscribed => of(HostedStep.subscribe) == HostedStepState.done;
}

/// How long the wizard waits for the test push.
final hostedTestTimeoutProvider = Provider<Duration>((_) => const Duration(seconds: 45));

/// The wizard's state machine. [run] continues with the first step that is not done yet, so it also retries.
class HostedSetup extends Notifier<HostedSetupState> {
  String? _username, _instanceId;

  @override
  HostedSetupState build() => const HostedSetupState();

  Future<void> run() async {
    if (state.running || state.finished) return;
    final account = ref.read(activeAccountProvider);
    final client = ref.read(clientProvider);
    final manager = ref.read(hostedManagerProvider);
    for (final step in HostedStep.values) {
      if (state.of(step) == HostedStepState.done) continue;
      _set(step, HostedStepState.running);
      try {
        switch (step) {
          case HostedStep.requirements:
            _username = await manager.checkRequirements(client, account);
          case HostedStep.permission:
            await manager.requestPermission();
          case HostedStep.register:
            await manager.register();
          case HostedStep.workflow:
            _instanceId = await manager.connectInstance(client, account.id);
          case HostedStep.subscribe:
            await manager.subscribe(account.id, _instanceId!, _username!);
            unawaited(ref.read(hostedReminderSyncProvider).syncQuietly(account.id));
          case HostedStep.test:
            await _test(manager, _instanceId!);
        }
      } catch (e) {
        if (ref.mounted) _set(step, HostedStepState.failed, e);
        return;
      }
      if (!ref.mounted) return;
      _set(step, HostedStepState.done);
    }
  }

  Future<void> _test(HostedManager manager, String instanceId) async {
    final arrived = Completer<void>();
    // Listen before sending: the push may be faster than the HTTP answer.
    final subscription = ref.read(hostedTestArrivalsProvider).stream.listen((id) {
      if (id == instanceId && !arrived.isCompleted) arrived.complete();
    });
    try {
      await manager.sendTest(instanceId);
      await arrived.future.timeout(
        ref.read(hostedTestTimeoutProvider),
        onTimeout: () => throw const HostedException(HostedProblem.testTimeout),
      );
    } finally {
      unawaited(subscription.cancel());
    }
  }

  void _set(HostedStep step, HostedStepState value, [Object? error]) =>
      state = HostedSetupState(steps: {...state.steps, step: value}, error: error);
}

final hostedSetupProvider = NotifierProvider.autoDispose<HostedSetup, HostedSetupState>(HostedSetup.new);
