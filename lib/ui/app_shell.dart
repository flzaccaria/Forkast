import 'dart:async';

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

  /// Montaggio progressivo delle tab in ordine di priorità d'uso: Piano
  /// subito, Lista al frame dopo, Ingredienti e Piatti dopo [_warmupDelay].
  ///
  /// Con l'`IndexedStack` tutte e quattro nascevano nello stesso frame, quindi
  /// le query iniziali entravano nella coda del worker SQLite nell'ordine dei
  /// children (Ingredienti, Piatti, …): il Piano — la tab di atterraggio —
  /// aspettava dietro al catalogo piatti, che col batch FR-36 (~2.800 ricette)
  /// è la lettura più pesante dell'app. Il worker serializza, perciò l'ordine
  /// di emissione È l'ordine in cui i dati compaiono.
  ///
  /// Il ritardo sulle ultime due non è cosmesi: montarle "un frame dopo"
  /// metteva comunque catalogo piatti (3 query × ~2.8k righe) e usage
  /// ingredienti (GROUP BY su ~27.6k righe di dish_ingredient) nei primi
  /// ~100 ms, in concorrenza col burst del primo sync — l'avvio restava
  /// affaticato anche con l'ordine giusto. Riscaldarle a app quieta le rende
  /// comunque pronte-al-tocco per il resto della sessione; una tab toccata
  /// prima del suo turno monta subito. Una volta montate, l'`IndexedStack`
  /// le tiene vive come prima (lo State sopravvive al cambio tab, BT-274).
  static const _mountOrder = [2, 3, 0, 1];
  static const _warmupDelay = Duration(seconds: 5);
  final Set<int> _mounted = {2};
  int _mountCursor = 1;
  Timer? _warmupTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mountNext(); // Lista: dal secondo frame
      _warmupTimer = Timer(_warmupDelay, () {
        _mountNext(); // Ingredienti
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _mountNext()); // Piatti
      });
    });
  }

  void _mountNext() {
    if (!mounted || _mountCursor >= _mountOrder.length) return;
    setState(() => _mounted.add(_mountOrder[_mountCursor++]));
  }

  @override
  void dispose() {
    _warmupTimer?.cancel();
    super.dispose();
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
    final screens = [
      const IngredientsScreen(),
      // Piatti deve sapere quando viene lasciata: "Cosa posso fare?" si chiude
      // al cambio tab (FR-38.6), e l'IndexedStack non glielo dice in altro
      // modo. Le altre tab restano widget costanti, che non si ricostruiscono.
      DishesScreen(isCurrentTab: _currentIndex == 1),
      const PlanScreen(),
      // Lista tiene lo schermo acceso SOLO mentre è la tab a schermo (FR-45):
      // stesso meccanismo di Piatti, non un secondo.
      ListScreen(isCurrentTab: _currentIndex == 3),
    ];
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          for (var i = 0; i < screens.length; i++)
            if (_mounted.contains(i)) screens[i] else const SizedBox.shrink(),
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
