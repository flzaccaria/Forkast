// Catalogo ingredienti visto dal generatore: `assets/seed_ingredienti.csv`
// più le voci nuove curate nel mapping della sorgente, con due indici — per
// nome italiano (il percorso GialloZafferano, invariato) e per nome DANESE
// (FR-37.3: i nomi di `seed_translations.json` via seed_key, L2).

import 'dart:convert';
import 'dart:io';

import 'mapping.dart';
import 'quantity.dart';

class CatalogEntry implements QtyTarget {
  CatalogEntry(this.nome, this.reparto, this.unita, this.qb, this.seedKey,
      {this.da, this.isNew = false});

  @override
  final String nome;
  final String? reparto;
  @override
  final String unita;
  @override
  final bool qb;
  final String? seedKey;

  /// Nome danese (da seed_translations.json o dal mapping).
  final String? da;

  /// Voce NUOVA proposta dal mapping, non ancora nel catalogo committato.
  final bool isNew;
}

/// Reparti non alimentari: esclusi dal confronto per nome danese. In danese
/// "pærer" sono sia le pere sia le lampadine, "svampe" sia i funghi sia le
/// spugne — e una ricetta non chiede mai di comprare spugne.
const nonFoodReparti = {'Cura della casa', 'Cura della persona', 'Altro'};

class Catalog {
  Catalog(this.byNorm, this.byDanish, this.ambiguousDanish);

  /// Nome italiano normalizzato → voce.
  final Map<String, CatalogEntry> byNorm;

  /// Nome danese normalizzato → voce (solo reparti alimentari, solo nomi non
  /// ambigui).
  final Map<String, CatalogEntry> byDanish;

  /// Nomi danesi che più voci alimentari condividono: non si risolvono per
  /// nome, serve un alias esplicito.
  final Map<String, List<String>> ambiguousDanish;

  CatalogEntry? lookup(String name) => byNorm[normItalian(name)];
  CatalogEntry? lookupDanish(String name) => byDanish[normDanishName(name)];

  static Catalog load(File csv, SourceMapping mapping, {File? translations}) {
    final byNorm = <String, CatalogEntry>{};
    void add(CatalogEntry e) => byNorm.putIfAbsent(normItalian(e.nome), () => e);

    final tr = translations != null && translations.existsSync()
        ? jsonDecode(translations.readAsStringSync()) as Map<String, dynamic>
        : const <String, dynamic>{};
    String? daOf(String? seedKey) =>
        seedKey == null ? null : (tr[seedKey] as Map?)?['da'] as String?;

    final lines = const LineSplitter().convert(csv.readAsStringSync());
    for (var i = 1; i < lines.length; i++) {
      final c = lines[i].split(',').map((s) => s.trim()).toList();
      if (c.length < 4 || c[0].isEmpty) continue;
      final seedKey = c.length > 4 ? c[4] : null;
      add(CatalogEntry(c[0], c[1].isEmpty ? null : c[1], c[2],
          c[3].toLowerCase() == 'true', seedKey,
          da: daOf(seedKey)));
    }
    // Le voci curate si comportano come catalogo a tutti gli effetti: se una
    // ricetta le usa vengono create dall'import (FR-36 crea gli ingredienti
    // mancanti), quindi qui vanno risolte esattamente come le esistenti.
    for (final n in mapping.newIngredients) {
      add(CatalogEntry(n.nome, n.reparto, n.unita, n.qb, n.seedKey,
          da: n.da, isNew: true));
    }

    final byDanish = <String, CatalogEntry>{};
    final ambiguous = <String, List<String>>{};
    for (final e in byNorm.values) {
      if (e.da == null || nonFoodReparti.contains(e.reparto)) continue;
      final k = normDanishName(e.da!);
      if (ambiguous.containsKey(k)) {
        ambiguous[k]!.add(e.nome);
        continue;
      }
      final prev = byDanish[k];
      if (prev != null && prev.nome != e.nome) {
        byDanish.remove(k);
        ambiguous[k] = [prev.nome, e.nome];
        continue;
      }
      byDanish[k] = e;
    }
    return Catalog(byNorm, byDanish, ambiguous);
  }
}
