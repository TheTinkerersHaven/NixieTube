// App-wide logging: one `package:logger` pipeline that writes to the
// console and to a rotating file under the cache directory.
//
// Every module logs through a [TaggedLog], so a shared file line carries
// the area that produced it. Warnings and errors reach the console;
// the file also keeps debug lines (stream resolves, ratings, watchtime).

import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:logger/logger.dart';

import 'package:nixietube/sys/paths.dart';

/// The size the log rotates at, in mebibytes.
const _maxLogMib = 1;

/// A log file this big is rotated to `.1` at startup (one archive is
/// kept), so the logs can never grow without bound.
const _maxLogBytes = _maxLogMib * 1024 * 1024;

Logger _logger = _create();

/// True once [initLogging] has wired the file sink.
bool _fileLogging = false;

/// Whether debug-level log lines are also printed to the console/logcat.
///
/// Controlled from Settings → Debug; defaults to false so normal runs only
/// emit info/warning/error to the console while the log file keeps debug lines.
bool _verboseConsoleLogging = false;

/// Whether debug-level log lines are mirrored to the console.
bool get verboseConsoleLogging => _verboseConsoleLogging;

/// Enables or disables debug-level console logging at runtime.
set verboseConsoleLogging(bool value) => _verboseConsoleLogging = value;

/// Path to the active rotating log file.
String get logFilePath => '${logDir().path}/nixietube.log';

/// Reads up to the last [maxLines] lines from the current log file.
///
/// Returns an empty string when no log file exists yet or if reading fails.
String readRecentLogs({int maxLines = 150}) {
  try {
    final file = File(logFilePath);
    if (!file.existsSync()) return '';
    final lines = file.readAsLinesSync();
    if (lines.length <= maxLines) return lines.join('\n');

    return lines.sublist(lines.length - maxLines).join('\n');
  } on Object catch (_) {
    return '';
  }
}

/// The app-wide logger. Before [initLogging] runs it only writes to the
/// console, so tests and tooling never touch the user's log file.
Logger get appLog => _logger;

/// Wires file logging. Call once from `main` before any service logs;
/// later calls are no-ops.
void initLogging() {
  if (_fileLogging) return;
  _fileLogging = true;
  try {
    _logger = _create(file: _openLogFile());
  } on Object catch (_) {
    // Logging must never keep the app from starting.
    _logger = _create();
  }
}

/// Appends one line per event; the file is opened in append mode and a
/// failed write is ignored, so logging can never break the caller.
File _openLogFile() {
  final file = File('${logDir().path}/nixietube.log');
  try {
    if (file.existsSync() && file.lengthSync() >= _maxLogBytes) {
      final previous = File('${file.path}.1');
      if (previous.existsSync()) previous.deleteSync();
      file.renameSync(previous.path);
    }
  } on Object catch (_) {}

  return file;
}

Logger _create({File? file}) {
  final outputs = <LogOutput>[_ConsoleSink()];
  if (file != null) outputs.add(_FileSink(file));

  return Logger(
    filter: ProductionFilter(),
    level: Level.debug,
    printer: _LinePrinter(),
    output: MultiOutput(outputs),
  );
}

/// A logger that prefixes every message with [tag], so a shared log file
/// shows which area produced the line.
class TaggedLog {
  /// Creates a logger whose lines are prefixed with [tag].
  const TaggedLog(this.tag);

  /// The area's short name, printed in brackets before each message.
  final String tag;

  /// Logs a trace line.
  void t(Object? message, {Object? error, StackTrace? stackTrace}) =>
      appLog.t('[$tag] $message', error: error, stackTrace: stackTrace);

  /// Logs a debug line.
  void d(Object? message, {Object? error, StackTrace? stackTrace}) =>
      appLog.d('[$tag] $message', error: error, stackTrace: stackTrace);

  /// Logs an informational line.
  void i(Object? message, {Object? error, StackTrace? stackTrace}) =>
      appLog.i('[$tag] $message', error: error, stackTrace: stackTrace);

  /// Logs a warning, with the error and stack trace when one is given.
  void w(Object? message, {Object? error, StackTrace? stackTrace}) =>
      appLog.w('[$tag] $message', error: error, stackTrace: stackTrace);

  /// Logs an error, with the error and stack trace when one is given.
  void e(Object? message, {Object? error, StackTrace? stackTrace}) =>
      appLog.e('[$tag] $message', error: error, stackTrace: stackTrace);
}

/// `2026-11-08T09:15:42.123 [INFO] [stream] message`, with the error and
/// stack trace appended when present. The level keeps its own width
/// instead of padding to `WARNING`'s, so no line carries dead spaces.
class _LinePrinter extends LogPrinter {
  @override
  List<String> log(LogEvent event) {
    final buffer = StringBuffer()
      ..write(event.time.toIso8601String())
      ..write(' [')
      ..write(event.level.name.toUpperCase())
      ..write('] ')
      ..write(event.message);
    if (event.error != null) buffer.write(' error=${event.error}');
    final trace = event.stackTrace;
    if (trace != null) buffer.write('\n$trace');

    return [buffer.toString()];
  }
}

/// Writes to stdout (or `debugPrint` on Android, where raw `stdout` does not
/// reach `logcat` / `flutter run`), leaving debug/trace lines to the file only.
class _ConsoleSink extends LogOutput {
  @override
  void output(OutputEvent event) {
    final minLevel = _verboseConsoleLogging ? Level.debug : Level.info;
    if (event.level < minLevel) return;
    for (final line in event.lines) {
      if (Platform.isAndroid) {
        debugPrint(line);
      } else {
        stdout.writeln(line);
      }
    }
  }
}

/// Appends to [file], flushing to the OS on every write so a crash or an
/// `exit()` cannot lose the last lines.
///
/// The handle is opened once and kept: `writeAsStringSync` opens, writes
/// and closes per call, which measured ~9x the cost of writing through an
/// open handle — and every stream resolve, rating and watchtime line pays
/// it on the frame. The flush stays, because that is the guarantee (a
/// crash must not eat the last lines), and a handle that goes bad is
/// dropped so the next line re-opens it.
class _FileSink extends LogOutput {
  _FileSink(this.file);

  final File file;
  RandomAccessFile? _handle;

  @override
  Future<void> init() async {
    try {
      file.parent.createSync(recursive: true);
    } on Object catch (_) {}
  }

  @override
  void output(OutputEvent event) {
    try {
      final handle = _handle ??= file.openSync(mode: FileMode.append);
      handle.writeStringSync('${event.lines.join('\n')}\n');
      handle.flushSync();
    } on Object catch (_) {
      try {
        _handle?.closeSync();
      } on Object catch (_) {}
      _handle = null;
    }
  }
}
