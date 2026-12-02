import 'dart:io';

import 'package:path/path.dart' as p;

/// Folders never searched: build output, dependencies and vendored copies.
/// Hidden folders (starting with ".") are skipped too.
const prunedFolders = {'node_modules', 'build', 'Pods', 'ephemeral'};

/// Build artifacts `flutter clean` removes, that we measure and fall back to deleting.
const artifactFolders = ['build', '.dart_tool'];

/// Extra caches removed by `--deep`, relative to the project. `flutter clean`
/// leaves these; they are rebuilt by the next `pod install` / Gradle build.
const deepFolders = [
  'ios/Pods',
  'macos/Pods',
  'android/.gradle',
  'android/app/.cxx',
];

/// Absolute paths of the folders cleaned for [project].
List<String> cleanTargets(String project, {required bool deep}) => [
  for (final f in artifactFolders) p.join(project, f),
  if (deep)
    for (final f in deepFolders) p.joinAll([project, ...f.split('/')]),
];

/// When the project was last used: the newest of `pub get`, a build, a pubspec
/// edit or a git operation.
DateTime lastActivity(String project) {
  var newest = DateTime.fromMillisecondsSinceEpoch(0);
  for (final rel in [
    'pubspec.yaml',
    'pubspec.lock',
    '.dart_tool/package_config.json',
    '.dart_tool',
    'build',
    '.git/index',
    '.git/HEAD',
  ]) {
    final path = p.joinAll([project, ...rel.split('/')]);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) continue;
    final modified = FileStat.statSync(path).modified;
    if (modified.isAfter(newest)) newest = modified;
  }
  return newest;
}

final _flutterDependency = RegExp(r'^\s+sdk:\s*flutter\b', multiLine: true);

/// Whether this pubspec belongs to a Flutter project (depends on the Flutter SDK).
bool isFlutterPubspec(String contents) => _flutterDependency.hasMatch(contents);

/// Finds every Flutter project under [root], sorted by path.
List<String> findFlutterProjects(String root) {
  final results = <String>[];

  void walk(Directory dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      if (entry is File && p.basename(entry.path) == 'pubspec.yaml') {
        try {
          if (isFlutterPubspec(entry.readAsStringSync())) {
            results.add(p.normalize(dir.path));
          }
        } on FileSystemException {
          // Unreadable pubspec: not ours to clean.
        }
      }
    }
    for (final entry in entries) {
      if (entry is! Directory) continue;
      final name = p.basename(entry.path);
      if (name.startsWith('.') || prunedFolders.contains(name)) continue;
      walk(entry);
    }
  }

  walk(Directory(root));
  results.sort();
  return results;
}
