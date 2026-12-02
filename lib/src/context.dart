import 'dart:convert';
import 'dart:io';

enum HostOs { macos, linux, windows }

/// Everything the tool reads from the outside world, so tests can swap it out.
class Context {
  Context({
    required this.home,
    required this.cwd,
    required this.environment,
    required this.out,
    required this.err,
    required this.os,
    required this.tempDir,
    this.stdinIsTerminal = false,
    this.stdoutIsTerminal = false,
    this.ansiSupported = false,
    this.handleSignals = false,
    String? Function()? readLine,
  }) : readLine = readLine ?? (() => null);

  factory Context.system() {
    final env = Platform.environment;
    final os = Platform.isWindows
        ? HostOs.windows
        : Platform.isMacOS
        ? HostOs.macos
        : HostOs.linux;
    final home =
        (os == HostOs.windows ? env['USERPROFILE'] : env['HOME']) ??
        Directory.current.path;
    return Context(
      home: home,
      cwd: Directory.current.path,
      environment: env,
      out: stdout,
      err: stderr,
      os: os,
      tempDir: Directory.systemTemp.path,
      stdinIsTerminal: stdin.hasTerminal,
      stdoutIsTerminal: stdout.hasTerminal,
      ansiSupported: stdout.supportsAnsiEscapes,
      handleSignals: true,
      readLine: () => stdin.readLineSync(encoding: utf8),
    );
  }

  final String home;
  final String cwd;
  final Map<String, String> environment;
  final StringSink out;
  final StringSink err;
  final HostOs os;
  final String tempDir;
  final bool stdinIsTerminal;
  final bool stdoutIsTerminal;
  final bool ansiSupported;
  final bool handleSignals;
  final String? Function() readLine;

  bool get isWindows => os == HostOs.windows;
}
