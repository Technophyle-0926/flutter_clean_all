import 'dart:convert';
import 'dart:io';

import 'package:flutter_clean_all/flutter_clean_all.dart';
import 'package:flutter_clean_all/src/cli.dart';
import 'package:flutter_clean_all/src/completion.dart';
import 'package:flutter_clean_all/src/completion_install.dart';
import 'package:flutter_clean_all/src/size.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late Sandbox sb;
  setUp(() => sb = Sandbox());
  tearDown(() => sb.dispose());

  group('--deep', () {
    test(
      'also deletes Pods, Gradle and .cxx caches, and counts them',
      () async {
        final app = sb.project('dev/app', artifactBytes: 2 * mb);
        sb.deepCache(app, 'ios/Pods', 3 * mb);
        sb.deepCache(app, 'android/.gradle', mb);
        sb.deepCache(app, 'android/app/.cxx', mb);

        await sb.run(['-n', p.join(sb.home, 'dev')]);
        expect(sb.out.toString(), contains('would free ~2.0 MB'));
        await sb.run(['-n', '--deep', p.join(sb.home, 'dev')]);
        expect(sb.out.toString(), contains('would free ~7.0 MB'));
        expect(sb.out.toString(), contains('(dry run, deep)'));

        expect(await sb.run(['-y', '--deep', p.join(sb.home, 'dev')]), 0);
        expect(sb.hasArtifacts(app), isFalse);
        for (final f in ['ios/Pods', 'android/.gradle', 'android/app/.cxx']) {
          expect(
            Directory(p.joinAll([app, ...f.split('/')])).existsSync(),
            isFalse,
            reason: f,
          );
        }
        expect(Directory(p.join(app, 'ios')).existsSync(), isTrue);
      },
    );

    test('without --deep the caches are kept', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      sb.deepCache(app, 'ios/Pods', mb);
      await sb.run(['-y', p.join(sb.home, 'dev')]);
      expect(Directory(p.join(app, 'ios', 'Pods')).existsSync(), isTrue);
    });

    test('a project with only Pods to reclaim is cleaned by --deep', () async {
      final app = sb.project('dev/app');
      sb.deepCache(app, 'ios/Pods', 2 * mb);
      await sb.run(['-n', p.join(sb.home, 'dev')]);
      expect(sb.out.toString(), contains('0 to clean'));
      await sb.run(['-n', '--deep', p.join(sb.home, 'dev')]);
      expect(sb.out.toString(), contains('1 to clean'));
    });

    test('deep: true in the config, --no-deep overrides it', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      sb.deepCache(app, 'ios/Pods', 3 * mb);
      File(sb.configPath).writeAsStringSync('deep: true\n');
      await sb.run(['-n', p.join(sb.home, 'dev')]);
      expect(sb.out.toString(), contains('~5.0 MB'));
      await sb.run(['-n', '--no-deep', p.join(sb.home, 'dev')]);
      expect(sb.out.toString(), contains('~2.0 MB'));
    });
  });

  group('--older-than', () {
    test('skips recently used projects', () async {
      final old = sb.project('dev/old', artifactBytes: 2 * mb);
      sb.project('dev/fresh', artifactBytes: 2 * mb);
      sb.setLastUsed(old, DateTime.now().subtract(const Duration(days: 60)));

      await sb.run(['-n', '--older-than', '30d', p.join(sb.home, 'dev')]);
      final out = sb.out.toString();
      expect(out, contains('1 to clean'));
      expect(out, contains('1 recently used'));
      expect(out, contains('unused for 30d+'));
      expect(out, contains('old'));

      expect(
        await sb.run(['-y', '--older-than', '30d', p.join(sb.home, 'dev')]),
        0,
      );
      expect(sb.hasArtifacts(old), isFalse);
      expect(sb.hasArtifacts(p.join(sb.home, 'dev', 'fresh')), isTrue);
    }, skip: Platform.isWindows ? 'backdating folders needs touch' : null);

    test('--list shows recent projects; JSON marks them', () async {
      sb.project('dev/fresh', artifactBytes: 2 * mb);
      await sb.run([
        '-l',
        '--json',
        '--older-than',
        '2w',
        p.join(sb.home, 'dev'),
      ]);
      final report = jsonDecode(sb.out.toString()) as Map<String, dynamic>;
      expect(
        ((report['projects'] as List).single as Map)['status'],
        'recently-used',
      );
      expect((report['summary'] as Map)['recentlyUsed'], 1);
    });

    test('bad ages are rejected', () async {
      expect(await sb.run(['-n', '--older-than', '30']), ExitCode.usage);
      expect(sb.err.toString(), contains('invalid age'));
      expect(await sb.run(['-n', '--older-than', '3mo']), ExitCode.usage);
    });
  });

  test('parseAge / formatAge', () {
    expect(parseAge('12h'), const Duration(hours: 12));
    expect(parseAge('30d'), const Duration(days: 30));
    expect(parseAge('2W'), const Duration(days: 14));
    expect(formatAge(const Duration(days: 30)), '30d');
    expect(formatAge(const Duration(hours: 36)), '36h');
    expect(() => parseAge('soon'), throwsFormatException);
  });

  test('name excludes match with either slash', () async {
    sb.project('dev/work/app', artifactBytes: 2 * mb);
    sb.project('dev/other', artifactBytes: 2 * mb);
    await sb.run(['-n', '-x', r'work\app', p.join(sb.home, 'dev')]);
    expect(sb.out.toString(), contains('1 excluded'));
    await sb.run(['-n', '-x', 'work/app', p.join(sb.home, 'dev')]);
    expect(sb.out.toString(), contains('1 excluded'));
  });

  group('completion scripts', () {
    test('every shell lists every option', () {
      final parser = buildParser();
      for (final shell in supportedShells) {
        final script = completionScript(shell, parser);
        // fish names long options as "-l name"; the others as "--name".
        String spelled(String name) => shell == 'fish' ? '-l $name' : '--$name';
        for (final name in [
          'dry-run',
          'older-than',
          'deep',
          'no-deep',
          'exclude',
        ]) {
          expect(script, contains(spelled(name)), reason: '$shell: $name');
        }
      }
    });

    test('fish script is well-formed', () {
      final script = fishCompletion(buildParser());
      final lines = script.split('\n').where((l) => l.startsWith('complete'));
      expect(lines, isNotEmpty);
      for (final l in lines) {
        expect(l, startsWith('complete -c flutter-clean-all '));
        expect(
          "'".allMatches(l.replaceAll(r"\'", '')).length.isEven,
          isTrue,
          reason: l,
        );
      }
      expect(
        script,
        contains("-s x -l exclude -x -a '(__fish_complete_directories)'"),
      );
    });

    test('PowerShell script registers for the command and its .bat/.exe', () {
      final script = powershellCompletion(buildParser());
      expect(script, contains('Register-ArgumentCompleter -Native'));
      expect(script, contains("'flutter-clean-all.bat'"));
      expect(script, contains("@('--dry-run', "));
      expect(script, contains("@('-n', "));
      // Balanced braces and parentheses.
      int count(String c) => c.allMatches(script).length;
      expect(count('{'), count('}'));
      expect(count('('), count(')'));
    });

    test('zsh and bash scripts pass a syntax check', () {
      for (final shell in ['zsh', 'bash']) {
        final file = File(p.join(sb.home, 'c.$shell'))
          ..writeAsStringSync(completionScript(shell, buildParser()));
        final r = Process.runSync(shell, ['-n', file.path]);
        expect(r.exitCode, 0, reason: '$shell: ${r.stderr}');
      }
    }, skip: _hasZshAndBash ? null : 'needs zsh and bash installed');
  });

  group('completion install / uninstall', () {
    String rc(String name) => p.join(sb.home, name);

    test(
      'zsh: writes the script and a marked block; idempotent; reversible',
      () async {
        File(rc('.zshrc')).writeAsStringSync('export FOO=1\n');
        expect(await sb.run(['completion', 'install', 'zsh']), 0);
        final script = p.join(
          sb.home,
          '.local',
          'share',
          'flutter-clean-all',
          'completion',
          'flutter-clean-all.zsh',
        );
        expect(
          File(script).readAsStringSync(),
          contains('compdef _flutter_clean_all'),
        );
        var content = File(rc('.zshrc')).readAsStringSync();
        expect(content, startsWith('export FOO=1\n\n$beginMarker\n'));
        expect(content, contains("source '$script'"));
        expect(content, contains('compinit'));
        expect(
          File('${rc('.zshrc')}.flutter-clean-all.bak').readAsStringSync(),
          'export FOO=1\n',
        );

        // Running it again changes nothing.
        expect(await sb.run(['completion', 'install', 'zsh']), 0);
        expect(File(rc('.zshrc')).readAsStringSync(), content);
        expect(sb.out.toString(), contains('already loads it'));

        expect(await sb.run(['completion', 'uninstall', 'zsh']), 0);
        expect(File(rc('.zshrc')).readAsStringSync(), 'export FOO=1\n');
        expect(File(script).existsSync(), isFalse);

        expect(await sb.run(['completion', 'uninstall', 'zsh']), 0);
        expect(sb.out.toString(), contains('not installed'));
      },
    );

    test('detects the shell from SHELL', () async {
      expect(
        await sb.run(['completion', 'install'], env: {'SHELL': '/bin/bash'}),
        0,
      );
      expect(File(rc('.bashrc')).readAsStringSync(), contains(beginMarker));
    }, skip: Platform.isWindows ? 'Windows always means PowerShell' : null);

    test('fish: only writes to the completions folder', () async {
      expect(await sb.run(['completion', 'install', 'fish']), 0);
      final file = File(
        p.join(
          sb.home,
          '.config',
          'fish',
          'completions',
          'flutter-clean-all.fish',
        ),
      );
      expect(file.existsSync(), isTrue);
      expect(await sb.run(['completion', 'uninstall', 'fish']), 0);
      expect(file.existsSync(), isFalse);
    });

    test('PowerShell: uses the profile path override', () async {
      final profile = p.join(
        sb.home,
        'Documents',
        'PowerShell',
        'Microsoft.PowerShell_profile.ps1',
      );
      final env = {'FLUTTER_CLEAN_ALL_POWERSHELL_PROFILE': profile};
      expect(
        await sb.run(['completion', 'install', 'powershell'], env: env),
        0,
      );
      final content = File(profile).readAsStringSync();
      expect(content, contains(beginMarker));
      expect(content, contains('if (Test-Path '));
      expect(
        await sb.run(['completion', 'uninstall', 'powershell'], env: env),
        0,
      );
      expect(File(profile).readAsStringSync(), isEmpty);
    });

    test('--dry-run changes nothing', () async {
      expect(await sb.run(['completion', 'install', 'bash', '--dry-run']), 0);
      expect(File(rc('.bashrc')).existsSync(), isFalse);
      expect(sb.out.toString(), contains('Would write'));
    });

    test('unknown shell or undetectable shell exits 2', () async {
      expect(await sb.run(['completion', 'install', 'tcsh']), ExitCode.usage);
      if (!Platform.isWindows) {
        expect(
          await sb.run(['completion', 'install'], env: {'SHELL': '/bin/tcsh'}),
          ExitCode.usage,
        );
        expect(sb.err.toString(), contains('could not detect your shell'));
      }
    });
  });

  test('block helpers keep Windows line endings', () {
    const original = 'a\r\nb\r\n';
    final added = withBlock(original, ['x']);
    expect(added, 'a\r\nb\r\n\r\n$beginMarker\r\nx\r\n$endMarker\r\n');
    expect(withoutBlock(added), original);
  });
}

final _hasZshAndBash =
    !Platform.isWindows &&
    ['zsh', 'bash'].every(
      (sh) => Process.runSync('sh', ['-c', 'command -v $sh']).exitCode == 0,
    );
