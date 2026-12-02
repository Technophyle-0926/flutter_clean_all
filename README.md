# flutter-clean-all

Run `flutter clean` on every Flutter project under your folders and reclaim disk space.

Projects are found on every run (any folder whose `pubspec.yaml` depends on the Flutter SDK), so new projects are picked up automatically.

```text
$ flutter-clean-all -n
=== flutter-clean-all (dry run) — 2026-12-02 10:55:03 ===
  would clean 1.2 GB     ~/Dev/Work/client-app
  would clean 640.3 MB   ~/Dev/Personal/side_project
  excluded    -          ~/Dev/Personal/current_thing
--- 41 Flutter projects: 2 to clean, 38 already clean, 1 excluded — would free ~1.8 GB
```

## Features

- **Dry run** (`-n`) and **inventory** (`-l`), so you can see what would happen before anything changes.
- **Confirmation prompt** before cleaning when run at a terminal. `-y` skips it, and scheduled runs (no terminal) don't prompt.
- **Exclusions** (`-x`) by folder path, or by part of a project name. `-x .` skips the project you're in.
- **FVM aware.** FVM projects are cleaned with their pinned SDK. `fvm` itself is never called, because it can stop and wait for input when a version is missing.
- **Never hangs.** Each `flutter clean` is stopped after `--timeout` seconds (180 by default).
- **Fallback.** If `flutter clean` fails, `build/` and `.dart_tool/` are deleted directly (`--no-fallback` turns this off).
- **Skips tiny projects.** Projects with less than `--min-size` to reclaim (1 MB by default) aren't worth a fresh `pub get`.
- **Safe to interrupt.** Ctrl-C stops after the current project and still prints a summary. A lock file stops two runs from overlapping.
- **Config file**, `--json` output, a log file, colors (`NO_COLOR` is respected), `--quiet`/`--verbose`, and zsh/bash completion.

## Install

Requires the Dart SDK (included with Flutter).

```sh
git clone https://github.com/Technophyle-0926/flutter_clean_all.git
cd flutter_clean_all
dart pub get
dart compile exe bin/flutter_clean_all.dart -o ~/.local/bin/flutter-clean-all
```

Or run it from source with `dart pub global activate --source path .`

## Usage

```text
flutter-clean-all [options] [folder ...]
flutter-clean-all config <init|show|path>
flutter-clean-all completion <zsh|bash>
```

Folders default to `roots` in the config file, or to the current folder if none are set. Options can go before or after the folders. Run `flutter-clean-all --help` for every option.

| Example | What it does |
|---|---|
| `flutter-clean-all -n` | Preview what would be cleaned |
| `flutter-clean-all` | Clean everything under your roots (asks first) |
| `flutter-clean-all -y ~/Dev/Work` | Clean one folder without asking |
| `flutter-clean-all -x . -x my_app` | Skip the current project and paths containing "my_app" |
| `flutter-clean-all -l --json` | Inventory of projects as JSON |

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Success, or nothing to do |
| 1 | One or more projects failed to clean |
| 2 | Usage or config error |
| 3 | Another run is already in progress |
| 130 | Interrupted (Ctrl-C) |

## Configuration

```sh
flutter-clean-all config init ~/Dev/Personal ~/Dev/Work   # create the config with these roots
flutter-clean-all config show                             # show the settings in effect and where each comes from
```

The config file is `~/.config/flutter-clean-all/config.yaml` (`%APPDATA%\flutter-clean-all\config.yaml` on Windows):

```yaml
roots:
  - ~/Dev/Personal
  - ~/Dev/Work
exclude: []          # folder paths, or parts of project paths
min_size: 1MB
timeout: 180
fallback: true
# flutter: ~/flutter # flutter executable or SDK folder; default: found on PATH
# log_file: false    # or a path
```

Settings are applied in this order, with later ones winning: built-in defaults, then the config file, then environment variables (`FLUTTER_CLEAN_ALL_ROOTS`, `FLUTTER_CLEAN_ALL_CONFIG`), then command-line flags. `-x` adds to the config's `exclude` list instead of replacing it.

## Shell completion

```sh
# ~/.zshrc (needs compinit)
source <(flutter-clean-all completion zsh)

# ~/.bashrc
source <(flutter-clean-all completion bash)
```

## Development

```sh
dart pub get
dart analyze
dart test
```

When you bump `version` in `pubspec.yaml`, update `lib/src/version.dart` too. A test fails if the two don't match.
