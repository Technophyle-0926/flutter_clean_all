import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'app_paths.dart';
import 'cleaner.dart';
import 'cli.dart';
import 'commands.dart';
import 'context.dart';
import 'exclude.dart';
import 'scanner.dart';
import 'settings.dart';
import 'size.dart';
import 'version.dart';

/// Exit codes (also documented in --help).
abstract final class ExitCode {
  static const ok = 0;
  static const failed = 1;
  static const usage = 2;
  static const locked = 3;
  static const interrupted = 130;
}

enum _Mode { clean, dryRun, list }

enum _State { pending, excluded, recent, clean, small }

class _Entry {
  _Entry(this.path, this.state, this.bytes);
  final String path;
  final _State state;
  final int bytes;

  /// Set once a clean was attempted.
  CleanResult? result;
}

class _Ui {
  _Ui(
    this.ctx, {
    required this.color,
    required this.quiet,
    required this.verbose,
    required this.json,
  });
  final Context ctx;
  final bool color, quiet, verbose, json;

  static const green = '32', yellow = '33', red = '31', dim = '2', bold = '1';

  bool get _live => color && ctx.stdoutIsTerminal && !quiet && !json;

  String paint(String s, String code) => color ? '\x1B[${code}m$s\x1B[0m' : s;

  void line(String s) {
    if (!quiet && !json) ctx.out.writeln(s);
  }

  void detail(String s) {
    if (verbose && !json) ctx.out.writeln(s);
  }

  void summary(String s) {
    if (!json) ctx.out.writeln(s);
  }

  void warn(String s) => ctx.err.writeln(paint('! $s', yellow));

  /// Transient "cleaning..." line, only on an ANSI terminal.
  void progress(String s) {
    if (_live) ctx.out.write('\r\x1B[K${paint(s, dim)}');
  }

  void clearProgress() {
    if (_live) ctx.out.write('\r\x1B[K');
  }

  String row(String status, String size, String path, [String? code]) {
    final padded = status.padRight(11);
    return '  ${code == null ? padded : paint(padded, code)} '
        '${size.padRight(10)} $path';
  }
}

class _Log {
  _Log(this.path, this.ui);
  final String? path;
  final _Ui ui;
  bool _broken = false;

  void write(String s) {
    final file = path;
    if (file == null || _broken) return;
    try {
      File(file).parent.createSync(recursive: true);
      File(file).writeAsStringSync('$s\n', mode: FileMode.append);
    } on FileSystemException catch (e) {
      _broken = true;
      ui.warn('cannot write the log file $file: ${e.message}');
    }
  }
}

String _timestamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

/// Runs the CLI and returns the exit code.
Future<int> run(List<String> arguments, Context ctx) async {
  if (arguments.isNotEmpty && subcommands.contains(arguments.first)) {
    return runSubcommand(arguments.first, arguments.sublist(1), ctx);
  }

  final parser = buildParser();
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on ArgParserException catch (e) {
    return _usageError(ctx, e.message, suggestOption(e.message, parser));
  }

  if (args.flag('help')) {
    ctx.out.writeln(helpText(parser, ctx));
    return ExitCode.ok;
  }
  if (args.flag('version')) {
    ctx.out.writeln('$executableName $packageVersion');
    return ExitCode.ok;
  }
  if (args.flag('quiet') && args.flag('verbose')) {
    return _usageError(ctx, '--quiet and --verbose cannot be used together');
  }
  if (args.flag('list') && args.flag('dry-run')) {
    return _usageError(ctx, '--list and --dry-run cannot be used together');
  }

  final Settings settings;
  try {
    settings = loadSettings(ctx, args);
  } on ConfigException catch (e) {
    ctx.err.writeln('$executableName: $e');
    return ExitCode.usage;
  }

  final json = args.flag('json');
  final color = json
      ? false
      : args.wasParsed('color')
      ? args.flag('color')
      : (ctx.environment['NO_COLOR'] ?? '').isEmpty &&
            ctx.stdoutIsTerminal &&
            ctx.ansiSupported;
  final ui = _Ui(
    ctx,
    color: color,
    quiet: args.flag('quiet'),
    verbose: args.flag('verbose'),
    json: json,
  );
  final mode = args.flag('list')
      ? _Mode.list
      : args.flag('dry-run')
      ? _Mode.dryRun
      : _Mode.clean;

  // --- Roots ---------------------------------------------------------------
  final roots = settings.roots.isEmpty
      ? [p.normalize(ctx.cwd)]
      : settings.roots;
  final existingRoots = <String>[];
  for (final root in roots) {
    if (Directory(root).existsSync()) {
      existingRoots.add(root);
    } else {
      ui.warn('root not found: ${displayPath(root, ctx)}');
    }
  }
  if (existingRoots.isEmpty) {
    ctx.err.writeln('$executableName: none of the root folders exist');
    return ExitCode.usage;
  }

  final labels = [
    if (mode == _Mode.dryRun) 'dry run',
    if (mode == _Mode.list) 'list',
    if (settings.deep) 'deep',
    if (settings.olderThan != null)
      'unused for ${formatAge(settings.olderThan!)}+',
  ];
  final modeLabel = labels.isEmpty ? '' : ' (${labels.join(', ')})';
  final header =
      '=== $executableName$modeLabel — ${_timestamp(DateTime.now())} ===';
  ui.line(ui.paint(header, _Ui.bold));

  // --- Scan ----------------------------------------------------------------
  final rules = settings.excludes
      .map((x) => ExcludeRule.parse(x, ctx))
      .toList();
  final hits = {for (final r in rules) r: 0};
  final projects = {
    for (final root in existingRoots) ...findFlutterProjects(root),
  }.toList()..sort();

  final now = DateTime.now();
  final entries = <_Entry>[];
  for (final project in projects) {
    final matching = rules.where((r) => r.matches(project, ctx)).toList();
    for (final r in matching) {
      hits[r] = hits[r]! + 1;
    }
    final artifacts = cleanTargets(project, deep: settings.deep);
    if (matching.isNotEmpty) {
      final bytes = mode == _Mode.list ? measure(artifacts) : 0;
      entries.add(_Entry(project, _State.excluded, bytes));
      continue;
    }
    final olderThan = settings.olderThan;
    if (olderThan != null &&
        now.difference(lastActivity(project)) < olderThan) {
      final bytes = mode == _Mode.list ? measure(artifacts) : 0;
      entries.add(_Entry(project, _State.recent, bytes));
      continue;
    }
    if (!artifacts.any((a) => Directory(a).existsSync())) {
      entries.add(_Entry(project, _State.clean, 0));
      continue;
    }
    final bytes = measure(artifacts);
    entries.add(
      _Entry(
        project,
        bytes < settings.minSizeBytes ? _State.small : _State.pending,
        bytes,
      ),
    );
  }

  for (final rule in rules) {
    final n = hits[rule]!;
    if (n == 0) {
      ui.warn('exclude "${rule.raw}" did not match any project');
    } else if (rule is NameRule && n == projects.length && n > 1) {
      ui.warn(
        'exclude "${rule.raw}" matches every project ($n), so nothing '
        'will be cleaned; use a more specific name or a folder path',
      );
    }
  }

  final pending = entries.where((e) => e.state == _State.pending).toList();
  final excludedCount = entries.where((e) => e.state == _State.excluded).length;
  final recentCount = entries.where((e) => e.state == _State.recent).length;
  // Only mentioned when --older-than is in use.
  final recentPart = settings.olderThan == null
      ? ''
      : ', $recentCount recently used';
  final alreadyClean = entries
      .where((e) => e.state == _State.clean || e.state == _State.small)
      .length;
  final pendingBytes = pending.fold<int>(0, (sum, e) => sum + e.bytes);
  String show(_Entry e) => displayPath(e.path, ctx);
  String sizeOf(_Entry e) => e.bytes == 0 ? '-' : formatBytes(e.bytes);

  /// Prints excluded rows, and clean/small rows (in verbose only, unless --list).
  void printNonPending({required bool cleanRowsAlways}) {
    for (final e in entries) {
      final String row;
      switch (e.state) {
        case _State.excluded:
          ui.line(ui.row('excluded', sizeOf(e), show(e), _Ui.dim));
          continue;
        case _State.recent:
          row = ui.row('recent', sizeOf(e), show(e), _Ui.dim);
        case _State.clean:
          row = ui.row('clean', '-', show(e), _Ui.dim);
        case _State.small:
          row = ui.row('small', sizeOf(e), show(e), _Ui.dim);
        case _State.pending:
          continue;
      }
      cleanRowsAlways ? ui.line(row) : ui.detail(row);
    }
  }

  Map<String, Object?> jsonReport(
    String modeName,
    Map<String, Object?> summary, {
    bool? interrupted,
  }) => {
    'version': packageVersion,
    'mode': modeName,
    'roots': existingRoots,
    'projects': [
      for (final e in entries)
        {
          'path': e.path,
          'status': switch (e.state) {
            _State.excluded => 'excluded',
            _State.recent => 'recently-used',
            _State.clean => 'clean',
            _State.small => 'below-min-size',
            _State.pending => switch (e.result?.status) {
              null => mode == _Mode.clean ? 'not-reached' : 'to-clean',
              CleanStatus.cleaned => 'cleaned',
              CleanStatus.fallback => 'cleaned-by-deleting',
              CleanStatus.failed => 'failed',
              CleanStatus.stopped => 'stopped',
            },
          },
          'bytes': e.bytes,
          if (e.result?.reason != null) 'reason': e.result!.reason,
        },
    ],
    'summary': summary,
    'interrupted': ?interrupted,
  };

  void printJson(Map<String, Object?> report) =>
      ctx.out.writeln(const JsonEncoder.withIndent('  ').convert(report));

  // --- List / dry run ------------------------------------------------------
  if (mode == _Mode.list || mode == _Mode.dryRun) {
    final label = mode == _Mode.list ? 'to clean' : 'would clean';
    for (final e in pending) {
      ui.line(ui.row(label, sizeOf(e), show(e)));
    }
    printNonPending(cleanRowsAlways: mode == _Mode.list);
    ui.summary(
      '--- ${_plural(projects.length, 'Flutter project')}: '
      '${pending.length} to clean, $alreadyClean already clean, '
      '$excludedCount excluded$recentPart — '
      'would free ~${formatBytes(pendingBytes)}',
    );
    if (json) {
      printJson(
        jsonReport(mode == _Mode.list ? 'list' : 'dry-run', {
          'found': projects.length,
          'toClean': pending.length,
          'alreadyClean': alreadyClean,
          'excluded': excludedCount,
          'recentlyUsed': recentCount,
          'bytesToFree': pendingBytes,
        }),
      );
    }
    return ExitCode.ok;
  }

  // --- Clean ---------------------------------------------------------------
  printNonPending(cleanRowsAlways: false);
  if (pending.isEmpty) {
    ui.summary(
      '--- ${_plural(projects.length, 'Flutter project')}: nothing '
      'to clean, $alreadyClean already clean, $excludedCount excluded'
      '$recentPart',
    );
    if (json) {
      printJson(
        jsonReport('clean', {
          'found': projects.length,
          'cleaned': 0,
          'alreadyClean': alreadyClean,
          'excluded': excludedCount,
          'recentlyUsed': recentCount,
          'failed': 0,
          'bytesFreed': 0,
        }, interrupted: false),
      );
    }
    return ExitCode.ok;
  }

  // Ask first when a person is at the keyboard. Scheduled runs (no terminal)
  // proceed, as do runs with --yes.
  if (!args.flag('yes') && ctx.stdinIsTerminal) {
    final sink = json ? ctx.err : ctx.out;
    for (final e in pending) {
      sink.writeln(ui.row('to clean', sizeOf(e), show(e)));
    }
    sink.write(
      'Clean ${_plural(pending.length, 'project')} and free '
      '~${formatBytes(pendingBytes)}? [y/N] ',
    );
    final answer = (ctx.readLine() ?? '').trim().toLowerCase();
    if (answer != 'y' && answer != 'yes') {
      sink.writeln('Aborted — nothing was cleaned.');
      return ExitCode.ok;
    }
  }

  final lock = _acquireLock(lockFilePath(ctx), ui);
  if (lock == null) {
    ctx.err.writeln('$executableName: another run is already in progress');
    return ExitCode.locked;
  }

  final log = _Log(settings.logFile, ui)
    ..write('')
    ..write(header);
  for (final e in entries.where((e) => e.state == _State.excluded)) {
    log.write(ui.row('excluded', '-', show(e)));
  }

  final globalFlutter = resolveFlutter(settings.flutter, ctx);
  if (settings.flutter != null && globalFlutter == null) {
    ui.warn('flutter not found at ${displayPath(settings.flutter!, ctx)}');
  }
  final cleaner = Cleaner(
    ctx: ctx,
    globalFlutter: globalFlutter,
    timeout: Duration(seconds: settings.timeoutSeconds),
    fallback: settings.fallback,
    deep: settings.deep,
  );

  StreamSubscription<ProcessSignal>? sigint;
  if (ctx.handleSignals) {
    sigint = ProcessSignal.sigint.watch().listen((_) {
      if (cleaner.cancelled) exit(ExitCode.interrupted); // second Ctrl-C
      ui.clearProgress();
      ui.warn('interrupted — stopping (press Ctrl-C again to quit now)');
      unawaited(cleaner.cancel());
    });
  }

  var cleaned = 0, failed = 0, fellBack = 0, freed = 0;
  try {
    for (final e in pending) {
      if (cleaner.cancelled) break;
      ui.progress('  cleaning    ${sizeOf(e).padRight(10)} ${show(e)} ...');
      final result = await cleaner.clean(e.path);
      ui.clearProgress();
      e.result = result;
      final (label, code) = switch (result.status) {
        CleanStatus.cleaned => ('cleaned', _Ui.green),
        CleanStatus.fallback => ('cleaned*', _Ui.yellow),
        CleanStatus.failed => ('FAILED', _Ui.red),
        CleanStatus.stopped => ('stopped', _Ui.yellow),
      };
      switch (result.status) {
        case CleanStatus.cleaned:
          cleaned++;
          freed += e.bytes;
        case CleanStatus.fallback:
          cleaned++;
          fellBack++;
          freed += e.bytes;
        case CleanStatus.failed:
          failed++;
        case CleanStatus.stopped:
          break;
      }
      final plain = ui.row(label, sizeOf(e), show(e));
      log.write(result.reason == null ? plain : '$plain  (${result.reason})');

      final colored = ui.row(label, sizeOf(e), show(e), code);
      final reason = ui.paint('      ${result.reason}', _Ui.dim);
      if (result.status == CleanStatus.failed) {
        // Failures always show, even with --quiet.
        if (!json) ctx.out.writeln('$colored\n$reason');
      } else {
        ui.line(colored);
        if (result.reason != null) ui.detail(reason);
      }
      final output = result.output ?? '';
      if (result.status != CleanStatus.cleaned && output.isNotEmpty) {
        final lines = output.split('\n');
        for (final l in lines.skip(lines.length > 10 ? lines.length - 10 : 0)) {
          ui.detail(ui.paint('      | $l', _Ui.dim));
        }
      }
    }
  } finally {
    await sigint?.cancel();
    lock.closeSync();
  }

  final interrupted = cleaner.cancelled;
  final summary =
      '--- ${_plural(projects.length, 'Flutter project')}: '
      '$cleaned cleaned, $alreadyClean already clean, $excludedCount excluded'
      '$recentPart, $failed failed${interrupted ? ', stopped early' : ''} — '
      'freed ~${formatBytes(freed)}';
  ui.summary(summary);
  log.write(summary);
  if (fellBack > 0) {
    ui.line(
      ui.paint(
        '(* = flutter clean failed, so build/ and .dart_tool/ were deleted '
        'directly; -v shows why)',
        _Ui.dim,
      ),
    );
  }
  if (json) {
    printJson(
      jsonReport('clean', {
        'found': projects.length,
        'cleaned': cleaned,
        'alreadyClean': alreadyClean,
        'excluded': excludedCount,
        'recentlyUsed': recentCount,
        'failed': failed,
        'bytesFreed': freed,
      }, interrupted: interrupted),
    );
  }

  if (interrupted) return ExitCode.interrupted;
  return failed > 0 ? ExitCode.failed : ExitCode.ok;
}

int _usageError(Context ctx, String message, [String? suggestion]) {
  ctx.err.writeln('$executableName: $message');
  if (suggestion != null) ctx.err.writeln('Did you mean $suggestion?');
  ctx.err.writeln('Run "$executableName --help" for usage.');
  return ExitCode.usage;
}

/// Takes an exclusive, non-blocking lock. Returns null if another run holds it.
RandomAccessFile? _acquireLock(String path, _Ui ui) {
  final RandomAccessFile file;
  try {
    file = File(path).openSync(mode: FileMode.write);
  } on FileSystemException catch (e) {
    ui.warn(
      'cannot create the lock file $path (${e.message}); '
      'continuing without it',
    );
    return File(Platform.isWindows ? 'NUL' : '/dev/null')
        .openSync(mode: FileMode.append);
  }
  try {
    file.lockSync(FileLock.exclusive);
    return file;
  } on FileSystemException {
    file.closeSync();
    return null;
  }
}
