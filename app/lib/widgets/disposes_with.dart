import 'package:flutter/widgets.dart';

/// Держит [controllers] живыми, пока окно не уйдёт с экрана: `showDialog` и
/// нижний лист завершаются на pop, а поля ещё рисуются всю анимацию закрытия.
class DisposesWith extends StatefulWidget {
  const DisposesWith(
      {super.key, required this.controllers, required this.child});

  final List<TextEditingController> controllers;
  final Widget child;

  @override
  State<DisposesWith> createState() => _DisposesWithState();
}

class _DisposesWithState extends State<DisposesWith> {
  @override
  void dispose() {
    for (final c in widget.controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
