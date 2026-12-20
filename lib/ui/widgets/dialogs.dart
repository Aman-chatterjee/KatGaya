import 'package:material_ui/material_ui.dart';

/// Pop-ups are drawn 20% larger than Material's default (text, buttons,
/// padding and width), which read too small on the phone. Always open
/// dialogs and bottom sheets through these, not showDialog directly.
const popupScale = 1.2;

Widget _scaled(BuildContext context, Widget child) {
  final mq = MediaQuery.of(context);
  return MediaQuery(
    data: mq.copyWith(
      textScaler: TextScaler.linear(mq.textScaler.scale(1) * popupScale),
    ),
    child: child,
  );
}

Future<T?> showKatDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) =>
    showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (context) => _scaled(context, Builder(builder: builder)),
    );

Future<T?> showKatSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool showDragHandle = true,
}) =>
    showModalBottomSheet<T>(
      context: context,
      showDragHandle: showDragHandle,
      builder: (context) => _scaled(context, Builder(builder: builder)),
    );
