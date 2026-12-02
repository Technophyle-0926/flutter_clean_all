import 'dart:io';

import 'package:args/args.dart';

import 'app_paths.dart';
import 'cli.dart';
import 'completion.dart';
import 'context.dart';
import 'settings.dart';
import 'size.dart';
import 'version.dart';

const subcommands = {'config', 'completion'};

Future<int> runSubcommand(String name, List<String> args, Context ctx) async {
  switch (name) {
    case 'config':
      return _config(args, ctx);
    case 'completion':
      return _completion(args, ctx);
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
        ctx.out.writeln('  ${key.padRight(9)} ${value.padRight(40)} [$source]');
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
  $executableName completion zsh    Add to ~/.zshrc:   source <($executableName completion zsh)
  $executableName completion bash   Add to ~/.bashrc:  source <($executableName completion bash)''';

int _completion(List<String> args, Context ctx) {
  if (args.isEmpty) {
    return _usageError(ctx, 'completion needs a shell', _completionUsage);
  }
  if (args.first == '-h' || args.first == '--help') {
    ctx.out.writeln(_completionUsage);
    return 0;
  }
  final parser = buildParser();
  switch (args.first) {
    case 'zsh':
      ctx.out.write(zshCompletion(parser));
      return 0;
    case 'bash':
      ctx.out.write(bashCompletion(parser));
      return 0;
  }
  return _usageError(
    ctx,
    'unsupported shell "${args.first}" (supported: zsh, bash)',
    _completionUsage,
  );
}
