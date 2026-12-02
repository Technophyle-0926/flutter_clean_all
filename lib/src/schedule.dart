import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_paths.dart';
import 'completion_install.dart' show withBlock, withoutBlock;
import 'context.dart';
import 'version.dart';

/// Runs a program and waits for it. Replaced in tests.
typedef ProcessRunner = ProcessResult Function(String exe, List<String> args);

ProcessResult systemRunner(String exe, List<String> args) =>
    Process.runSync(exe, args);

/// launchd label (macOS) and Task Scheduler task name (Windows).
const launchdLabel = 'dev.flutter-clean-all';
const windowsTaskName = executableName;
const cronBegin = '# >>> $executableName schedule >>>';
const cronEnd = '# <<< $executableName schedule <<<';

/// Options each scheduled run gets when none are given: leave projects used
/// in the last 30 days alone.
const defaultRunArgs = ['--older-than', '30d'];

const _days = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
const _dayNames = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

class ScheduleException implements Exception {
  ScheduleException(this.message);
  final String message;
  @override
  String toString() => message;
}

enum Frequency { daily, weekly, monthly }

class Schedule {
  Schedule({
    required this.frequency,
    required this.weekday,
    required this.hour,
    required this.minute,
    required this.command,
  });

  /// Parses the `schedule install` options.
  factory Schedule.parse({
    required String every,
    required String day,
    required String at,
    required List<String> command,
  }) {
    final frequency = Frequency.values
        .where((f) => f.name == every.toLowerCase())
        .firstOrNull;
    if (frequency == null) {
      throw ScheduleException(
        '--every must be daily, weekly or monthly (got "$every")',
      );
    }
    final weekday = _days.indexOf(
      day.toLowerCase().substring(0, day.length.clamp(0, 3)),
    );
    if (weekday == -1 || day.length < 3) {
      throw ScheduleException('--day must be one of ${_days.join(', ')}');
    }
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(at.trim());
    final hour = m == null ? -1 : int.parse(m[1]!);
    final minute = m == null ? -1 : int.parse(m[2]!);
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      throw ScheduleException(
        '--at must be a 24-hour time like 10:00 or 21:30',
      );
    }
    return Schedule(
      frequency: frequency,
      weekday: weekday,
      hour: hour,
      minute: minute,
      command: command,
    );
  }

  final Frequency frequency;

  /// 0 = Sunday. Only used for weekly schedules.
  final int weekday;
  final int hour;
  final int minute;

  /// The executable followed by its arguments.
  final List<String> command;

  String get time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  String describe() => switch (frequency) {
    Frequency.daily => 'every day at $time',
    Frequency.weekly => 'every ${_dayNames[weekday]} at $time',
    Frequency.monthly => 'on the 1st of every month at $time',
  };
}

/// The installed `flutter-clean-all` to schedule: the running binary if it is
/// one, otherwise the first match on PATH (e.g. the `dart pub global` wrapper).
String? findExecutable(Context ctx) {
  final self = Platform.resolvedExecutable;
  if (p.basenameWithoutExtension(self) == executableName) return self;
  final names = ctx.isWindows
      ? ['$executableName.exe', '$executableName.bat']
      : [executableName];
  for (final dir in (ctx.environment['PATH'] ?? '').split(
    ctx.isWindows ? ';' : ':',
  )) {
    if (dir.isEmpty) continue;
    for (final name in names) {
      final candidate = p.join(dir, name);
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return null;
}

String _xml(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

String _sh(String s) => RegExp(r'^[\w@%+=:,./-]+$').hasMatch(s)
    ? s
    : "'${s.replaceAll("'", r"'\''")}'";

String _win(String s) => s.contains(' ') ? '"$s"' : s;

// --- macOS: launchd ----------------------------------------------------------

String launchdPlistPath(Context ctx) =>
    p.join(ctx.home, 'Library', 'LaunchAgents', '$launchdLabel.plist');

String launchdPlist(Schedule s, String outputLog) {
  final interval = <String, int>{
    if (s.frequency == Frequency.weekly) 'Weekday': s.weekday,
    if (s.frequency == Frequency.monthly) 'Day': 1,
    'Hour': s.hour,
    'Minute': s.minute,
  };
  return '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- $executableName schedule: ${s.describe()} -->
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$launchdLabel</string>
  <key>ProgramArguments</key>
  <array>
${s.command.map((a) => '    <string>${_xml(a)}</string>').join('\n')}
  </array>
  <key>StartCalendarInterval</key>
  <dict>
${interval.entries.map((e) => '    <key>${e.key}</key>\n    <integer>${e.value}</integer>').join('\n')}
  </dict>
  <key>StandardOutPath</key>
  <string>${_xml(outputLog)}</string>
  <key>StandardErrorPath</key>
  <string>${_xml(outputLog)}</string>
  <key>ProcessType</key>
  <string>Background</string>
  <key>LowPriorityIO</key>
  <true/>
  <key>Nice</key>
  <integer>10</integer>
</dict>
</plist>
''';
}

// --- Windows: Task Scheduler -------------------------------------------------

List<String> schtasksCreateArgs(Schedule s) => [
  '/Create',
  '/F',
  '/TN',
  windowsTaskName,
  '/SC',
  s.frequency.name.toUpperCase(),
  if (s.frequency == Frequency.weekly) ...[
    '/D',
    _days[s.weekday].toUpperCase(),
  ],
  if (s.frequency == Frequency.monthly) ...['/D', '1'],
  '/ST',
  s.time,
  '/TR',
  s.command.map(_win).join(' '),
];

// --- Linux: cron -------------------------------------------------------------

List<String> cronBlock(Schedule s) {
  final dom = s.frequency == Frequency.monthly ? '1' : '*';
  final dow = s.frequency == Frequency.weekly ? '${s.weekday}' : '*';
  return [
    '# ${s.describe()}',
    '${s.minute} ${s.hour} $dom * $dow ${s.command.map(_sh).join(' ')} >/dev/null 2>&1',
  ];
}

String _crontab(ProcessRunner run) {
  final r = run('crontab', ['-l']);
  return r.exitCode == 0 ? '${r.stdout}' : ''; // exit 1 = no crontab yet
}

void _setCrontab(String content, Context ctx, ProcessRunner run) {
  final tmp = File(p.join(ctx.tempDir, '$executableName.crontab'))
    ..writeAsStringSync(content);
  try {
    final r = run('crontab', [tmp.path]);
    if (r.exitCode != 0) {
      throw ScheduleException('crontab failed: ${'${r.stderr}'.trim()}');
    }
  } finally {
    tmp.deleteSync();
  }
}

// --- Install / uninstall / status --------------------------------------------

String _check(ProcessResult r, String what) {
  if (r.exitCode != 0) {
    throw ScheduleException('$what failed: ${'${r.stderr}${r.stdout}'.trim()}');
  }
  return '${r.stdout}';
}

String _uid(ProcessRunner run) => _check(run('id', ['-u']), 'id -u').trim();

int installSchedule(
  Schedule s,
  Context ctx, {
  required bool dryRun,
  ProcessRunner run = systemRunner,
}) {
  final out = ctx.out;
  final would = dryRun ? 'Would' : '';
  String say(String verb) => dryRun ? '$would ${verb.toLowerCase()}' : verb;

  switch (ctx.os) {
    case HostOs.macos:
      final plist = launchdPlistPath(ctx);
      final log = p.join(
        ctx.home,
        'Library',
        'Logs',
        '$executableName.scheduled.log',
      );
      out.writeln('${say('Write')} ${displayPath(plist, ctx)}');
      if (!dryRun) {
        File(plist)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(launchdPlist(s, log));
        final uid = _uid(run);
        run('launchctl', ['bootout', 'gui/$uid/$launchdLabel']); // if loaded
        _check(
          run('launchctl', ['bootstrap', 'gui/$uid', plist]),
          'launchctl bootstrap',
        );
      }
      out.writeln(
        '${say('Load')} it into launchd (runs even if you are not in a terminal)',
      );
    case HostOs.windows:
      final args = schtasksCreateArgs(s);
      out.writeln(
        '${say('Create')} the Task Scheduler task "$windowsTaskName"',
      );
      if (dryRun) out.writeln('  schtasks ${args.join(' ')}');
      if (!dryRun) _check(run('schtasks', args), 'schtasks /Create');
    case HostOs.linux:
      out.writeln('${say('Add')} a $executableName block to your crontab');
      if (!dryRun) {
        _setCrontab(
          withBlock(
            _crontab(run),
            cronBlock(s),
            begin: cronBegin,
            end: cronEnd,
          ),
          ctx,
          run,
        );
      }
  }
  out.writeln('Schedule: ${s.describe()}');
  out.writeln('Each run: ${s.command.join(' ')}');
  if (!dryRun) {
    out.writeln(
      'Done. Results go to the log (see "$executableName --help", Files). '
      'Check it with "$executableName schedule status".',
    );
  }
  return 0;
}

int uninstallSchedule(
  Context ctx, {
  required bool dryRun,
  ProcessRunner run = systemRunner,
}) {
  final out = ctx.out;
  switch (ctx.os) {
    case HostOs.macos:
      final plist = File(launchdPlistPath(ctx));
      if (!plist.existsSync()) {
        out.writeln('No schedule is installed; nothing to do');
        return 0;
      }
      if (!dryRun) {
        run('launchctl', ['bootout', 'gui/${_uid(run)}/$launchdLabel']);
        plist.deleteSync();
      }
      out.writeln(
        '${dryRun ? 'Would remove' : 'Removed'} the schedule '
        '(${displayPath(plist.path, ctx)})',
      );
    case HostOs.windows:
      if (run('schtasks', ['/Query', '/TN', windowsTaskName]).exitCode != 0) {
        out.writeln('No schedule is installed; nothing to do');
        return 0;
      }
      if (!dryRun) {
        _check(
          run('schtasks', ['/Delete', '/TN', windowsTaskName, '/F']),
          'schtasks /Delete',
        );
      }
      out.writeln(
        '${dryRun ? 'Would remove' : 'Removed'} the task "$windowsTaskName"',
      );
    case HostOs.linux:
      final before = _crontab(run);
      final after = withoutBlock(before, begin: cronBegin, end: cronEnd);
      if (after == before) {
        out.writeln('No schedule is installed; nothing to do');
        return 0;
      }
      if (!dryRun) _setCrontab(after, ctx, run);
      out.writeln('${dryRun ? 'Would remove' : 'Removed'} the crontab entry');
  }
  return 0;
}

int scheduleStatus(Context ctx, {ProcessRunner run = systemRunner}) {
  final out = ctx.out;
  switch (ctx.os) {
    case HostOs.macos:
      final plist = File(launchdPlistPath(ctx));
      if (!plist.existsSync()) {
        out.writeln(
          'No schedule is installed. Add one with "$executableName schedule install".',
        );
        return 0;
      }
      final text = plist.readAsStringSync();
      final when = RegExp('<!-- $executableName schedule: (.*) -->')
          .firstMatch(text)?[1];
      final args = RegExp(r'<string>(.*?)</string>')
          .allMatches(
            text.substring(
              text.indexOf('ProgramArguments'),
              text.indexOf('</array>'),
            ),
          )
          .map((m) => m[1]!)
          .join(' ');
      final loaded =
          run('launchctl', [
            'print',
            'gui/${_uid(run)}/$launchdLabel',
          ]).exitCode ==
          0;
      out.writeln('Schedule: ${when ?? 'unknown'}');
      out.writeln('Each run: $args');
      out.writeln(
        'launchd:  ${loaded ? 'loaded' : 'NOT loaded (run "schedule install" again)'} '
        '(${displayPath(plist.path, ctx)})',
      );
    case HostOs.windows:
      final r = run('schtasks', [
        '/Query',
        '/TN',
        windowsTaskName,
        '/FO',
        'LIST',
        '/V',
      ]);
      if (r.exitCode != 0) {
        out.writeln(
          'No schedule is installed. Add one with "$executableName schedule install".',
        );
        return 0;
      }
      for (final line in '${r.stdout}'.split(RegExp(r'\r?\n'))) {
        if (RegExp(
          r'^(Next Run Time|Last Run Time|Last Result|Task To Run|Schedule Type|Start Time|Days)\s*:',
        ).hasMatch(line)) {
          out.writeln(line.trim());
        }
      }
    case HostOs.linux:
      final block = _crontab(run);
      final start = block.indexOf(cronBegin);
      if (start == -1) {
        out.writeln(
          'No schedule is installed. Add one with "$executableName schedule install".',
        );
        return 0;
      }
      final lines = block
          .substring(start)
          .split('\n')
          .skip(1)
          .takeWhile((l) => l != cronEnd);
      for (final l in lines) {
        out.writeln(
          l.startsWith('# ') ? 'Schedule: ${l.substring(2)}' : 'crontab:  $l',
        );
      }
  }
  return 0;
}
