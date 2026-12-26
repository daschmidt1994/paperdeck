import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/settings/settings_rows.dart';
import '../storage/app_settings.dart';
import 'common.dart';

/// Small "Language: … ▾" menu with the choices of Settings › Appearance, for screens before sign-in. Languages are
/// named in their own language.
class LanguageButton extends ConsumerWidget {
  const LanguageButton({super.key, this.compact = false});

  /// Only the globe, for app bars.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final current = ref.watch(appSettingsProvider.select((s) => s.localeCode));
    final choices = <String?, String>{null: l.settingsSystem, 'de': l.settingsGerman, 'en': l.settingsEnglish};
    return MenuAnchor(
      menuChildren: [
        for (final choice in choices.entries)
          MenuItemButton(
            leadingIcon: Visibility.maintain(visible: choice.key == current, child: const Icon(Icons.check)),
            onPressed: () => runAction(
              context,
              () => ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(localeCode: choice.key)),
            ),
            child: Text(choice.value),
          ),
      ],
      builder: (context, menu, _) {
        final name = l.languageButton(choices[current] ?? l.settingsEnglish);
        void toggle() => menu.isOpen ? menu.close() : menu.open();
        if (compact) return IconButton(onPressed: toggle, tooltip: name, icon: const Icon(Icons.language));
        return TextButton.icon(
          onPressed: toggle,
          icon: const Icon(Icons.language, size: 18),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(name)),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
        );
      },
    );
  }
}
