import 'package:flutter/material.dart';

import '../../core/diacritics.dart';
import '../../core/display_name.dart';
import '../../data/database.dart';
import '../../data/repositories/dish_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';

class DishPickerScreen extends StatefulWidget {
  const DishPickerScreen({super.key, this.alreadySelected = const []});

  final List<String> alreadySelected;

  @override
  State<DishPickerScreen> createState() => _DishPickerScreenState();
}

class _DishPickerScreenState extends State<DishPickerScreen> {
  // Vedi day_screen.dart: `didChangeDependencies` può rigirare, e su un campo
  // `late final` la riassegnazione solleva `LateInitializationError`.
  late DishRepository _repo;
  late Stream<List<Dish>> _stream;
  late final Set<String> _already = widget.alreadySelected.toSet();
  final _selected = <String>{};
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = DishRepository(scope.database, scope.householdId);
    // Lo stream si crea UNA VOLTA, senza query: la ricerca filtra in memoria.
    // Stessa scelta (e stesso motivo) di DishesScreen — vedi il commento lungo
    // lì. Qui il difetto era anche peggiore: passando la query allo stream,
    // ogni tasto ne creava uno NUOVO, e `StreamBuilder` su uno stream diverso
    // butta via lo snapshot precedente e torna a `hasData == false`. Con le
    // ~1.500 ricette del batch FR-36 il picker rimaneva quindi sullo spinner
    // per tutta la digitazione, e sembrava una schermata bloccata.
    _stream = _repo.watchAll();
  }

  /// Filtro in memoria sul nome VISUALIZZATO (tradotto), insensibile ad accenti
  /// e maiuscole — cosa che il `LIKE` di SQLite non faceva (FR-23).
  List<Dish> _filter(List<Dish> dishes, String locale) {
    final needle = _query.trim();
    if (needle.isEmpty) return dishes;
    final normalized = normalizeForSearch(needle);
    return dishes
        .where((d) =>
            normalizeForSearch(dishDisplayName(d, locale)).contains(normalized))
        .toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.pickerTitle),
        actions: [
          TextButton(
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.of(context).pop(_selected.toList()),
            child: Text(l.pickerAddCount(_selected.length)),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SearchBar(
              controller: _searchController,
              hintText: l.dishesSearchHint,
              leading: const Icon(Icons.search),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<Dish>>(
              stream: _stream,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final locale = Localizations.localeOf(context).toString();
                final dishes = _filter(snapshot.data!, locale);
                if (dishes.isEmpty) {
                  return Center(
                    child: Text(
                      _query.isEmpty
                          ? l.pickerEmptyCatalog
                          : l.dishesNoResults,
                    ),
                  );
                }
                return ListView.separated(
                  itemCount: dishes.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final dish = dishes[i];
                    final alreadyAdded = _already.contains(dish.id);
                    return CheckboxListTile(
                      title: Text(dishDisplayName(dish, locale)),
                      subtitle:
                          alreadyAdded ? Text(l.pickerAlreadyInDinner) : null,
                      value: alreadyAdded || _selected.contains(dish.id),
                      onChanged: alreadyAdded
                          ? null
                          : (checked) => setState(() {
                                if (checked == true) {
                                  _selected.add(dish.id);
                                } else {
                                  _selected.remove(dish.id);
                                }
                              }),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
