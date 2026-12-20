import 'package:material_ui/material_ui.dart';

/// Shared shapes. Every button in KatGaya uses the same gently rounded
/// corners: never pill-shaped. Set once in the theme (see app.dart); do
/// not give individual buttons their own shape.
abstract final class Shapes {
  static const buttonRadius = 10.0;

  static final button = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(buttonRadius));

  /// Style that only sets the shape, for the button themes.
  static final buttonStyle = ButtonStyle(shape: WidgetStatePropertyAll(button));
}
