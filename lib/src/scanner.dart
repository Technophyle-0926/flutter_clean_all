import 'dart:io';

import 'package:path/path.dart' as p;

/// Folders never searched: build output, dependencies and vendored copies.
/// Hidden folders (starting with ".") are skipped too.
const prunedFolders = {'node_modules', 'build', 'Pods', 'ephemeral'};

/// Build artifacts `flutter clean` removes, that we measure and fall back to deleting.
const artifactFolders = ['build', '.dart_tool'];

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
