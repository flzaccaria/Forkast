// Report Markdown del generatore (FR-37): i riepiloghi che il PO usa per il
// go/no-go, più — secondo la dimensione del lotto — il dettaglio riga-per-
// riga di ogni ricetta (campioni piccoli, come il PoC) oppure le classifiche
// per frequenza che guidano la curatela del mapping (lotti grandi, dove il
// dettaglio di migliaia di ricette sarebbe illeggibile). In inglese, come
// l'addendum.

import 'mapping.dart';
import 'resolver.dart';
import 'rounding_preview.dart';

/// Sopra questo numero di ricette il report passa dal dettaglio per ricetta
/// alle classifiche per frequenza.
const detailLimit = 60;

String buildMarkdownReport({
  required List<RecipeTrace> traces,
  required Map<String, SourceMapping> mappings,
}) {
  final b = StringBuffer();
  final detail = traces.length <= detailLimit;
  final bySource = <String, List<RecipeTrace>>{};
  for (final t in traces) {
    bySource.putIfAbsent(t.source, () => []).add(t);
  }

  // --- Summary --------------------------------------------------------------
  b.writeln('### Headline numbers\n');
  b.writeln('| Source | Recipes | Kept | Discarded | Ingredient lines '
      '| Resolved | Unresolved name | Qty not convertible | Skipped (water) '
      '| Lines in dropped sections |');
  b.writeln('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|');
  for (final e in bySource.entries) {
    final s = _Stats.of(e.value);
    final countable = s.lines - s.skipped;
    b.writeln('| ${e.key} | ${e.value.length} | ${s.kept} '
        '(${_pct(s.kept, e.value.length)}) | ${e.value.length - s.kept} | '
        '${s.lines} | ${s.resolved} (${_pct(s.resolved, countable)}) | '
        '${s.unresolved} | ${s.qtyFailed} | ${s.skipped} | ${s.droppedLines} |');
  }
  b.writeln();
  b.writeln('How the resolved lines matched (a line split in two, like '
      '"salt og peber", counts once per part):\n');
  b.writeln('| Source | Danish-name match | Alias | Of which proposed new '
      '| Needed a rule (descriptor / trailing words / alternative / compound) |');
  b.writeln('|---|---:|---:|---:|---:|');
  for (final e in bySource.entries) {
    final s = _Stats.of(e.value);
    b.writeln('| ${e.key} | ${s.byDanishName} | ${s.byAlias} | ${s.proposedNew} '
        '| ${s.viaRule} |');
  }
  b.writeln();

  b.writeln('Discard reasons (the FIRST problem of each discarded recipe):\n');
  b.writeln('| Source | Reason | Recipes |');
  b.writeln('|---|---|---:|');
  for (final e in bySource.entries) {
    final reasons = _count(
        e.value.where((t) => t.kept == null).map((t) => t.dropReason ?? '?'));
    for (final r in reasons.entries) {
      b.writeln('| ${e.key} | ${r.key} | ${r.value} |');
    }
  }
  b.writeln();

  if (detail) {
    _perRecipe(b, traces);
  } else {
    _curation(b, traces);
  }

  // --- Dropped sections -------------------------------------------------------
  b.writeln('### Dropped accompaniment sections (FR-37.5)\n');
  if (detail) {
    var any = false;
    for (final t in traces) {
      for (final s in _droppedSections(t)) {
        any = true;
        final lines = (s['ingredients'] as List)
            .map((l) => '`${[(l as List)[1], l[0]].where((x) => '$x'.isNotEmpty).join(' ')}`')
            .join(', ');
        b.writeln('- **${t.title}** (${t.source}) — section "${s['title']}": $lines');
      }
    }
    if (!any) b.writeln('- none');
  } else {
    final titles = _count([
      for (final t in traces)
        for (final s in _droppedSections(t)) '${s['title']}',
    ]);
    b.writeln('| Section heading | Recipes |');
    b.writeln('|---|---:|');
    for (final e in titles.entries) {
      b.writeln('| ${e.key} | ${e.value} |');
    }
  }
  b.writeln();
  b.writeln('Sections **kept** under their own heading (not an explicit '
      'accompaniment heading, so kept as part of the recipe — PO decision '
      'after the PoC):\n');
  if (detail) {
    var any = false;
    for (final t in traces) {
      final named = <String>{
        for (final l in t.lines)
          if (l.section != null && l.section!.isNotEmpty) l.section!,
      };
      if (named.isEmpty) continue;
      any = true;
      b.writeln('- **${t.title}** (${t.source}): ${named.map((s) => '"$s"').join(', ')}');
    }
    if (!any) b.writeln('- none');
  } else {
    final n = traces
        .where((t) => t.kept != null && t.lines.any((l) => l.section != null))
        .length;
    b.writeln('- $n kept recipes have at least one named section.');
  }
  b.writeln();

  // --- Discarded categories ---------------------------------------------------
  b.writeln('### Discarded categories (FR-37.6)\n');
  final disc = traces.where((t) => t.dropReason == 'categoria fuori ambito');
  if (disc.isEmpty) {
    b.writeln('- none (every recipe carries a dinner main-course category)');
  } else {
    b.writeln('| Source | Category (as published) | Recipes |');
    b.writeln('|---|---|---:|');
    for (final e in bySource.entries) {
      final cats = _count(e.value
          .where((t) => t.dropReason == 'categoria fuori ambito')
          .map((t) => _categoryLabel(t.raw['category'])));
      for (final c in cats.entries.take(40)) {
        b.writeln('| ${e.key} | ${c.key} | ${c.value} |');
      }
    }
  }
  b.writeln();

  // --- New ingredients --------------------------------------------------------
  final usedBy = _count([
    for (final t in traces.where((t) => t.kept != null))
      for (final l in t.kept!.lines) l.catalogName,
  ]);
  b.writeln('### Proposed new catalog ingredients\n');
  b.writeln('Written to `assets/` only by `--apply`, and only when a kept '
      'recipe uses them. Each one carries it/en/da names, as the '
      'seed-integrity test requires.\n');
  b.writeln('| it (catalog name) | en | da | Reparto | Unit | q.b. | seed_key '
      '| Declared in | Kept recipes using it |');
  b.writeln('|---|---|---|---|---|---|---|---|---:|');
  final seen = <String>{};
  for (final m in mappings.values) {
    if (m.language != 'da') continue;
    for (final n in m.newIngredients) {
      if (!seen.add(n.nome)) continue;
      b.writeln('| ${n.nome} | ${n.en} | ${n.da} | ${n.reparto} | ${n.unita} '
          '| ${n.qb ? 'yes' : 'no'} | `${n.seedKey}` | ${n.declaredIn ?? m.path} '
          '| ${usedBy[n.nome] ?? 0} |');
    }
  }
  b.writeln();

  // --- qb_fallback / densities -----------------------------------------------
  final fallbackUses = <String, List<String>>{};
  final densityUses = <String, List<String>>{};
  for (final t in traces) {
    for (final l in t.lines) {
      for (final g in l.targets) {
        final line = '${t.title}: `${[l.rawQty, l.rawName].where((x) => x.isNotEmpty).join(' ')}`';
        if (g.qty.how.contains('qb_fallback')) {
          fallbackUses.putIfAbsent(g.entry.nome, () => []).add(line);
        }
        if (g.qty.how.contains('g/ml')) {
          densityUses.putIfAbsent(g.entry.nome, () => []).add(line);
        }
      }
    }
  }
  String uses(List<String>? u) => u == null
      ? '—'
      : detail
          ? u.join('<br>')
          : '${u.length} lines, e.g. ${u.take(2).join('; ')}';
  for (final m in mappings.values.where((m) => m.language == 'da')) {
    b.writeln('### `qb_fallback` (a `tsk` or other q.b. measure on an item '
        'the catalog weighs)\n');
    final local = m.rawQbFallback.keys
        .where((k) => !m.inheritedQbFallback.contains(k))
        .toList();
    b.writeln('The Danish base inherits the ${m.inheritedQbFallback.length} '
        'curated entries of `${m.inheritedFrom ?? '—'}` (a catalog fact — '
        '"how much to buy when a recipe says q.b." — not a property of the '
        'source). Entries declared by the Danish mappings: '
        '${local.isEmpty ? '**none**' : local.join(', ')}.\n');
    b.writeln('| Catalog entry | Fallback | Origin | Used by |');
    b.writeln('|---|---:|---|---|');
    if (fallbackUses.isEmpty) b.writeln('| — | | | |');
    final sortedUses = fallbackUses.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    for (final e in sortedUses) {
      final v = m.rawQbFallback[e.key];
      b.writeln('| ${e.key} | ${v == null ? '—' : _num(v)} | '
          '${m.inheritedQbFallback.contains(e.key) ? 'inherited' : 'Danish'} '
          '| ${uses(e.value)} |');
    }
    b.writeln();
    if (m.rawDensities.isNotEmpty) {
      b.writeln('Densities (g per ml) declared in the Danish mappings, used '
          'for volume → weight (`require_density`: a dl of a solid never '
          'silently becomes 100 g):\n');
      b.writeln('| Catalog entry | g/ml | Used by |');
      b.writeln('|---|---:|---|');
      for (final e in m.rawDensities.entries) {
        b.writeln('| ${e.key} | ${_num(e.value)} | ${uses(densityUses[e.key])} |');
      }
      b.writeln();
    }
    // Una volta basta: i due mapping danesi condividono la base.
    break;
  }

  // --- Aliases used -----------------------------------------------------------
  if (detail) {
    b.writeln('### Curated aliases each recipe needed\n');
    b.writeln('*Distinct* = different alias keys the recipe used; *new* = '
        'those not already needed by a recipe above it in this table — the '
        'marginal curation cost, which is what grows (or not) with batch '
        'size.\n');
    b.writeln('| Recipe | Source | Lines | Distinct aliases | New | Aliases used |');
    b.writeln('|---|---|---:|---:|---:|---|');
    final cumulative = <String>{};
    for (final t in traces) {
      final keys = <String, String>{
        for (final l in t.lines)
          for (final g in l.targets)
            if (g.method == MatchMethod.alias) g.hit.key: g.entry.nome,
      };
      final fresh = keys.keys.where((k) => !cumulative.contains(k)).length;
      cumulative.addAll(keys.keys);
      b.writeln('| ${t.title} | ${t.source} | ${t.lines.length} | '
          '${keys.length} | $fresh | '
          '${keys.entries.map((e) => '`${e.key}` → ${e.value}').join('; ')} |');
    }
    b.writeln('| **All** | | | **${cumulative.length}** | | |');
  } else {
    final hits = _count([
      for (final t in traces)
        for (final l in t.lines)
          for (final g in l.targets)
            if (g.method == MatchMethod.alias) '`${g.hit.key}` → ${g.entry.nome}',
    ]);
    b.writeln('### Alias usage\n');
    b.writeln('${hits.length} distinct alias keys used, ranked by lines:\n');
    b.writeln('| Alias | Lines |');
    b.writeln('|---|---:|');
    for (final e in hits.entries) {
      b.writeln('| ${e.key} | ${e.value} |');
    }
  }
  b.writeln();
  return b.toString();
}

// ---------------------------------------------------------------------------
// Dettaglio per ricetta (campioni piccoli)
// ---------------------------------------------------------------------------

void _perRecipe(StringBuffer b, List<RecipeTrace> traces) {
  b.writeln('### Per recipe, line by line\n');
  b.writeln('Legend — *Outcome*: **Danish-name** = matched the catalog\'s '
      'existing Danish name (`seed_translations.json`); **alias** = matched a '
      'curated per-source alias; **proposed new** = a catalog entry that does '
      'not exist yet and is proposed below; **unresolved** = nothing matched; '
      '**skipped** = deliberately not bought (water). *For N* is the quantity '
      'for the recipe\'s own servings, in the catalog unit; *base 4* is what '
      'the FR-36 importer would store after rescaling and the app\'s single '
      'rounding rule.\n');
  for (final t in traces) {
    _recipe(b, t);
  }
}

void _recipe(StringBuffer b, RecipeTrace t) {
  final kept = t.kept != null;
  b.writeln('#### ${t.title} — `${t.source}` — '
      '${kept ? '✅ kept' : '❌ discarded'}\n');
  final raw = t.raw;
  b.writeln('- URL: ${t.url}');
  b.writeln('- seed_key: `${t.seedKey ?? '—'}` · category: '
      '`${raw['category']}` → ${t.portata ?? '(no mapping)'} · servings: '
      '${raw['people']} · time: ${raw['time'] ?? '—'} min → '
      '${t.kept?.time ?? '—'} · difficulty: ${t.kept?.difficulty ?? '— (site gives none)'}');
  if (raw['extraction'] != null) b.writeln('- extraction: ${raw['extraction']}');
  if (!kept) {
    b.writeln('- **discard reason**: ${t.dropReason}'
        '${t.dropDetail != null ? ' — `${t.dropDetail}`' : ''}');
  }
  b.writeln();
  if (t.lines.isEmpty) return;
  final people = (raw['people'] as num?)?.toInt() ?? 0;
  b.writeln('| # | Section | Line as published | Outcome | Catalog entry '
      '| Conversion | For $people |');
  b.writeln('|---:|---|---|---|---|---|---:|');
  var i = 0;
  for (final l in t.lines) {
    i++;
    final line = [l.rawQty, l.rawName].where((x) => x.isNotEmpty).join(' ');
    if (l.skipped) {
      b.writeln('| $i | ${l.section ?? ''} | `$line` | skipped'
          '${_notes(l.notes)} | — | — | — |');
      continue;
    }
    if (l.targets.isEmpty) {
      b.writeln('| $i | ${l.section ?? ''} | `$line` | **unresolved** '
          '${_notes(l.notes)} | — | — | — |');
      continue;
    }
    for (final g in l.targets) {
      final outcome = g.entry.isNew
          ? '**proposed new** (${_method(g.method)})'
          : _method(g.method);
      final notes = [...l.notes, ...g.notes];
      final qty = g.qty.ok
          ? (g.qty.value == null ? 'q.b.' : '${_num(g.qty.value!)} ${g.entry.unita}')
          : '**✗**';
      b.writeln('| $i | ${l.section ?? ''} | `$line` | $outcome${_notes(notes)} '
          '| ${g.entry.nome} (${g.entry.unita}${g.entry.qb ? ', q.b.' : ''}) '
          '| ${g.qty.how} | $qty |');
    }
  }
  b.writeln();
  final r = t.kept;
  if (r != null) {
    b.writeln('Rows the importer would create (merged per ingredient; base 4 = '
        '× 4/${r.people}, then rounded):\n');
    b.writeln('| Catalog entry | For ${r.people} | Base 4 |');
    b.writeln('|---|---:|---:|');
    for (final line in r.lines) {
      final unit = _unitOf(t, line.catalogName);
      final q = line.qty;
      b.writeln('| ${line.catalogName} | '
          '${q == null ? 'q.b.' : '${_num(q)} $unit'} | '
          '${q == null ? 'q.b.' : '${_num(previewBase4(q, r.people, unit))} $unit'} |');
    }
    b.writeln();
  }
}

// ---------------------------------------------------------------------------
// Classifiche di curatela (lotti grandi)
// ---------------------------------------------------------------------------

/// Cosa aggiungere al mapping, in ordine di resa: ogni riga non risolta
/// (non solo la prima di ogni ricetta, come il report da console), il numero
/// di ricette che blocca, e quante ne sbloccherebbe DA SOLA — le ricette in
/// cui è l'unico problema. È il documento da leggere per curare gli alias.
void _curation(StringBuffer b, List<RecipeTrace> traces) {
  final inScope = traces.where((t) => t.portata != null).toList();

  // Problemi per ricetta, per sapere chi è "l'unico ostacolo".
  final problemsOf = <RecipeTrace, Set<String>>{};
  for (final t in inScope) {
    final p = <String>{};
    for (final l in t.lines) {
      if (l.skipped) continue;
      if (l.targets.isEmpty) p.add('name:${_key(l)}');
      for (final g in l.targets) {
        if (!g.qty.ok) p.add('qty:${g.entry.nome} — ${_shape(l.rawQty)}');
      }
    }
    problemsOf[t] = p;
  }

  final names = <String, _Tally>{};
  final qtys = <String, _Tally>{};
  for (final t in inScope) {
    final p = problemsOf[t]!;
    for (final l in t.lines) {
      if (l.skipped) continue;
      if (l.targets.isEmpty) {
        names
            .putIfAbsent(_key(l), _Tally.new)
            .add(t, alone: p.length == 1, example: l.rawName);
      }
      for (final g in l.targets.where((g) => !g.qty.ok)) {
        qtys
            .putIfAbsent(
                '${g.entry.nome} (${g.entry.unita}) — ${_shape(l.rawQty)}',
                _Tally.new)
            .add(t,
              alone: p.length == 1,
              example: '`${l.rawQty} ${l.rawName}` → ${g.qty.how}');
      }
    }
  }
  final blockedByOne = problemsOf.values.where((p) => p.length == 1).length;
  final blockedByTwo = problemsOf.values.where((p) => p.length == 2).length;

  b.writeln('### Curation queue\n');
  b.writeln('Recipes in scope (dinner category) that are discarded: '
      '${problemsOf.values.where((p) => p.isNotEmpty).length}. Of these, '
      '**$blockedByOne are blocked by exactly one problem** and $blockedByTwo '
      'by two. *Alone* = recipes that one fix would unlock by itself.\n');
  b.writeln('#### Unresolved names (every line, not just the first per recipe)\n');
  b.writeln('| Name (cleaned) | Lines | Recipes | Alone | Example as published |');
  b.writeln('|---|---:|---:|---:|---|');
  for (final e in _ranked(names).take(200)) {
    b.writeln('| ${e.key} | ${e.value.lines} | ${e.value.recipes.length} | '
        '${e.value.alone} | `${e.value.example}` |');
  }
  b.writeln();
  b.writeln('#### Quantities that do not convert\n');
  b.writeln('| Catalog entry — quantity shape | Lines | Recipes | Alone | Example |');
  b.writeln('|---|---:|---:|---:|---|');
  for (final e in _ranked(qtys).take(120)) {
    b.writeln('| ${e.key} | ${e.value.lines} | ${e.value.recipes.length} | '
        '${e.value.alone} | ${e.value.example} |');
  }
  b.writeln();
}

class _Tally {
  int lines = 0;
  int alone = 0;
  final recipes = <RecipeTrace>{};
  String example = '';

  void add(RecipeTrace t, {required bool alone, required String example}) {
    lines++;
    if (recipes.add(t) && alone) this.alone++;
    if (this.example.isEmpty) this.example = example;
  }
}

List<MapEntry<String, _Tally>> _ranked(Map<String, _Tally> m) =>
    m.entries.toList()
      ..sort((a, b) {
        final c = b.value.recipes.length.compareTo(a.value.recipes.length);
        return c != 0 ? c : b.value.lines.compareTo(a.value.lines);
      });

/// Chiave di raggruppamento di un nome non risolto: com'è dopo la pulizia
/// (minuscolo, senza note), perché "Løg, finthakket" e "løg" sono lo stesso
/// problema.
String _key(LineTrace l) {
  final cleaned = l.notes
      .where((n) => n.startsWith('cleaned to "'))
      .map((n) => n.substring(12, n.length - 1))
      .firstOrNull;
  return (cleaned ?? l.rawName).toLowerCase().trim();
}

/// La "forma" di una quantità, senza i numeri: `2 spsk` e `3 spsk` sono lo
/// stesso problema di conversione.
String _shape(String qty) {
  final s = qty
      .toLowerCase()
      .replaceAll(RegExp(r'[\d½¼¾⅓⅔.,/-]+'), '#')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return s.isEmpty ? '(empty)' : s;
}

// ---------------------------------------------------------------------------

String _unitOf(RecipeTrace t, String name) {
  for (final l in t.lines) {
    for (final g in l.targets) {
      if (g.entry.nome == name) return g.entry.unita;
    }
  }
  return '';
}

String _categoryLabel(Object? c) =>
    c is List ? c.join(', ') : (c as String? ?? '(none)');

List<Map<String, dynamic>> _droppedSections(RecipeTrace t) => [
      for (final s in (t.raw['dropped_sections'] as List?) ?? const [])
        (s as Map).cast<String, dynamic>(),
    ];

Map<String, int> _count(Iterable<String> xs) {
  final m = <String, int>{};
  for (final x in xs) {
    m[x] = (m[x] ?? 0) + 1;
  }
  return Map.fromEntries(
      m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)));
}

String _method(MatchMethod m) => switch (m) {
      MatchMethod.danishName => 'Danish-name',
      MatchMethod.alias => 'alias',
      MatchMethod.catalogName => 'catalog name',
    };

String _notes(List<String> notes) =>
    notes.isEmpty ? '' : '<br><sub>${notes.join('; ')}</sub>';

String _pct(int a, int b) => b == 0 ? '—' : '${(100 * a / b).round()}%';

String _num(double v) {
  final r = (v * 100).round() / 100;
  return r == r.roundToDouble() ? r.round().toString() : r.toString();
}

class _Stats {
  int kept = 0,
      lines = 0,
      resolved = 0,
      unresolved = 0,
      qtyFailed = 0,
      skipped = 0,
      droppedLines = 0,
      byDanishName = 0,
      byAlias = 0,
      proposedNew = 0,
      viaRule = 0;

  static _Stats of(List<RecipeTrace> ts) {
    final s = _Stats();
    for (final t in ts) {
      if (t.kept != null) s.kept++;
      for (final d in _droppedSections(t)) {
        s.droppedLines += (d['ingredients'] as List).length;
      }
      for (final l in t.lines) {
        s.lines++;
        if (l.skipped) {
          s.skipped++;
          continue;
        }
        if (l.targets.isEmpty) {
          s.unresolved++;
          continue;
        }
        if (l.failure == null) {
          s.resolved++;
        } else {
          s.qtyFailed++;
        }
        for (final g in l.targets) {
          if (g.method == MatchMethod.danishName) s.byDanishName++;
          if (g.method == MatchMethod.alias) s.byAlias++;
          if (g.entry.isNew) s.proposedNew++;
          if ([...l.notes, ...g.notes].any((n) =>
              n.startsWith('ignored') ||
              n.startsWith('first alternative') ||
              n.startsWith('compound'))) {
            s.viaRule++;
          }
        }
      }
    }
    return s;
  }
}
