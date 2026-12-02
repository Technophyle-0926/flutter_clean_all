import 'dart:io';

import 'package:args/args.dart';

import 'app_paths.dart';
import 'cli.dart';
import 'completion.dart';
import 'completion_install.dart';
import 'schedule.dart';
import 'context.dart';
import 'settings.dart';
import 'size.dart';
import 'version.dart';

const subcommands = {'config', 'completion', 'schedule'};

Future<int> runSubcommand(String name, List<String> args, Context ctx) async {
  switch (name) {
    case 'config':
      return _config(args, ctx);
    case 'completion':
      return _completion(args, ctx);
    case 'schedule':
      return _schedule(args, ctx);
  }
  throw ArgumentError.value(name, 'name', 'unknown subcommand');
}

int _usageError(Context ctx, String message, String usage) {
  ctx.err
    ..writeln('$executableName: $message')
    ..writeln(usage);
  return 2;
}

// --- config ----------------------------------------------------------------

const _configUsage =
    '''
Usage:
  $executableName config init [--force] [folder ...]   Create a starter config (folders become its roots)
  $executableName config show                          Show the settings in effect and where each comes from
  $executableName config path                          Print the config file path''';

int _config(List<String> args, Context ctx) {
  final parser = ArgParser()
    ..addFlag('force', negatable: false)
    ..addFlag('help', abbr: 'h', negatable: false);
  final ArgResults r;
  try {
    r = parser.parse(args);
  } on ArgParserException catch (e) {
    return _usageError(ctx, e.message, _configUsage);
  }
  if (r.flag('help')) {
    ctx.out.writeln(_configUsage);
    return 0;
  }
  if (r.rest.isEmpty) {
    return _usageError(ctx, 'config needs an action', _configUsage);
  }
  final action = r.rest.first;
  final extra = r.rest.skip(1).toList();
  final path = configFilePath(ctx);

  switch (action) {
    case 'path':
      ctx.out.writeln(path);
      return 0;

    case 'init':
      final file = File(path);
      if (file.existsSync() && !r.flag('force')) {
        ctx.err.writeln(
          '$executableName: $path already exists (use --force to overwrite)',
        );
        return 2;
      }
      final roots = extra.map((f) => expandHome(f, ctx)).toList();
      for (final root in roots) {
        if (!Directory(root).existsSync()) {
          ctx.err.writeln('! folder not found: $root (added anyway)');
        }
      }
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(starterConfig(roots, ctx));
      ctx.out.writeln('Created ${displayPath(path, ctx)}');
      return 0;

    case 'show':
      final Settings s;
      try {
        s = loadSettings(ctx);
      } on ConfigException catch (e) {
        ctx.err.writeln('$executableName: $e');
        return 2;
      }
      String src(String key) => switch (s.sources[key]!) {
        Source.defaults => 'default',
        Source.config => 'config',
        Source.env => 'environment',
        Source.flag => 'flag',
      };
      final rows = <(String, String, String)>[
        (
          'roots',
          s.roots.isEmpty
              ? '(current folder)'
              : s.roots.map((r) => displayPath(r, ctx)).join(', '),
          src('roots'),
        ),
        (
          'exclude',
          s.excludes.isEmpty ? '(none)' : s.excludes.join(', '),
          src('exclude'),
        ),
        ('min_size', formatBytes(s.minSizeBytes), src('min_size')),
        ('timeout', '${s.timeoutSeconds}s', src('timeout')),
        ('fallback', '${s.fallback}', src('fallback')),
        ('deep', '${s.deep}', src('deep')),
        (
          'older_than',
          s.olderThan == null ? '(off)' : formatAge(s.olderThan!),
          src('older_than'),
        ),
        (
          'flutter',
          s.flutter == null ? '(found on PATH)' : displayPath(s.flutter!, ctx),
          src('flutter'),
        ),
        (
          'log_file',
          s.logFile == null ? '(off)' : displayPath(s.logFile!, ctx),
          src('log_file'),
        ),
      ];
      final note = s.configExists
          ? ''
          : ' (not created yet; run "$executableName config init")';
      ctx.out.writeln('Config file: ${displayPath(path, ctx)}$note');
      for (final (key, value, source) in rows) {
        ctx.out.writeln(
          '  ${key.padRight(10)} ${value.padRight(40)} [$source]',
        );
      }
      return 0;

    default:
      return _usageError(ctx, 'unknown config action "$action"', _configUsage);
  }
}

String starterConfig(List<String> roots, Context ctx) {
  String yamlPath(String path) {
    final shown = displayPath(path, ctx).replaceAll(r'\', '/');
    return "'${shown.replaceAll("'", "''")}'";
  }

  final rootsYaml = roots.isEmpty
      ? 'roots: []'
      : 'roots:\n${roots.map((r) => '  - ${yamlPath(r)}').join('\n')}';
  final logPath = displayPath(
    defaultLogFilePath(ctx),
    ctx,
  ).replaceAll(r'\', '/');
  return '''
# $executableName configuration. See "$executableName --help".
# Command-line flags override these; -x adds to the exclude list.

# Folders to search for Flutter projects. Empty = the current folder.
$rootsYaml

# Projects to always skip: a folder path, or part of a project path (case-insensitive).
exclude: []

# Skip projects with less than this to reclaim (B, KB, MB, GB).
min_size: $defaultMinSize

# Seconds before "flutter clean" is stopped on one project.
timeout: $defaultTimeout

# If "flutter clean" fails, delete build/ and .dart_tool/ directly.
fallback: true

# Also delete ios/Pods, macos/Pods, android/.gradle and android/app/.cxx.
deep: false

# Only clean projects not used for this long (e.g. 12h, 30d, 2w), or false.
older_than: false

# Flutter executable or SDK folder. Unset = found on PATH.
# flutter: ~/flutter

# Log file for real runs, or false to turn logging off.
# log_file: $logPath
''';
}

// --- completion ------------------------------------------------------------

const _completionUsage =
    '''
Usage:
  $executableName completion install [shell] [--dry-run]    Set up Tab completion (shell: detected if omitted)
  $executableName completion uninstall [shell] [--dry-run]  Remove it again
  $executableName completion <zsh|bash|fish|powershell>      Print the completion script

install writes the script to a data folder and adds a short, marked block to your
shell's startup file (~/.zshrc, ~/.bashrc or the PowerShell profile) after backing
it up. fish needs no startup-file change. Re-run install after upgrading.''';

int _completion(List<String> args, Context ctx) {
  final parser = ArgParser()
    ..addFlag('dry-run', abbr: 'n', negatable: false)
    ..addFlag('help', abbr: 'h', negatable: false);
  final ArgResults r;
  try {
    r = parser.parse(args);
  } on ArgParserException catch (e) {
    return _usageError(ctx, e.message, _completionUsage);
  }
  if (r.flag('help')) {
    ctx.out.writeln(_completionUsage);
    return 0;
  }
  if (r.rest.isEmpty) {
    return _usageError(
      ctx,
      'completion needs a shell or an action',
      _completionUsage,
    );
  }
  final action = r.rest.first;
  if (supportedShells.contains(action)) {
    ctx.out.write(completionScript(action, buildParser()));
    return 0;
  }
  if (action != 'install' && action != 'uninstall') {
    return _usageError(
      ctx,
      'unknown completion action or shell "$action" '
      '(shells: ${supportedShells.join(', ')})',
      _completionUsage,
    );
  }
  final shell = r.rest.length > 1 ? r.rest[1] : detectShell(ctx);
  if (shell == null) {
    return _usageError(
      ctx,
      'could not detect your shell; name it, e.g. '
      '"$executableName completion $action zsh"',
      _completionUsage,
    );
  }
  try {
    return action == 'install'
        ? installCompletion(shell, ctx, dryRun: r.flag('dry-run'))
        : uninstallCompletion(shell, ctx, dryRun: r.flag('dry-run'));
  } on InstallException catch (e) {
    ctx.err.writeln('$executableName: $e');
    return 2;
  } on FileSystemException catch (e) {
    ctx.err.writeln('$executableName: ${e.message}: ${e.path}');
    return 1;
  }
}

// --- schedule --------------------------------------------------------------

const _scheduleUsage =
    '''
Usage:
  $executableName schedule install [--every weekly] [--day sun] [--at 10:00] [--dry-run] [-- run options]
  $executableName schedule status
  $executableName schedule uninstall [--dry-run]

Runs $executableName automatically using your OS's scheduler: launchd on macOS,
Task Scheduler on Windows, cron on Linux. Each run uses --yes --quiet plus the
run options after "--" (default: --older-than 30d), and writes to the
usual log file. A run missed while the computer is asleep or off happens the
next time it is awake (macOS and Windows).

Options:
  --every <daily|weekly|monthly>   How often (default: weekly)
  --day <sun..sat>                 Day for weekly runs (default: sun)
  --at <HH:MM>                     Time, 24-hour (default: 10:00)
  -n, --dry-run                    Show what would change

Examples:
  $executableName schedule install
  $executableName schedule install --every daily --at 21:00 -- --older-than 14d --deep''';

int _schedule(List<String> args, Context ctx) {
  final parser = ArgParser()
    ..addOption('every', defaultsTo: 'weekly')
    ..addOption('day', defaultsTo: 'sun')
    ..addOption('at', defaultsTo: '10:00')
    ..addFlag('dry-run', abbr: 'n', negatable: false)
    ..addFlag('help', abbr: 'h', negatable: false);
  final ArgResults r;
  try {
    r = parser.parse(args);
  } on ArgParserException catch (e) {
    return _usageError(ctx, e.message, _scheduleUsage);
  }
  if (r.flag('help')) {
    ctx.out.writeln(_scheduleUsage);
    return 0;
  }
  if (r.rest.isEmpty) {
    return _usageError(ctx, 'schedule needs an action', _scheduleUsage);
  }
  final action = r.rest.first;
  final dryRun = r.flag('dry-run');
  try {
    switch (action) {
      case 'status':
        return scheduleStatus(ctx);
      case 'uninstall':
        return uninstallSchedule(ctx, dryRun: dryRun);
      case 'install':
        final runArgs = r.rest.length > 1 ? r.rest.sublist(1) : defaultRunArgs;
        // Catch mistakes now rather than in a silent background run.
        try {
          buildParser().parse(runArgs);
        } on ArgParserException catch (e) {
          return _usageError(ctx, 'run option: ${e.message}', _scheduleUsage);
        }
        final exe = findExecutable(ctx);
        if (exe == null) {
          ctx.err.writeln(
            '$executableName: could not find the installed $executableName '
            'on PATH; install it first (see README)',
          );
          return 2;
        }
        final schedule = Schedule.parse(
          every: r.option('every')!,
          day: r.option('day')!,
          at: r.option('at')!,
          command: [exe, '--yes', '--quiet', ...runArgs],
        );
        return installSchedule(schedule, ctx, dryRun: dryRun);
    }
  } on ScheduleException catch (e) {
    ctx.err.writeln('$executableName: $e');
    return 2;
  }
  return _usageError(ctx, 'unknown schedule action "$action"', _scheduleUsage);
}
