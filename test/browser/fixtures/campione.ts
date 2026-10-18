import { createHash } from 'node:crypto';

/**
 * Volume dei dati di test: il batch ricette FR-36 completo o un campione.
 *
 * Perché esiste (10/10/2026): ogni run parte da un profilo vergine, quindi crea
 * un household nuovo che importa l'INTERO batch — 3.961 piatti e ~42.000 righe
 * `dish_ingredient`. Quelle righe passano da PowerSync più volte (upload e
 * replica, sync-down su ogni dispositivo — due in `pairing.spec` — e di nuovo
 * quando la pulizia cancella l'household), e bastavano pochi run a esaurire
 * la quota del piano Free.
 *
 * In modalità `campione` le route di `openApp` servono all'app un sottoinsieme
 * dei due CSV dell'import: l'app non cambia, nessun interruttore è raggiungibile
 * in produzione, e l'household resta vero (bootstrap, seed del catalogo e dei
 * piatti di famiglia sono quelli di sempre: è il loro primo avvio che
 * SM-5/SM-6 osservano).
 *
 * ⚠️ Il campione NON è un tetto al batch e non va usato per far tornare verde
 * una suite lenta: a luglio 2026 tagliare il batch aveva nascosto quattro bug
 * veri (vedi README, "Stato dopo il batch ricette FR-36"). Per questo la
 * modalità `completo` resta a portata di flag, senza cambiare codice.
 */
export type ModalitaSeed = 'campione' | 'completo';

/** Ricette tenute per ogni sorgente (`recipe_source`) in modalità campione. */
export const RICETTE_PER_FONTE = 4;

/**
 * Legge la modalità da `FORKAST_SEED`. Un valore sconosciuto è un errore, non
 * un default: un refuso in "completo" darebbe un run economico spacciato per
 * un run a volume reale.
 */
export function modalitaSeed(raw: string | undefined): ModalitaSeed {
  const v = (raw ?? '').trim().toLowerCase();
  if (v === '' || v === 'campione') return 'campione';
  if (v === 'completo') return 'completo';
  throw new Error(
    `FORKAST_SEED="${raw}" non valido: usa "campione" (default) o "completo".`,
  );
}

/** Le ricette che l'app importerà in questo run. */
export interface BatchRicette {
  modalita: ModalitaSeed;
  /** `seed_key` delle ricette tenute. */
  seedKeys: Set<string>;
  /**
   * Nome dell'ultima ricetta tenuta, in ordine di file: l'import scrive nello
   * stesso ordine, quindi vederla nel catalogo vuol dire import finito.
   */
  ultima: string;
  /** Ricette tenute per sorgente (`''` = senza sorgente), per il log. */
  perFonte: Record<string, number>;
  /** Ricette nel batch completo. */
  totale: number;
}

/**
 * Stessa grammatica di `splitCsvLine` in `lib/data/import_recipes.dart`:
 * virgola come separatore, `"` quota un campo, `""` è un apice dentro un campo
 * quotato, celle trimmate. I nomi delle ricette contengono virgole (quotati),
 * quindi uno split ingenuo sposterebbe le colonne.
 */
export function splitCsvLine(line: string): string[] {
  const cells: string[] = [];
  let buf = '';
  let inQuotes = false;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (inQuotes) {
      if (c === '"') {
        if (line[i + 1] === '"') {
          buf += '"';
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        buf += c;
      }
    } else if (c === '"') {
      inQuotes = true;
    } else if (c === ',') {
      cells.push(buf.trim());
      buf = '';
    } else {
      buf += c;
    }
  }
  cells.push(buf.trim());
  return cells;
}

/**
 * True when [testo] is a recipe-batch CSV. A deploy without a batch (the
 * repository default: the batch is not committed) answers the CSV URL with
 * `index.html` and HTTP 200, because the Worker serves the SPA for every
 * missing path (`not_found_handling` in wrangler.toml). The status alone
 * cannot tell the two apart.
 */
export function isRecipeBatchCsv(testo: string): boolean {
  return (testo.split('\n')[0] ?? '').trim().startsWith('seed_key,');
}

/** Righe di dati (senza intestazione né righe vuote), come `_dataRows` in Dart. */
function righeDati(csv: string): string[] {
  return csv
    .split('\n')
    .filter((l) => l.trim() !== '')
    .slice(1);
}

function hash(s: string): string {
  return createHash('sha1').update(s).digest('hex');
}

/**
 * Sceglie le ricette del run da `assets/import_ricette.csv`
 * (`seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per`).
 *
 * In modalità `campione` tiene [perFonte] ricette per sorgente, scelte per
 * hash del `seed_key`: **deterministico**, perché un run rosso deve fallire
 * allo stesso modo quando lo si rilancia, e stabile finché il batch spedito
 * non cambia. Per sorgente e non a caso: il foglio filtri del catalogo mostra
 * una sezione "Sorgente" che con tutte le fonti presenti ha qualcosa da dire.
 */
export function scegliRicette(
  csv: string,
  modalita: ModalitaSeed,
  perFonte = RICETTE_PER_FONTE,
): BatchRicette {
  const righe = righeDati(csv).map((l) => splitCsvLine(l));
  const tenute = new Set<string>();

  if (modalita === 'completo') {
    for (const r of righe) tenute.add(r[0]);
  } else {
    const perSorgente = new Map<string, string[]>();
    for (const r of righe) {
      const fonte = r[6] ?? '';
      const lista = perSorgente.get(fonte) ?? [];
      lista.push(r[0]);
      perSorgente.set(fonte, lista);
    }
    for (const chiavi of perSorgente.values()) {
      chiavi
        .map((k) => [hash(k), k] as const)
        .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
        .slice(0, perFonte)
        .forEach(([, k]) => tenute.add(k));
    }
  }

  const conteggio: Record<string, number> = {};
  let ultima = '';
  for (const r of righe) {
    if (!tenute.has(r[0])) continue;
    const fonte = r[6] ?? '';
    conteggio[fonte] = (conteggio[fonte] ?? 0) + 1;
    ultima = r[1] ?? '';
  }
  if (!ultima) {
    throw new Error('assets/import_ricette.csv: nessuna ricetta da importare.');
  }
  return {
    modalita,
    seedKeys: tenute,
    ultima,
    perFonte: conteggio,
    totale: righe.length,
  };
}

/**
 * Tiene l'intestazione e le righe di [csv] la cui prima colonna è in [chiavi],
 * byte per byte (fine riga comprese). Vale per entrambi i file: nel CSV ricette
 * la prima colonna è `seed_key`, in quello ingredienti è `ricetta_seed_key`.
 *
 * ⚠️ I due file vanno filtrati INSIEME: il validatore dell'import rifiuta una
 * riga ingrediente di una ricetta assente dal batch ("ricetta sconosciuta"), e
 * `importRecipesSafely` ingoia l'eccezione — un filtro solo sul primo file
 * importerebbe zero ricette senza dirlo a nessuno.
 */
export function filtraCsv(csv: string, chiavi: Set<string>): string {
  const righe = csv.split('\n');
  const intestazione = righe.findIndex((l) => l.trim() !== '');
  return righe
    .filter((l, i) => {
      if (i <= intestazione) return true;
      if (l.trim() === '') return false;
      return chiavi.has(splitCsvLine(l)[0]);
    })
    .join('\n');
}

/**
 * Le ricette di [chiavi] che non hanno nemmeno una riga in [ingredientiCsv]:
 * il validatore le rifiuterebbe ("ricetta senza ingredienti") e, di nuovo,
 * l'import fallirebbe in silenzio. Vuota quando il campione è coerente.
 */
export function ricetteSenzaIngredienti(
  ingredientiCsv: string,
  chiavi: Set<string>,
): string[] {
  const viste = new Set(righeDati(ingredientiCsv).map((l) => splitCsvLine(l)[0]));
  return [...chiavi].filter((k) => !viste.has(k)).sort();
}

/** Una riga leggibile per il log e per il report. */
export function descriviBatch(b: BatchRicette | null): string {
  if (b === null) {
    return 'no recipe batch in this deploy: nothing is imported, the import gate is skipped';
  }
  if (b.modalita === 'completo') {
    return `batch ricette COMPLETO: ${b.totale} ricette`;
  }
  const fonti = Object.entries(b.perFonte)
    .map(([f, n]) => `${f || 'senza sorgente'} ${n}`)
    .join(', ');
  return `batch ricette a CAMPIONE: ${b.seedKeys.size} di ${b.totale} (${fonti})`;
}
