import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'portable_paths.dart';

enum LogLevel { debug, info, warn, error }

class LogEntry {
  LogEntry(this.at, this.level, this.tag, this.message);

  final DateTime at;
  final LogLevel level;
  final String tag;
  final String message;

  String get line =>
      '${at.toIso8601String()} ${level.name.toUpperCase().padRight(5)} [$tag] $message';

  @override
  String toString() => line;
}

/// 轻量日志：内存环（供设置页"日志导出"）+ 追加写文件（best-effort，不阻塞业务）。
class Log {
  Log._();

  static const int _ringMax = 800;
  static final List<LogEntry> _ring = <LogEntry>[];
  static final StreamController<LogEntry> _controller = StreamController<LogEntry>.broadcast();
  static IOSink? _sink;
  static int _dropped = 0;

  static Stream<LogEntry> get stream => _controller.stream;
  static List<LogEntry> get entries => List<LogEntry>.unmodifiable(_ring);

  static void attachFile(File file) {
    try {
      file.parent.createSync(recursive: true);
      _sink = file.openWrite(mode: FileMode.append);
    } catch (_) {
      _sink = null;
    }
  }

  static void d(String tag, String message) => _add(LogLevel.debug, tag, message);
  static void i(String tag, String message) => _add(LogLevel.info, tag, message);
  static void w(String tag, String message) => _add(LogLevel.warn, tag, message);

  static void e(String tag, String message, [Object? error, StackTrace? st]) {
    final buf = StringBuffer(message);
    if (error != null) buf.write(' :: $error');
    if (st != null) buf.write('\n${st.toString().split('\n').take(6).join('\n')}');
    _add(LogLevel.error, tag, buf.toString());
  }

  static void _add(LogLevel level, String tag, String message) {
    final entry = LogEntry(DateTime.now(), level, tag, message);
    if (_ring.length >= _ringMax) {
      _ring.removeAt(0);
      _dropped++;
    }
    _ring.add(entry);
    if (!_controller.isClosed) _controller.add(entry);
    if (kDebugMode) debugPrint(entry.line);
    try {
      _sink?.writeln(entry.line);
    } catch (_) {
      // 日志写失败不能影响正文
    }
  }

  static Future<String> export() async {
    final buf = StringBuffer()
      ..writeln('# DocHarbor 日志导出 ${DateTime.now().toIso8601String()}')
      ..writeln('# dataRoot=${AppPaths.isReady ? AppPaths.I.displayRoot : '-'}')
      ..writeln('# dropped=$_dropped')
      ..writeln();
    for (final e in _ring) {
      buf.writeln(e.line);
    }
    return buf.toString();
  }

  static Future<void> flush() async {
    try {
      await _sink?.flush();
    } catch (_) {}
  }
}
