import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// The KatGaya mark: a rupee coin with a slice cut out and pulled away
/// (the cut taken from your money). The launcher icon is the same drawing.
class KatMark extends StatelessWidget {
  const KatMark({super.key, this.size = 32, this.coin, this.ink});

  final double size;

  /// Coin colour; the theme's primary unless given.
  final Color? coin;

  /// Rim and rupee sign; the theme's onPrimary unless given.
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      label: 'KatGaya',
      image: true,
      child: CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(coin ?? scheme.primary, ink ?? scheme.onPrimary,
            theme.textTheme.bodyLarge?.fontFamily),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.coin, this.ink, this.font);

  final Color coin;
  final Color ink;
  final String? font;

  // The slice: from -72° to -18° (clockwise from the right), upper right.
  // It stops short of the middle so it never reaches the rupee sign.
  static const _from = -80 * pi / 180;
  static const _to = -12 * pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(s / 2, s / 2);
    final r = s / 2 * 0.80;
    final w = r * 0.07; // rim and outline width
    final mid = (_from + _to) / 2;
    final pull = Offset(cos(mid), sin(mid)) * (r * 0.36);
    final body = -pull * 0.40; // the pair stays centred
    final coinPath = Path()..addOval(Rect.fromCircle(center: c, radius: r));
    // The cut: a ring segment from halfway out to past the edge.
    final inner = r * 0.46;
    final outer = r * 1.3;
    final cut = Path()
      ..arcTo(Rect.fromCircle(center: c, radius: outer), _from, _to - _from, true)
      ..arcTo(Rect.fromCircle(center: c, radius: inner), _to, _from - _to, false)
      ..close();
    final edge = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = w * 2; // half of it falls outside the clip

    void face() {
      canvas.drawCircle(c, r, Paint()..color = coin);
      canvas.drawCircle(
          c,
          r - w * 2.2,
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = w);
      final rupee = TextPainter(
        text: TextSpan(
          text: '\u20b9',
          style: TextStyle(fontFamily: font, color: ink, fontSize: r * 0.95, fontWeight: FontWeight.w900, height: 1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      rupee.paint(
          canvas,
          c + Offset(-r * 0.14, r * 0.14) -
              Offset(rupee.width / 2, rupee.height / 2));
      // Outline along the cut edges.
      canvas.drawPath(cut, edge);
    }

    for (final (clip, shift) in [
      (Path.combine(PathOperation.difference, coinPath, cut), body),
      (Path.combine(PathOperation.intersect, coinPath, cut), body + pull),
    ]) {
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      canvas.clipPath(clip);
      face();
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.coin != coin || old.ink != ink || old.font != font;
}

/// "KatGaya" in Poppins ExtraBold, set tight: "Kat" and "Gaya" in two
/// theme colours. Upright, never italic.
class KatWordmark extends StatelessWidget {
  const KatWordmark({super.key, this.fontSize = 22, this.kat, this.gaya});

  final double fontSize;
  final Color? kat;
  final Color? gaya;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = TextStyle(
      fontFamily: 'Poppins',
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      fontStyle: FontStyle.normal,
      letterSpacing: -fontSize * 0.03,
      height: 1.15,
    );
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: 'Kat', style: base.copyWith(color: kat ?? scheme.primary)),
        TextSpan(text: 'Gaya', style: base.copyWith(color: gaya ?? scheme.tertiary)),
      ]),
      semanticsLabel: 'KatGaya',
      maxLines: 1,
      textScaler: TextScaler.noScaling,
    );
  }
}

/// The mark and the wordmark side by side, for app bars.
class KatLogo extends StatelessWidget {
  const KatLogo({super.key, this.height = 30});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KatMark(size: height),
        SizedBox(width: height * 0.28),
        KatWordmark(fontSize: height * 0.72),
      ],
    );
  }
}
