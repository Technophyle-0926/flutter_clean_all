## 1.2.0

- `schedule install`, `schedule status` and `schedule uninstall` run the tool automatically with launchd (macOS), Task Scheduler (Windows) or cron (Linux). Options: `--every daily|weekly|monthly`, `--day` and `--at`. Run options go after `--` and default to `--older-than 30d`.
- GitHub Actions: CI on macOS, Windows and Linux. Pushing a version tag builds release binaries for each OS.
- The README and `--help` use neutral example paths.

## 1.1.0

- `--deep`, or `deep: true` in the config, also removes `ios/Pods`, `macos/Pods`, `android/.gradle` and `android/app/.cxx`.
- `--older-than <age>` (e.g. `30d`, `2w`, `12h`), or `older_than` in the config, cleans only projects that haven't been used for that long.
- `completion install` and `completion uninstall` set up Tab completion for zsh, bash, fish or PowerShell, and can be undone. They back up the startup file first and support `--dry-run`.
- New fish and PowerShell completion scripts.
- Windows: name excludes match with either `/` or `\`, and the test suite runs on Windows.
- Install from GitHub on any OS with `dart pub global activate --source git`.

## 1.0.0

Rewrite of the original bash script in Dart.

- Long and short options that work before or after folders. Adds `--help`, `--version`, and "did you mean" suggestions for mistyped options.
- `--list` inventory, plus `--dry-run`.
- Confirmation prompt before cleaning at a terminal (`--yes` skips it).
- Config file (`config init`, `config show`, `config path`) and the `FLUTTER_CLEAN_ALL_ROOTS` and `FLUTTER_CLEAN_ALL_CONFIG` environment variables.
- `--min-size`, `--timeout`, `--[no-]fallback` and `--flutter` are configurable.
- `--quiet`, `--verbose`, `--json` and `--[no-]color` (`NO_COLOR` is respected).
- `--log-file` and `--no-log`.
- Ctrl-C stops cleanly with a summary. A lock file prevents overlapping runs.
- Warns when an exclude matches no project, or every project.
- zsh and bash completion.
- Documented exit codes: 0, 1, 2, 3 and 130.
