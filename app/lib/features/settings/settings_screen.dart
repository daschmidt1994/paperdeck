import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../push/push_settings_card.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.actionSettings)),
    body: ListView(padding: const EdgeInsets.all(12), children: const [PushSettingsCard()]),
  );
}
