import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'core/app_update.dart';
import 'core/clear_url_query.dart';
import 'core/safe_area_insets.dart';
import 'core/locale_provider.dart';
import 'core/seed_name_resolver.dart';
import 'data/bootstrap.dart';
import 'data/current_household.dart';
import 'data/database.dart';
import 'data/open_database.dart';
import 'data/powersync_connector.dart';
import 'data/import_recipes.dart';
import 'data/repositories/ingredient_repository.dart';
import 'data/seed_catalog.dart';
import 'data/seed_dishes.dart';
import 'data/sync_watchdog.dart';
import 'l10n/generated/app_localizations.dart';
import 'ui/app_scope.dart';
import 'ui/widgets/safe_area_media_query.dart';
import 'ui/app_shell.dart';
import 'ui/settings/pairing_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Auto-update silente (web): se il deploy ha pubblicato una build diversa
  // da quella in esecuzione, forceAppUpdate() ricarica l'app da solo. Fire
  // and forget PRIMA del boot pesante: se scatta, tanto vale ricaricare
  // subito; se fallisce (offline), l'app parte normalmente in locale.
  unawaited(maybeAutoUpdate(AppConfig.buildId));
  final prefs = await SharedPreferences.getInstance();
  final localeNotifier = LocaleNotifier(prefs);
  runApp(ForkastApp(localeNotifier: localeNotifier));
}

class ForkastApp extends StatelessWidget {
  const ForkastApp({super.key, required this.localeNotifier});

  final LocaleNotifier localeNotifier;

  @override
  Widget build(BuildContext context) {
    return LocaleScope(
      notifier: localeNotifier,
      child: ListenableBuilder(
        listenable: localeNotifier,
        builder: (context, _) => _BootstrapGate(
          localeNotifier: localeNotifier,
        ),
      ),
    );
  }
}

class _Bootstrapped {
  _Bootstrapped(this.database, this.householdId);

  final AppDatabase database;
  final String householdId;
}

class _BootstrapGate extends StatefulWidget {
  const _BootstrapGate({required this.localeNotifier});

  final LocaleNotifier localeNotifier;

  @override
  State<_BootstrapGate> createState() => _BootstrapGateState();
}

class _BootstrapGateState extends State<_BootstrapGate> {
  late final Future<_Bootstrapped> _future = _bootstrap();

  /// Safe-area web (iOS): su nativo resta zero e non notifica mai.
  final _safeAreaInsets = SafeAreaInsetsNotifier()..start();

  String? _householdOverride;

  final String? _pairingCode = Uri.base.queryParameters['code'];
  bool _urlCleared = false;

  /// Join gate (migration 00034): set while this device has no household and
  /// the owner has closed household creation. The join screen completes it
  /// with the household the device redeemed into.
  Completer<String>? _join;

  /// The device got in through the join gate: the `?code=` (if any) is spent,
  /// and the pairing screen must not open again over the app.
  bool _joinedAtStartup = false;

  /// [ensureHousehold], or the join gate when the server refuses to create a
  /// household. The startup then continues exactly as after a bootstrap: the
  /// household row arrives with the first checkpoint and the seed chain waits
  /// for it (BT-53e), so the family household is never re-seeded. A redeem
  /// does not need the gate open (00034 gates only the new-household path).
  Future<String> _householdOrJoin(AppDatabase db, String deviceId) async {
    try {
      return await ensureHousehold(db, deviceId);
    } on BootstrapClosedException {
      final join = Completer<String>();
      if (mounted) setState(() => _join = join);
      final householdId = await join.future;
      if (mounted) {
        setState(() {
          _join = null;
          _joinedAtStartup = true;
        });
      }
      return householdId;
    }
  }

  Future<_Bootstrapped> _bootstrap() async {
    if (!AppConfig.isConfigured) {
      throw StateError(
        'Missing configuration. Launch with --dart-define for '
        'SUPABASE_URL, SUPABASE_ANON_KEY and POWERSYNC_URL.',
      );
    }

    // Tempi di boot: visibili con `debugPrint` in build debug/--profile (in
    // release web NON arrivano alla console — vedi la nota su tool/recipe_import
    // in CLAUDE.md). Ogni riga è la durata del singolo passo; i tre passi
    // paralleli partono insieme, quindi il percorso critico è il più lento
    // dei tre, non la somma.
    final bootWatch = Stopwatch()..start();
    Future<T> timed<T>(String name, Future<T> future) async {
      final sw = Stopwatch()..start();
      try {
        return await future;
      } finally {
        debugPrint('boot[$name] ${sw.elapsedMilliseconds}ms '
            '(t=${bootWatch.elapsedMilliseconds}ms)');
      }
    }

    // Indipendenti tra loro: Supabase.initialize legge la sessione da
    // localStorage (nessuna rete: setInitialSession; l'eventuale refresh del
    // token scaduto avviene dopo, in background), l'apertura PowerSync
    // istanzia worker + WASM SQLite, le traduzioni sono un asset da ~27 KB.
    // In serie sommavano; in parallelo il percorso critico è il solo WASM.
    // `Future.wait` (eagerError:false) attende tutti e rilancia il primo
    // errore, senza lasciare rejection orfane se un passo fallisce.
    final powerSyncFuture = timed('powersync.open', openPowerSyncDatabase());
    await Future.wait([
      timed(
        'supabase.init',
        Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: AppConfig.supabaseAnonKey,
        ),
      ),
      powerSyncFuture,
      timed('translations', SeedNameResolver.instance.load()),
    ]);
    final powerSyncDb = await powerSyncFuture;
    final db = AppDatabase(powerSyncDb);

    final deviceId = await timed('auth', ensureAnonAuth());
    // Includes the time spent on the join gate, when there is one.
    final householdId =
        await timed('household', _householdOrJoin(db, deviceId));
    CurrentHousehold.id = householdId;

    unawaited(powerSyncDb.connect(connector: SupabaseConnector()));
    // Watchdog: se lo stream sync resta incantato (errore + niente checkpoint
    // recenti — es. dopo un redeploy dell'istanza), disconnect+connect
    // automatico invece del reload manuale. Vive quanto l'app: niente stop.
    SyncWatchdog(powerSyncDb).start();

    // Seed the ingredient catalog first, then the dishes that reference it by
    // name. Chained so dish resolution always sees a populated catalog; the
    // whole chain is fire-and-forget so it never blocks startup.
    //
    // The CSV recipe import (FR-36) is the last link and is a DIFFERENT kind of
    // step: the two seeds above are run-once per household (gated by
    // `household.seeded_at`), while this one is repeatable and idempotent per
    // row, so shipping a new batch of curated recipes only means shipping new
    // CSV rows. It must run after the ingredient seed because recipes resolve
    // ingredients by name.
    //
    // Ogni anello è isolato: la catena è `unawaited`, quindi un'eccezione in un
    // passo qualsiasi non solo saltava tutti i successivi, ma finiva in un
    // errore di zona non gestito — nessuna traccia a schermo né in console. Il
    // sintomo era indistinguibile da "l'import non ha trovato niente da fare".
    // Ora un passo che fallisce si logga e la catena prosegue.
    unawaited(() async {
      // Priorità alla UI: Piano e Lista montano nei primissimi frame e le
      // loro query iniziali devono entrare nella coda del worker SQLite PRIMA
      // delle letture di questa catena (l'import FR-36 legge catalogo e
      // piatti per intero a ogni avvio, e il parsing dei CSV ~1,7 MB è CPU
      // sul main thread web). Su un avvio già seedato la catena è quasi
      // tutta no-op ma le sue letture no; qualche secondo dopo il primo
      // frame i dati delle tab sono già a schermo. Al primo avvio assoluto
      // il ritardo è trascurabile rispetto ai ~134 s dell'import.
      // (Ingredienti/Piatti arrivano col warm-up di app_shell, ~5 s.)
      await Future<void>.delayed(const Duration(seconds: 3));

      // La catena può durare minuti (l'import FR-36 da solo ~2). In quel
      // tempo l'utente può abbinare il dispositivo a un altro household: da
      // lì in poi `householdId` punta all'household ABBANDONATO (cancellato
      // lato server dal redeem), e ogni passo successivo scriverebbe migliaia
      // di righe destinate solo a essere respinte dalla FK e revocate in
      // sync-down — churn di coda puro. Prima di ogni passo si riverifica che
      // la membership locale punti ancora qui; l'import per il NUOVO
      // household parte al prossimo avvio (o da Impostazioni).
      Future<bool> stillCurrent() async {
        final m = await (db.select(db.memberships)
              ..where((m) => m.deviceId.equals(deviceId))
              ..limit(1))
            .getSingleOrNull();
        // Membership non ancora sincronizzata (primo avvio) → si procede.
        return m == null || m.householdId == householdId;
      }

      Future<void> step(String name, Future<void> Function() run) async {
        if (!await stillCurrent()) {
          debugPrint('startup[$name] saltato: household cambiato (pairing)');
          return;
        }
        try {
          await run();
        } catch (e, st) {
          debugPrint('startup[$name] fallito: $e\n$st');
        }
      }

      // Gate sulla riga household locale (04/08/2026): `seeded_at` vive lì,
      // e senza quella riga "seedato o no?" non è decidibile. Su un device
      // APPENA APPAIATO la riga arriva col primo checkpoint (bucket priorità
      // 1, secondi) e porta seeded_at GIÀ impostato; senza questo gate
      // seedCatalogIfNeeded vedeva catalogo locale vuoto + seeded_at ignoto e
      // RI-SEEDAVA l'household di famiglia da zero (catalogo → piatti →
      // import FR-36, ~30k righe): il server le respingeva una a una
      // (duplicati), la coda di upload non si svuotava mai, i download non si
      // applicavano mai — e al riavvio successivo la riga mancava ancora,
      // quindi si ri-seedava. Livelock completo (il "Upload in corso" infinito
      // del 04/08). Se la rete manca la catena resta qui e riproverà al
      // prossimo avvio: un seed rimandato è recuperabile, uno sbagliato no.
      while (true) {
        final hh = await (db.select(db.households)
              ..where((h) => h.id.equals(householdId))
              ..limit(1))
            .getSingleOrNull();
        if (hh != null) break;
        if (!await stillCurrent()) {
          debugPrint('startup[gate] household cambiato durante l\'attesa');
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }

      await step('migrateUnits',
          () => IngredientRepository(db, householdId).migrateUnitsToEnum());
      await step('seedCatalog', () => seedCatalogIfNeeded(db, householdId));
      await step('backfillSeedKeys', () => backfillSeedKeys(db, householdId));
      await step(
          'backfillRoundingKind', () => backfillRoundingKind(db, householdId));
      await step('seedDishes', () => seedDishesIfNeeded(db, householdId));
      // Ha già il suo try/catch, che logga sempre l'esito.
      if (await stillCurrent()) {
        await importRecipesSafely(db, householdId);
      }
    }());

    debugPrint('boot pronto in ${bootWatch.elapsedMilliseconds}ms');
    return _Bootstrapped(db, householdId);
  }

  MaterialApp _materialApp({required Widget home}) {
    return MaterialApp(
      title: 'Forkast',
      theme: forkastLightTheme,
      darkTheme: forkastDarkTheme,
      locale: widget.localeNotifier.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Inietta le safe-area iOS in MediaQuery (l'engine web le ignora —
      // vedi core/safe_area_insets.dart). Sta nel builder così copre OGNI
      // route del Navigator, dialog e bottom sheet compresi. Su nativo il
      // notifier vale sempre zero e questo è un passthrough puro.
      builder: (context, child) => SafeAreaMediaQuery(
        insets: _safeAreaInsets,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Bootstrapped>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _materialApp(
            home: _BootstrapErrorScreen(
              error: snapshot.error!,
              stackTrace: snapshot.stackTrace,
            ),
          );
        }
        // Before the spinner: while the join gate is up the bootstrap future
        // is still pending, and a spinner here would wait forever.
        final join = _join;
        if (join != null) {
          return _materialApp(
            home: PairingScreen.joinGate(
              initialCode: _pairingCode,
              onJoined: (householdId) {
                if (!join.isCompleted) join.complete(householdId);
              },
            ),
          );
        }
        if (!snapshot.hasData) {
          return _materialApp(
            home: const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final data = snapshot.data!;
        if (_pairingCode != null && !_urlCleared) {
          _urlCleared = true;
          clearUrlQuery();
        }
        return AppScope(
          database: data.database,
          householdId: _householdOverride ?? data.householdId,
          onHouseholdChanged: (id) {
            // Si aggiorna SOLO l'household visto dal connector: da qui in poi
            // le op accodate per l'household abbandonato (cancellato dal
            // redeem) vengono scartate senza nemmeno una richiesta HTTP.
            //
            // ⚠️ NON svuotare qui la coda di PowerSync (`DELETE FROM ps_crud`):
            // è stato provato il 04/08/2026 e va evitato. Manipolare lo stato
            // interno del client fuori dalla sua API lo lascia in attesa di un
            // write-checkpoint che non arriverà mai: resta "Connesso", non
            // segnala errori e SMETTE di applicare i checkpoint successivi —
            // il device non riceve più nulla finché non si ricarica la pagina.
            // Lo skip nel connector ottiene lo stesso risultato (zero HTTP)
            // lasciando coerente lo stato del client.
            CurrentHousehold.id = id;
            setState(() => _householdOverride = id);
          },
          child: _materialApp(
            home: AppShell(
              pairingCode: _joinedAtStartup ? null : _pairingCode,
            ),
          ),
        );
      },
    );
  }
}

class _BootstrapErrorScreen extends StatelessWidget {
  const _BootstrapErrorScreen({required this.error, this.stackTrace});

  final Object error;
  final StackTrace? stackTrace;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // BootstrapException carries a message written for the user; anything else
    // is unexpected and must not leak internals in release (P3.1). Raw error
    // text + stack trace are shown only in debug builds.
    final captchaFailed = error is CaptchaFailedException;
    final userMessage = captchaFailed
        ? l.bootstrapCaptchaFailed
        : error is BootstrapException
            ? error.toString()
            : l.bootstrapErrorGeneric;
    return Scaffold(
      appBar: AppBar(title: Text(l.bootstrapError)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              userMessage,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (captchaFailed) ...[
              const SizedBox(height: 16),
              // The token is single-use and expires after 300 s: only a new
              // check can help, a reload alone would come back here.
              FilledButton(
                onPressed: restartCaptcha,
                child: Text(l.bootstrapCaptchaRetry),
              ),
            ],
            if (kDebugMode) ...[
              const SizedBox(height: 16),
              SelectableText(
                error.toString(),
                style: const TextStyle(fontSize: 12),
              ),
              if (stackTrace != null) ...[
                const SizedBox(height: 8),
                SelectableText(
                  stackTrace.toString(),
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
