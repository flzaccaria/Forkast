import 'package:flutter/material.dart';

/// The one quantity input (T5, touch ergonomics): decimal keyboard and
/// **select-all on focus**, so a tap on "600" overwrites it instead of
/// having to backspace it away one-handed at the supermarket.
///
/// Used by the dish editor rows, the list's quantity override and manual-add
/// dialogs, and the ingredient form's default quantity. It changes only the
/// keyboard and the selection: parsing stays where it was, locale-aware
/// (comma or dot), on the caller's side.
///
/// Flutter web already selects all on focus for single-line fields; this
/// makes the behaviour explicit and identical on native, and testable.
class QtyField extends StatefulWidget {
  const QtyField({
    super.key,
    required this.controller,
    this.suffixText,
    this.labelText,
    this.autofocus = false,
    this.isDense = false,
  });

  final TextEditingController controller;
  final String? suffixText;
  final String? labelText;
  final bool autofocus;
  final bool isDense;

  @override
  State<QtyField> createState() => _QtyFieldState();
}

class _QtyFieldState extends State<QtyField> {
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    // Registered before the TextField builds, so it runs before EditableText's
    // own focus listener and the full-range selection is the one it keeps.
    _focusNode.addListener(_selectAllOnFocus);
  }

  void _selectAllOnFocus() {
    if (!_focusNode.hasFocus) return;
    final c = widget.controller;
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_selectAllOnFocus);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        isDense: widget.isDense,
        suffixText: widget.suffixText,
        labelText: widget.labelText,
      ),
    );
  }
}
