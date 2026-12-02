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
