import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';

Widget heading(String text) => Align(alignment: Alignment.centerLeft, child: SectionHeader(text));

List<Widget> separated(List<Widget> rows) => [
  for (final (index, row) in rows.indexed) ...[if (index > 0) const Divider(indent: 56, endIndent: 16), row],
];

Widget setting(IconData icon, String title, {String? hint, VoidCallback? tap, Widget? trailing}) => ListTile(
  leading: Icon(icon),
  title: Text(title),
  subtitle: hint == null ? null : Text(hint),
  trailing: trailing ?? (tap == null ? null : const Icon(Icons.chevron_right)),
  onTap: tap,
);

Widget toggle(IconData icon, String title, bool value, ValueChanged<bool>? change, {String? hint}) => SwitchListTile(
  secondary: Icon(icon),
  title: Text(title),
  subtitle: hint == null ? null : Text(hint),
  value: value,
  onChanged: change,
);

Widget choice<T>(
  BuildContext context,
  IconData icon,
  String title,
  T selected,
  Map<T, String> options,
  ValueChanged<T> change,
) => setting(
  icon,
  title,
  hint: options[selected],
  tap: () => showDialog<void>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        for (final item in options.entries)
          ListTile(
            title: Text(item.value),
            trailing: selected == item.key ? Icon(Icons.check, color: ctx.colors.primary) : null,
            onTap: () {
              Navigator.pop(ctx);
              change(item.key);
            },
          ),
      ],
    ),
  ),
);

Future<void> runAction(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
  }
}
