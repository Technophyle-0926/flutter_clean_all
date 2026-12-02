import 'dart:io';

import 'package:flutter_clean_all/src/cli.dart';
import 'package:flutter_clean_all/src/scanner.dart';
import 'package:flutter_clean_all/src/size.dart';
import 'package:flutter_clean_all/src/version.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('packageVersion matches pubspec.yaml', () {
    final pubspec =
        loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    expect(packageVersion, pubspec['version']);
  });

  group('parseSize', () {
    test('accepts units in any case', () {
      expect(parseSize('0'), 0);
      expect(parseSize('512B'), 512);
      expect(parseSize('1KB'), 1024);
      expect(parseSize('1.5 mb'), (1.5 * 1024 * 1024).round());
      expect(parseSize('2G'), 2 * 1024 * 1024 * 1024);
    });

    test('rejects garbage and unit-less numbers', () {
      expect(() => parseSize('big'), throwsFormatException);
      expect(() => parseSize('10'), throwsFormatException);
      expect(() => parseSize('-1MB'), throwsFormatException);
    });
  });

  test('formatBytes', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
  });

  test('isFlutterPubspec', () {
    expect(
      isFlutterPubspec('dependencies:\n  flutter:\n    sdk: flutter\n'),
      isTrue,
    );
    expect(
      isFlutterPubspec(
        'dev_dependencies:\n  flutter_test:\n    sdk: flutter\n',
      ),
      isTrue,
    );
    expect(isFlutterPubspec('dependencies:\n  path: ^1.0.0\n'), isFalse);
    expect(isFlutterPubspec('# sdk: flutter\n'), isFalse);
  });

  test('suggestOption', () {
    final parser = buildParser();
    expect(
      suggestOption('Could not find an option named "--hepl".', parser),
      '--help',
    );
    expect(
      suggestOption('Could not find an option named "--no-colour".', parser),
      '--no-color',
    );
    expect(
      suggestOption('Could not find an option named "--zzzzzzzz".', parser),
      isNull,
    );
  });
}
