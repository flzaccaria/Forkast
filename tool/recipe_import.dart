// Generatore del batch di import ricette (FR-36/FR-37), per qualunque
// sorgente. Tutta la logica sta in `recipe_import/generator.dart`; l'uso è
// descritto nella sua intestazione.
//
//   dart run tool/recipe_import.dart --source <dir> [--source <dir>]...
//        [--report-only] [--apply] [--max-per-portata N] [--report-md <file>]

import 'recipe_import/generator.dart';

void main(List<String> args) => runGenerator(args);
