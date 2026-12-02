import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'context.dart';
import 'scanner.dart';

enum CleanStatus {
  /// `flutter clean` succeeded.
  cleaned,

  /// `flutter clean` failed or was unavailable; build/ and .dart_tool/ were deleted directly.
  fallback,

  failed,

  /// The run was interrupted while this project was being cleaned.
  stopped,
}

class CleanResult {
  CleanResult(this.status, [this.reason, this.output]);
  final CleanStatus status;

  /// Why `flutter clean` didn't succeed, if it didn't.
  final String? reason;

  /// Output of `flutter clean` (shown with --verbose).
  final String? output;
}

/// Common install locations searched after PATH, so the tool also works when
/// launched with a minimal PATH (launchd, cron, Task Scheduler).
List<String> extraSearchDirs(Context ctx) {
  final flutterRoot = ctx.environment['FLUTTER_ROOT'];
  return [
    if (flutterRoot != null && flutterRoot.isNotEmpty)
      p.join(flutterRoot, 'bin'),
    p.join(ctx.home, 'fvm', 'default', 'bin'),
    p.join(ctx.home, 'flutter', 'bin'),
    p.join(ctx.home, 'development', 'flutter', 'bin'),
    if (!ctx.isWindows) ...['/opt/homebrew/bin', '/usr/local/bin', '/snap/bin'],
    if (ctx.isWindows) r'C:\src\flutter\bin',
  ];
}

List<String> _flutterNames(Context ctx) =>
    ctx.isWindows ? ['flutter.bat', 'flutter.exe'] : ['flutter'];

String? _flutterIn(String binDir, Context ctx) {
  for (final name in _flutterNames(ctx)) {
    final candidate = p.join(binDir, name);
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

/// Finds the flutter executable: [configured] (a file or SDK folder) if given,
/// otherwise PATH followed by [extraSearchDirs].
String? resolveFlutter(String? configured, Context ctx) {
  if (configured != null) {
    if (File(configured).existsSync()) return configured;
    if (Directory(configured).existsSync()) {
      return _flutterIn(p.join(configured, 'bin'), ctx) ??
          _flutterIn(configured, ctx);
    }
    return null;
  }
  final pathDirs = (ctx.environment['PATH'] ?? '')
      .split(ctx.isWindows ? ';' : ':')
      .where((d) => d.isNotEmpty);
  for (final dir in [...pathDirs, ...extraSearchDirs(ctx)]) {
    final found = _flutterIn(dir, ctx);
    if (found != null) return found;
  }
  return null;
}

/// The project's pinned FVM SDK; `''` if the project uses FVM but that SDK
/// isn't installed; null if the project doesn't use FVM.
String? fvmFlutter(String project, Context ctx) {
  final usesFvm =
      File(p.join(project, '.fvmrc')).existsSync() ||
      Directory(p.join(project, '.fvm')).existsSync();
  if (!usesFvm) return null;
  return _flutterIn(p.join(project, '.fvm', 'flutter_sdk', 'bin'), ctx) ?? '';
}

/// Kills [pid] and its child processes.
Future<void> killTree(int pid, Context ctx) async {
  try {
    if (ctx.isWindows) {
      await Process.run('taskkill', ['/T', '/F', '/PID', '$pid']);
    } else {
      await Process.run('pkill', ['-TERM', '-P', '$pid']);
      Process.killPid(pid, ProcessSignal.sigterm);
    }
  } on Object {
    // Already gone.
  }
}

class Cleaner {
  Cleaner({
    required this.ctx,
    required this.globalFlutter,
    required this.timeout,
    required this.fallback,
    this.deep = false,
  });

  final Context ctx;
  final String? globalFlutter;
  final Duration timeout;
  final bool fallback;

  /// Also delete [deepFolders] after a successful clean.
  final bool deep;

  Process? _current;
  bool cancelled = false;

  /// Stops the run: kills the `flutter clean` in progress, and no fallback runs.
  Future<void> cancel() async {
    cancelled = true;
    final proc = _current;
    if (proc != null) await killTree(proc.pid, ctx);
  }

  Future<CleanResult> clean(String project) async {
    final result = await _cleanArtifacts(project);
    if (!deep ||
        result.status == CleanStatus.failed ||
        result.status == CleanStatus.stopped) {
      return result;
    }
    final extra = cleanTargets(
      project,
      deep: true,
    ).skip(artifactFolders.length);
    if (await _deleteFolders(extra)) return result;
    return CleanResult(
      CleanStatus.failed,
      'cleaned, but could not delete the --deep caches (Pods, Gradle, .cxx)',
      result.output,
    );
  }

  Future<CleanResult> _cleanArtifacts(String project) async {
    // FVM projects use their pinned SDK directly, never `fvm` itself: fvm
    // prompts to install a missing version and would hang a non-interactive run.
    final fvm = fvmFlutter(project, ctx);
    final String? exe;
    String? reason;
    if (fvm == null) {
      exe = globalFlutter;
      if (exe == null) {
        reason =
            'flutter not found (set "flutter" in the config or use --flutter)';
      }
    } else if (fvm.isEmpty) {
      exe = null;
      reason = 'pinned FVM SDK not installed (.fvm/flutter_sdk)';
    } else {
      exe = fvm;
    }

    String? output;
    if (exe != null) {
      final run = await _runFlutterClean(exe, project);
      if (cancelled) {
        return CleanResult(CleanStatus.stopped, 'interrupted', run.output);
      }
      if (run.ok) return CleanResult(CleanStatus.cleaned, null, run.output);
      reason = run.reason;
      output = run.output;
    }

    if (!fallback) return CleanResult(CleanStatus.failed, reason, output);
    return await _deleteFolders(cleanTargets(project, deep: false))
        ? CleanResult(CleanStatus.fallback, reason, output)
        : CleanResult(
            CleanStatus.failed,
            '$reason; deleting build/ and .dart_tool/ also failed',
            output,
          );
  }

  Future<({bool ok, String? reason, String output})> _runFlutterClean(
    String exe,
    String project,
  ) async {
    final env = Map<String, String>.of(ctx.environment);
    final sep = ctx.isWindows ? ';' : ':';
    env['PATH'] = [
      p.dirname(exe),
      ...extraSearchDirs(ctx),
      env['PATH'] ?? '',
    ].join(sep);

    final Process proc;
    try {
      proc = await Process.start(
        exe,
        ['clean'],
        workingDirectory: project,
        environment: env,
        runInShell: ctx.isWindows,
      );
    } on ProcessException catch (e) {
      return (
        ok: false,
        reason: 'could not start flutter: ${e.message}',
        output: '',
      );
    }
    _current = proc;
    final buffer = StringBuffer();
    const decoder = Utf8Decoder(allowMalformed: true);
    final subs = [
      proc.stdout.transform(decoder).listen(buffer.write),
      proc.stderr.transform(decoder).listen(buffer.write),
    ];
    // Non-interactive: anything that asks a question gets end-of-input.
    unawaited(proc.stdin.close().catchError((Object _) {}));

    var timedOut = false;
    final code = await proc.exitCode.timeout(
      timeout,
      onTimeout: () async {
        timedOut = true;
        await killTree(proc.pid, ctx);
        proc.kill(ProcessSignal.sigkill);
        return proc.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -1,
        );
      },
    );
    _current = null;
    // Don't wait for the pipes: an orphaned child could keep them open.
    for (final s in subs) {
      unawaited(s.cancel());
    }
    final output = buffer.toString().trim();
    if (timedOut) {
      return (
        ok: false,
        reason: 'timed out after ${timeout.inSeconds}s',
        output: output,
      );
    }
    if (code != 0) {
      return (
        ok: false,
        reason: 'flutter clean exited with code $code',
        output: output,
      );
    }
    return (ok: true, reason: null, output: output);
  }

  Future<bool> _deleteFolders(Iterable<String> folders) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        for (final path in folders) {
          final dir = Directory(path);
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        }
        return true;
      } on FileSystemException {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    }
    return false;
  }
}
