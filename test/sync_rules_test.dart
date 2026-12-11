import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/powersync_schema.dart';
import 'package:yaml/yaml.dart';

/// Tripwire sulla Sync Config di PowerSync (powersync/sync-rules.yaml).
///
/// Il file nel repo è la fonte di verità (lo deploya il job sync-config di deploy.yml) e
/// ogni suo errore qui sotto è SILENZIOSO in produzione:
/// - una tabella dello schema client assente non sincronizza tra i device
///   (è successo con `list_recurring_exclusion` e `list_event`, assenti fino
///   al 04/08/2026: esclusioni ricorrenti e audit log non arrivavano
///   all'altro telefono);
/// - uno stream senza `auto_subscribe: true` non sincronizza NULLA: l'app usa
///   il `connect()` dell'SDK e non si iscrive mai a uno stream per nome;
/// - una query che non passa da `my_households` manda i dati a chiunque abbia
///   un JWT, cioè a tutta internet (CLAUDE.md, "Security hardening").
/// Stesso spirito del tripwire `_tableOrder` in powersync_connector_test.
/// Dal 05/12/2026 il file è in formato Sync Streams (le Sync Rules
/// `bucket_definitions` sono deprecate da PowerSync).
void main() {
  final source = File('powersync/sync-rules.yaml').readAsStringSync();
  final config = loadYaml(source) as YamlMap;
  // Vuoto se il file non è a Sync Streams: fallisce il primo test, con il
  // motivo, invece di un cast in fase di caricamento.
  final streams = (config['streams'] as YamlMap?) ?? YamlMap();

  /// Le query di uno stream, `query:` o `queries:` che sia.
  List<String> queriesOf(String stream) {
    final def = streams[stream] as YamlMap;
    final many = def['queries'] as YamlList?;
    return [
      if (def['query'] != null) def['query'] as String,
      if (many != null) ...many.cast<String>(),
    ];
  }

  /// Tabella → stream che la sincronizza.
  final streamOfTable = <String, List<String>>{};
  for (final name in streams.keys.cast<String>()) {
    for (final q in queriesOf(name)) {
      final table = RegExp(r'\bFROM (\w+)\b').firstMatch(q)!.group(1)!;
      (streamOfTable[table] ??= []).add(name);
    }
  }

  test('è una Sync Config a Sync Streams (edition 3), non Sync Rules', () {
    expect(config.containsKey('bucket_definitions'), isFalse,
        reason: 'Le Sync Rules sono deprecate da PowerSync e verranno '
            'rimosse alla prossima major del servizio.');
    expect((config['config'] as YamlMap)['edition'], 3);
  });

  test('ogni tabella dello schema client compare in uno stream', () {
    for (final table in forkastSchema.tables) {
      expect(
        streamOfTable.containsKey(table.name),
        isTrue,
        reason: 'La tabella "${table.name}" è nello schema PowerSync client '
            'ma non in powersync/sync-rules.yaml: i suoi dati non '
            'sincronizzerebbero tra i device. Aggiungila a uno stream '
            '(il deploy poi parte da solo: job sync-config di deploy.yml).',
      );
    }
  });

  test('ogni tabella sta in un solo stream', () {
    // Due stream sulla stessa tabella = la stessa riga scaricata due volte,
    // e con priorità diverse il "menu-first" non vale più.
    for (final entry in streamOfTable.entries) {
      expect(entry.value, hasLength(1),
          reason: '"${entry.key}" è in più stream: ${entry.value}');
    }
  });

  test('ogni stream è auto_subscribe: l\'app non si iscrive per nome', () {
    for (final name in streams.keys) {
      expect((streams[name] as YamlMap)['auto_subscribe'], isTrue,
          reason: 'Lo stream "$name" senza auto_subscribe non '
              'sincronizzerebbe niente: lib/ non chiama mai subscribe().');
    }
  });

  test('ogni query filtra sugli household del device (my_households)', () {
    // Il confine di autorizzazione è uno solo, definito una volta.
    final cte = (config['with'] as YamlMap)['my_households'] as String;
    expect(
      cte.replaceAll(RegExp(r'\s+'), ' ').trim(),
      'SELECT household_id FROM membership WHERE device_id = auth.user_id()',
    );
    for (final name in streams.keys.cast<String>()) {
      for (final q in queriesOf(name)) {
        final m = RegExp(r'^SELECT \* FROM (\w+) WHERE (\w+) IN my_households$')
            .firstMatch(q.trim());
        expect(m, isNotNull,
            reason: 'Query fuori dal confine household: "$q". Un dispositivo '
                'senza membership (e il keep-alive) la riceverebbe.');
        // `household` filtra sulla propria chiave, ogni altra tabella sulla
        // colonna household_id.
        expect(m!.group(2), m.group(1) == 'household' ? 'id' : 'household_id',
            reason: q);
      }
    }
  });

  test('menu-first: priorità 1 per la UI, 3 per il solo dish_ingredient', () {
    // Se altre tabelle finissero nello stream a bassa priorità, il primo
    // render su un device appena abbinato tornerebbe a dipendere dal
    // download completo (~42k righe di dish_ingredient con i batch ricette).
    expect((streams['by_household'] as YamlMap)['priority'], 1);
    expect((streams['by_household_bulk'] as YamlMap)['priority'], 3);
    expect(
      streamOfTable.entries
          .where((e) => e.value.single == 'by_household_bulk')
          .map((e) => e.key)
          .toSet(),
      {'dish_ingredient'},
    );
  });
}
