import 'dart:io';

const _units = ['B', 'KB', 'MB', 'GB', 'TB'];

const _multipliers = {
  '': 1,
  'K': 1024,
  'M': 1024 * 1024,
  'G': 1024 * 1024 * 1024,
  'T': 1024 * 1024 * 1024 * 1024,
};

/// 1536 -> "1.5 KB". Uses 1024-based units, like `du -h`.
String formatBytes(int bytes) {
  var value = bytes.toDouble();
  var i = 0;
  while (value >= 1024 && i < _units.length - 1) {
    value /= 1024;
    i++;
  }
  return i == 0 ? '$bytes B' : '${value.toStringAsFixed(1)} ${_units[i]}';
}

final _sizePattern = RegExp(
  r'^\s*(\d+(?:\.\d+)?)\s*([kmgt]?b?)\s*$',
  caseSensitive: false,
);

/// Parses "500KB", "1MB", "1.5 GB", "2g", "0" into bytes.
int parseSize(String input) {
  final m = _sizePattern.firstMatch(input);
  if (m == null) {
    throw FormatException(
      'invalid size "$input" (use a number with a unit, e.g. 500KB, 1MB, 2GB)',
    );
  }
  final number = double.parse(m[1]!);
  final rawUnit = m[2]!.toUpperCase();
  if (rawUnit.isEmpty && number != 0) {
    throw FormatException(
      'size "$input" needs a unit (B, KB, MB, GB), e.g. ${input.trim()}MB',
    );
  }
  final unit = rawUnit.replaceAll('B', '');
  return (number * _multipliers[unit]!).round();
}

/// Total size in bytes of the files under [paths]. Missing paths count as 0.
int measure(Iterable<String> paths) {
  var total = 0;
  for (final path in paths) {
    final dir = Directory(path);
    if (!dir.existsSync()) continue;
    try {
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += entity.lengthSync();
          } on FileSystemException {
            // Unreadable file: ignore.
          }
        }
      }
    } on FileSystemException {
      // Unreadable folder: count what we could.
    }
  }
  return total;
}

final _agePattern = RegExp(r'^\s*(\d+)\s*([hdw])\s*$', caseSensitive: false);

/// Parses "12h", "30d", "2w" into a [Duration].
Duration parseAge(String input) {
  final m = _agePattern.firstMatch(input);
  if (m == null) {
    throw FormatException(
      'invalid age "$input" (use a whole number with h, d or w, e.g. 12h, 30d, 2w)',
    );
  }
  final n = int.parse(m[1]!);
  return switch (m[2]!.toLowerCase()) {
    'h' => Duration(hours: n),
    'd' => Duration(days: n),
    _ => Duration(days: n * 7),
  };
}

/// 30 days -> "30d", 36 hours -> "36h".
String formatAge(Duration d) =>
    d.inHours % 24 == 0 ? '${d.inDays}d' : '${d.inHours}h';
