import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import 'dishes/dishes_screen.dart';
import 'plan/plan_screen.dart';
import 'list/list_screen.dart';
import 'settings/ingredients_screen.dart';
import 'settings/pairing_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, this.pairingCode});

  final String? pairingCode;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _currentIndex = 2; // default landing: Piano
  bool _pairingHandled = false;

  static const _screens = [
    IngredientsScreen(),
    DishesScreen(),
    PlanScreen(),
    ListScreen(),
  ];

  /// Montaggio progressivo delle tab, una per frame, in ordine di priorità
  /// d'uso: Piano, Lista, Ingredienti, Piatti. Con l'`IndexedStack` tutte e
  /// quattro nascevano nello stesso frame, quindi le query iniziali entravano
  /// nella coda del worker SQLite nell'ordine dei children (Ingredienti,
  /// Piatti, …): il Piano — la tab di atterraggio — aspettava dietro al
  /// catalogo piatti, che col batch FR-36 (~2.800 ricette) è la lettura più
  /// pesante dell'app. Il worker serializza, perciò l'ordine di emissione È
  /// l'ordine in cui i dati compaiono. Una tab toccata prima del suo turno
  /// monta subito; una volta montate, l'`IndexedStack` le tiene vive come
  /// prima (lo State sopravvive al cambio tab, BT-274).
  static const _mountOrder = [2, 3, 0, 1];
  final Set<int> _mounted = {2};
  int _mountCursor = 1;

  @override
  void initState() {
    super.initState();
    _mountNextAfterFrame();
  }

  void _mountNextAfterFrame() {
    if (_mountCursor >= _mountOrder.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _mounted.add(_mountOrder[_mountCursor++]));
      _mountNextAfterFrame();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_pairingHandled && widget.pairingCode != null) {
      _pairingHandled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PairingScreen(initialCode: widget.pairingCode),
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          for (var i = 0; i < _screens.length; i++)
            if (_mounted.contains(i)) _screens[i] else const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (i) => setState(() {
          _currentIndex = i;
          _mounted.add(i); // tab richiesta prima del suo turno: monta subito
        }),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.kitchen_outlined),
            selectedIcon: const Icon(Icons.kitchen),
            label: l.navIngredients,
          ),
          NavigationDestination(
            icon: const Icon(Icons.restaurant_menu_outlined),
            selectedIcon: const Icon(Icons.restaurant_menu),
            label: l.navDishes,
          ),
          NavigationDestination(
            icon: const Icon(Icons.calendar_today_outlined),
            selectedIcon: const Icon(Icons.calendar_today),
            label: l.navPlan,
          ),
          NavigationDestination(
            icon: const Icon(Icons.shopping_bag_outlined),
            selectedIcon: const Icon(Icons.shopping_bag),
            label: l.navList,
          ),
        ],
      ),
    );
  }
}
