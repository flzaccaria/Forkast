// Generatore del batch di import ricette — nome storico.
//
//   dart run tool/gz_import.dart --source <dir-json> [--report-only] [--apply]
//        [--max-per-portata N]
//
// Nato per GialloZafferano, dal FR-37 il generatore è indipendente dalla
// sorgente e vive in `tool/recipe_import/generator.dart` (punto d'ingresso
// nuovo: `tool/recipe_import.dart`). Questo file resta perché è il comando
// documentato per rigenerare il batch GZ: stesse opzioni, stessi default,
// stesso mapping (`tool/gz_mapping.json`), stesso risultato.

import 'recipe_import/generator.dart';

void main(List<String> args) => runGenerator(args);
