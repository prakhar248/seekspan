import 'package:material_ui/material_ui.dart';

// Match same-named registrations between Index and sharing without a locator.
String folderReference(String id) =>
    'Folder ID · ${id.length > 8 ? id.substring(0, 8) : id}';

String localTimestamp(BuildContext context, DateTime? value) {
  if (value == null) return 'Unknown';
  final local = value.toLocal();
  final formats = MaterialLocalizations.of(context);
  return '${formats.formatShortDate(local)} · ${formats.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
}

String fileSize(int? bytes) {
  if (bytes == null) return 'Unknown size';
  if (bytes < 1024) return '$bytes B';
  var count = bytes.toDouble();
  for (final unit in ['KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB']) {
    count /= 1024;
    if (count < 1024) return '${count.toStringAsFixed(1)} $unit';
  }
  return '$bytes B';
}

class LocalPage extends StatelessWidget {
  const LocalPage({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1100),
      child: LayoutBuilder(
        builder: (context, box) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal: box.maxWidth >= 640 ? 40 : 16,
          ),
          child: child,
        ),
      ),
    ),
  );
}
