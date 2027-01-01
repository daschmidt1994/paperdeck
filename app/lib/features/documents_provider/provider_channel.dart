import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/accounts/account_store.dart';
import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import 'documents_provider_service.dart';

/// Runs in the headless engine that `DartBridge.kt` starts when Android's file picker asks for Paperdeck's documents.
/// No UI and no provider container: only what [DocumentsProviderService] needs. `DartBridge.kt` registers just the
/// plugins used here (preferences, secure storage, sqflite); add others there too.
void runDocumentsProvider() {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('paperdeck/documents_provider');
  final cache = Completer<Directory>();
  final store = AccountStore(PlatformSecureKeyValue());
  CacheDb? db;
  final handler = ProviderChannelHandler(
    DocumentsProviderService(
      store: store,
      clientFor: (account) => paperlessClientFor(store, account),
      settings: () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload(); // Written by the app's engine; this one only has the values of its last read.
        return AppSettings.load(prefs);
      },
      database: () async {
        try {
          return db ??= await CacheDb.openReadOnly(p.join(await getDatabasesPath(), 'paperdeck_cache.db'));
        } on DatabaseException {
          // E.g. left behind by a crash until the app repairs it: online browsing works without it.
          return null;
        }
      },
      cache: () => cache.future,
    ),
  );
  channel.setMethodCallHandler(handler.handle);
  // Calls arrive only after this. The answer saves registering path_provider.
  unawaited(
    channel
        .invokeMethod<String>('ready')
        .then((path) => cache.complete(Directory(path!)), onError: cache.completeError),
  );
}

/// Maps channel calls to the service. Errors cross the channel as bare [ProviderError] names, so that no server text
/// or document data ends up in a system log.
class ProviderChannelHandler {
  ProviderChannelHandler(this.service);

  final DocumentsProviderService service;
  final _running = <int, CancelToken>{};

  Future<Object?> handle(MethodCall call) async {
    final arguments = call.arguments is Map ? call.arguments as Map : const <Object?, Object?>{};
    String text(String key) => arguments[key] as String;
    try {
      return await switch (call.method) {
        'roots' => service.roots(),
        'children' => service.children(text('id')),
        'recent' => service.recent(text('root')),
        'search' => service.search(text('root'), text('query')),
        'document' => service.document(text('id')),
        'isChild' => service.isChild(text('parent'), text('child')),
        'open' => _cancellable(arguments, (token) => service.open(text('id'), cancel: token)),
        'thumbnail' => _cancellable(arguments, (token) => service.thumbnail(text('id'), cancel: token)),
        'cancel' => Future<Object?>.sync(() {
          _running[arguments['request']]?.cancel();
          return null;
        }),
        _ => throw MissingPluginException(),
      };
    } on MissingPluginException {
      rethrow;
    } on ProviderException catch (e) {
      throw PlatformException(code: e.error.name);
    } catch (_) {
      throw PlatformException(code: ProviderError.failed.name);
    }
  }

  Future<String> _cancellable(Map<Object?, Object?> arguments, Future<String> Function(CancelToken) run) async {
    final request = arguments['request'] as int;
    final token = _running[request] = CancelToken();
    try {
      return await run(token);
    } finally {
      _running.remove(request);
    }
  }
}
