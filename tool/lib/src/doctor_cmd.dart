import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'gate.dart';
import 'project_rules.dart';
import 'rules_cmd.dart';
import 'sdk_locator.dart';

const auditorVersion = '2.2.0';

final class _DoctorCheck {
  const _DoctorCheck(this.id, this.status, this.detail);

  final String id;
  final String status;
  final String detail;

  Map<String, String> toJson() => {
    'id': id,
    'status': status,
    'detail': detail,
  };
}

String _firstLine(String text) => text
    .split(RegExp(r'\r?\n'))
    .map((l) => l.trim())
    .firstWhere((l) => l.isNotEmpty, orElse: () => '');

_DoctorCheck _probeTool(
  String id,
  String exe,
  List<String> args, {
  String missingStatus = 'warn',
}) {
  if (_findOnPath(exe) == null) {
    return _DoctorCheck(id, missingStatus, '$exe not found on PATH');
  }
  try {
    final res = Process.runSync(
      exe,
      args,
      // Flutter's bundled `dart` is a .bat file on Windows.
      runInShell: Platform.isWindows,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (res.exitCode == 0) {
      final line = _firstLine('${res.stdout}\n${res.stderr}');
      return _DoctorCheck(id, 'ok', line.isEmpty ? 'available' : line);
    }
    final line = _firstLine('${res.stderr}\n${res.stdout}');
    return _DoctorCheck(
      id,
      missingStatus,
      line.isEmpty ? '$exe exited ${res.exitCode}' : line,
    );
  } on ProcessException {
    return _DoctorCheck(id, missingStatus, '$exe not found on PATH');
  }
}

String? _findOnPath(String command) {
  final pathVar = Platform.environment['PATH'] ?? '';
  final sep = Platform.isWindows ? ';' : ':';
  final candidates = Platform.isWindows
      ? ['$command.bat', '$command.exe', '$command.cmd', command]
      : [command];
  for (final dir in pathVar.split(sep)) {
    if (dir.isEmpty) continue;
    for (final name in candidates) {
      final full = p.join(dir, name);
      if (File(full).existsSync()) return full;
    }
  }
  return null;
}

_DoctorCheck _checkGitWorkTree(String root) {
  try {
    final res = Process.runSync(
      'git',
      [
        '-c',
        'core.fsmonitor=false',
        '-C',
        root,
        'rev-parse',
        '--is-inside-work-tree',
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (res.exitCode == 0) {
      return const _DoctorCheck(
        'git-repo',
        'ok',
        'inside Git work tree (--changed supported)',
      );
    }
    return const _DoctorCheck(
      'git-repo',
      'warn',
      'not a Git work tree (--changed unavailable)',
    );
  } on ProcessException {
    return const _DoctorCheck('git-repo', 'warn', 'git unavailable');
  }
}

String _runtimeMode() {
  final exe = p
      .basenameWithoutExtension(Platform.resolvedExecutable)
      .toLowerCase();
  return exe == 'dart' ? 'jit' : 'aot';
}

final _doctorParser = ArgParser()
  ..addOption(
    'root',
    abbr: 'r',
    defaultsTo: '.',
    help: 'Dart/Flutter package root.',
  )
  ..addOption(
    'format',
    abbr: 'f',
    allowed: ['text', 'json'],
    defaultsTo: 'text',
    help: 'Output format.',
  )
  ..addOption(
    'output',
    abbr: 'o',
    help: 'Write the output to this file instead of stdout.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

String get doctorUsage =>
    'Usage: flutter_rails_audit doctor [options]\n\n'
    'Read-only environment and project readiness diagnostics.\n\n'
    '${_doctorParser.usage}';

Future<int> runDoctorCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final ArgResults args;
  try {
    args = _doctorParser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(doctorUsage);
    return 64;
  }
  if (args.flag('help')) {
    out.writeln(doctorUsage);
    return 0;
  }
  final rootArg = args.option('root')!;
  if (!Directory(rootArg).existsSync()) {
    err
      ..writeln('Error: --root is not an existing directory: $rootArg')
      ..writeln(doctorUsage);
    return 64;
  }
  final root = p.normalize(Directory(rootArg).resolveSymbolicLinksSync());

  final mode = _runtimeMode();
  final flutterPath = _findOnPath('flutter');
  final pubspecFile = File(p.join(root, 'pubspec.yaml'));
  final pkgConfig = File(p.join(root, '.dart_tool', 'package_config.json'));
  final configFile = File(p.join(root, '.flutter-rails.yaml'));
  final baselineFile = File(
    p.join(root, '.flutter-guardrails', 'gate-baseline.json'),
  );

  final sdkPath = findDartSdkPath();
  final checks = <_DoctorCheck>[
    _DoctorCheck(
      'auditor',
      'ok',
      'flutter_rails_audit $auditorVersion (mode=$mode)',
    ),
    sdkPath != null
        ? _DoctorCheck('dart-sdk', 'ok', sdkPath)
        : const _DoctorCheck(
            'dart-sdk',
            'warn',
            'not found (set DART_SDK or add dart/flutter to PATH for AOT resolved types)',
          ),
    _probeTool('dart', 'dart', ['--version']),
    flutterPath != null
        ? _DoctorCheck('flutter', 'ok', 'found at $flutterPath')
        : const _DoctorCheck(
            'flutter',
            'info',
            'flutter not found on PATH (pure-Dart packages need only Dart)',
          ),
    _probeTool('git', 'git', ['--version']),
    _probeTool('ripgrep', 'rg', ['--version'], missingStatus: 'info'),
    _checkGitWorkTree(root),
  ];

  if (pubspecFile.existsSync()) {
    final flutter = isFlutterPackage(root);
    checks.add(
      _DoctorCheck(
        'pubspec',
        'ok',
        'pubspec.yaml (${flutter ? 'Flutter package' : 'pure Dart package'})',
      ),
    );
  } else {
    checks.add(
      const _DoctorCheck('pubspec', 'warn', 'no pubspec.yaml at root'),
    );
  }

  checks.add(
    pkgConfig.existsSync()
        ? const _DoctorCheck(
            'resolution',
            'ok',
            '.dart_tool/package_config.json present (resolved types available)',
          )
        : const _DoctorCheck(
            'resolution',
            'info',
            'no .dart_tool/package_config.json (auditor uses syntax-only mode)',
          ),
  );

  if (configFile.existsSync()) {
    try {
      ProjectRules.parse(configFile.readAsStringSync());
      checks.add(
        const _DoctorCheck('config', 'ok', '.flutter-rails.yaml valid'),
      );
    } on FormatException catch (e) {
      checks.add(
        _DoctorCheck(
          'config',
          'fail',
          '.flutter-rails.yaml invalid: ${e.message}',
        ),
      );
    }
  } else {
    checks.add(
      const _DoctorCheck(
        'config',
        'info',
        'no .flutter-rails.yaml (run `flutter_rails_audit init` to create one)',
      ),
    );
  }

  checks.add(
    baselineFile.existsSync()
        ? const _DoctorCheck(
            'gate-baseline',
            'ok',
            '.flutter-guardrails/gate-baseline.json present',
          )
        : const _DoctorCheck(
            'gate-baseline',
            'info',
            'no gate baseline yet (created on first passing `gate`)',
          ),
  );

  try {
    final rules = loadProjectRules(root);
    checks.add(
      rules.isEmpty
          ? const _DoctorCheck(
              'rules',
              'info',
              'no rules in $projectRulesRelativePath',
            )
          : _DoctorCheck(
              'rules',
              'ok',
              '${rules.length} rule(s) in $projectRulesRelativePath',
            ),
    );
  } on FileSystemException catch (e) {
    checks.add(_DoctorCheck('rules', 'warn', e.message));
  }

  final String rendered;
  if (args.option('format') == 'json') {
    rendered = const JsonEncoder.withIndent('  ').convert({
      'tool': 'flutter-rails-doctor',
      'schema_version': 1,
      'root': root,
      'checks': [for (final c in checks) c.toJson()],
    });
  } else {
    final buf = StringBuffer('flutter_rails_audit doctor $root\n');
    for (final c in checks) {
      buf.writeln('${c.status.padRight(5)} ${c.id.padRight(14)} ${c.detail}');
    }
    rendered = buf.toString();
  }

  final withNewline = rendered.endsWith('\n') ? rendered : '$rendered\n';
  final output = args.option('output');
  if (output == null) {
    out.write(withNewline);
    return 0;
  }
  try {
    final file = File(output);
    await file.parent.create(recursive: true);
    await file.writeAsString(withNewline);
  } on FileSystemException catch (e) {
    err.writeln('Error: cannot write $output: ${e.message}');
    return 74;
  }
  out.writeln('Report written to $output');
  return 0;
}
