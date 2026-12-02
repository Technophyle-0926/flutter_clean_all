import 'package:path/path.dart' as p;

import 'context.dart';

const _appDir = 'flutter-clean-all';

/// Where the config file lives. `FLUTTER_CLEAN_ALL_CONFIG` overrides it.
String configFilePath(Context ctx) {
  final override = ctx.environment['FLUTTER_CLEAN_ALL_CONFIG'];
  if (override != null && override.isNotEmpty) return expandHome(override, ctx);
  if (ctx.isWindows) {
    final appData =
        ctx.environment['APPDATA'] ?? p.join(ctx.home, 'AppData', 'Roaming');
    return p.join(appData, _appDir, 'config.yaml');
  }
  final xdg = ctx.environment['XDG_CONFIG_HOME'];
  final base = (xdg != null && xdg.isNotEmpty)
      ? xdg
      : p.join(ctx.home, '.config');
  return p.join(base, _appDir, 'config.yaml');
}

/// Default log file for real (non dry) runs, in each OS's usual log location.
String defaultLogFilePath(Context ctx) {
  switch (ctx.os) {
    case HostOs.macos:
      return p.join(ctx.home, 'Library', 'Logs', 'flutter-clean-all.log');
    case HostOs.windows:
      final local =
          ctx.environment['LOCALAPPDATA'] ??
          p.join(ctx.home, 'AppData', 'Local');
      return p.join(local, _appDir, 'flutter-clean-all.log');
    case HostOs.linux:
      final xdg = ctx.environment['XDG_STATE_HOME'];
      final base = (xdg != null && xdg.isNotEmpty)
          ? xdg
          : p.join(ctx.home, '.local', 'state');
      return p.join(base, _appDir, 'flutter-clean-all.log');
  }
}

/// Lock file that stops two cleaning runs from overlapping.
String lockFilePath(Context ctx) {
  final user = ctx.environment['USER'] ?? ctx.environment['USERNAME'] ?? 'user';
  return p.join(ctx.tempDir, 'flutter-clean-all-$user.lock');
}

/// Expands a leading `~` and makes the path absolute (relative to the cwd).
String expandHome(String path, Context ctx) {
  var result = path;
  if (result == '~') {
    result = ctx.home;
  } else if (result.startsWith('~/') || result.startsWith(r'~\')) {
    result = p.join(ctx.home, result.substring(2));
  }
  return p.normalize(p.isAbsolute(result) ? result : p.join(ctx.cwd, result));
}

/// Shows a path as `~/...` when it is inside the home folder.
String displayPath(String path, Context ctx) {
  if (p.equals(path, ctx.home)) return '~';
  if (p.isWithin(ctx.home, path)) {
    return '~${p.separator}${p.relative(path, from: ctx.home)}';
  }
  return path;
}
