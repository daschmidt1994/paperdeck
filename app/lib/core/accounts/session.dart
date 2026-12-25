import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/http_factory.dart';
import '../api/paperless_client.dart';
import '../api/server_account.dart';
import '../storage/cache_db.dart';
import 'account_store.dart';

final secureKeyValueProvider = Provider<SecureKeyValue>((ref) => PlatformSecureKeyValue());

final accountStoreProvider = Provider<AccountStore>((ref) => AccountStore(ref.watch(secureKeyValueProvider)));

final cacheDbProvider = Provider<CacheDb>(
  (ref) => throw StateError('cacheDbProvider must be overridden in main()'),
);

/// Logged-in state: every configured instance plus the active one with a ready API client.
class Session {
  const Session({required this.accounts, this.active, this.client});

  final List<ServerAccount> accounts;
  final ServerAccount? active;
  final PaperlessClient? client;

  bool get isLoggedIn => active != null && client != null;
}

/// Input of the login form.
class LoginRequest {
  const LoginRequest({
    required this.baseUrl,
    this.username = '',
    this.password = '',
    this.token = '',
    this.displayName,
    this.headers = const {},
    this.caPem,
    this.clientCertP12,
    this.clientCertPassword,
    this.pinnedCertSha256,
    this.allowCleartext = false,
  });

  final String baseUrl;
  final String username;
  final String password;

  /// When set, username/password are not used.
  final String token;
  final String? displayName;
  final Map<String, String> headers;
  final String? caPem;
  final List<int>? clientCertP12;
  final String? clientCertPassword;
  final String? pinnedCertSha256;
  final bool allowCleartext;

  TlsOptions get tls => TlsOptions(
    caPem: caPem,
    clientCertP12: clientCertP12,
    clientCertPassword: clientCertPassword,
    pinnedSha256: pinnedCertSha256,
  );
}

/// API client for any stored account (not only the active one), null without a token. The caller closes it.
Future<PaperlessClient?> paperlessClientFor(AccountStore store, ServerAccount account) async {
  final secrets = await store.secrets(account.id);
  if (secrets == null || secrets.token.isEmpty) return null;
  return PaperlessClient(
    baseUrl: account.baseUrl,
    token: secrets.token,
    apiVersion: account.apiVersion > 0 ? account.apiVersion : kMaxApiVersion,
    serverVersion: account.serverVersion,
    extraHeaders: secrets.headers,
    tls: TlsOptions(
      caPem: secrets.caPem,
      clientCertP12: secrets.clientCertP12,
      clientCertPassword: secrets.clientCertPassword,
      pinnedSha256: account.pinnedCertSha256,
    ),
  );
}

class SessionNotifier extends AsyncNotifier<Session> {
  AccountStore get _store => ref.read(accountStoreProvider);

  @override
  Future<Session> build() async {
    final store = ref.watch(accountStoreProvider);
    final accounts = await store.accounts();
    if (accounts.isEmpty) return const Session(accounts: []);
    final activeId = await store.activeId();
    final active = accounts.firstWhere((a) => a.id == activeId, orElse: () => accounts.first);
    final client = await paperlessClientFor(_store, active);
    if (client == null) return Session(accounts: accounts);
    ref.onDispose(client.close);
    return Session(accounts: accounts, active: active, client: client);
  }

  /// Logs in (token or username/password), negotiates the API version and makes the account active.
  /// Throws [ApiException] on failure; nothing is stored then.
  Future<ServerAccount> login(LoginRequest req, {String? replaceAccountId}) async {
    final baseUrl = normalizeBaseUrl(req.baseUrl);
    if (baseUrl == null) throw ArgumentError('baseUrl');
    var token = req.token.trim();
    if (token.isEmpty) {
      token = await PaperlessClient.obtainToken(
        baseUrl: baseUrl,
        username: req.username.trim(),
        password: req.password,
        extraHeaders: req.headers,
        tls: req.tls,
      );
    }
    final info = await PaperlessClient.probe(baseUrl: baseUrl, token: token, extraHeaders: req.headers, tls: req.tls);
    // Never reuse another server or user's offline data when repeating setup.
    final previous = state.value?.accounts.where((a) => a.id == replaceAccountId).firstOrNull;
    final sameIdentity = previous != null && previous.baseUrl == baseUrl &&
        (previous.userId != null
            ? previous.userId == info.user?.id
            : previous.username.isNotEmpty && previous.username == (info.user?.username ?? req.username.trim()));
    final account = ServerAccount(
      id: sameIdentity ? previous.id : const Uuid().v4(),
      baseUrl: baseUrl,
      username: info.user?.username ?? req.username.trim(),
      displayName: req.displayName,
      apiVersion: info.apiVersion,
      serverVersion: info.serverVersion,
      userId: info.user?.id,
      headerNames: req.headers.keys.toList(),
      pinnedCertSha256: req.pinnedCertSha256,
      hasCustomCa: req.caPem != null && req.caPem!.trim().isNotEmpty,
      hasClientCert: req.clientCertP12 != null,
      allowCleartext: req.allowCleartext,
    );
    await _store.save(
      account,
      secrets: AccountSecrets(
        token: token,
        headers: req.headers,
        caPem: req.caPem,
        clientCertP12: req.clientCertP12,
        clientCertPassword: req.clientCertPassword,
      ),
    );
    await _store.setActive(account.id);
    ref.invalidateSelf();
    await future;
    return account;
  }

  Future<void> switchTo(String accountId) async {
    await _store.setActive(accountId);
    ref.invalidateSelf();
    await future;
  }

  Future<void> updateAccount(ServerAccount account) async {
    await _store.save(account);
    ref.invalidateSelf();
    await future;
  }

  /// Removes the active (or given) account including its secrets and cached data.
  Future<void> logout({String? accountId}) async {
    final id = accountId ?? state.value?.active?.id;
    if (id == null) return;
    await _store.remove(id);
    await ref.read(cacheDbProvider).clearAccount(id);
    ref.invalidateSelf();
    await future;
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, Session>(SessionNotifier.new);

/// Creates clients for accounts other than the active one (notifications, reminder sync); tests override it.
final accountClientProvider = Provider<Future<PaperlessClient?> Function(ServerAccount)>((ref) {
  final store = ref.watch(accountStoreProvider);
  return (account) => paperlessClientFor(store, account);
});

/// API client of the active account. Only read below the logged-in shell.
final clientProvider = Provider<PaperlessClient>((ref) {
  final client = ref.watch(sessionProvider).value?.client;
  if (client == null) throw StateError('No active Paperless account');
  return client;
});

final activeAccountProvider = Provider<ServerAccount>((ref) {
  final account = ref.watch(sessionProvider).value?.active;
  if (account == null) throw StateError('No active Paperless account');
  return account;
});
