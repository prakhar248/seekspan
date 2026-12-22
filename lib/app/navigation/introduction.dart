import 'package:material_ui/material_ui.dart';

import '../../core/widgets/seekspan_mark.dart';

class Introduction extends StatefulWidget {
  const Introduction({super.key, this.onFinish});
  final Future<void> Function(bool addFolder)? onFinish;

  @override
  State<Introduction> createState() => _IntroductionState();
}

class _IntroductionState extends State<Introduction> {
  static const steps = [
    (
      seekspanTitle,
      'Search by file name on your PC and phone. See which device has the file and save a copy when you need it.',
    ),
    (
      'Start with a folder',
      'Choose the folders you want to search. Seekspan reads file names in those folders and their subfolders.',
    ),
    (
      'Connect on your private Wi-Fi',
      'Show a QR code on your PC, scan it with your phone and verify both screens. Keep Seekspan open on both devices.',
    ),
    (
      'Share only what you choose',
      'Files stay on your devices. For each paired device, you choose which folders it can search and whether it can download copies.',
    ),
  ];
  int index = 0;
  bool saving = false;

  Future<void> _finish({bool addFolder = false}) async {
    if (saving) return;
    if (widget.onFinish case final finish?) {
      setState(() => saving = true);
      await finish(addFolder);
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (title, body) = steps[index];
    final last = index == steps.length - 1;
    final artwork = AspectRatio(
      aspectRatio: 1.72,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: CustomPaint(painter: _Illustration(index, colors)),
      ),
    );
    final message = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'STEP ${index + 1} OF ${steps.length}',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.primary,
            letterSpacing: 1.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Semantics(
          header: true,
          liveRegion: true,
          child: Text(title, style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: 12),
        Text(
          body,
          style: theme.textTheme.bodyLarge?.copyWith(
            height: 1.5,
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          key: ValueKey(index),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide =
                      box.maxWidth >= 670 &&
                      MediaQuery.textScalerOf(context).scale(1) < 1.4;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const SeekspanMark(size: 34),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Seekspan',
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          TextButton(
                            onPressed: saving ? null : () => _finish(),
                            child: Text(
                              widget.onFinish == null ? 'Close' : 'Skip',
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: wide ? 48 : 20),
                      if (wide)
                        Row(
                          children: [
                            Expanded(child: message),
                            const SizedBox(width: 40),
                            Expanded(child: artwork),
                          ],
                        )
                      else ...[
                        artwork,
                        const SizedBox(height: 24),
                        message,
                      ],
                      const SizedBox(height: 24),
                      LinearProgressIndicator(
                        value: (index + 1) / steps.length,
                        borderRadius: BorderRadius.circular(4),
                        semanticsLabel: 'Step ${index + 1} of ${steps.length}',
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (index > 0)
                            TextButton(
                              onPressed: saving
                                  ? null
                                  : () => setState(() => index--),
                              child: const Text('Back'),
                            ),
                          FilledButton.icon(
                            onPressed: saving
                                ? null
                                : last
                                ? () => _finish(
                                    addFolder: widget.onFinish != null,
                                  )
                                : () => setState(() => index++),
                            icon: Icon(
                              !last
                                  ? Icons.arrow_forward
                                  : widget.onFinish == null
                                  ? Icons.check
                                  : Icons.create_new_folder_outlined,
                            ),
                            label: Text(
                              !last
                                  ? 'Next'
                                  : widget.onFinish == null
                                  ? 'Done'
                                  : 'Add your first folder',
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact diagrams with a shared visual vocabulary for files and devices.
class _Illustration extends CustomPainter {
  const _Illustration(this.step, this.colors);
  final int step;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(colors.primaryContainer, BlendMode.src);
    final scale = size.width / 344;
    canvas.scale(scale);
    final paint = Paint()..strokeCap = StrokeCap.round;
    void panel(
      double x,
      double y,
      double w,
      double h,
      Color fill, {
      double radius = 10,
    }) {
      final bounds = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, w, h),
        Radius.circular(radius),
      );
      canvas.drawRRect(
        bounds,
        paint
          ..color = fill
          ..style = PaintingStyle.fill,
      );
    }

    void line(
      double x,
      double y,
      double endX,
      double endY,
      Color color, [
      double width = 3,
    ]) {
      canvas.drawLine(
        Offset(x, y),
        Offset(endX, endY),
        paint
          ..color = color
          ..strokeWidth = width,
      );
    }

    final ink = colors.primary;
    final paper = colors.surface;
    final tint = colors.surfaceContainerHighest;
    void file(double x, double y) {
      panel(x, y, 32, 39, tint, radius: 5);
      line(x + 7, y + 13, x + 24, y + 13, ink);
      line(x + 7, y + 22, x + 19, y + 22, ink);
    }

    void computer() {
      panel(36, 44, 163, 109, ink);
      panel(42, 50, 151, 91, paper, radius: 5);
      panel(93, 153, 49, 12, ink, radius: 3);
      panel(76, 164, 83, 5, ink, radius: 2);
    }

    void phone() {
      panel(226, 64, 70, 109, ink);
      panel(231, 70, 60, 93, paper, radius: 6);
      line(256, 168, 266, 168, paper, 2);
    }

    switch (step) {
      case 0:
        computer();
        phone();
        panel(59, 65, 116, 19, tint, radius: 8);
        line(72, 75, 114, 75, ink);
        file(63, 91);
        file(109, 91);
        file(245, 91);
        canvas.drawCircle(
          const Offset(194, 120),
          24,
          paint..color = colors.primary,
        );
        canvas.drawCircle(
          const Offset(191, 117),
          9,
          paint
            ..color = colors.onPrimary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
        paint.style = PaintingStyle.fill;
        line(198, 124, 205, 131, colors.onPrimary);
      case 1:
        panel(68, 42, 91, 38, ink);
        panel(68, 60, 208, 103, ink);
        panel(75, 69, 194, 86, paper);
        file(96, 92);
        file(155, 92);
        file(214, 92);
      case 2:
        computer();
        phone();
        for (final (x, y) in [(74.0, 69.0), (114.0, 69.0), (74.0, 105.0)]) {
          panel(x, y, 21, 21, ink, radius: 2);
          panel(x + 5, y + 5, 11, 11, paper, radius: 1);
        }
        for (var i = 0; i < 5; i++) {
          panel(111 + i * 8, 106 + (i % 2) * 9, 5, 5, ink, radius: 1);
          line(178 + i * 10, 103, 182 + i * 10, 103, ink, 2);
        }
        panel(242, 91, 38, 38, tint, radius: 5);
        line(247, 110, 275, 110, ink, 2);
      case 3:
        panel(60, 42, 224, 122, paper, radius: 14);
        for (var i = 0; i < 2; i++) {
          final y = 73.0 + i * 50;
          line(82, y, 133, y, ink);
          line(82, y + 11, 116, y + 11, ink, 2);
          panel(225, y - 8, 39, 21, i == 0 ? ink : tint);
          canvas.drawCircle(
            Offset(i == 0 ? 253 : 236, y + 2),
            7,
            paint..color = i == 0 ? colors.onPrimary : ink,
          );
        }
        canvas.drawArc(
          const Rect.fromLTWH(152, 69, 38, 46),
          3.14,
          3.14,
          false,
          paint
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5,
        );
        panel(145, 94, 52, 40, ink, radius: 8);
        canvas.drawCircle(
          const Offset(171, 112),
          4,
          paint..color = colors.onPrimary,
        );
    }
  }

  @override
  bool shouldRepaint(_Illustration oldDelegate) =>
      step != oldDelegate.step || colors != oldDelegate.colors;
}
