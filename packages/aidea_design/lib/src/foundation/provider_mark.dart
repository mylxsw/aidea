import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/aidea_theme.dart';

enum AideaProvider {
  claude('Claude'),
  gpt('GPT'),
  gemini('Gemini'),
  grok('Grok'),
  deepSeek('DeepSeek'),
  qwen('Qwen'),
  kimi('Kimi'),
  glm('GLM'),
  doubao('豆包'),
  miniMax('MiniMax'),
  openRouter('OpenRouter'),
  custom('Custom');

  const AideaProvider(this.label);
  final String label;
}

class AideaProviderMark extends StatelessWidget {
  const AideaProviderMark(this.provider, {super.key, this.size});
  final AideaProvider provider;
  final double? size;
  @override
  Widget build(BuildContext context) {
    final side = size ?? (context.aidea.touch ? 24 : 20);
    final radius = BorderRadius.circular(side * .29);
    return Semantics(
      image: true,
      label: provider.label,
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(color: Colors.white, borderRadius: radius),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: const Color.fromRGBO(0, 0, 0, .12), width: .5),
        ),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(painter: _Mark(provider)),
      ),
    );
  }
}

/// Draw in a 32 pt square. Each silhouette stays independent of model names.
class _Mark extends CustomPainter {
  const _Mark(this.provider);
  final AideaProvider provider;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32);
    const center = Offset(16, 16);
    final ink = Paint()
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void line(List<Offset> points) {
      final path = Path()..addPolygon(points, false);
      canvas.drawPath(path, ink..style = PaintingStyle.stroke);
    }

    switch (provider) {
      case AideaProvider.claude:
        canvas.translate(16, 16);
        ink.color = const Color(0xffd97757);
        for (var i = 0; i < 14; i++) {
          canvas.rotate(math.pi / 7);
          canvas.drawPath(
            Path()
              ..moveTo(-2, 1)
              ..lineTo(-.8, -(11 + i % 3).toDouble())
              ..lineTo(1.2, -11)
              ..lineTo(2, 1)
              ..close(),
            ink,
          );
        }
      case AideaProvider.gpt:
        canvas.scale(32 / 180);
        canvas.drawPath(_gpt, ink);
      case AideaProvider.gemini:
        ink.shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xfff88a86), Color(0xff9875e8), Color(0xff2389fa)],
        ).createShader(const Rect.fromLTWH(3, 3, 26, 26));
        canvas.drawPath(
          Path()
            ..moveTo(16, 2)
            ..quadraticBezierTo(18, 14, 30, 16)
            ..quadraticBezierTo(18, 18, 16, 30)
            ..quadraticBezierTo(14, 18, 2, 16)
            ..quadraticBezierTo(14, 14, 16, 2),
          ink,
        );
      case AideaProvider.grok:
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: 10),
          -.32,
          5.04,
          false,
          ink..style = PaintingStyle.stroke,
        );
        canvas.drawPath(
          Path()
            ..moveTo(3, 29)
            ..lineTo(18, 11)
            ..lineTo(29, 3)
            ..lineTo(16, 20)
            ..lineTo(17, 16)
            ..close(),
          ink..style = PaintingStyle.fill,
        );
      case AideaProvider.deepSeek:
        ink.color = const Color(0xff4d6bfe);
        canvas.drawPath(
          Path()
            ..moveTo(2, 13)
            ..quadraticBezierTo(7, 4, 15, 13)
            ..quadraticBezierTo(21, 19, 24, 15)
            ..quadraticBezierTo(20, 12, 23, 7)
            ..lineTo(26, 11)
            ..lineTo(31, 10)
            ..quadraticBezierTo(30, 15, 27, 16)
            ..cubicTo(23, 31, 6, 26, 2, 13),
          ink,
        );
        ink.color = Colors.white;
        canvas.drawCircle(const Offset(8, 13), 1.2, ink);
        canvas.drawPath(
          Path()
            ..moveTo(11, 14)
            ..quadraticBezierTo(15, 21, 21, 20)
            ..quadraticBezierTo(17, 23, 11, 14),
          ink,
        );
      case AideaProvider.qwen:
        canvas.translate(16, 16);
        ink
          ..color = const Color(0xff655bfa)
          ..strokeWidth = 2.7;
        for (var i = 0; i < 3; i++) {
          canvas.rotate(2 * math.pi / 3);
          line(const [Offset(-5, -1), Offset(0, -11), Offset(4, -4), Offset(11, -4), Offset(7, 3)]);
        }
      case AideaProvider.kimi:
        ink.strokeWidth = 4;
        line(const [Offset(8, 6), Offset(8, 26)]);
        line(const [Offset(9, 18), Offset(21, 7)]);
        line(const [Offset(14, 14), Offset(24, 25)]);
        canvas.drawCircle(
          const Offset(25, 6),
          3.5,
          ink
            ..style = PaintingStyle.fill
            ..color = const Color(0xff087aff),
        );
      case AideaProvider.glm:
        ink
          ..color = const Color(0xff254dff)
          ..strokeWidth = 4;
        line(const [Offset(6, 8), Offset(26, 8), Offset(6, 24), Offset(26, 24)]);
        ink.color = const Color(0xff53c7fb);
        line(const [Offset(8, 16), Offset(24, 16)]);
      case AideaProvider.doubao:
        canvas.drawCircle(center, 15, ink..color = const Color(0xffb9e5ff));
        ink.color = const Color(0xff22212f);
        canvas.drawOval(const Rect.fromLTWH(5, 4, 22, 24), ink);
        canvas.drawCircle(const Offset(16, 18), 8, ink..color = const Color(0xffffdac7));
        ink.color = const Color(0xff22212f);
        canvas.drawPath(
          Path()
            ..moveTo(6, 17)
            ..quadraticBezierTo(11, 16, 14, 10)
            ..quadraticBezierTo(19, 16, 26, 15)
            ..lineTo(20, 7)
            ..lineTo(9, 9)
            ..close(),
          ink,
        );
        for (final x in [13.0, 19.0]) {
          canvas.drawCircle(Offset(x, 18), 1, ink);
        }
      case AideaProvider.miniMax:
        ink
          ..shader = const LinearGradient(colors: [Color(0xffff5162), Color(0xff624cfa), Color(0xff2cc2ee)])
              .createShader(const Rect.fromLTWH(2, 2, 28, 28))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5;
        canvas.drawPath(
          Path()
            ..moveTo(3, 22)
            ..cubicTo(8, -17, 11, 47, 17, 13)
            ..cubicTo(20, -3, 23, 32, 29, 12),
          ink,
        );
      case AideaProvider.openRouter:
        line(const [Offset(4, 16), Offset(10, 16), Offset(18, 8), Offset(27, 8)]);
        line(const [Offset(10, 16), Offset(18, 24), Offset(27, 24)]);
        for (final y in [8.0, 24.0]) {
          line([Offset(23, y - 4), Offset(27, y), Offset(23, y + 4)]);
        }
      case AideaProvider.custom:
        ink.color = const Color(0xff636366);
        for (final x in [6.0, 18.0]) {
          for (final y in [6.0, 18.0]) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 8, 8), const Radius.circular(2.5)),
              ink,
            );
          }
        }
    }
  }

  // Bezier contours from the embedded V3 OpenAI mark (180 pt view box).
  static final _gpt = Path()
    ..moveTo(75.91, 73.628)
    ..lineTo(75.91, 62.232)
    ..cubicTo(75.91, 61.272, 76.27, 60.552, 77.109, 60.072)
    ..lineTo(100.021, 46.878)
    ..cubicTo(103.14, 45.078, 106.859, 44.239, 110.697, 44.239)
    ..cubicTo(125.091, 44.239, 134.208, 55.396, 134.208, 67.271)
    ..cubicTo(134.208, 68.11, 134.208, 69.07, 134.088, 70.029)
    ..lineTo(110.336, 56.115)
    ..cubicTo(108.897, 55.275, 107.457, 55.275, 106.018, 56.115)
    ..lineTo(75.91, 73.627)
    ..close()
    ..moveTo(129.409, 118.011)
    ..lineTo(129.409, 90.781)
    ..cubicTo(129.409, 89.101, 128.689, 87.901, 127.25, 87.062)
    ..lineTo(97.142, 69.55)
    ..lineTo(106.978, 63.912)
    ..cubicTo(107.817, 63.432, 108.537, 63.432, 109.377, 63.912)
    ..lineTo(132.289, 77.107)
    ..cubicTo(138.887, 80.946, 143.324, 89.102, 143.324, 97.019)
    ..cubicTo(143.324, 106.135, 137.927, 114.532, 129.409, 118.011)
    ..lineTo(129.409, 118.012)
    ..close()
    ..moveTo(68.832, 94.021)
    ..moveTo(58.996, 88.263)
    ..cubicTo(58.156, 87.783, 57.796, 87.063, 57.796, 86.103)
    ..lineTo(57.796, 59.713)
    ..cubicTo(57.796, 46.879, 67.633, 37.163, 80.948, 37.163)
    ..cubicTo(85.987, 37.163, 90.664, 38.842, 94.624, 41.841)
    ..lineTo(70.993, 55.516)
    ..cubicTo(69.553, 56.356, 68.833, 57.555, 68.833, 59.235)
    ..lineTo(68.833, 94.022)
    ..lineTo(68.833, 94.02)
    ..close()
    ..moveTo(80.169, 100.497)
    ..lineTo(75.91, 98.339)
    ..lineTo(75.91, 81.546)
    ..lineTo(90.005, 73.629)
    ..lineTo(104.099, 81.546)
    ..lineTo(104.099, 98.339)
    ..lineTo(90.005, 106.255)
    ..close()
    ..moveTo(89.225, 136.964)
    ..cubicTo(84.187, 136.964, 79.509, 135.284, 75.55, 132.286)
    ..lineTo(99.181, 118.61)
    ..cubicTo(100.62, 117.771, 101.34, 116.572, 101.34, 114.892)
    ..lineTo(101.34, 85.863)
    ..lineTo(111.296, 91.62)
    ..cubicTo(112.136, 92.1, 112.496, 92.82, 112.496, 93.78)
    ..lineTo(112.496, 120.169)
    ..cubicTo(112.496, 133.004, 102.539, 142.721, 89.226, 142.721)
    ..lineTo(89.226, 142.722)
    ..close()
    ..moveTo(60.795, 110.214)
    ..lineTo(47.72, 102.778)
    ..cubicTo(41.121, 98.938, 36.684, 90.782, 36.684, 82.865)
    ..cubicTo(36.684, 73.629, 42.202, 65.352, 50.718, 61.873)
    ..lineTo(50.718, 89.223)
    ..cubicTo(50.718, 90.903, 51.438, 92.102, 52.878, 92.941)
    ..lineTo(82.867, 110.334)
    ..lineTo(73.03, 115.972)
    ..cubicTo(72.19, 116.452, 71.47, 116.452, 70.631, 115.972)
    ..close()
    ..moveTo(59.477, 129.887)
    ..cubicTo(45.922, 129.887, 35.965, 119.691, 35.965, 107.095)
    ..cubicTo(35.965, 106.136, 36.085, 105.176, 36.205, 104.216)
    ..lineTo(59.835, 117.891)
    ..cubicTo(61.275, 118.731, 62.715, 118.731, 64.155, 117.891)
    ..lineTo(94.263, 100.499)
    ..lineTo(94.263, 111.894)
    ..cubicTo(94.263, 112.854, 93.902, 113.574, 93.063, 114.054)
    ..lineTo(70.151, 127.248)
    ..cubicTo(67.032, 129.048, 63.314, 129.887, 59.476, 129.887)
    ..close()
    ..moveTo(89.225, 144.161)
    ..cubicTo(103.74, 144.161, 115.855, 133.845, 118.615, 120.17)
    ..cubicTo(132.049, 116.691, 140.686, 104.096, 140.686, 91.26)
    ..cubicTo(140.686, 82.864, 137.088, 74.707, 130.61, 68.83)
    ..cubicTo(131.21, 66.31, 131.57, 63.791, 131.57, 61.273)
    ..cubicTo(131.57, 44.12, 117.655, 31.283, 101.581, 31.283)
    ..cubicTo(98.342, 31.283, 95.223, 31.763, 92.104, 32.843)
    ..cubicTo(86.706, 27.565, 79.269, 24.206, 71.112, 24.206)
    ..cubicTo(56.597, 24.206, 44.482, 34.522, 41.722, 48.197)
    ..cubicTo(28.288, 51.677, 19.652, 64.271, 19.652, 77.107)
    ..cubicTo(19.652, 85.503, 23.25, 93.66, 29.727, 99.538)
    ..cubicTo(29.127, 102.057, 28.767, 104.576, 28.767, 107.094)
    ..cubicTo(28.767, 124.248, 42.682, 137.083, 58.757, 137.083)
    ..cubicTo(61.995, 137.083, 65.114, 136.604, 68.233, 135.524)
    ..cubicTo(73.63, 140.802, 81.068, 144.161, 89.225, 144.161)
    ..close();
  @override
  bool shouldRepaint(_Mark old) => old.provider != provider;
}
