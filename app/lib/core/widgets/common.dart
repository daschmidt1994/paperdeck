import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../api/api_exception.dart';
import '../theme/app_theme.dart';

extension L10nX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
}

/// Human readable, localised message for any error thrown by the data layer.
String errorMessage(BuildContext context, Object error) {
  final l = context.l10n;
  if (error is! ApiException) return l.errorUnknown;
  final base = switch (error.kind) {
    ApiErrorKind.network => l.errorNetwork,
    ApiErrorKind.untrustedCertificate => l.errorCertificate,
    ApiErrorKind.unauthorized => l.errorUnauthorized,
    ApiErrorKind.forbidden => l.errorForbidden,
    ApiErrorKind.notFound => l.errorNotFound,
    ApiErrorKind.validation => error.firstMessage ?? l.errorValidation,
    ApiErrorKind.unsupported => l.errorUnsupported,
    ApiErrorKind.server => l.errorServer('${error.statusCode ?? ''}'),
    ApiErrorKind.cancelled || ApiErrorKind.unknown => error.firstMessage ?? l.errorUnknown,
  };
  return base;
}

void showErrorSnack(BuildContext context, Object error) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(errorMessage(context, error))));
}

void showSnack(BuildContext context, String message, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action));
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 88, color: context.colors.onSurfaceVariant.withValues(alpha: 0.6)),
            const SizedBox(height: 20),
            Text(title, style: context.text.headlineSmall, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(
                message!,
                style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final offline = error is ApiException && (error as ApiException).isOfflineError;
    return EmptyState(
      icon: offline ? Icons.cloud_off_outlined : Icons.error_outline,
      title: errorMessage(context, error),
      action: onRetry == null
          ? null
          : FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: Text(context.l10n.actionRetry),
            ),
    );
  }
}

/// Renders an [AsyncValue] with loading spinner and error view.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({super.key, required this.value, required this.data, this.onRetry, this.loading});

  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final VoidCallback? onRetry;
  final Widget? loading;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      data: data,
      loading: () => loading ?? const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorView(error: e, onRetry: onRetry),
    );
  }
}

/// Thin strip shown when data comes from the offline cache.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.updatedAt});

  final DateTime? updatedAt;

  @override
  Widget build(BuildContext context) {
    final time = updatedAt == null
        ? '–'
        : DateFormat.yMd(Localizations.localeOf(context).toString()).add_Hm().format(updatedAt!);
    return Material(
      color: context.colors.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.cloud_off_outlined, size: 18, color: context.colors.onTertiaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                context.l10n.offlineBanner(time),
                style: context.text.labelLarge?.copyWith(color: context.colors.onTertiaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Square icon tile with rounded corners (settings cards, add-document sheet, dashboard).
class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, this.size = 44});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: context.colors.primaryContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusIcon),
      ),
      child: Icon(icon, color: context.colors.onPrimaryContainer, size: size * 0.5),
    );
  }
}

/// Collapsible card used on the settings screen: icon tile, title, one-line summary, chevron.
class ExpandableSectionCard extends StatefulWidget {
  const ExpandableSectionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.children,
    this.initiallyExpanded = false,
  });

  final IconData icon;
  final String title;
  final String summary;
  final List<Widget> children;
  final bool initiallyExpanded;

  @override
  State<ExpandableSectionCard> createState() => _ExpandableSectionCardState();
}

class _ExpandableSectionCardState extends State<ExpandableSectionCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Row(
                children: [
                  IconTile(icon: widget.icon, size: 40),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                        Text(
                          widget.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.expand_more, color: context.colors.primary),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Column(children: [const Divider(), ...widget.children, const SizedBox(height: 8)])
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// Small blue header inside a settings card ("Synchronisation", "Speicher", …).
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Text(
        title,
        style: context.text.titleSmall?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Pill with a count, e.g. next to a saved view or in the labels header.
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: context.colors.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        NumberFormat.decimalPattern(Localizations.localeOf(context).toString()).format(count),
        style: context.text.labelLarge?.copyWith(color: context.colors.onPrimaryContainer, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Coloured tag chip using the tag's Paperless colour.
class TagChip extends StatelessWidget {
  const TagChip({super.key, required this.name, this.color, this.textColor, this.dense = true});

  final String name;
  final String? color;
  final String? textColor;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final bg = parseHexColor(color, context.colors.secondaryContainer);
    final fg = parseHexColor(
      textColor,
      ThemeData.estimateBrightnessForColor(bg) == Brightness.dark ? Colors.white : Colors.black,
    );
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 12, vertical: dense ? 2 : 6),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: (dense ? context.text.labelMedium : context.text.labelLarge)?.copyWith(color: fg),
      ),
    );
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  String? confirmLabel,
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.actionCancel)),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: ctx.colors.error, foregroundColor: ctx.colors.onError)
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel ?? ctx.l10n.actionOk),
        ),
      ],
    ),
  );
  return result ?? false;
}

String formatDate(BuildContext context, DateTime? date) {
  if (date == null) return '';
  return DateFormat.yMd(Localizations.localeOf(context).toString()).format(date);
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// Rebuilds [child] on the given provider without exposing ref in leaf widgets.
typedef RefBuilder = Widget Function(BuildContext context, WidgetRef ref);
