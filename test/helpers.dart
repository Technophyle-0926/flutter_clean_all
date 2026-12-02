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

/// A temporary home folder with fake projects and a fake `flutter` on PATH.
class Sandbox {
  Sandbox() : home = Directory.systemTemp.createTempSync('fca_test_').path {
    Directory(binDir).createSync(recursive: true);
    fakeFlutter('rm -rf build .dart_tool');
  }

  final String home;
  final out = StringBuffer();
  final err = StringBuffer();

  String get binDir => p.join(home, 'fakebin');
  String get configPath => p.join(home, 'config.yaml');
  String get logPath =>
      p.join(home, 'Library', 'Logs', 'flutter-clean-all.log');

  void dispose() => Directory(home).deleteSync(recursive: true);

  /// Replaces the fake `flutter` with a script running [body] (POSIX sh).
  void fakeFlutter(String body) {
    final file = File(p.join(binDir, 'flutter'))
      ..writeAsStringSync('#!/bin/sh\n$body\n');
    Process.runSync('chmod', ['+x', file.path]);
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

  bool hasArtifacts(String project) =>
      Directory(p.join(project, 'build')).existsSync() ||
      Directory(p.join(project, '.dart_tool')).existsSync();

  Context context({
    String? cwd,
    bool terminal = false,
    String? answer,
    Map<String, String> env = const {},
  }) {
    out.clear();
    err.clear();
    return Context(
      home: home,
      cwd: cwd ?? home,
      environment: {
        'HOME': home,
        'USER': 'tester',
        'PATH': '$binDir:/usr/bin:/bin',
        'FLUTTER_CLEAN_ALL_CONFIG': configPath,
        ...env,
      },
      out: out,
      err: err,
      os: HostOs.macos,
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

const mb = 1024 * 1024;
