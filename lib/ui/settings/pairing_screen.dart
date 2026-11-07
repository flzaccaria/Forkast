import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config.dart';
import '../../data/pairing_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../haptics.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key, this.initialCode, this.service})
      : onJoined = null;

  /// The join gate (migration 00034): the owner closed self-service household
  /// creation, so a device with no household lands here instead of the app.
  ///
  /// Only the "enter code" half: a device with no household has no code to
  /// show. It is the app's home, rendered BEFORE the bootstrap finishes, so
  /// there is no [AppScope] above it and nothing to pop: a successful redeem
  /// only hands the household to [onJoined], and the caller carries on with
  /// the startup exactly as after a bootstrap.
  const PairingScreen.joinGate({
    super.key,
    this.initialCode,
    this.service,
    required this.onJoined,
  });

  final String? initialCode;

  /// Injected by widget tests; the app uses the Supabase-backed one.
  final PairingService? service;

  /// Set only by [PairingScreen.joinGate].
  final ValueChanged<String>? onJoined;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  // Non `late final`: didChangeDependencies rigira a ogni cambio di
  // dipendenza ereditata (tema, locale) e la seconda assegnazione su un
  // `late final` solleva LateInitializationError a schermata aperta.
  late PairingService _service;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _service = widget.service ?? PairingService(Supabase.instance.client);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final onJoined = widget.onJoined;
    if (onJoined != null) {
      return Scaffold(
        appBar: AppBar(title: Text(l.joinGateTitle)),
        body: _EnterCodeTab(
          service: _service,
          initialCode: widget.initialCode,
          instructions: l.joinGateMessage,
          onJoined: onJoined,
        ),
      );
    }
    final hasInitialCode = widget.initialCode != null;
    return DefaultTabController(
      length: 2,
      initialIndex: hasInitialCode ? 1 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.pairingTitle),
          bottom: TabBar(
            tabs: [
              Tab(text: l.pairingShowCode),
              Tab(text: l.pairingEnterCode),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _ShowCodeTab(service: _service),
            _EnterCodeTab(
              service: _service,
              initialCode: widget.initialCode,
            ),
          ],
        ),
      ),
    );
  }
}

class _ShowCodeTab extends StatefulWidget {
  const _ShowCodeTab({required this.service});

  final PairingService service;

  @override
  State<_ShowCodeTab> createState() => _ShowCodeTabState();
}

class _ShowCodeTabState extends State<_ShowCodeTab> {
  String? _code;
  bool _loading = false;
  String? _error;
  Timer? _timer;
  int _remaining = 0;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _generate() async {
    final l = AppLocalizations.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pairing = await widget.service.createCode();
      if (!mounted) return;
      setState(() {
        _code = pairing.code;
        _remaining = pairing.remainingSeconds;
      });
      _startCountdown();
    } catch (e) {
      if (mounted) setState(() => _error = l.pairingGenerateError);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _startCountdown() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _remaining--);
      if (_remaining <= 0) {
        t.cancel();
        setState(() => _code = null);
      }
    });
  }

  static String _qrPayload(String code) {
    const base = AppConfig.appUrl;
    if (base.isEmpty) return code;
    // APP_URL è un dart-define non validato: se malformato, Uri.parse
    // solleverebbe DENTRO build() e il pannello di pairing sparirebbe senza
    // spiegazioni. Il fallback è il payload grezzo a 6 cifre, che funziona
    // comunque (inserimento manuale).
    try {
      return Uri.parse(base).replace(queryParameters: {'code': code}).toString();
    } on FormatException {
      return code;
    }
  }

  String get _countdownLabel {
    final m = (_remaining ~/ 60).toString().padLeft(2, '0');
    final s = (_remaining % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              l.pairingShowCodeInstructions,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (_code != null) ...[
              QrImageView(
                data: _qrPayload(_code!),
                version: QrVersions.auto,
                size: 200,
                backgroundColor: Colors.white,
              ),
              const SizedBox(height: 16),
              SelectableText(
                _code!,
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                      letterSpacing: 8,
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              Text(l.pairingExpiresIn(_countdownLabel),
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 24),
            ],
            if (_error != null) ...[
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 12),
            ],
            FilledButton.icon(
              onPressed: _loading ? null : _generate,
              icon: const Icon(Icons.qr_code),
              label: Text(_code == null ? l.pairingGenerate : l.pairingGenerateNew),
            ),
          ],
        ),
      ),
    );
  }
}

class _EnterCodeTab extends StatefulWidget {
  const _EnterCodeTab({
    required this.service,
    this.initialCode,
    this.instructions,
    this.onJoined,
  });

  final PairingService service;
  final String? initialCode;

  /// Replaces the default instructions (the join gate explains why it is
  /// there).
  final String? instructions;

  /// Join gate: receives the household instead of the AppScope switch +
  /// SnackBar + pop of the Settings flow.
  final ValueChanged<String>? onJoined;

  @override
  State<_EnterCodeTab> createState() => _EnterCodeTabState();
}

class _EnterCodeTabState extends State<_EnterCodeTab> {
  late final TextEditingController _controller;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialCode);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _redeem() async {
    final l = AppLocalizations.of(context);
    final code = PairingService.normalizeCode(_controller.text);
    if (code.isEmpty) return;
    final onJoined = widget.onJoined;
    // Not in the join gate: there is no AppScope above it yet.
    final appScope = onJoined == null ? AppScope.of(context) : null;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    var joined = false;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      String householdId;
      try {
        householdId = await widget.service.redeemCode(code);
      } on DeviceHasDataException catch (e) {
        // Phone used before pairing (11/10/2026): not a dead end any more.
        // Show what would be lost and redeem again only on an explicit yes;
        // the same code is still valid, the refused redeem changed nothing.
        // No spinner under the question: the app is waiting for the user.
        if (!mounted) return;
        setState(() => _loading = false);
        if (!await _confirmDiscardOwnData(context, e)) return;
        if (!mounted) return;
        setState(() => _loading = true);
        Haptics.destructive();
        householdId =
            await widget.service.redeemCode(code, discardOwnData: true);
      }
      if (!mounted) return;
      if (onJoined != null) {
        // The spinner stays on until the startup replaces this screen.
        joined = true;
        onJoined(householdId);
        return;
      }
      appScope!.onHouseholdChanged?.call(householdId);
      messenger.showSnackBar(
        SnackBar(content: Text(l.pairingSuccess)),
      );
      navigator.pop();
    } on PairingException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = l.pairingError);
    } finally {
      if (mounted && !joined) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            widget.instructions ?? l.pairingEnterCodeInstructions,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _controller,
            autofocus: true,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  letterSpacing: 8,
                ),
            decoration: const InputDecoration(
              counterText: '',
              hintText: '••••••',
            ),
          ),
          const SizedBox(height: 16),
          if (_error != null) ...[
            Text(_error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 12),
          ],
          FilledButton(
            onPressed: _loading ? null : _redeem,
            child: _loading
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l.pairingJoin),
          ),
        ],
      ),
    );
  }
}

/// Asks before a pairing that discards this phone's own content, or leaves it
/// to the other devices sharing it (migration 00031). The counts are the
/// point: "12 cene pianificate" is how a user notices they are holding the
/// phone with the family's data, and the last paragraph says how to go the
/// other way instead.
Future<bool> _confirmDiscardOwnData(
    BuildContext context, DeviceHasDataException e) async {
  final l = AppLocalizations.of(context);
  final scheme = Theme.of(context).colorScheme;
  final counts = [
    if ((e.userDishes ?? 0) > 0) l.pairingHasDataDishes(e.userDishes!),
    if ((e.plannedDinners ?? 0) > 0)
      l.pairingHasDataDinners(e.plannedDinners!),
  ];
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l.pairingHasDataTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in counts) Text('• $line'),
            if (counts.isNotEmpty) const SizedBox(height: 12),
            Text(e.isShared
                ? l.pairingHasDataShared(e.otherMembers!)
                : l.pairingHasDataDiscard),
            const SizedBox(height: 12),
            Text(l.pairingHasDataWrongPhone),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l.cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
              e.isShared ? l.pairingLeaveAndJoin : l.pairingDiscardAndJoin),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
