import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'theme.dart';

String fileSize(int total, [int? received]) {
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB'];
  var unit = 0, divisor = 1;
  while (unit < units.length - 1 && total ~/ divisor >= 1024) {
    unit++;
    divisor *= 1024;
  }
  String number(int value) =>
      (value / divisor).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  final prefix = received == null ? '' : '${number(received)} / ';
  return '$prefix${number(total)} ${units[unit]}';
}

const fileIcon = Icon(
  Icons.insert_drive_file_outlined,
  size: 21,
  color: secondary,
);

class FileName extends StatelessWidget {
  const FileName(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      );
      bool fits(String value) {
        painter.text = TextSpan(
          text: value,
          style: DefaultTextStyle.of(context).style,
        );
        painter.layout(maxWidth: constraints.maxWidth);
        return !painter.didExceedMaxLines &&
            painter.width <= constraints.maxWidth;
      }

      try {
        if (fits(name)) return Text(name);
        final chars = name.characters;
        final extension = p.extension(name).characters.length;
        var low = extension, high = chars.length - 1;
        String shortened(int count) {
          final tail = extension + ((count - extension) ~/ 4);
          return '${chars.take(count - tail)}…${chars.takeLast(tail)}';
        }

        while (low < high) {
          final mid = (low + high + 1) ~/ 2;
          if (fits(shortened(mid))) {
            low = mid;
          } else {
            high = mid - 1;
          }
        }
        return Tooltip(
          message: name,
          excludeFromSemantics: true,
          child: Text(shortened(low), semanticsLabel: name),
        );
      } finally {
        painter.dispose();
      }
    },
  );
}
