import 'package:args/args.dart';

import 'version.dart';

const _subcommands = {
  'config': 'Create, show or locate the config file',
  'completion': 'Print a shell completion script',
};
const _configActions = ['init', 'show', 'path'];
const _shells = ['zsh', 'bash'];

/// Value completers for options that take an argument.
const _zshValues = {
  'exclude': ':name or folder:_files -/',
  'min-size': ':size (e.g. 500KB, 1MB, 2GB):',
  'timeout': ':seconds:',
  'flutter': ':flutter executable or SDK folder:_files',
  'log-file': ':log file:_files',
};

/// First sentence of the help, without characters that break zsh specs.
String _describe(String? help) => (help ?? '')
    .split(RegExp(r'\. |\('))
    .first
    .replaceAll(RegExp(r"[\[\]':.]"), '')
    .trim();

String zshCompletion(ArgParser parser) {
  final specs = <String>[];
  for (final o in parser.options.values) {
    final desc = _describe(o.help);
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
# zsh completion for $executableName. Load it with:
#   source <($executableName completion zsh)

_flutter_clean_all() {
  if (( CURRENT == 2 )) && [[ \${words[CURRENT]} != -* ]]; then
    _alternative 'commands:command:(($commands))' 'folders:root folder:_files -/'
    return
  fi
  case \${words[2]} in
    config) _arguments '2:action:(${_configActions.join(' ')})' '--force[Overwrite an existing config]' '*:root folder:_files -/'; return ;;
    completion) _arguments '2:shell:(${_shells.join(' ')})'; return ;;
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

String bashCompletion(ArgParser parser) {
  final words = <String>[];
  for (final o in parser.options.values) {
    words.add('--${o.name}');
    if (o.isFlag && o.negatable == true) words.add('--no-${o.name}');
    if (o.abbr != null) words.add('-${o.abbr}');
  }
  return '''
# bash completion for $executableName. Load it with:
#   source <($executableName completion bash)

_flutter_clean_all() {
  local cur="\${COMP_WORDS[COMP_CWORD]}" prev="\${COMP_WORDS[COMP_CWORD-1]}"
  COMPREPLY=()
  case "\$prev" in
    -x|--exclude) COMPREPLY=(\$(compgen -d -- "\$cur")); return ;;
    --flutter|--log-file) COMPREPLY=(\$(compgen -f -- "\$cur")); return ;;
    --min-size|--timeout) return ;;
  esac
  if [[ \$COMP_CWORD -eq 2 ]]; then
    case "\${COMP_WORDS[1]}" in
      config) COMPREPLY=(\$(compgen -W "${_configActions.join(' ')}" -- "\$cur")); return ;;
      completion) COMPREPLY=(\$(compgen -W "${_shells.join(' ')}" -- "\$cur")); return ;;
    esac
  fi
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
