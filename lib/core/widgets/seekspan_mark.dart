import 'package:material_ui/material_ui.dart';

const seekspanTitle = 'Find files across your devices';
const seekspanTagline = '$seekspanTitle.';

class SeekspanMark extends StatelessWidget {
  const SeekspanMark({super.key, required this.size, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Image.asset(
    'docs/brand/seekspan-mark.png',
    width: size,
    height: size,
    semanticLabel: semanticLabel,
    excludeFromSemantics: semanticLabel == null,
  );
}
