import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/powersync_schema.dart';

/// Tripwire sulle sync rules (powersync/sync-rules.yaml).
///
/// Il file nel repo è la copia di quanto configurato nella dashboard
/// PowerSync: se una tabella dello schema client non compare lì, i suoi dati
/// NON sincronizzano tra i device — silenziosamente (è successo con
/// `list_recurring_exclusion` e `list_event`, assenti fino al 04/08/2026:
/// esclusioni ricorrenti e audit log non arrivavano all'altro telefono).
/// Stesso spirito del tripwire `_tableOrder` in powersync_connector_test.
void main() {
  final yaml = File('powersync/sync-rules.yaml').readAsStringSync();

  test('ogni tabella dello schema client compare nelle sync rules', () {
    for (final table in forkastSchema.tables) {
      expect(
        RegExp('FROM ${table.name}\\b').hasMatch(yaml),
        isTrue,
        reason: 'La tabella "${table.name}" è nello schema PowerSync client '
            'ma non in powersync/sync-rules.yaml: i suoi dati non '
            'sincronizzerebbero tra i device. Aggiungila a un bucket '
            '(il deploy poi parte da solo: powersync-deploy.yml).',
      );
    }
  });

  test('il bucket bulk contiene solo dish_ingredient (menu-first sync)', () {
    // Se altre tabelle finissero nel bucket a bassa priorità, il primo
    // render su un device appena abbinato tornerebbe a dipendere dal
    // download completo (~30k righe con il batch FR-36).
    final bulk = yaml.split('by_household_bulk:').last;
    // Solo le righe `data` (- SELECT * FROM ...): la query `parameters`
    // cita legittimamente membership.
    final tables = RegExp(r'-\s*SELECT \* FROM (\w+)\b')
        .allMatches(bulk)
        .map((m) => m.group(1))
        .toSet();
    expect(tables, {'dish_ingredient'});
  });
}
