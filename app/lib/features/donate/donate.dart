import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/distribution.dart';
import '../../core/widgets/common.dart';
import '../settings/settings_rows.dart';

/// The developer's PayPal donation page.
final paypalDonationUri = Uri.parse('https://www.paypal.me/daschmidt94');

/// Where the "Support Paperdeck" row leads, or null when the build must not offer one.
///
/// Only the GitHub distribution on Android links to PayPal: the Google Play payments policy forbids leading users
/// to a payment method other than Play billing (donations to the developer included), and the App Store has the
/// same rule. Overridden in tests.
final donationUriProvider = Provider<Uri?>(
  (ref) =>
      !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          ref.watch(distributionProvider) == Distribution.github
      ? paypalDonationUri
      : null,
);

/// Row for the "Help & info" settings card. Empty where donations are not allowed.
List<Widget> donateSettingsRows(BuildContext context, WidgetRef ref) {
  final uri = ref.watch(donationUriProvider);
  if (uri == null) return const [];
  final l = context.l10n;
  return [
    setting(
      Icons.volunteer_activism_outlined,
      l.donateTitle,
      hint: l.donateHint,
      tap: () => runAction(context, () async {
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
          showSnack(context, l.errorUnknown);
        }
      }),
    ),
  ];
}
