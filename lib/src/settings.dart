import 'dart:io';

import 'package:args/args.dart';
import 'package:yaml/yaml.dart';

import 'app_paths.dart';
import 'context.dart';
import 'size.dart';

class ConfigException implements Exception {
  ConfigException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Where a setting's value came from, for `config show`.
enum Source { defaults, config, env, flag }

/// The effective settings: defaults < config file < env vars < flags.
class Settings {
  Settings({
    required this.roots,
    required this.excludes,
    required this.minSizeBytes,
    required this.timeoutSeconds,
    required this.fallback,
    required this.deep,
    required this.olderThan,
    required this.logFile,
    required this.flutter,
    required this.configPath,
    required this.configExists,
    required this.sources,
  });

  /// Absolute root folders. Empty means "the current folder".
  final List<String> roots;
  final List<String> excludes;
  final int minSizeBytes;
  final int timeoutSeconds;
  final bool fallback;

  /// Also delete iOS/macOS Pods, Gradle and native build caches.
  final bool deep;

  /// Only clean projects with no activity for this long. Null = no limit.
  final Duration? olderThan;

  /// Null when logging is turned off.
  final String? logFile;

  /// Flutter executable or SDK folder, or null to search PATH.
  final String? flutter;
  final String configPath;
  final bool configExists;
  final Map<String, Source> sources;
}

const configKeys = {
  'roots',
  'exclude',
  'min_size',
  'timeout',
  'fallback',
  'deep',
  'older_than',
  'log_file',
  'flutter',
};
const defaultMinSize = '1MB';
const defaultTimeout = 180;

Settings loadSettings(Context ctx, [ArgResults? args]) {
  final sources = <String, Source>{
    for (final k in configKeys) k: Source.defaults,
  };
  var roots = <String>[];
  var excludes = <String>[];
  var minSize = parseSize(defaultMinSize);
  var timeout = defaultTimeout;
  var fallback = true;
  var deep = false;
  Duration? olderThan;
  String? logFile = defaultLogFilePath(ctx);
  String? flutter;

  // --- Config file ---------------------------------------------------------
  final configPath = configFilePath(ctx);
  final configFile = File(configPath);
  final configExists = configFile.existsSync();
  if (configExists) {
    Object? doc;
    try {
      doc = loadYaml(configFile.readAsStringSync());
    } on YamlException catch (e) {
      throw ConfigException('$configPath: ${e.message}');
    } on FileSystemException catch (e) {
      throw ConfigException('cannot read $configPath: ${e.message}');
    }
    if (doc != null && doc is! YamlMap) {
      throw ConfigException(
        '$configPath: expected "key: value" settings at the top level',
      );
    }
    final map = (doc as YamlMap?) ?? YamlMap();
    for (final key in map.keys) {
      if (!configKeys.contains(key)) {
        throw ConfigException(
          '$configPath: unknown setting "$key" '
          '(valid: ${configKeys.join(', ')})',
        );
      }
    }
    String where(String key) => '$configPath: "$key"';

    List<String> stringList(String key) {
      final v = map[key];
      if (v == null) return [];
      if (v is String) return [v];
      if (v is YamlList && v.every((e) => e is String)) {
        return v.cast<String>().toList();
      }
      throw ConfigException('${where(key)} must be a list of strings');
    }

    if (map.containsKey('roots')) {
      roots = stringList('roots').map((r) => expandHome(r, ctx)).toList();
      sources['roots'] = Source.config;
    }
    if (map.containsKey('exclude')) {
      excludes = stringList('exclude');
      sources['exclude'] = Source.config;
    }
    if (map.containsKey('min_size')) {
      try {
        minSize = parseSize('${map['min_size']}');
      } on FormatException catch (e) {
        throw ConfigException('${where('min_size')}: ${e.message}');
      }
      sources['min_size'] = Source.config;
    }
    if (map.containsKey('timeout')) {
      final v = map['timeout'];
      if (v is! int || v <= 0) {
        throw ConfigException(
          '${where('timeout')} must be a whole number of seconds above 0',
        );
      }
      timeout = v;
      sources['timeout'] = Source.config;
    }
    if (map.containsKey('fallback')) {
      final v = map['fallback'];
      if (v is! bool) {
        throw ConfigException('${where('fallback')} must be true or false');
      }
      fallback = v;
      sources['fallback'] = Source.config;
    }
    if (map.containsKey('deep')) {
      final v = map['deep'];
      if (v is! bool) {
        throw ConfigException('${where('deep')} must be true or false');
      }
      deep = v;
      sources['deep'] = Source.config;
    }
    if (map.containsKey('older_than')) {
      final v = map['older_than'];
      if (v != null && v != false) {
        try {
          olderThan = parseAge('$v');
        } on FormatException catch (e) {
          throw ConfigException('${where('older_than')}: ${e.message}');
        }
      }
      sources['older_than'] = Source.config;
    }
    if (map.containsKey('log_file')) {
      final v = map['log_file'];
      if (v == false) {
        logFile = null;
      } else if (v is String && v.isNotEmpty) {
        logFile = expandHome(v, ctx);
      } else {
        throw ConfigException('${where('log_file')} must be a path or false');
      }
      sources['log_file'] = Source.config;
    }
    if (map.containsKey('flutter')) {
      final v = map['flutter'];
      if (v is! String || v.isEmpty) {
        throw ConfigException('${where('flutter')} must be a path');
      }
      flutter = expandHome(v, ctx);
      sources['flutter'] = Source.config;
    }
  }

  // --- Environment ---------------------------------------------------------
  final envRoots = ctx.environment['FLUTTER_CLEAN_ALL_ROOTS'];
  if (envRoots != null && envRoots.trim().isNotEmpty) {
    roots = envRoots
        .split(ctx.isWindows ? ';' : ':')
        .where((r) => r.trim().isNotEmpty)
        .map((r) => expandHome(r.trim(), ctx))
        .toList();
    sources['roots'] = Source.env;
  }

  // --- Flags ---------------------------------------------------------------
  if (args != null) {
    if (args.rest.isNotEmpty) {
      roots = args.rest.map((r) => expandHome(r, ctx)).toList();
      sources['roots'] = Source.flag;
    }
    final cliExcludes = args.multiOption('exclude');
    if (cliExcludes.isNotEmpty) {
      excludes = [...excludes, ...cliExcludes]; // flags add to the config list
      sources['exclude'] = Source.flag;
    }
    if (args.wasParsed('min-size')) {
      try {
        minSize = parseSize(args.option('min-size')!);
      } on FormatException catch (e) {
        throw ConfigException('--min-size: ${e.message}');
      }
      sources['min_size'] = Source.flag;
    }
    if (args.wasParsed('timeout')) {
      final v = int.tryParse(args.option('timeout')!);
      if (v == null || v <= 0) {
        throw ConfigException(
          '--timeout must be a whole number of seconds above 0',
        );
      }
      timeout = v;
      sources['timeout'] = Source.flag;
    }
    if (args.wasParsed('fallback')) {
      fallback = args.flag('fallback');
      sources['fallback'] = Source.flag;
    }
    if (args.wasParsed('deep')) {
      deep = args.flag('deep');
      sources['deep'] = Source.flag;
    }
    if (args.wasParsed('older-than')) {
      try {
        olderThan = parseAge(args.option('older-than')!);
      } on FormatException catch (e) {
        throw ConfigException('--older-than: ${e.message}');
      }
      sources['older_than'] = Source.flag;
    }
    if (args.wasParsed('log-file')) {
      logFile = expandHome(args.option('log-file')!, ctx);
      sources['log_file'] = Source.flag;
    }
    if (args.wasParsed('log')) {
      if (!args.flag('log')) logFile = null;
      sources['log_file'] = Source.flag;
    }
    if (args.wasParsed('flutter')) {
      flutter = expandHome(args.option('flutter')!, ctx);
      sources['flutter'] = Source.flag;
    }
  }

  return Settings(
    roots: {...roots}.toList(),
    excludes: excludes,
    minSizeBytes: minSize,
    timeoutSeconds: timeout,
    fallback: fallback,
    deep: deep,
    olderThan: olderThan,
    logFile: logFile,
    flutter: flutter,
    configPath: configPath,
    configExists: configExists,
    sources: sources,
  );
}
