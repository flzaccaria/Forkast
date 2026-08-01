import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/safe_area_insets.dart';

/// Inietta le safe-area misurate dall'host web in `MediaQuery`
/// (vedi `core/safe_area_insets.dart` per il perché serve solo su web).
///
/// Le regole di composizione replicano il comportamento nativo:
/// - `viewPadding` = massimo per-lato fra quello del framework e `env()`;
/// - `padding` = `viewPadding` meno la parte coperta dalla tastiera
///   (`viewInsets`), mai negativo — così quando la tastiera è su, il
///   padding inferiore collassa e i contenuti scrollabili non raddoppiano
///   lo spazio.
///
/// Con `?debugInsets=1` (solo web) mostra un overlay con i valori vivi di
/// MediaQuery e degli `env()` grezzi: è la strumentazione da usare
/// SUL TELEFONO, dove una console non c'è — riproduci i casi (tastiera,
/// rotazione, background, barra Safari) e guarda i numeri muoversi.
class SafeAreaMediaQuery extends StatelessWidget {
  const SafeAreaMediaQuery({
    super.key,
    required this.insets,
    required this.child,
  });

  final SafeAreaInsetsNotifier insets;
  final Widget child;

  static final bool _debugOverlay =
      kIsWeb && Uri.base.queryParameters['debugInsets'] == '1';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: insets,
      builder: (context, _) {
        final env = insets.value;
        final mq = MediaQuery.of(context);

        MediaQueryData data = mq;
        if (env != EdgeInsets.zero) {
          final viewPadding = EdgeInsets.fromLTRB(
            math.max(mq.viewPadding.left, env.left),
            math.max(mq.viewPadding.top, env.top),
            math.max(mq.viewPadding.right, env.right),
            math.max(mq.viewPadding.bottom, env.bottom),
          );
          final padding = EdgeInsets.fromLTRB(
            math.max(0, viewPadding.left - mq.viewInsets.left),
            math.max(0, viewPadding.top - mq.viewInsets.top),
            math.max(0, viewPadding.right - mq.viewInsets.right),
            math.max(0, viewPadding.bottom - mq.viewInsets.bottom),
          );
          data = mq.copyWith(viewPadding: viewPadding, padding: padding);
        }

        Widget result = MediaQuery(data: data, child: child);
        if (_debugOverlay) {
          result = Stack(
            textDirection: TextDirection.ltr,
            children: [
              result,
              _InsetsOverlay(env: env, data: data),
            ],
          );
        }
        return result;
      },
    );
  }
}

class _InsetsOverlay extends StatelessWidget {
  const _InsetsOverlay({required this.env, required this.data});

  final EdgeInsets env;
  final MediaQueryData data;

  String _fmt(EdgeInsets e) =>
      'L${e.left.toStringAsFixed(0)} T${e.top.toStringAsFixed(0)} '
      'R${e.right.toStringAsFixed(0)} B${e.bottom.toStringAsFixed(0)}';

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 8,
      top: math.max(env.top, 40),
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.all(6),
          color: const Color(0xCC000000),
          child: Text(
            'env      ${_fmt(env)}\n'
            'padding  ${_fmt(data.padding)}\n'
            'viewPad  ${_fmt(data.viewPadding)}\n'
            'viewIns  ${_fmt(data.viewInsets)}\n'
            'size     ${data.size.width.toStringAsFixed(0)}×${data.size.height.toStringAsFixed(0)}',
            style: const TextStyle(
              color: Color(0xFF00FF88),
              fontSize: 11,
              fontFamily: 'monospace',
              height: 1.3,
            ),
            textDirection: TextDirection.ltr,
          ),
        ),
      ),
    );
  }
}
