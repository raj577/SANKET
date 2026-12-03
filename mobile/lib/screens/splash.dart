import 'package:flutter/material.dart';

class ChartSplash extends StatelessWidget {
  const ChartSplash({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: const Color(0xff082a25),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Sanket',
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      color: const Color(0xffe5f7ee),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Semantics(
                    label: 'Opening Sanket',
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: reduceMotion
                          ? const Duration(milliseconds: 1)
                          : const Duration(milliseconds: 850),
                      curve: Curves.easeOutCubic,
                      onEnd: onFinished,
                      builder: (context, progress, child) => AspectRatio(
                        aspectRatio: 1.75,
                        child: CustomPaint(painter: _LaunchChart(progress)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LaunchChart extends CustomPainter {
  const _LaunchChart(this.progress);

  final double progress;
  static const _values = [
    .76,
    .70,
    .74,
    .54,
    .59,
    .40,
    .50,
    .43,
    .29,
    .36,
    .23,
    .15,
  ];
  static const _accent = Color(0xff7de1b4);

  @override
  void paint(Canvas canvas, Size size) {
    final frame = (Offset.zero & size).deflate(10);
    final grid = Paint()..color = const Color(0xff20483e);
    for (var row = 0; row <= 4; row++) {
      final y = frame.top + frame.height * row / 4;
      canvas.drawLine(Offset(frame.left, y), Offset(frame.right, y), grid);
    }
    for (var column = 0; column <= 5; column++) {
      final x = frame.left + frame.width * column / 5;
      canvas.drawLine(Offset(x, frame.top), Offset(x, frame.bottom), grid);
    }

    final path = Path();
    for (var index = 0; index < _values.length; index++) {
      final x = frame.left + frame.width * index / (_values.length - 1);
      final y = frame.top + frame.height * _values[index];
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final metric = path.computeMetrics().first;
    final length = metric.length * progress;
    final end = metric.getTangentForOffset(length)?.position;
    if (end == null) return;
    final line = metric.extractPath(0, length);
    final fill = Path.from(line)
      ..lineTo(end.dx, frame.bottom)
      ..lineTo(frame.left, frame.bottom)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x557de1b4), Color(0x007de1b4)],
        ).createShader(frame),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = _accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(
      end,
      6 + progress * 4,
      Paint()..color = const Color(0x447de1b4),
    );
    canvas.drawCircle(end, 3.5, Paint()..color = _accent);
  }

  @override
  bool shouldRepaint(_LaunchChart oldDelegate) =>
      oldDelegate.progress != progress;
}
