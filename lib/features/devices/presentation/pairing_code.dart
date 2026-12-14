import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../../core/networking/protocol/qr_invitation.dart';

/// No text representation in semantics, tooltips, clipboard or widget keys.
class PairingCode extends StatefulWidget {
  const PairingCode(this.invitation, {super.key});
  final QrInvitation invitation;
  @override
  State<PairingCode> createState() => _PairingCodeState();
}

class _PairingCodeState extends State<PairingCode> {
  late QrImage image = _encode();
  QrImage _encode() => QrImage(
    QrCode(payload: QrPayload.fromString(widget.invitation.encode())),
  );
  @override
  void didUpdateWidget(PairingCode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.invitation != widget.invitation) image = _encode();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final modules = image.moduleCount + 8;
      final available = min(
        box.maxWidth,
        min(480.0, max(256.0, MediaQuery.sizeOf(context).height * .55)),
      );
      final step = (available * dpr / modules).floor() / dpr;
      if (step * dpr < 2) {
        return const Text('Widen this window to display the code.');
      }
      return Center(
        child: Semantics(
          image: true,
          label: 'Temporary Seekspan pairing QR code',
          child: CustomPaint(
            size: Size.square(step * modules),
            painter: _Matrix(image, step),
          ),
        ),
      );
    },
  );
}

class _Matrix extends CustomPainter {
  const _Matrix(this.image, this.step);
  final QrImage image;
  final double step;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..isAntiAlias = false
      ..color = Colors.white;
    canvas.drawRect(Offset.zero & size, ink);
    ink.color = Colors.black;
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * step, (y + 4) * step, step, step),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Matrix oldDelegate) =>
      oldDelegate.image != image || oldDelegate.step != step;
}
