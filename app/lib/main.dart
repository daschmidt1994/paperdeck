import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'app/app.dart';
import 'features/push/push_bootstrap.dart';
import 'core/accounts/session.dart';
import 'core/data/retry_policy.dart';
import 'core/storage/app_settings.dart';
import 'core/storage/cache_db.dart';
import 'features/pick/pick_bridge.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // UnifiedPush starts a headless Flutter engine for background delivery.
  if (args.contains("--unifiedpush-bg")) return unifiedPushBackground();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final prefs = await SharedPreferences.getInstance();
  final db = await CacheDb.open(
    p.join(await getDatabasesPath(), 'paperdeck_cache.db'),
  );
  // Non-null when another app's file chooser opened us (PickActivity).
  final pick = await initialPickRequest();
  runApp(
    ProviderScope(
      retry: paperdeckRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        cacheDbProvider.overrideWithValue(db),
        pickRequestProvider.overrideWithValue(pick),
      ],
      child: const PaperdeckApp(),
    ),
  );
}
