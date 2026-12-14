import 'package:flutter/material.dart';

/// Keep Android's (potentially nonlinear) scaling on top of the Pocket base
/// size. Code has its own base size and only needs the system scaler.
class PocketTextScaler extends TextScaler {
  const PocketTextScaler(this.system, this.base);
  final TextScaler system;
  final double base;

  @override
  double scale(double fontSize) => system.scale(fontSize * base / 16);
  @override
  double get textScaleFactor => scale(16) / 16;
  @override
  bool operator ==(Object other) =>
      other is PocketTextScaler && other.base == base && other.system == system;
  @override
  int get hashCode => Object.hash(system, base);

  static TextScaler code(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return scaler is PocketTextScaler ? scaler.system : scaler;
  }

  static double inlineSize(BuildContext context, double size) {
    final scaler = MediaQuery.textScalerOf(context);
    return scaler is PocketTextScaler ? size * 16 / scaler.base : size;
  }
}

/// Shared accent panel for the project, local account and type preview.
extension PocketPanels on ColorScheme {
  Color get panel => brightness == Brightness.dark
      ? const Color(0xff19353a)
      : const Color(0xffe0f5ee);
  Color get panelDetail => brightness == Brightness.dark
      ? const Color(0xffbfd0df)
      : const Color(0xff425f61);
}
