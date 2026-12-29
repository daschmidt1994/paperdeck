import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/http_factory.dart';
import '../../core/api/server_account.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/language_button.dart';

enum _Method { password, token }

/// First-run setup and "add another instance". Supports username/password (exchanged for the user's API token,
/// the password itself is never stored) or a pasted API token, plus custom headers, own CA and mTLS.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.addAccount = false, this.reconfigure});

  final bool addAccount;
  final ServerAccount? reconfigure;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _HeaderRow {
  final name = TextEditingController();
  final value = TextEditingController();
  void dispose() {
    name.dispose();
    value.dispose();
  }
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _server = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _token = TextEditingController();
  final _displayName = TextEditingController();
  final _certPassword = TextEditingController();
  final _headers = <_HeaderRow>[];
  _Method _method = _Method.password;
  bool _busy = false;
  bool _obscure = true;
  bool _advanced = false;
  String? _error;
  String? _caPem;
  String? _caName;
  List<int>? _p12;
  String? _p12Name;

  @override
  void dispose() {
    for (final c in [_server, _username, _password, _token, _displayName, _certPassword]) {
      c.dispose();
    }
    for (final h in _headers) {
      h.dispose();
    }
    super.dispose();
  }

  // Re-run setup with non-secret fields only. Credentials must be supplied again.
  @override
  void initState() {
    super.initState();
    final account = widget.reconfigure;
    if (account == null) return;
    _server.text = account.baseUrl;
    _username.text = account.username;
    _displayName.text = account.displayName ?? '';
    _advanced = account.headerNames.isNotEmpty || account.hasCustomCa || account.hasClientCert;
    for (final name in account.headerNames) {
      _headers.add(_HeaderRow()..name.text = name);
    }
  }

  Future<void> _pickCa() async {
    final f = await FilePicker.pickFile();
    if (f == null) return;
    final bytes = await f.readAsBytes();
    setState(() {
      _caPem = utf8.decode(bytes, allowMalformed: true);
      _caName = f.name;
    });
  }

  Future<void> _pickP12() async {
    final f = await FilePicker.pickFile();
    if (f == null) return;
    final bytes = await f.readAsBytes();
    setState(() {
      _p12 = bytes;
      _p12Name = f.name;
    });
  }

  Future<void> _connect({String? pinned, bool allowHttp = false}) async {
    if (!_form.currentState!.validate()) return;
    final l = context.l10n;
    final baseUrl = normalizeBaseUrl(_server.text)!;
    if (baseUrl.startsWith('http://') && !allowHttp) {
      final ok = await confirmDialog(
        context,
        title: l.loginHttpWarningTitle,
        message: l.loginHttpWarning,
        confirmLabel: l.loginHttpContinue,
        destructive: true,
      );
      if (!ok) return;
      allowHttp = true;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final headers = {
      for (final h in _headers)
        if (h.name.text.trim().isNotEmpty) h.name.text.trim(): h.value.text,
    };
    try {
      await ref
          .read(sessionProvider.notifier)
          .login(
            LoginRequest(
              baseUrl: baseUrl,
              username: _method == _Method.password ? _username.text : '',
              password: _method == _Method.password ? _password.text : '',
              token: _method == _Method.token ? _token.text : '',
              displayName: _displayName.text.trim().isEmpty ? null : _displayName.text.trim(),
              headers: headers,
              caPem: _caPem,
              clientCertP12: _p12,
              clientCertPassword: _p12 == null ? null : _certPassword.text,
              pinnedCertSha256: pinned,
              allowCleartext: allowHttp,
            ),
            replaceAccountId: widget.reconfigure?.id,
          );
      if (!mounted) return;
      _password.clear();
      if (widget.addAccount) {
        context.go(Routes.home);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.kind == ApiErrorKind.untrustedCertificate && e.certificateSha256 != null && pinned == null) {
        setState(() => _busy = false);
        final trust = await _askTrust(e.certificateSha256!);
        if (trust) await _connect(pinned: e.certificateSha256, allowHttp: allowHttp);
        return;
      }
      setState(() => _error = errorMessage(context, e));
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _askTrust(String sha) async {
    final l = context.l10n;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.gpp_maybe_outlined),
        title: Text(l.certTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.certMessage),
            const SizedBox(height: 16),
            Text(l.certFingerprint, style: ctx.text.labelLarge),
            const SizedBox(height: 4),
            SelectableText(formatFingerprint(sha), style: ctx.text.bodySmall?.copyWith(fontFamily: 'monospace')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.actionCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.certTrust)),
        ],
      ),
    );
    return r ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: widget.addAccount ? AppBar(actions: const [LanguageButton(compact: true)]) : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Form(
              key: _form,
              child: ListView(
                padding: EdgeInsets.fromLTRB(24, widget.addAccount ? 32 : 8, 24, 32),
                children: [
                  if (!widget.addAccount) ...[
                    const Align(alignment: AlignmentDirectional.centerEnd, child: LanguageButton()),
                    Center(child: IconTileLarge(icon: Icons.description_outlined)),
                    const SizedBox(height: 24),
                  ],
                  Text(l.loginTitle, style: context.text.headlineMedium, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text(
                    l.loginSubtitle,
                    style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),
                  TextFormField(
                    controller: _server,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.url],
                    decoration: InputDecoration(
                      labelText: l.loginServer,
                      hintText: l.loginServerHint,
                      prefixIcon: const Icon(Icons.dns_outlined),
                    ),
                    validator: (v) => normalizeBaseUrl(v ?? '') == null ? l.loginServerInvalid : null,
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<_Method>(
                    segments: [
                      ButtonSegment(
                        value: _Method.password,
                        label: Text(l.loginMethodPassword),
                        icon: const Icon(Icons.person_outline),
                      ),
                      ButtonSegment(value: _Method.token, label: Text(l.loginMethodToken), icon: const Icon(Icons.key)),
                    ],
                    selected: {_method},
                    onSelectionChanged: (s) => setState(() => _method = s.first),
                  ),
                  const SizedBox(height: 16),
                  if (_method == _Method.password) ...[
                    TextFormField(
                      controller: _username,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                      decoration: InputDecoration(
                        labelText: l.loginUsername,
                        prefixIcon: const Icon(Icons.person_outline),
                      ),
                      validator: (v) => (v ?? '').trim().isEmpty ? l.loginRequired : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _password,
                      obscureText: _obscure,
                      autofillHints: const [AutofillHints.password],
                      onFieldSubmitted: (_) => _connect(),
                      decoration: InputDecoration(
                        labelText: l.loginPassword,
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: _obscure ? l.loginShowPassword : l.loginHidePassword,
                          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) => (v ?? '').isEmpty ? l.loginRequired : null,
                    ),
                  ] else
                    TextFormField(
                      controller: _token,
                      obscureText: _obscure,
                      autocorrect: false,
                      onFieldSubmitted: (_) => _connect(),
                      decoration: InputDecoration(
                        labelText: l.loginToken,
                        helperText: l.loginTokenHelp,
                        helperMaxLines: 2,
                        prefixIcon: const Icon(Icons.key),
                        suffixIcon: IconButton(
                          tooltip: _obscure ? l.loginShowToken : l.loginHideToken,
                          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) => (v ?? '').trim().isEmpty ? l.loginRequired : null,
                    ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _displayName,
                    decoration: InputDecoration(labelText: l.loginDisplayName, prefixIcon: const Icon(Icons.label_outline)),
                  ),
                  const SizedBox(height: 8),
                  _AdvancedSection(
                    expanded: _advanced,
                    onToggle: () => setState(() => _advanced = !_advanced),
                    headers: _headers,
                    onAddHeader: () => setState(() => _headers.add(_HeaderRow())),
                    onRemoveHeader: (h) => setState(() {
                      _headers.remove(h);
                      h.dispose();
                    }),
                    caName: _caName,
                    onPickCa: _pickCa,
                    onRemoveCa: () => setState(() {
                      _caPem = null;
                      _caName = null;
                    }),
                    p12Name: _p12Name,
                    onPickP12: _pickP12,
                    onRemoveP12: () => setState(() {
                      _p12 = null;
                      _p12Name = null;
                    }),
                    certPassword: _certPassword,
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _error == null
                        ? const SizedBox(height: 16)
                        : Padding(
                            key: ValueKey(_error),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Card(
                              color: context.colors.errorContainer,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Row(
                                  children: [
                                    Icon(Icons.error_outline, color: context.colors.onErrorContainer),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(_error!, style: TextStyle(color: context.colors.onErrorContainer)),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : () => _connect(),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: _busy
                        ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : Text(l.loginConnect),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class IconTileLarge extends StatelessWidget {
  const IconTileLarge({super.key, required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 88,
    height: 88,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [context.colors.primary, context.colors.tertiary],
      ),
      borderRadius: BorderRadius.circular(26),
    ),
    child: Icon(icon, size: 44, color: context.colors.onPrimary),
  );
}

class _AdvancedSection extends StatelessWidget {
  const _AdvancedSection({
    required this.expanded,
    required this.onToggle,
    required this.headers,
    required this.onAddHeader,
    required this.onRemoveHeader,
    required this.caName,
    required this.onPickCa,
    required this.onRemoveCa,
    required this.p12Name,
    required this.onPickP12,
    required this.onRemoveP12,
    required this.certPassword,
  });

  final bool expanded;
  final VoidCallback onToggle;
  final List<_HeaderRow> headers;
  final VoidCallback onAddHeader;
  final void Function(_HeaderRow) onRemoveHeader;
  final String? caName;
  final VoidCallback onPickCa;
  final VoidCallback onRemoveCa;
  final String? p12Name;
  final VoidCallback onPickP12;
  final VoidCallback onRemoveP12;
  final TextEditingController certPassword;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.tune),
          title: Text(l.loginAdvanced),
          trailing: AnimatedRotation(
            turns: expanded ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: const Icon(Icons.expand_more),
          ),
          onTap: onToggle,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          alignment: Alignment.topCenter,
          child: !expanded
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l.loginCustomHeaders, style: context.text.titleSmall),
                    Text(
                      l.loginCustomHeadersHelp,
                      style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    for (final h in headers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: h.name,
                                autocorrect: false,
                                decoration: InputDecoration(labelText: l.loginHeaderName, isDense: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: h.value,
                                autocorrect: false,
                                obscureText: true,
                                decoration: InputDecoration(labelText: l.loginHeaderValue, isDense: true),
                              ),
                            ),
                            IconButton(
                              tooltip: l.loginRemoveHeader,
                              icon: const Icon(Icons.close),
                              onPressed: () => onRemoveHeader(h),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: onAddHeader,
                        icon: const Icon(Icons.add),
                        label: Text(l.loginAddHeader),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _FileRow(
                      title: l.loginCustomCa,
                      help: l.loginCustomCaHelp,
                      fileName: caName,
                      onPick: onPickCa,
                      onRemove: onRemoveCa,
                    ),
                    const SizedBox(height: 8),
                    _FileRow(
                      title: l.loginClientCert,
                      help: l.loginClientCertHelp,
                      fileName: p12Name,
                      onPick: onPickP12,
                      onRemove: onRemoveP12,
                    ),
                    if (p12Name != null) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: certPassword,
                        obscureText: true,
                        decoration: InputDecoration(labelText: l.loginClientCertPassword),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.title,
    required this.help,
    required this.fileName,
    required this.onPick,
    required this.onRemove,
  });

  final String title;
  final String help;
  final String? fileName;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(fileName ?? help),
      trailing: fileName == null
          ? OutlinedButton(onPressed: onPick, child: Text(l.loginChooseFile))
          : TextButton(onPressed: onRemove, child: Text(l.loginRemoveFile)),
    );
  }
}
