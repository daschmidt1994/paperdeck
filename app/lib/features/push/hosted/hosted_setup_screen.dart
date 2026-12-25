import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/common.dart';
import 'hosted_setup.dart';
import 'hosted_ui.dart';

/// Guided setup of "Paperdeck Push" for the active account.
class HostedSetupScreen extends ConsumerWidget {
  const HostedSetupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final state = ref.watch(hostedSetupProvider);
    void start() => ref.read(hostedSetupProvider.notifier).run();
    final labels = {
      HostedStep.requirements: l.hostedpushStepRequirements,
      HostedStep.permission: l.hostedpushStepPermission,
      HostedStep.register: l.hostedpushStepRegister,
      HostedStep.workflow: l.hostedpushStepWorkflow,
      HostedStep.subscribe: l.hostedpushStepSubscribe,
      HostedStep.test: l.hostedpushStepTest,
    };
    return Scaffold(
      appBar: AppBar(title: Text(l.hostedpushTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.hostedpushIntro),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.lock_outline, size: 20, color: context.colors.primary),
                      const SizedBox(width: 8),
                      Expanded(child: Text(l.hostedpushPrivacy, style: context.text.bodySmall)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final step in HostedStep.values)
            ListTile(
              key: ValueKey('hosted-${step.name}-${state.of(step).name}'),
              leading: switch (state.of(step)) {
                HostedStepState.pending => const Icon(Icons.circle_outlined),
                HostedStepState.running => const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                HostedStepState.done => Icon(Icons.check_circle, color: context.colors.primary),
                HostedStepState.failed => Icon(Icons.error_outline, color: context.colors.error),
              },
              title: Text(labels[step]!),
              subtitle: state.of(step) == HostedStepState.failed && state.error != null
                  ? Text(hostedErrorText(context, state.error!), style: TextStyle(color: context.colors.error))
                  : null,
            ),
          const SizedBox(height: 16),
          if (state.finished) ...[
            Text(l.hostedpushSuccess, textAlign: TextAlign.center, style: context.text.titleMedium),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(l.hostedpushDone)),
          ] else ...[
            FilledButton(
              onPressed: state.running ? null : start,
              child: Text(state.started ? l.hostedpushRetry : l.hostedpushStart),
            ),
            // Everything is configured; only the delivery check did not succeed (yet).
            if (state.subscribed && !state.running)
              TextButton(onPressed: () => Navigator.pop(context), child: Text(l.hostedpushCloseAnyway)),
          ],
        ],
      ),
    );
  }
}
