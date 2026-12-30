import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'audit_project.dart';
import 'baseline.dart';
import 'doctor_cmd.dart';
import 'explain_cmd.dart';
import 'gate.dart';
import 'git_scope.dart';
import 'init_cmd.dart';
import 'project_rules.dart';
import 'report.dart';
import 'rules_cmd.dart';
import 'trace_cmd.dart';
import 'watch_cmd.dart';

const _exitOk = 0;
const _exitFindings = 1;
const _exitIncomplete = 2;
const _exitUsage = 64;
const _exitIo = 74;

final _parser = ArgParser()
  ..addOption(
    'root',
    abbr: 'r',
    defaultsTo: '.',
    help: 'Flutter/Dart package root.',
  )
  ..addMultiOption(
    'path',
    abbr: 'p',
    defaultsTo: ['lib'],
    help: 'Directory or file to audit, relative to --root (repeatable).',
  )
  ..addFlag(
    'changed',
    negatable: false,
    help: 'Audit only .dart files changed against HEAD (plus untracked files).',
  )
  ..addOption(
    'changed-base',
    help: 'Audit only .dart files changed against Git revision REF.',
  )
  ..addOption(
    'format',
    abbr: 'f',
    allowed: ['text', 'agent', 'json', 'sarif', 'guardrails', 'pr'],
    defaultsTo: 'text',
  )
  ..addOption(
    'limit',
    defaultsTo: '10',
    help: 'Maximum finding groups shown in --format agent.',
  )
  ..addFlag(
    'verbose',
    abbr: 'v',
    negatable: false,
    help: 'Include P3 findings, hit details, and caveats in --format agent.',
  )
  ..addOption(
    'output',
    abbr: 'o',
    help: 'Write the report to this file instead of stdout.',
  )
  ..addOption(
    'large-file-lines',
    defaultsTo: '700',
    help: 'Line count above which a file is reported.',
  )
  ..addOption(
    'baseline',
    help: 'Baseline file; only findings absent from it count as new.',
  )
  ..addOption(
    'write-baseline',
    help: 'Write the current findings as a baseline file.',
  )
  ..addOption(
    'fail-on',
    allowed: ['P0', 'P1', 'P2', 'P3'],
    help:
        'Exit 1 when a finding of this priority or higher exists (only new '
        'ones when --baseline is given).',
  )
  ..addFlag(
    'strict',
    negatable: false,
    help:
        'Exit 2 when files had syntax errors (incomplete audit), even if '
        'no finding reaches --fail-on.',
  )
  ..addFlag(
    'resolve',
    defaultsTo: true,
    help:
        'Resolve types with the analyzer when the package has resolved '
        'dependencies (.dart_tool/package_config.json); otherwise fall back '
        'to syntax plus a cross-file class index.',
  )
  ..addOption(
    'max-memory-mb',
    help:
        'Soft RSS budget in MB (>= 64). Skips or downgrades type resolution '
        'when memory pressure exceeds the budget.',
  )
  ..addFlag(
    'low-memory',
    negatable: false,
    help:
        'Disable type resolution and default --max-memory-mb to 512 to limit '
        'RAM usage.',
  )
  ..addFlag(
    'score',
    negatable: false,
    help: 'Add the evidence-based Anti-Slop Score (per-dimension, not summed).',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

String get usage =>
    'Usage: flutter_rails_audit [audit|trace|watch|gate|rules|explain|doctor|init] [options]\n\n'
    'Read-only structural audit, call-hop tracer, incremental watcher, executable gate,\n'
    'rules, playbooks, and project setup for Dart and Flutter.\n\n'
    'Subcommands:\n'
    '  audit    Structural audit (default when no subcommand is given)\n'
    '  trace    Trace UI/ViewModel action hops and flag PINBALL_INDIRECTION\n'
    '  watch    Incremental edit-audit loop (deltas only after cycle 1)\n'
    '  gate     Done-check: format, analyze, test, unfinished, audit, test-count\n'
    '  rules    Read or append project rules in dart/RULES.md\n'
    '  explain  Show the playbook for one rule (or list all rules)\n'
    '  doctor   Check toolchain, Git, config and baseline readiness\n'
    '  init     Generate a validated .flutter-rails.yaml for this package\n\n'
    'Audit options:\n${_parser.usage}';

/// Runs the CLI. Returns the process exit code; never calls `exit`.
/// Existing flag-only invocations continue to run the audit command.
Future<int> runCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
  ProcessRunner? gateRunner,
}) async {
  if (arguments.isNotEmpty) {
    final first = arguments.first;
    if (first == 'rules') {
      return runRulesCli(arguments.sublist(1), out: out, err: err);
    }
    if (first == 'explain') {
      return runExplainCli(arguments.sublist(1), out: out, err: err);
    }
    if (first == 'doctor') {
      return runDoctorCli(arguments.sublist(1), out: out, err: err);
    }
    if (first == 'init') {
      return runInitCli(arguments.sublist(1), out: out, err: err);
    }
    if (first == 'watch') {
      return runWatchCli(arguments.sublist(1), out: out, err: err);
    }
    if (first == 'trace') {
      return runTraceCli(arguments.sublist(1), out: out, err: err);
    }
    if (first == 'gate') {
      return runGateCli(
        arguments.sublist(1),
        out: out,
        err: err,
        runner: gateRunner,
      );
    }
    if (first == 'audit') {
      return _runAuditCli(arguments.sublist(1), out: out, err: err);
    }
  }
  return _runAuditCli(arguments, out: out, err: err);
}

Future<int> _runAuditCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final ArgResults args;
  try {
    args = _parser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(usage);
    return _exitUsage;
  }
  if (args.flag('help')) {
    out.writeln(usage);
    return _exitOk;
  }

  int usageError(String message) {
    err
      ..writeln('Error: $message')
      ..writeln(usage);
    return _exitUsage;
  }

  final largeFileLines = int.tryParse(args.option('large-file-lines')!);
  if (largeFileLines == null || largeFileLines < 1) {
    return usageError('--large-file-lines must be a positive integer.');
  }
  final limit = int.tryParse(args.option('limit')!);
  if (limit == null || limit < 1) {
    return usageError('--limit must be a positive integer.');
  }

  final maxMemArg = args.option('max-memory-mb');
  int? maxMemoryMb;
  if (maxMemArg != null) {
    maxMemoryMb = int.tryParse(maxMemArg);
    if (maxMemoryMb == null || maxMemoryMb < 64) {
      return usageError('--max-memory-mb must be an integer >= 64.');
    }
  }
  final lowMemory = args.flag('low-memory');
  final resolve = lowMemory ? false : args.flag('resolve');
  if (lowMemory) maxMemoryMb ??= 512;

  final changedFlag = args.flag('changed');
  final changedBaseArg = args.option('changed-base');
  final changedBase = changedBaseArg ?? (changedFlag ? 'HEAD' : null);
  final writeBaseline = args.option('write-baseline');
  if (changedBase != null && writeBaseline != null) {
    return usageError(
      'cannot combine --changed/--changed-base with --write-baseline.',
    );
  }

  final rootArg = args.option('root')!;
  if (!Directory(rootArg).existsSync()) {
    return usageError('--root is not an existing directory: $rootArg');
  }
  final root = p.normalize(Directory(rootArg).resolveSymbolicLinksSync());

  final scopes = <String>[];
  final validatePaths = changedBase == null || args.wasParsed('path');
  if (validatePaths) {
    for (final scope in args.multiOption('path')) {
      final joined = p.join(root, scope);
      if (FileSystemEntity.typeSync(joined) == FileSystemEntityType.notFound) {
        return usageError('--path does not exist: $joined');
      }
      final resolved = p.normalize(
        FileSystemEntity.isDirectorySync(joined)
            ? Directory(joined).resolveSymbolicLinksSync()
            : File(joined).resolveSymbolicLinksSync(),
      );
      if (!p.equals(resolved, root) && !p.isWithin(root, resolved)) {
        return usageError('--path escapes --root: $scope');
      }
      scopes.add(resolved);
    }
  }

  List<String>? explicitFiles;
  List<String>? scopeLabels;
  if (changedBase != null) {
    try {
      explicitFiles = await gitChangedDartFiles(
        root,
        base: changedBase,
        withinScopes: args.wasParsed('path') ? scopes : null,
      );
    } on FormatException catch (e) {
      return usageError(e.message);
    }
    scopeLabels = ['changed($changedBase)'];
  }

  ProjectRules? rules;
  final config = File(p.join(root, '.flutter-rails.yaml'));
  if (config.existsSync()) {
    try {
      rules = ProjectRules.parse(config.readAsStringSync());
    } on FormatException catch (e) {
      return usageError(e.message);
    }
  }

  final report = await auditProject(
    root,
    scopes,
    largeFileLines: largeFileLines,
    rules: rules,
    resolve: resolve,
    score: args.flag('score'),
    maxMemoryMb: maxMemoryMb,
    explicitFiles: explicitFiles,
    scopeLabels: scopeLabels,
  );

  BaselineDiff? diff;
  final baselinePath = args.option('baseline');
  if (baselinePath != null) {
    try {
      diff = BaselineDiff(
        report.findings,
        parseBaseline(File(baselinePath).readAsStringSync()),
      );
    } on FileSystemException catch (e) {
      return usageError('cannot read baseline $baselinePath: ${e.message}');
    } on FormatException catch (e) {
      return usageError('$baselinePath: ${e.message}');
    }
  }
  if (writeBaseline != null) {
    try {
      final file = File(writeBaseline);
      await file.parent.create(recursive: true);
      await file.writeAsString('${renderBaseline(report.findings)}\n');
    } on FileSystemException catch (e) {
      err.writeln('Error: cannot write $writeBaseline: ${e.message}');
      return _exitIo;
    }
  }

  final failOn = args.option('fail-on');
  final gated = diff?.added ?? report.findings;
  final failed =
      failOn != null && gated.any((f) => f.priority.compareTo(failOn) <= 0)
      ? _exitFindings
      : _exitOk;
  final exitCode = args.flag('strict') && report.parseErrors.isNotEmpty
      ? _exitIncomplete
      : failed;

  final text = switch (args.option('format')) {
    'json' => renderJson(report, diff: diff),
    'sarif' => renderSarif(report, diff: diff),
    'guardrails' => renderGuardrailsJson(report, changedBase: changedBase),
    'pr' => renderPrMarkdown(
      report,
      diff: diff,
      failOn: failOn,
      limit: limit,
      changedBase: changedBase,
    ),
    'agent' => renderAgent(
      report,
      diff: diff,
      failOn: failOn,
      limit: limit,
      verbose: args.flag('verbose'),
      rulesReminder: projectRulesReminder(root),
    ),
    _ => renderText(report, diff: diff),
  };

  final output = args.option('output');
  if (output == null) {
    out.write(text.endsWith('\n') ? text : '$text\n');
    return exitCode;
  }
  try {
    final file = File(output);
    await file.parent.create(recursive: true);
    await file.writeAsString(text.endsWith('\n') ? text : '$text\n');
  } on FileSystemException catch (e) {
    err.writeln('Error: cannot write $output: ${e.message}');
    return _exitIo;
  }
  out.writeln('Report written to $output');
  return exitCode;
}
