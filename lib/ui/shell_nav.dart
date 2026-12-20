import 'package:material_ui/material_ui.dart';

/// Lets anything inside the home shell switch tabs, e.g. search results.
class ShellNav extends InheritedWidget {
  const ShellNav({
    super.key,
    required this.goTo,
    required this.transactionsMonth,
    required super.child,
  });

  /// Switches to [tab]; [month] (if given) is shown on the Transactions tab.
  final void Function(int tab, {DateTime? month}) goTo;

  /// The month the Transactions tab should jump to (set by [goTo]).
  final ValueNotifier<DateTime?> transactionsMonth;

  static ShellNav of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ShellNav>()!;

  @override
  bool updateShouldNotify(ShellNav oldWidget) => false;
}
