import 'dart:convert';
import 'dart:io';

import 'package:flutter_clean_all/flutter_clean_all.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late Sandbox sb;
  setUp(() => sb = Sandbox());
  tearDown(() => sb.dispose());

  group('general options', () {
    test('--help prints usage and exits 0', () async {
      expect(await sb.run(['--help']), ExitCode.ok);
      expect(sb.out.toString(), contains('Usage:'));
      expect(sb.out.toString(), contains('--dry-run'));
      expect(sb.out.toString(), contains('Exit codes:'));
    });

    test('-h and --version / -V', () async {
      expect(await sb.run(['-h']), ExitCode.ok);
      expect(await sb.run(['-V']), ExitCode.ok);
      expect(sb.out.toString().trim(), 'flutter-clean-all $packageVersion');
    });

    test('unknown option exits 2 with a suggestion on stderr', () async {
      expect(await sb.run(['--dry-rnu']), ExitCode.usage);
      expect(sb.err.toString(), contains('Did you mean --dry-run?'));
      expect(sb.out.toString(), isEmpty);
    });

    test('conflicting options are rejected', () async {
      expect(await sb.run(['-q', '-v']), ExitCode.usage);
      expect(await sb.run(['-n', '-l']), ExitCode.usage);
    });

    test('bad --min-size and --timeout are rejected', () async {
      expect(await sb.run(['--min-size', 'huge']), ExitCode.usage);
      expect(await sb.run(['--timeout', '0']), ExitCode.usage);
    });

    test('missing root exits 2', () async {
      expect(await sb.run([p.join(sb.home, 'nope')]), ExitCode.usage);
      expect(sb.err.toString(), contains('root not found'));
    });
  });

  group('discovery', () {
    test(
      'finds Flutter projects only, skipping hidden and build folders',
      () async {
        sb.project('dev/app_a', artifactBytes: 2 * mb);
        sb.project('dev/pure_dart', flutter: false, artifactBytes: 2 * mb);
        sb.project('dev/.hidden/app_b', artifactBytes: 2 * mb);
        sb.project('dev/app_a/build/app_c', artifactBytes: 2 * mb);
        sb.project('dev/node_modules/app_d', artifactBytes: 2 * mb);
        expect(
          await sb.run(['-l', '--json', p.join(sb.home, 'dev')]),
          ExitCode.ok,
        );
        final report = jsonDecode(sb.out.toString()) as Map<String, dynamic>;
        final paths = (report['projects'] as List).map(
          (e) => (e as Map)['path'],
        );
        expect(paths, [p.join(sb.home, 'dev', 'app_a')]);
      },
    );

    test('options work after folder arguments', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      expect(await sb.run([p.join(sb.home, 'dev'), '-n']), ExitCode.ok);
      expect(
        sb.hasArtifacts(app),
        isTrue,
        reason: '-n after a folder must still be a dry run',
      );
      expect(sb.out.toString(), contains('would clean'));
    });

    test('defaults to the current folder', () async {
      sb.project('here/app', artifactBytes: 2 * mb);
      sb.project('elsewhere/app', artifactBytes: 2 * mb);
      await sb.run(['-n'], cwd: p.join(sb.home, 'here'));
      expect(sb.out.toString(), contains('1 to clean'));
    });
  });

  group('dry run and min size', () {
    test('dry run changes nothing and reports sizes', () async {
      final app = sb.project('dev/app', artifactBytes: 3 * mb);
      expect(await sb.run(['-n', p.join(sb.home, 'dev')]), ExitCode.ok);
      expect(sb.hasArtifacts(app), isTrue);
      expect(sb.out.toString(), contains('3.0 MB'));
      expect(
        File(sb.logPath).existsSync(),
        isFalse,
        reason: 'dry runs are not logged',
      );
    });

    test('projects under --min-size are skipped', () async {
      sb.project('dev/small', artifactBytes: 100 * 1024);
      sb.project('dev/big', artifactBytes: 2 * mb);
      await sb.run(['-n', p.join(sb.home, 'dev')]);
      expect(sb.out.toString(), contains('1 to clean, 1 already clean'));
      await sb.run(['-n', '--min-size', '50KB', p.join(sb.home, 'dev')]);
      expect(sb.out.toString(), contains('2 to clean'));
    });
  });

  group('exclusions', () {
    test('by name (case-insensitive) and by path', () async {
      sb.project('dev/MyApp', artifactBytes: 2 * mb);
      sb.project('dev/work/one', artifactBytes: 2 * mb);
      sb.project('dev/work/two', artifactBytes: 2 * mb);
      sb.project('dev/keep', artifactBytes: 2 * mb);
      await sb.run([
        '-n',
        '-x',
        'myapp',
        '-x',
        p.join(sb.home, 'dev', 'work'),
        p.join(sb.home, 'dev'),
      ]);
      expect(
        sb.out.toString(),
        contains('1 to clean, 0 already clean, 3 excluded'),
      );
    });

    test('-x . excludes the project you are in, from a subfolder', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      Directory(p.join(app, 'lib')).createSync();
      sb.project('dev/other', artifactBytes: 2 * mb);
      await sb.run([
        '-n',
        '-x',
        '.',
        p.join(sb.home, 'dev'),
      ], cwd: p.join(app, 'lib'));
      expect(sb.out.toString(), contains('1 excluded'));
    });

    test('warns when an exclude matches nothing or everything', () async {
      sb.project('dev/a', artifactBytes: 2 * mb);
      sb.project('dev/b', artifactBytes: 2 * mb);
      await sb.run(['-n', '-x', 'zzz', '-x', 'de', p.join(sb.home, 'dev')]);
      expect(sb.err.toString(), contains('"zzz" did not match'));
      expect(sb.err.toString(), contains('"de" matches every project'));
    });
  });

  group('cleaning', () {
    test('runs flutter clean, logs, and reports freed space', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      expect(await sb.run(['-y', p.join(sb.home, 'dev')]), ExitCode.ok);
      expect(sb.hasArtifacts(app), isFalse);
      expect(sb.out.toString(), contains('cleaned'));
      expect(sb.out.toString(), contains('freed ~2.0 MB'));
      expect(File(sb.logPath).readAsStringSync(), contains('1 cleaned'));
    });

    test('falls back to deleting when flutter clean fails', () async {
      sb.fakeFlutter(FakeFlutter.fails);
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      expect(await sb.run(['-y', p.join(sb.home, 'dev')]), ExitCode.ok);
      expect(sb.hasArtifacts(app), isFalse);
      expect(sb.out.toString(), contains('cleaned*'));
    });

    test('--no-fallback reports a failure with exit 1', () async {
      sb.fakeFlutter(FakeFlutter.fails);
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      expect(
        await sb.run(['-y', '--no-fallback', p.join(sb.home, 'dev')]),
        ExitCode.failed,
      );
      expect(sb.hasArtifacts(app), isTrue);
      expect(sb.out.toString(), contains('FAILED'));
      expect(sb.out.toString(), contains('exited with code 1'));
    });

    test('a hanging flutter clean is stopped by --timeout', () async {
      sb.fakeFlutter(FakeFlutter.hangs);
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      final watch = Stopwatch()..start();
      expect(
        await sb.run(['-y', '-v', '--timeout', '1', p.join(sb.home, 'dev')]),
        ExitCode.ok,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
      expect(sb.hasArtifacts(app), isFalse);
      expect(sb.out.toString(), contains('timed out after 1s'));
    });

    test(
      'FVM project without its pinned SDK falls back, never calls flutter',
      () async {
        sb.fakeFlutter(FakeFlutter.recordsCall);
        final app = sb.project('dev/app', artifactBytes: 2 * mb, fvm: true);
        await sb.run(['-y', '-v', p.join(sb.home, 'dev')]);
        expect(sb.hasArtifacts(app), isFalse);
        expect(File(p.join(sb.home, 'called')).existsSync(), isFalse);
        expect(sb.out.toString(), contains('pinned FVM SDK not installed'));
      },
    );

    test('asks for confirmation at a terminal; "n" aborts', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      expect(
        await sb.run([p.join(sb.home, 'dev')], terminal: true, answer: 'n'),
        ExitCode.ok,
      );
      expect(sb.hasArtifacts(app), isTrue);
      expect(sb.out.toString(), contains('[y/N]'));
      expect(sb.out.toString(), contains('Aborted'));
    });

    test('"y" at the prompt cleans', () async {
      final app = sb.project('dev/app', artifactBytes: 2 * mb);
      await sb.run([p.join(sb.home, 'dev')], terminal: true, answer: 'y');
      expect(sb.hasArtifacts(app), isFalse);
    });

    test('--json gives a parseable report', () async {
      sb.project('dev/app', artifactBytes: 2 * mb);
      await sb.run(['-y', '--json', p.join(sb.home, 'dev')]);
      final report = jsonDecode(sb.out.toString()) as Map<String, dynamic>;
      expect(report['mode'], 'clean');
      expect((report['summary'] as Map)['cleaned'], 1);
      expect(((report['projects'] as List).single as Map)['status'], 'cleaned');
    });

    test('--quiet prints only the summary', () async {
      sb.project('dev/app', artifactBytes: 2 * mb);
      await sb.run(['-y', '-q', p.join(sb.home, 'dev')]);
      expect(sb.out.toString().trim().split('\n'), hasLength(1));
    });

    test('a second concurrent run is refused with exit 3', () async {
      sb.project('dev/app', artifactBytes: 2 * mb);
      // fcntl locks are per process, so hold the lock from another process.
      final lockPath = p.join(sb.home, 'flutter-clean-all-tester.lock');
      final holder = await Process.start('python3', [
        '-c',
        'import fcntl,sys,time; f=open(sys.argv[1],"w"); '
            'fcntl.lockf(f, fcntl.LOCK_EX); print("locked", flush=True); time.sleep(30)',
        lockPath,
      ]);
      await holder.stdout.first;
      try {
        expect(await sb.run(['-y', p.join(sb.home, 'dev')]), ExitCode.locked);
        expect(sb.err.toString(), contains('already in progress'));
      } finally {
        holder.kill();
      }
    }, skip: Platform.isWindows ? 'uses POSIX file locks via python3' : null);
  });

  group('config', () {
    test('config file supplies roots, excludes and min size', () async {
      sb.project('dev/app', artifactBytes: 2 * mb);
      sb.project('dev/skipme', artifactBytes: 2 * mb);
      File(sb.configPath).writeAsStringSync('''
roots: ['${p.join(sb.home, 'dev')}']
exclude: [skipme]
min_size: 1MB
''');
      await sb.run(['-n']);
      expect(
        sb.out.toString(),
        contains('1 to clean, 0 already clean, 1 excluded'),
      );
    });

    test('unknown config keys and bad values are errors', () async {
      File(sb.configPath).writeAsStringSync('rootz: []\n');
      expect(await sb.run(['-n']), ExitCode.usage);
      expect(sb.err.toString(), contains('unknown setting "rootz"'));
      File(sb.configPath).writeAsStringSync('timeout: soon\n');
      expect(await sb.run(['-n']), ExitCode.usage);
    });

    test(
      'config init writes a loadable file and refuses to overwrite',
      () async {
        final dev = Directory(p.join(sb.home, 'dev'))..createSync();
        expect(await sb.run(['config', 'init', dev.path]), ExitCode.ok);
        expect(File(sb.configPath).readAsStringSync(), contains("'~/dev'"));
        expect(await sb.run(['config', 'init']), ExitCode.usage);
        expect(await sb.run(['config', 'show']), ExitCode.ok);
        expect(sb.out.toString(), contains(p.join('~', 'dev')));
        expect(sb.out.toString(), contains('[config]'));
      },
    );

    test('FLUTTER_CLEAN_ALL_ROOTS overrides the config roots', () async {
      sb.project('a/app', artifactBytes: 2 * mb);
      File(sb.configPath)
          .writeAsStringSync("roots: ['${p.join(sb.home, 'b')}']\n");
      await sb.run(
        ['-n'],
        env: {'FLUTTER_CLEAN_ALL_ROOTS': p.join(sb.home, 'a')},
      );
      expect(sb.out.toString(), contains('1 to clean'));
    });
  });

  group('completion', () {
    test('zsh and bash scripts list the options', () async {
      expect(await sb.run(['completion', 'zsh']), ExitCode.ok);
      expect(sb.out.toString(), contains('--dry-run'));
      expect(
        sb.out.toString(),
        contains('compdef _flutter_clean_all flutter-clean-all'),
      );
      expect(await sb.run(['completion', 'bash']), ExitCode.ok);
      expect(
        sb.out.toString(),
        contains('complete -o filenames -F _flutter_clean_all'),
      );
      expect(await sb.run(['completion', 'nushell']), ExitCode.usage);
    });
  });
}
