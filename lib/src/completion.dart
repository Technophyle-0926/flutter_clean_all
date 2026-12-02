import 'package:args/args.dart';

import 'version.dart';

/// Shells `completion` can generate a script for.
const supportedShells = ['zsh', 'bash', 'fish', 'powershell'];

const _subcommands = {
  'config': 'Create, show or locate the config file',
  'completion': 'Print, install or uninstall shell completion',
  'schedule': 'Run automatically on a schedule',
};
const _configActions = ['init', 'show', 'path'];
const _completionActions = [...supportedShells, 'install', 'uninstall'];
const _scheduleActions = ['install', 'status', 'uninstall'];

/// Options whose value is a folder or a file, for path completion.
const _folderValues = {'exclude'};
const _fileValues = {'flutter', 'log-file'};

/// zsh value hints for options that take an argument.
const _zshValues = {
  'exclude': ':name or folder:_files -/',
  'older-than': ':age (e.g. 12h, 30d, 2w):',
  'min-size': ':size (e.g. 500KB, 1MB, 2GB):',
  'timeout': ':seconds:',
  'flutter': ':flutter executable or SDK folder:_files',
  'log-file': ':log file:_files',
};

/// First sentence of an option's help, used as its completion description.
String describe(String? help) => (help ?? '')
    .split(RegExp(r'\. |\('))
    .first
    .trim()
    .replaceAll(RegExp(r'\.$'), '');

/// Every option as (long spelling, short spelling or null, description, takes a value).
Iterable<({String long, String? short, String desc, bool value})> _options(
  ArgParser parser,
) sync* {
  for (final o in parser.options.values) {
    yield (
      long: o.name,
      short: o.abbr,
      desc: describe(o.help),
      value: !o.isFlag,
    );
    if (o.isFlag && o.negatable == true) {
      yield (
        long: 'no-${o.name}',
        short: null,
        desc: 'Turn off --${o.name}',
        value: false,
      );
    }
  }
}

String completionScript(String shell, ArgParser parser) => switch (shell) {
  'zsh' => zshCompletion(parser),
  'bash' => bashCompletion(parser),
  'fish' => fishCompletion(parser),
  'powershell' => powershellCompletion(parser),
  _ => throw ArgumentError.value(shell, 'shell'),
};

// --- zsh ---------------------------------------------------------------------

String zshCompletion(ArgParser parser) {
  String clean(String s) => s.replaceAll(RegExp(r"[\[\]':]"), '');
  final specs = <String>[];
  for (final o in parser.options.values) {
    final desc = clean(describe(o.help));
    final value = o.isFlag ? '' : (_zshValues[o.name] ?? ':value:');
    if (o.abbr != null) {
      final prefix = o.isMultiple ? '*' : "'(-${o.abbr} --${o.name})'";
      specs.add("$prefix{-${o.abbr},--${o.name}}'[$desc]$value'");
    } else {
      specs.add("'--${o.name}[$desc]$value'");
    }
    if (o.isFlag && o.negatable == true) {
      specs.add("'--no-${o.name}[Turn off --${o.name}]'");
    }
  }
  final commands = _subcommands.entries
      .map((e) => '${e.key}\\:"${e.value}"')
      .join(' ');
  return '''
#compdef $executableName
# zsh completion for $executableName.
# Set up with: $executableName completion install zsh

_flutter_clean_all() {
  if (( CURRENT == 2 )) && [[ \${words[CURRENT]} != -* ]]; then
    _alternative 'commands:command:(($commands))' 'folders:root folder:_files -/'
    return
  fi
  case \${words[2]} in
    config) _arguments '2:action:(${_configActions.join(' ')})' '--force[Overwrite an existing config]' '*:root folder:_files -/'; return ;;
    completion) _arguments '2:shell or action:(${_completionActions.join(' ')})' '3:shell:(${supportedShells.join(' ')})' '--dry-run[Only show what would change]'; return ;;
    schedule) _arguments '2:action:(${_scheduleActions.join(' ')})' '--every[How often]:frequency:(daily weekly monthly)' '--day[Day for weekly runs]:day:(sun mon tue wed thu fri sat)' '--at[Time, 24-hour]:time (HH\\:MM):' '--dry-run[Only show what would change]'; return ;;
  esac
  _arguments -s \\
    ${specs.join(' \\\n    ')} \\
    '*:root folder:_files -/'
}

if [ "\$funcstack[1]" = "_flutter_clean_all" ]; then
  _flutter_clean_all "\$@"
else
  compdef _flutter_clean_all $executableName
fi
''';
}

// --- bash --------------------------------------------------------------------

String bashCompletion(ArgParser parser) {
  final words = [
    for (final o in _options(parser)) ...[
      '--${o.long}',
      if (o.short != null) '-${o.short}',
    ],
  ];
  List<String> spellings(bool Function(String long) test) => [
    for (final o in _options(parser).where((o) => o.value && test(o.long))) ...[
      '--${o.long}',
      if (o.short != null) '-${o.short}',
    ],
  ];
  final folderFlags = spellings(_folderValues.contains).join('|');
  final fileFlags = spellings(_fileValues.contains).join('|');
  final otherValueFlags = spellings(
    (l) => !_folderValues.contains(l) && !_fileValues.contains(l),
  ).join('|');
  return '''
# bash completion for $executableName.
# Set up with: $executableName completion install bash

_flutter_clean_all() {
  local cur="\${COMP_WORDS[COMP_CWORD]}" prev="\${COMP_WORDS[COMP_CWORD-1]}"
  COMPREPLY=()
  case "\$prev" in
    $folderFlags) COMPREPLY=(\$(compgen -d -- "\$cur")); return ;;
    $fileFlags) COMPREPLY=(\$(compgen -f -- "\$cur")); return ;;
    $otherValueFlags) return ;;
  esac
  case "\${COMP_WORDS[1]}" in
    config)
      [[ \$COMP_CWORD -eq 2 ]] && COMPREPLY=(\$(compgen -W "${_configActions.join(' ')}" -- "\$cur"))
      return ;;
    completion)
      if [[ \$COMP_CWORD -eq 2 ]]; then
        COMPREPLY=(\$(compgen -W "${_completionActions.join(' ')}" -- "\$cur"))
      elif [[ \$COMP_CWORD -eq 3 ]]; then
        COMPREPLY=(\$(compgen -W "${supportedShells.join(' ')} --dry-run" -- "\$cur"))
      fi
      return ;;
    schedule)
      if [[ \$COMP_CWORD -eq 2 ]]; then
        COMPREPLY=(\$(compgen -W "${_scheduleActions.join(' ')}" -- "\$cur"))
      else
        case "\$prev" in
          --every) COMPREPLY=(\$(compgen -W "daily weekly monthly" -- "\$cur")) ;;
          --day) COMPREPLY=(\$(compgen -W "sun mon tue wed thu fri sat" -- "\$cur")) ;;
          --at) ;;
          *) COMPREPLY=(\$(compgen -W "--every --day --at --dry-run" -- "\$cur")) ;;
        esac
      fi
      return ;;
  esac
  if [[ "\$cur" == -* ]]; then
    COMPREPLY=(\$(compgen -W "${words.join(' ')}" -- "\$cur"))
  else
    COMPREPLY=(\$(compgen -d -- "\$cur"))
    [[ \$COMP_CWORD -eq 1 ]] && COMPREPLY+=(\$(compgen -W "${_subcommands.keys.join(' ')}" -- "\$cur"))
  fi
}
complete -o filenames -F _flutter_clean_all $executableName
''';
}

// --- fish --------------------------------------------------------------------

String fishCompletion(ArgParser parser) {
  String q(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";
  const c = 'complete -c $executableName';
  final lines = <String>[
    '# fish completion for $executableName.',
    '# Set up with: $executableName completion install fish',
    '',
    for (final e in _subcommands.entries)
      '$c -n __fish_use_subcommand -a ${e.key} -d ${q(e.value)}',
    "$c -n '__fish_seen_subcommand_from config' -f -a ${q(_configActions.join(' '))}",
    "$c -n '__fish_seen_subcommand_from completion' -f -a ${q(_completionActions.join(' '))}",
    "$c -n '__fish_seen_subcommand_from schedule' -f -a ${q(_scheduleActions.join(' '))}",
    '',
    for (final o in _options(parser))
      [
        c,
        if (o.short != null) '-s ${o.short}',
        '-l ${o.long}',
        if (_folderValues.contains(o.long))
          "-x -a '(__fish_complete_directories)'"
        else if (_fileValues.contains(o.long))
          '-r -F'
        else if (o.value)
          '-x',
        '-d ${q(o.desc)}',
      ].join(' '),
  ];
  return '${lines.join('\n')}\n';
}

// --- PowerShell --------------------------------------------------------------

String powershellCompletion(ArgParser parser) {
  String q(String s) => "'${s.replaceAll("'", "''")}'";
  final options = _options(parser)
      .map((o) => '        @(${q('--${o.long}')}, ${q(o.desc)})')
      .join(',\n');
  final shorts = _options(parser)
      .where((o) => o.short != null)
      .map((o) => '        @(${q('-${o.short}')}, ${q(o.desc)})')
      .join(',\n');
  return '''
# PowerShell completion for $executableName.
# Set up with: $executableName completion install powershell

Register-ArgumentCompleter -Native -CommandName '$executableName', '$executableName.bat', '$executableName.exe' -ScriptBlock {
    param(\$wordToComplete, \$commandAst, \$cursorPosition)
    \$words = @(\$commandAst.CommandElements | ForEach-Object { \$_.ToString() })
    # Index of the word being completed (a new, empty word is one past the end).
    \$index = if (\$wordToComplete) { \$words.Count - 1 } else { \$words.Count }
    \$subcommands = @{
        'config'     = @(${_configActions.map(q).join(', ')})
        'completion' = @(${_completionActions.map(q).join(', ')})
        'schedule'   = @(${_scheduleActions.map(q).join(', ')})
    }
    \$options = @(
$options,
$shorts
    )
    function Out-Completion(\$text, \$type, \$tip) {
        [System.Management.Automation.CompletionResult]::new(\$text, \$text, \$type, \$tip)
    }

    if (\$index -ge 2 -and \$subcommands.ContainsKey(\$words[1])) {
        if (\$index -eq 2) {
            \$subcommands[\$words[1]] | Where-Object { \$_ -like "\$wordToComplete*" } |
                ForEach-Object { Out-Completion \$_ 'ParameterValue' \$_ }
        }
        return
    }
    if (\$wordToComplete.StartsWith('-')) {
        \$options | Where-Object { \$_[0] -like "\$wordToComplete*" } |
            ForEach-Object { Out-Completion \$_[0] 'ParameterName' \$_[1] }
        return
    }
    if (\$index -eq 1) {
        \$subcommands.Keys | Sort-Object | Where-Object { \$_ -like "\$wordToComplete*" } |
            ForEach-Object { Out-Completion \$_ 'Command' \$_ }
    }
    # Returning nothing else lets PowerShell complete folder names.
}
''';
}
