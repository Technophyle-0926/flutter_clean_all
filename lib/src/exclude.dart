import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_paths.dart';
import 'context.dart';

/// One `-x` / `exclude` rule.
sealed class ExcludeRule {
  ExcludeRule(this.raw);

  /// The text the user typed.
  final String raw;

  /// An existing folder becomes a path rule; anything else a name rule.
  factory ExcludeRule.parse(String raw, Context ctx) {
    final expanded = expandHome(raw, ctx);
    if (Directory(expanded).existsSync()) return PathRule(raw, expanded);
    return NameRule(raw);
  }

  bool matches(String project, Context ctx);
}

/// Excludes the folder itself, every project inside it, and the project that
/// contains it (so `-x .` works from any subfolder of a project).
class PathRule extends ExcludeRule {
  PathRule(super.raw, this.path);

  final String path;

  @override
  bool matches(String project, Context ctx) =>
      p.equals(project, path) ||
      p.isWithin(path, project) ||
      p.isWithin(project, path);
}

/// Case-insensitive part of the project path (relative to the home folder).
class NameRule extends ExcludeRule {
  NameRule(super.raw);

  @override
  bool matches(String project, Context ctx) {
    final shown = p.isWithin(ctx.home, project)
        ? p.relative(project, from: ctx.home)
        : project;
    // Compare with "/" on every OS, so "work/app" also matches on Windows.
    String norm(String s) => s.replaceAll(r'\', '/').toLowerCase();
    return norm(shown).contains(norm(raw));
  }
}
