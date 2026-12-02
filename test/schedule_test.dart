import 'dart:io';

import 'package:flutter_clean_all/flutter_clean_all.dart';
import 'package:flutter_clean_all/src/schedule.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

/// Stands in for launchctl, schtasks, crontab and id.
class FakeRunner {
  final calls = <String>[];
  String? crontab;
  bool task = false;

  ProcessResult call(String exe, List<String> args) {
    calls.add([exe, ...args].join(' '));
    ProcessResult r(int code, [String out = '']) =>
        ProcessResult(0, code, out, '');
    switch (exe) {
      case 'id':
        return r(0, '501\n');
      case 'crontab':
        if (args.first == '-l') return crontab == null ? r(1) : r(0, crontab!);
        crontab = File(args.first).readAsStringSync();
        return r(0);
      case 'schtasks':
        if (args.first == '/Query') {
          return task
              ? r(
                  0,
                  'Next Run Time:  12/7/2026 10:00:00 AM\r\nTask To Run:  x\r\n',
                )
              : r(1);
        }
        task = args.first == '/Create';
        return r(0);
    }
    return r(0); // launchctl
  }
}

void main() {
  late Sandbox sb;
  late FakeRunner fake;
  setUp(() {
    sb = Sandbox();
    fake = FakeRunner();
  });
  tearDown(() => sb.dispose());

  Schedule weekly([List<String> args = defaultRunArgs]) => Schedule.parse(
    every: 'weekly',
    day: 'sun',
    at: '10:00',
    command: ['/opt/bin/flutter-clean-all', '--yes', '--quiet', ...args],
  );

  group('Schedule.parse', () {
    test('accepts valid options', () {
      final s = Schedule.parse(
        every: 'Daily',
        day: 'Friday',
        at: '9:05',
        command: ['x'],
      );
      expect(s.frequency, Frequency.daily);
      expect(s.weekday, 5);
      expect(s.time, '09:05');
      expect(weekly().describe(), 'every Sunday at 10:00');
      expect(
        Schedule.parse(
          every: 'monthly',
          day: 'sun',
          at: '23:59',
          command: ['x'],
        ).describe(),
        'on the 1st of every month at 23:59',
      );
    });

    test('rejects bad options', () {
      Schedule bad({
        String every = 'weekly',
        String day = 'sun',
        String at = '10:00',
      }) => Schedule.parse(every: every, day: day, at: at, command: ['x']);
      expect(() => bad(every: 'hourly'), throwsA(isA<ScheduleException>()));
      expect(() => bad(day: 'xyz'), throwsA(isA<ScheduleException>()));
      expect(() => bad(day: 'su'), throwsA(isA<ScheduleException>()));
      expect(() => bad(at: '24:00'), throwsA(isA<ScheduleException>()));
      expect(() => bad(at: '10am'), throwsA(isA<ScheduleException>()));
    });
  });

  group('macOS (launchd)', () {
    test('install writes the plist and loads it; status; uninstall', () {
      final ctx = sb.context(os: HostOs.macos);
      expect(installSchedule(weekly(), ctx, dryRun: false, run: fake.call), 0);
      final plist = File(
        p.join(
          sb.home,
          'Library',
          'LaunchAgents',
          'dev.flutter-clean-all.plist',
        ),
      );
      final text = plist.readAsStringSync();
      expect(text, contains('<string>--older-than</string>'));
      expect(text, contains('<key>Weekday</key>\n    <integer>0</integer>'));
      expect(fake.calls, contains('launchctl bootstrap gui/501 ${plist.path}'));

      final status = sb.context(os: HostOs.macos);
      scheduleStatus(status, run: fake.call);
      expect(sb.out.toString(), contains('Schedule: every Sunday at 10:00'));
      expect(sb.out.toString(), contains('--yes --quiet --older-than 30d'));
      expect(sb.out.toString(), contains('loaded'));

      uninstallSchedule(
        sb.context(os: HostOs.macos),
        dryRun: false,
        run: fake.call,
      );
      expect(plist.existsSync(), isFalse);
      expect(
        fake.calls.last,
        'launchctl bootout gui/501/dev.flutter-clean-all',
      );
    });

    test('--dry-run writes nothing and runs nothing', () {
      installSchedule(
        weekly(),
        sb.context(os: HostOs.macos),
        dryRun: true,
        run: fake.call,
      );
      expect(fake.calls, isEmpty);
      expect(
        Directory(p.join(sb.home, 'Library', 'LaunchAgents')).existsSync(),
        isFalse,
      );
      expect(sb.out.toString(), contains('Would write'));
    });

    test('plist passes plutil -lint', () {
      final file = File(p.join(sb.home, 't.plist'))
        ..writeAsStringSync(
          launchdPlist(weekly(['-x', 'a&b <c>', '/My Dir']), '/tmp/log'),
        );
      final r = Process.runSync('plutil', ['-lint', file.path]);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    }, skip: Platform.isMacOS ? null : 'plutil is macOS-only');
  });

  group('Windows (Task Scheduler)', () {
    test('schtasks arguments', () {
      expect(schtasksCreateArgs(weekly()), [
        '/Create',
        '/F',
        '/TN',
        'flutter-clean-all',
        '/SC',
        'WEEKLY',
        '/D',
        'SUN',
        '/ST',
        '10:00',
        '/TR',
        '/opt/bin/flutter-clean-all --yes --quiet --older-than 30d',
      ]);
      final monthly = Schedule.parse(
        every: 'monthly',
        day: 'sun',
        at: '8:00',
        command: [r'C:\Users\Me Too\flutter-clean-all.bat', '--yes'],
      );
      final args = schtasksCreateArgs(monthly);
      expect(args.sublist(4, 8), ['/SC', 'MONTHLY', '/D', '1']);
      expect(args.last, r'"C:\Users\Me Too\flutter-clean-all.bat" --yes');
    });

    test('install, status, uninstall', () {
      installSchedule(
        weekly(),
        sb.context(os: HostOs.windows),
        dryRun: false,
        run: fake.call,
      );
      expect(fake.task, isTrue);
      scheduleStatus(sb.context(os: HostOs.windows), run: fake.call);
      expect(sb.out.toString(), contains('Next Run Time:'));
      uninstallSchedule(
        sb.context(os: HostOs.windows),
        dryRun: false,
        run: fake.call,
      );
      expect(fake.task, isFalse);
      uninstallSchedule(
        sb.context(os: HostOs.windows),
        dryRun: false,
        run: fake.call,
      );
      expect(sb.out.toString(), contains('nothing to do'));
    });
  });

  group('Linux (cron)', () {
    test('adds a marked block, keeps other entries, removes it again', () {
      fake.crontab = '0 1 * * * backup.sh\n';
      installSchedule(
        weekly(),
        sb.context(os: HostOs.linux),
        dryRun: false,
        run: fake.call,
      );
      expect(
        fake.crontab,
        startsWith(
          '0 1 * * * backup.sh\n\n$cronBegin\n# every Sunday at 10:00\n',
        ),
      );
      expect(
        fake.crontab,
        contains(
          '0 10 * * 0 /opt/bin/flutter-clean-all --yes --quiet --older-than 30d >/dev/null 2>&1',
        ),
      );

      // Reinstalling replaces the block instead of adding another.
      installSchedule(
        weekly(),
        sb.context(os: HostOs.linux),
        dryRun: false,
        run: fake.call,
      );
      expect(cronBegin.allMatches(fake.crontab!).length, 1);

      scheduleStatus(sb.context(os: HostOs.linux), run: fake.call);
      expect(sb.out.toString(), contains('Schedule: every Sunday at 10:00'));

      uninstallSchedule(
        sb.context(os: HostOs.linux),
        dryRun: false,
        run: fake.call,
      );
      expect(fake.crontab, '0 1 * * * backup.sh\n');
    });

    test('works with no crontab yet', () {
      installSchedule(
        weekly(),
        sb.context(os: HostOs.linux),
        dryRun: false,
        run: fake.call,
      );
      expect(fake.crontab, startsWith(cronBegin));
    });
  });

  group('schedule command', () {
    test('validates run options before installing', () async {
      expect(
        await sb.run(['schedule', 'install', '-n', '--', '--olderthan', '3d']),
        ExitCode.usage,
      );
      expect(sb.err.toString(), contains('run option'));
    });

    test('unknown action', () async {
      expect(await sb.run(['schedule', 'start']), ExitCode.usage);
    });
  });
}
