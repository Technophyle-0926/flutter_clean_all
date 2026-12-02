import 'dart:math' as math;

import 'package:args/args.dart';

import 'app_paths.dart';
import 'context.dart';
import 'settings.dart';
import 'version.dart';

ArgParser buildParser() => ArgParser(usageLineLength: 100)
  ..addSeparator('Cleaning:')
  ..addFlag(
    'dry-run',
    abbr: 'n',
    negatable: false,
    help:
        'Show what would be cleaned and how much space it would free. '
        'Changes nothing.',
  )
  ..addFlag(
    'list',
    abbr: 'l',
    negatable: false,
    help:
        'List every Flutter project found, with its size and state. '
        'Changes nothing.',
  )
  ..addMultiOption(
    'exclude',
    abbr: 'x',
    valueHelp: 'name|path',
    splitCommas: false,
    help:
        'Skip projects. A folder path skips every project inside it '
        '("." = the project you are in); anything else matches part of the '
        'project path, ignoring case. Repeatable.',
  )
  ..addFlag(
    'yes',
    abbr: 'y',
    negatable: false,
    help: 'Clean without asking for confirmation.',
  )
  ..addFlag(
    'deep',
    defaultsTo: null,
    help:
        'Also delete ios/Pods, macos/Pods, android/.gradle and '
        'android/app/.cxx. They are rebuilt by the next build. (default: off)',
  )
  ..addOption(
    'older-than',
    valueHelp: 'age',
    help:
        'Only clean projects not used for this long, e.g. 12h, 30d, 2w. '
        'Used = pub get, a build, a pubspec edit or git activity.',
  )
  ..addOption(
    'min-size',
    valueHelp: 'size',
    help:
        'Skip projects with less than this to reclaim, e.g. 500KB, 2GB. '
        '(default: $defaultMinSize)',
  )
  ..addOption(
    'timeout',
    valueHelp: 'seconds',
    help:
        'Stop "flutter clean" on a project after this long. '
        '(default: $defaultTimeout)',
  )
  ..addFlag(
    'fallback',
    defaultsTo: null,
    help:
        'If "flutter clean" fails, delete build/ and .dart_tool/ directly. '
        '(default: on)',
  )
  ..addOption(
    'flutter',
    valueHelp: 'path',
    help:
        'The flutter executable or SDK folder to use. '
        '(default: found on PATH)',
  )
  ..addSeparator('Output:')
  ..addFlag(
    'quiet',
    abbr: 'q',
    negatable: false,
    help: 'Only print the summary and errors.',
  )
  ..addFlag(
    'verbose',
    abbr: 'v',
    negatable: false,
    help: 'Also show already-clean projects and why a clean failed.',
  )
  ..addFlag(
    'color',
    defaultsTo: null,
    help: 'Force colored output on or off. (default: auto; respects NO_COLOR)',
  )
  ..addFlag(
    'json',
    negatable: false,
    help: 'Print the result as JSON instead of text.',
  )
  ..addSeparator('Logging:')
  ..addOption(
    'log-file',
    valueHelp: 'path',
    help: 'Where to log real runs. (default: see Files below)',
  )
  ..addFlag(
    'log',
    defaultsTo: null,
    help: 'Log real runs; dry runs are never logged. (default: on)',
  )
  ..addSeparator('General:')
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.')
  ..addFlag('version', abbr: 'V', negatable: false, help: 'Show the version.');

String helpText(ArgParser parser, Context ctx) =>
    '''
$executableName $packageVersion
Run "flutter clean" on every Flutter project under your folders and reclaim disk space.

Usage:
  $executableName [options] [folder ...]
  $executableName config <init|show|path>
  $executableName completion <zsh|bash|fish|powershell>
  $executableName completion <install|uninstall> [shell]
  $executableName schedule <install|status|uninstall>

Projects are found on every run: any folder whose pubspec.yaml depends on the
Flutter SDK. Folders default to "roots" in the config file, or the current
folder if none are set. Options can go before or after folders.

${_indent(parser.usage)}

Examples:
  $executableName -n                  Preview what would be cleaned
  $executableName                     Clean everything under your roots (asks first)
  $executableName -y ~/Projects/work  Clean one folder without asking
  $executableName -x . -x my_app      Skip the current project and paths containing "my_app"
  $executableName --older-than 30d    Clean only projects unused for 30 days
  $executableName --deep -n           Preview a deep clean (Pods, Gradle caches too)
  $executableName completion install  Set up Tab completion for your shell
  $executableName --list --json       Inventory of projects as JSON

Exit codes:
  0    Success, or nothing to do
  1    One or more projects failed to clean
  2    Usage or config error
  3    Another run is already in progress
  130  Interrupted (Ctrl-C)

Files:
  Config  ${displayPath(configFilePath(ctx), ctx)}
  Log     ${displayPath(defaultLogFilePath(ctx), ctx)}

Environment:
  FLUTTER_CLEAN_ALL_CONFIG  Use a different config file
  FLUTTER_CLEAN_ALL_ROOTS   Root folders separated by "${ctx.isWindows ? ';' : ':'}" (overrides the config)
  NO_COLOR                  Turn colors off''';

String _indent(String text) =>
    text.split('\n').map((l) => l.isEmpty ? l : '  $l').join('\n');

/// All long option spellings the parser accepts.
List<String> longOptionSpellings(ArgParser parser) => [
  for (final o in parser.options.values) ...[
    '--${o.name}',
    if (o.isFlag && o.negatable == true) '--no-${o.name}',
  ],
];

/// Suggests the closest valid option for a mistyped one, e.g. --hepl -> --help.
String? suggestOption(String message, ArgParser parser) {
  final m = RegExp(r'"(-{0,2}[^"]+)"').firstMatch(message);
  if (m == null) return null;
  var typed = m[1]!;
  if (!typed.startsWith('-')) typed = '--$typed';
  if (!typed.startsWith('--') || typed.length <= 3) return null;
  String? best;
  var bestScore = 3; // only suggest close matches
  for (final candidate in longOptionSpellings(parser)) {
    final score = _distance(typed, candidate);
    if (score < bestScore) {
      best = candidate;
      bestScore = score;
    }
  }
  return best;
}

/// Levenshtein edit distance.
int _distance(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = [i, ...List<int>.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = math.min(
        math.min(cur[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
    }
    prev = cur;
  }
  return prev[b.length];
}
