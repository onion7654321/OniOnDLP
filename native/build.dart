import 'dart:io';

Future<void> run(String executable, List<String> args, Uri directory) async {
  final process = await Process.start(
    executable,
    args,
    workingDirectory: directory.toFilePath(),
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows && executable == 'flutter',
  );
  final result = await process.exitCode;
  if (result != 0) exit(result);
}

Future<void> main() async {
  final native = Platform.script.resolve('.');
  final desktop = native.resolve('desktop/');
  final core = native.resolve('core/');
  final windows = Platform.isWindows;
  final macos = Platform.isMacOS;
  if (!windows && !macos && !Platform.isLinux) {
    stderr.writeln('Build on Windows, macOS or Linux.');
    exit(1);
  }

  final platform = windows
      ? 'windows'
      : macos
      ? 'macos'
      : 'linux';
  final manifest = await File.fromUri(desktop.resolve('pubspec.yaml'))
      .readAsString();
  final version = RegExp(
    r'^version:\s*([^+\s]+)',
    multiLine: true,
  ).firstMatch(manifest)?.group(1);
  if (version == null) {
    stderr.writeln('Missing OniOnDLP version in pubspec.yaml.');
    exit(1);
  }
  final workerName = windows ? 'oniondlp-core.exe' : 'oniondlp-core';
  await run('cargo', ['build', '--locked', '--release'], core);
  await run(Platform.environment['ONIONDLP_FLUTTER'] ?? 'flutter', [
    'build',
    platform,
    '--release',
    '--dart-define=ONIONDLP_VERSION=$version',
  ], desktop);

  final output = desktop.resolve('build/$platform/');
  final launcher = windows ? 'oniondlp.exe' : 'oniondlp';
  final entries = Directory.fromUri(output)
      .listSync(recursive: true, followLinks: false);
  final macBundle = macos
      ? entries.whereType<Directory>().singleWhere(
          (dir) => dir.uri.path.endsWith('/OniOnDLP.app/'),
        )
      : null;
  final destination = macBundle == null
      ? entries.whereType<File>().singleWhere((file) {
          final path = file.uri.path;
          return path.endsWith('/Release/$launcher') ||
              path.endsWith('/release/bundle/$launcher');
        }).parent
      : Directory.fromUri(macBundle.uri.resolve('Contents/MacOS/'));
  final binary = File.fromUri(core.resolve('target/release/$workerName'));
  final copy = await binary.copy(
    destination.uri.resolve(workerName).toFilePath(),
  );
  if (macBundle != null) {
    await run('codesign', ['--force', '--sign', '-', copy.path], desktop);
    final entitlements = desktop
        .resolve('macos/Runner/Release.entitlements')
        .toFilePath();
    await run('codesign', [
      '--force',
      '--sign',
      '-',
      '--entitlements',
      entitlements,
      macBundle.path,
    ], desktop);
    await run('codesign', [
      '--verify',
      '--deep',
      '--strict',
      macBundle.path,
    ], desktop);
  }
  stdout.writeln('Desktop build: ${macBundle?.path ?? destination.path}');
}
