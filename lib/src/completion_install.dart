import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_paths.dart';
import 'cli.dart';
import 'completion.dart';
import 'context.dart';
import 'version.dart';

/// Markers around the block added to a shell startup file. The same comment
/// syntax works in zsh, bash and PowerShell.
const beginMarker = '# >>> $executableName completion >>>';
const endMarker = '# <<< $executableName completion <<<';

class InstallException implements Exception {
  InstallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Where a shell's completion lives: the script, and the startup file that
/// loads it (null for fish, which loads completions from its own folder).
class CompletionTarget {
  CompletionTarget(this.shell, this.scriptPath, this.rcPath, this.blockLines);
  final String shell;
  final String scriptPath;
  final String? rcPath;
  final List<String> blockLines;
}

/// The user's shell: PowerShell on Windows, otherwise from `$SHELL`.
String? detectShell(Context ctx) {
  if (ctx.isWindows) return 'powershell';
  final name = p.basename(ctx.environment['SHELL'] ?? '');
  if (name == 'pwsh') return 'powershell';
  return supportedShells.contains(name) ? name : null;
}

String _dataDir(Context ctx) {
  if (ctx.isWindows) {
    final local =
        ctx.environment['LOCALAPPDATA'] ?? p.join(ctx.home, 'AppData', 'Local');
    return p.join(local, executableName);
  }
  final xdg = ctx.environment['XDG_DATA_HOME'];
  final base = (xdg != null && xdg.isNotEmpty)
      ? xdg
      : p.join(ctx.home, '.local', 'share');
  return p.join(base, executableName);
}

String _shQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";
String _psQuote(String s) => "'${s.replaceAll("'", "''")}'";

/// PowerShell's profile path for the current user. Asks PowerShell itself,
/// because Documents may be redirected (e.g. to OneDrive).
String _powershellProfile(Context ctx) {
  final override = ctx.environment['FLUTTER_CLEAN_ALL_POWERSHELL_PROFILE'];
  if (override != null && override.isNotEmpty) return expandHome(override, ctx);
  for (final exe in ['pwsh', 'powershell']) {
    try {
      final r = Process.runSync(exe, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'$PROFILE.CurrentUserCurrentHost',
      ]);
      final path = '${r.stdout}'.trim();
      if (r.exitCode == 0 && path.isNotEmpty) return path;
    } on ProcessException {
      // Not installed; try the next one.
    }
  }
  throw InstallException(
    'PowerShell was not found. Set FLUTTER_CLEAN_ALL_POWERSHELL_PROFILE to '
    'your profile path (the value of \$PROFILE in PowerShell).',
  );
}

CompletionTarget completionTarget(String shell, Context ctx) {
  final dir = p.join(_dataDir(ctx), 'completion');
  const added =
      '# Added by "$executableName completion install"; '
      'remove with "$executableName completion uninstall".';
  switch (shell) {
    case 'zsh':
      final script = p.join(dir, '$executableName.zsh');
      final zdot = ctx.environment['ZDOTDIR'];
      final rc = p.join(
        (zdot != null && zdot.isNotEmpty) ? zdot : ctx.home,
        '.zshrc',
      );
      return CompletionTarget(shell, script, rc, [
        added,
        r'(( $+functions[compdef] )) || { autoload -Uz compinit && compinit -i; }',
        '[[ -f ${_shQuote(script)} ]] && source ${_shQuote(script)}',
      ]);
    case 'bash':
      final script = p.join(dir, '$executableName.bash');
      return CompletionTarget(shell, script, p.join(ctx.home, '.bashrc'), [
        added,
        '[[ -f ${_shQuote(script)} ]] && source ${_shQuote(script)}',
      ]);
    case 'fish':
      final xdg = ctx.environment['XDG_CONFIG_HOME'];
      final config = (xdg != null && xdg.isNotEmpty)
          ? xdg
          : p.join(ctx.home, '.config');
      return CompletionTarget(
        shell,
        p.join(config, 'fish', 'completions', '$executableName.fish'),
        null,
        const [],
      );
    case 'powershell':
      final script = p.join(dir, '$executableName.ps1');
      return CompletionTarget(shell, script, _powershellProfile(ctx), [
        added,
        'if (Test-Path ${_psQuote(script)}) { . ${_psQuote(script)} }',
      ]);
  }
  throw InstallException(
    'unsupported shell "$shell" (supported: ${supportedShells.join(', ')})',
  );
}

/// [content] with a marked block added or replaced. Keeps the file's line
/// endings. The markers default to the completion block's.
String withBlock(
  String content,
  List<String> lines, {
  String begin = beginMarker,
  String end = endMarker,
}) {
  final nl = content.contains('\r\n') ? '\r\n' : '\n';
  final block = [begin, ...lines, end].join(nl);
  final from = content.indexOf(begin);
  final to = content.indexOf(end);
  if (from != -1 && to > from) {
    return content.replaceRange(from, to + end.length, block);
  }
  if (content.isEmpty) return '$block$nl';
  final sep = content.endsWith(nl) ? nl : '$nl$nl';
  return '$content$sep$block$nl';
}

/// [content] with a marked block (and the blank line before it) removed.
String withoutBlock(
  String content, {
  String begin = beginMarker,
  String end = endMarker,
}) {
  final start = content.indexOf(begin);
  final stop = content.indexOf(end);
  if (start == -1 || stop < start) return content;
  var from = start;
  var to = stop + end.length;
  // Take the line break after the block, and one blank line before it.
  if (content.startsWith('\r\n', to)) {
    to += 2;
  } else if (content.startsWith('\n', to)) {
    to += 1;
  }
  final before = content.substring(0, from);
  if (before.endsWith('\n\n')) {
    from -= 1;
  } else if (before.endsWith('\r\n\r\n')) {
    from -= 2;
  }
  return content.replaceRange(from, to, '');
}

/// Writes the completion script and the startup-file block. Returns the exit code.
int installCompletion(String shell, Context ctx, {required bool dryRun}) {
  final target = completionTarget(shell, ctx);
  final script = completionScript(shell, buildParser());
  final out = ctx.out;
  final verb = dryRun ? 'Would write' : 'Wrote';

  if (!dryRun) {
    File(target.scriptPath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(script);
  }
  out.writeln('$verb ${displayPath(target.scriptPath, ctx)}');

  final rc = target.rcPath;
  if (rc != null) {
    final file = File(rc);
    final before = file.existsSync() ? file.readAsStringSync() : '';
    final after = withBlock(before, target.blockLines);
    if (after == before) {
      out.writeln('${displayPath(rc, ctx)} already loads it');
    } else {
      if (!dryRun) {
        if (before.isNotEmpty) {
          file.copySync('$rc.$executableName.bak');
        }
        file
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(after);
      }
      final what = before.contains(beginMarker) ? 'Updated' : 'Added';
      out.writeln(
        '${dryRun ? 'Would update' : what} the $executableName block in '
        '${displayPath(rc, ctx)}'
        '${!dryRun && before.isNotEmpty ? ' (backup: ${displayPath('$rc.$executableName.bak', ctx)})' : ''}',
      );
    }
  }
  if (!dryRun) {
    final reload = switch (shell) {
      'powershell' => r'. $PROFILE',
      'fish' => 'a new fish shell',
      _ => 'source ${displayPath(rc!, ctx)}',
    };
    out.writeln(
      'Done. Open a new terminal (or run: $reload) to use Tab completion.',
    );
  }
  return 0;
}

/// Removes the script and the startup-file block. Returns the exit code.
int uninstallCompletion(String shell, Context ctx, {required bool dryRun}) {
  final target = completionTarget(shell, ctx);
  final out = ctx.out;
  var changed = false;

  final rc = target.rcPath;
  if (rc != null && File(rc).existsSync()) {
    final file = File(rc);
    final before = file.readAsStringSync();
    final after = withoutBlock(before);
    if (after != before) {
      if (!dryRun) {
        file.copySync('$rc.$executableName.bak');
        file.writeAsStringSync(after);
      }
      out.writeln(
        '${dryRun ? 'Would remove' : 'Removed'} the $executableName block '
        'from ${displayPath(rc, ctx)}',
      );
      changed = true;
    }
  }
  final script = File(target.scriptPath);
  if (script.existsSync()) {
    if (!dryRun) script.deleteSync();
    out.writeln(
      '${dryRun ? 'Would delete' : 'Deleted'} '
      '${displayPath(target.scriptPath, ctx)}',
    );
    changed = true;
  }
  if (!changed) {
    out.writeln('$shell completion is not installed; nothing to do');
  }
  return 0;
}
