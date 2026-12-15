import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

typedef Fields = Map<String, dynamic>;

Fields fields(Object? value) => Map<String, dynamic>.from(value as Map);

class CoreError implements Exception {
  const CoreError(this.message);
  final String message;

  @override
  String toString() => message;
}

class CoreCall {
  CoreCall(this.result, this._process);
  final Future<Object?> result;
  final Process _process;

  Future<void> send(String command) async {
    try {
      _process.stdin.writeln(command);
      await _process.stdin.flush();
    } on StateError {
      // The result has already closed the worker.
    } on IOException {
      // The result stream reports an unexpected worker exit.
    }
  }
}

class Core {
  Future<CoreCall> start(
    String action, {
    Fields arguments = const {},
    void Function(Fields)? onEvent,
  }) async {
    final appDirectory = p.dirname(Platform.resolvedExecutable);
    final name = Platform.isWindows ? 'oniondlp-core.exe' : 'oniondlp-core';
    final executable =
        Platform.environment['ONIONDLP_CORE'] ?? p.join(appDirectory, name);
    if (!await File(executable).exists()) {
      throw const CoreError('OniOnDLP core is missing from the app bundle.');
    }
    final process = await Process.start(executable, []);
    final errors = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    process.stdin.done.ignore();
    process.stdin.writeln(jsonEncode({'action': action, ...arguments}));

    Future<Object?> readResult() async {
      Object? result;
      String? error;
      var received = false;
      try {
        await for (final line
            in process.stdout
                .transform(const Utf8Decoder(allowMalformed: true))
                .transform(const LineSplitter())) {
          final event = fields(jsonDecode(line));
          switch (event['event']) {
            case 'result':
              received = true;
              result = event['data'];
            case 'error':
              error = event['message'] as String;
            default:
              onEvent?.call(event);
          }
        }
        final exit = await process.exitCode;
        if (error != null) throw CoreError(error);
        if (!received || exit != 0) {
          final diagnostic = (await errors).trim();
          throw CoreError(
            diagnostic.isEmpty ? 'Core exited with code $exit.' : diagnostic,
          );
        }
        return result;
      } finally {
        process.stdin.close().ignore();
        await errors;
      }
    }

    return CoreCall(readResult(), process);
  }

  Future<Object?> request(String action, [Fields arguments = const {}]) async {
    final call = await start(action, arguments: arguments);
    return call.result;
  }
}
