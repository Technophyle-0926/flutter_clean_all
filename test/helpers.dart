import 'dart:io';

import 'package:flutter_clean_all/flutter_clean_all.dart';
import 'package:path/path.dart' as p;

const flutterPubspec = '''
name: app
dependencies:
  flutter:
    sdk: flutter
''';

const dartPubspec = '''
name: pkg
dependencies:
  path: ^1.0.0
''';

const mb = 1024 * 1024;

final hostOs = Platform.isWindows
    ? HostOs.windows
    : Platform.isMacOS
    ? HostOs.macos
    : HostOs.linux;

/// What the fake `flutter` does when called, on POSIX (sh) and Windows (cmd).
enum FakeFlutter {
  succeeds(
    'rm -rf build .dart_tool',
    'if exist build rmdir /s /q build\r\nif exist .dart_tool rmdir /s /q .dart_tool',
  ),
  fails('exit 1', 'exit /b 1'),
  hangs('sleep 30', 'ping -n 30 127.0.0.1 >NUL'),
  recordsCall(
    r'touch "$HOME/called"; rm -rf build .dart_tool',
    r'echo called> "%HOME%\called"',
  );

  const FakeFlutter(this.posix, this.windows);
  final String posix;
  final String windows;
}

/// A temporary home folder with fake projects and a fake `flutter` on PATH.
class Sandbox {
  Sandbox() : home = Directory.systemTemp.createTempSync('fca_test_').path {
    Directory(binDir).createSync(recursive: true);
    fakeFlutter(FakeFlutter.succeeds);
  }

  final String home;
  final out = StringBuffer();
  final err = StringBuffer();

  String get binDir => p.join(home, 'fakebin');
  String get configPath => p.join(home, 'config.yaml');
  String get logPath => switch (hostOs) {
    HostOs.macos => p.join(home, 'Library', 'Logs', 'flutter-clean-all.log'),
    HostOs.windows => p.join(
      home,
      'AppData',
      'Local',
      'flutter-clean-all',
      'flutter-clean-all.log',
    ),
    HostOs.linux => p.join(
      home,
      '.local',
      'state',
      'flutter-clean-all',
      'flutter-clean-all.log',
    ),
  };

  void dispose() => Directory(home).deleteSync(recursive: true);

  /// Replaces the fake `flutter` with one that behaves like [behaviour].
  void fakeFlutter(FakeFlutter behaviour) {
    if (Platform.isWindows) {
      File(p.join(binDir, 'flutter.bat'))
          .writeAsStringSync('@echo off\r\n${behaviour.windows}\r\n');
    } else {
      final file = File(p.join(binDir, 'flutter'))
        ..writeAsStringSync('#!/bin/sh\n${behaviour.posix}\n');
      Process.runSync('chmod', ['+x', file.path]);
    }
  }

  /// Creates a project at [relPath] under home, with [artifactBytes] in build/.
  String project(
    String relPath, {
    int artifactBytes = 0,
    bool flutter = true,
    bool fvm = false,
  }) {
    final dir = Directory(p.join(home, relPath))..createSync(recursive: true);
    File(p.join(dir.path, 'pubspec.yaml'))
        .writeAsStringSync(flutter ? flutterPubspec : dartPubspec);
    if (artifactBytes > 0) {
      Directory(p.join(dir.path, 'build')).createSync();
      File(p.join(dir.path, 'build', 'out.bin'))
          .writeAsBytesSync(List.filled(artifactBytes, 0));
      Directory(p.join(dir.path, '.dart_tool')).createSync();
    }
    if (fvm) File(p.join(dir.path, '.fvmrc')).writeAsStringSync('{}');
    return dir.path;
  }

  /// Adds a --deep cache folder (e.g. "ios/Pods") with [bytes] in it.
  void deepCache(String project, String relFolder, int bytes) {
    final dir = Directory(p.joinAll([project, ...relFolder.split('/')]))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'blob')).writeAsBytesSync(List.filled(bytes, 0));
  }

  /// Backdates everything `lastActivity` looks at (POSIX only: Dart can't set
  /// a folder's time, so this uses `touch`).
  void setLastUsed(String project, DateTime when) {
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${when.year}${two(when.month)}${two(when.day)}'
        '${two(when.hour)}${two(when.minute)}';
    for (final rel in ['pubspec.yaml', 'build', '.dart_tool']) {
      final path = p.join(project, rel);
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
        Process.runSync('touch', ['-t', stamp, path]);
      }
    }
  }

  bool hasArtifacts(String project) =>
      Directory(p.join(project, 'build')).existsSync() ||
      Directory(p.join(project, '.dart_tool')).existsSync();

  Map<String, String> get _baseEnv {
    if (Platform.isWindows) {
      final sys = Platform.environment;
      return {
        'USERPROFILE': home,
        'HOME': home,
        'USERNAME': 'tester',
        'LOCALAPPDATA': p.join(home, 'AppData', 'Local'),
        'APPDATA': p.join(home, 'AppData', 'Roaming'),
        'PATH': '$binDir;${sys['SystemRoot']}\\System32',
        for (final k in ['SystemRoot', 'windir', 'COMSPEC', 'PATHEXT'])
          if (sys[k] != null) k: sys[k]!,
      };
    }
    return {'HOME': home, 'USER': 'tester', 'PATH': '$binDir:/usr/bin:/bin'};
  }

  Context context({
    String? cwd,
    bool terminal = false,
    String? answer,
    Map<String, String> env = const {},
    HostOs? os,
  }) {
    out.clear();
    err.clear();
    return Context(
      home: home,
      cwd: cwd ?? home,
      environment: {
        ..._baseEnv,
        'FLUTTER_CLEAN_ALL_CONFIG': configPath,
        ...env,
      },
      out: out,
      err: err,
      os: os ?? hostOs,
      tempDir: home,
      stdinIsTerminal: terminal,
      stdoutIsTerminal: false,
      readLine: () => answer,
    );
  }

  Future<int> run(
    List<String> args, {
    String? cwd,
    bool terminal = false,
    String? answer,
    Map<String, String> env = const {},
  }) => runCli(
    args,
    context(cwd: cwd, terminal: terminal, answer: answer, env: env),
  );
}

Future<int> runCli(List<String> args, Context ctx) => run(args, ctx);
