# flutter-clean-all

[![CI](https://github.com/Technophyle-0926/flutter_clean_all/actions/workflows/ci.yml/badge.svg)](https://github.com/Technophyle-0926/flutter_clean_all/actions/workflows/ci.yml)

Run `flutter clean` on every Flutter project under your folders and reclaim disk space.

Projects are found on every run (any folder whose `pubspec.yaml` depends on the Flutter SDK), so new projects are picked up automatically.

```text
$ flutter-clean-all -n
=== flutter-clean-all (dry run) — 2026-12-02 10:55:03 ===
  would clean 1.2 GB     ~/Projects/client-app
  would clean 640.3 MB   ~/Projects/side_project
  excluded    -          ~/Projects/current_thing
--- 41 Flutter projects: 2 to clean, 38 already clean, 1 excluded — would free ~1.8 GB
```

## Features

- **Dry run** (`-n`) and **inventory** (`-l`), so you can see what would happen before anything changes.
- **Confirmation prompt** before cleaning when run at a terminal. `-y` skips it, and scheduled runs (no terminal) don't prompt.
- **Exclusions** (`-x`) by folder path, or by part of a project name. `-x .` skips the project you're in.
- **FVM aware.** FVM projects are cleaned with their pinned SDK. `fvm` itself is never called, because it can stop and wait for input when a version is missing.
- **Never hangs.** Each `flutter clean` is stopped after `--timeout` seconds (180 by default).
- **Fallback.** If `flutter clean` fails, `build/` and `.dart_tool/` are deleted directly (`--no-fallback` turns this off).
- **Deep clean** (`--deep`) also removes `ios/Pods`, `macos/Pods`, `android/.gradle` and `android/app/.cxx`, which `flutter clean` leaves behind. They're rebuilt by the next build, which then takes longer.
- **Leave active projects alone** (`--older-than 30d`). Only projects that haven't been used for that long are cleaned.
- **Skips tiny projects.** Projects with less than `--min-size` to reclaim (1 MB by default) aren't worth a fresh `pub get`.
- **Safe to interrupt.** Ctrl-C stops after the current project and still prints a summary. A lock file stops two runs from overlapping.
- **Config file**, `--json` output, a log file, colors (`NO_COLOR` is respected), and `--quiet`/`--verbose`.
- **Tab completion** for zsh, bash, fish and PowerShell, set up with one command.
- **Runs on a schedule** (`schedule install`) using launchd, Task Scheduler or cron.
- **Works on macOS, Windows and Linux.**

## Install

You need the Dart SDK, which comes with Flutter. The same steps work on macOS (Intel or Apple Silicon), Windows and Linux.

### From GitHub (any OS)

```sh
dart pub global activate --source git https://github.com/Technophyle-0926/flutter_clean_all.git
```

This installs `flutter-clean-all` into Dart's global bin folder:
- macOS/Linux: `~/.pub-cache/bin`
- Windows: `%LOCALAPPDATA%\Pub\Cache\bin`

That folder must be on your `PATH`. Dart prints a warning if it isn't. Run the same command again to update.

### Download a release

Each [release](https://github.com/Technophyle-0926/flutter_clean_all/releases) has ready-to-run binaries for Linux (x64), macOS (Apple Silicon) and Windows (x64), plus a `SHA256SUMS.txt`. Unpack the binary into a folder on your `PATH`. On macOS, the first run may be blocked because the binary isn't notarized; allow it with `xattr -d com.apple.quarantine flutter-clean-all`. On an Intel Mac, use one of the other install methods.

### As a native binary (starts faster)

```sh
git clone https://github.com/Technophyle-0926/flutter_clean_all.git
cd flutter_clean_all
dart pub get
dart compile exe bin/flutter_clean_all.dart -o ~/.local/bin/flutter-clean-all       # macOS/Linux
dart compile exe bin/flutter_clean_all.dart -o $env:LOCALAPPDATA\Programs\flutter-clean-all\flutter-clean-all.exe   # Windows (PowerShell)
```

On Windows, add `%LOCALAPPDATA%\Programs\flutter-clean-all` to your user `PATH` (Settings → System → About → Advanced system settings → Environment Variables).

### After installing

```sh
flutter-clean-all config init ~/Projects    # tell it where your projects are
flutter-clean-all completion install   # optional: Tab completion for your shell
```

## Usage

```text
flutter-clean-all [options] [folder ...]
flutter-clean-all config <init|show|path>
flutter-clean-all completion <install|uninstall> [shell]
flutter-clean-all completion <zsh|bash|fish|powershell>
```

Folders default to `roots` in the config file, or to the current folder if none are set. Options can go before or after the folders. Run `flutter-clean-all --help` for every option.

| Example | What it does |
|---|---|
| `flutter-clean-all -n` | Preview what would be cleaned |
| `flutter-clean-all` | Clean everything under your roots (asks first) |
| `flutter-clean-all -y ~/Projects/work` | Clean one folder without asking |
| `flutter-clean-all -x . -x my_app` | Skip the current project and paths containing "my_app" |
| `flutter-clean-all -l --json` | Inventory of projects as JSON |
| `flutter-clean-all --older-than 30d` | Clean only projects unused for 30 days |
| `flutter-clean-all --deep -n` | Preview a deep clean (Pods, Gradle caches too) |

A project counts as **used** when it last had a `pub get`, a build, a `pubspec.yaml` change or git activity. Copying or restoring a folder also resets those dates, so freshly copied projects count as recently used.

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
flutter-clean-all config init ~/Projects ~/Work           # create the config with these roots
flutter-clean-all config show                             # show the settings in effect and where each comes from
```

The config file is `~/.config/flutter-clean-all/config.yaml` (`%APPDATA%\flutter-clean-all\config.yaml` on Windows):

```yaml
roots:
  - ~/Projects
  - ~/Work
exclude: []          # folder paths, or parts of project paths
min_size: 1MB
timeout: 180
fallback: true
deep: false          # also delete Pods / Gradle / .cxx caches
older_than: false    # or e.g. 30d, 2w, 12h
# flutter: ~/flutter # flutter executable or SDK folder; default: found on PATH
# log_file: false    # or a path
```

Settings are applied in this order, with later ones winning: built-in defaults, then the config file, then environment variables (`FLUTTER_CLEAN_ALL_ROOTS`, `FLUTTER_CLEAN_ALL_CONFIG`), then command-line flags. `-x` adds to the config's `exclude` list instead of replacing it.

## Run it on a schedule

```sh
flutter-clean-all schedule install                       # every Sunday at 10:00, cleaning projects unused for 30 days
flutter-clean-all schedule install --every daily --at 21:00 -- --older-than 14d --deep
flutter-clean-all schedule status
flutter-clean-all schedule uninstall
```

Each OS's own scheduler is used:

| OS | Scheduler | What is created |
|---|---|---|
| macOS | launchd | `~/Library/LaunchAgents/dev.flutter-clean-all.plist` |
| Windows | Task Scheduler | a task named `flutter-clean-all` |
| Linux | cron | a marked block in your crontab |

How scheduled runs behave:
- Each run uses `--yes --quiet` plus the options after `--`. The default is `--older-than 30d`, so projects you're working on are left alone.
- Results go to the normal log file.
- On macOS and Windows, a run missed while the computer was asleep or off happens the next time it's awake.
- Options after `--` are checked when you install, so a typo can't break a run that happens later in the background.
- `--dry-run` shows what `install` or `uninstall` would change.

## Shell completion

```sh
flutter-clean-all completion install            # detects your shell
flutter-clean-all completion install fish       # or name it: zsh, bash, fish, powershell
flutter-clean-all completion install --dry-run  # show what it would change
flutter-clean-all completion uninstall          # undo
```

What `install` does:
- **zsh, bash and PowerShell:** it saves the completion script in a data folder and adds a short block, marked `# >>> flutter-clean-all completion >>>`, to the shell's startup file (`~/.zshrc`, `~/.bashrc` or your PowerShell profile). It backs up that file first, to `<file>.flutter-clean-all.bak`. For zsh, the block also turns on zsh's completion system (`compinit`) if nothing else has.
- **fish:** it only writes `~/.config/fish/completions/flutter-clean-all.fish`. No startup file is changed.

Running `install` again updates the script without adding a second block. Run it again after upgrading, so the completion knows about new options.

To set it up by hand instead: `source <(flutter-clean-all completion zsh)` in `~/.zshrc`, or `flutter-clean-all completion powershell | Out-String | Invoke-Expression` in your PowerShell profile.

## Development

```sh
dart pub get
dart analyze
dart test
```

When you bump `version` in `pubspec.yaml`, update `lib/src/version.dart` too. A test fails if the two don't match.
