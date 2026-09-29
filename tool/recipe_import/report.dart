// Report da console del generatore. Il formato è quello storico di
// tool/gz_import.dart, riga per riga: il gate di regressione dello Step 1
// FR-37 confronta proprio questo testo fra il generatore di prima e quello
// di adesso, sugli stessi dump GialloZafferano.

import 'dart:io';

import 'mapping.dart';
import 'resolver.dart';

class Report {
  int kept = 0;
  final reasons = <String, int>{};
  final details = <String, Map<String, int>>{};

  /// Categorie fuori ambito, per sorgente (FR-37.6: scartate e CONTATE).
  final discardedCategories = <String, Map<String, int>>{};

  Null drop(String reason, String title, {String? detail}) {
    reasons[reason] = (reasons[reason] ?? 0) + 1;
    if (detail != null) {
      final m = details.putIfAbsent(reason, () => <String, int>{});
      m[detail] = (m[detail] ?? 0) + 1;
    }
    return null;
  }

  void countCategory(String source, Object? category) {
    final label = category is List
        ? category.join(', ')
        : (category as String? ?? '(nessuna)');
    final m = discardedCategories.putIfAbsent(source, () => <String, int>{});
    m[label] = (m[label] ?? 0) + 1;
  }

  void print(List<Recipe> kept, List<SourceMapping> mappings,
      List<NewIngredient> used) {
    final out = StringBuffer();
    out.writeln('\n═══ REPORT ═══');
    out.writeln('Ricette importate: ${kept.length}');
    final byPortata = <String, int>{};
    for (final r in kept) {
      byPortata[r.portata] = (byPortata[r.portata] ?? 0) + 1;
    }
    out.writeln('  per portata: ${byPortata.entries.map((e) => '${e.key} ${e.value}').join(', ')}');
    // Due mapping che estendono la stessa base dichiarano le stesse voci: si
    // contano una volta sola (per un mapping singolo, come GZ, non cambia).
    final seen = <String>{};
    final curated = [
      for (final m in mappings)
        for (final i in m.newIngredients)
          if (seen.add(i.nome)) i,
    ];
    out.writeln('Ingredienti nuovi effettivamente usati: ${used.length}'
        ' (curati: ${curated.length})');
    final unused = curated
        .where((i) => !used.any((u) => u.nome == i.nome))
        .map((i) => i.nome)
        .toList();
    if (unused.isNotEmpty) {
      final files = mappings.map((m) => m.path.split('/').last).join(', ');
      out.writeln('  MAI usati (rimuovili da $files): ${unused.join(', ')}');
    }

    out.writeln('\nScarti per motivo:');
    final sorted = reasons.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final e in sorted) {
      out.writeln('  ${e.value.toString().padLeft(6)}  ${e.key}');
    }

    for (final reason in ['ingrediente non mappato', 'quantità non convertibile']) {
      final d = details[reason];
      if (d == null) continue;
      final top = d.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      out.writeln('\nTop 60 — $reason:');
      for (final e in top.take(60)) {
        out.writeln('  ${e.value.toString().padLeft(5)}  ${e.key}');
      }
    }
    stdout.write(out.toString());
  }
}
