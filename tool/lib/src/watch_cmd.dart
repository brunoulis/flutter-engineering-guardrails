import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'audit_project.dart';
import 'finding.dart';
import 'git_scope.dart';
import 'project_rules.dart';
import 'report.dart';
import 'rules_cmd.dart';

const _exitOk = 0;
const _exitFindings = 1;
const _exitUsage = 64;

const _excludedDirs = {
  '.git',
  '.dart_tool',
  '.fvm',
  '.idea',
  'build',
  'coverage',
  'generated',
  'gen',
  'node_modules',
  'Pods',
};
const _platformDirs = {'android', 'ios', 'linux', 'macos', 'web', 'windows'};

final _watchParser = ArgParser()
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
    help: 'Directory or file to watch, relative to --root (repeatable).',
  )
  ..addOption(
    'changed-base',
    defaultsTo: 'HEAD',
    help: 'Git revision to diff against (falls back to full scan outside Git).',
  )
  ..addOption(
    'interval-ms',
    defaultsTo: '1000',
    help: 'Polling interval in milliseconds (>= 100).',
  )
  ..addFlag(
    'once',
    negatable: false,
    help: 'Run a single watch cycle and exit.',
  )
  ..addOption('max-cycles', help: 'Stop after N watch cycles (>= 1).')
  ..addOption(
    'limit',
    defaultsTo: '10',
    help: 'Maximum finding groups shown on cycle 1.',
  )
  ..addFlag(
    'verbose',
    abbr: 'v',
    negatable: false,
    help: 'Include P3 findings and hit details on cycle 1.',
  )
  ..addOption(
    'fail-on',
    allowed: ['P0', 'P1', 'P2', 'P3'],
    help: 'Exit 1 when a finding of this priority or higher exists.',
  )
  ..addOption(
    'large-file-lines',
    defaultsTo: '700',
    help: 'Line count above which a file is reported.',
  )
  ..addFlag(
    'resolve',
    defaultsTo: true,
    help: 'Resolve types with the analyzer when package_config.json exists.',
  )
  ..addOption('max-memory-mb', help: 'Soft RSS budget in MB (>= 64).')
  ..addFlag(
    'low-memory',
    negatable: false,
    help: 'Disable type resolution and default --max-memory-mb to 512.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

String get watchUsage =>
    'Usage: flutter_rails_audit watch [options]\n\n'
    'Incremental edit-audit loop using Git changed files (falls back to '
    'full scan outside Git).\nCycle 1 prints compact agent output; later '
    'cycles print only finding deltas.\n\n'
    '${_watchParser.usage}';

typedef FindingKey = (
  String priority,
  String rule,
  String path,
  int line,
  String title,
);

final class WatchDeltaEntry {
  const WatchDeltaEntry({
    required this.key,
    required this.count,
    required this.check,
  });

  final FindingKey key;
  final int count;
  final String check;
}

final class WatchDelta {
  const WatchDelta({
    required this.added,
    required this.resolved,
    required this.unchanged,
  });

  final List<WatchDeltaEntry> added;
  final List<WatchDeltaEntry> resolved;
  final int unchanged;
}

WatchDelta computeWatchDelta(List<Finding> previous, List<Finding> current) {
  FindingKey keyOf(Finding f) => (f.priority, f.rule, f.path, f.line, f.title);

  final prevCounts = <FindingKey, int>{};
  final currCounts = <FindingKey, int>{};
  final checks = <FindingKey, String>{};

  for (final f in previous) {
    final k = keyOf(f);
    prevCounts[k] = (prevCounts[k] ?? 0) + 1;
    checks.putIfAbsent(k, () => f.check);
  }
  for (final f in current) {
    final k = keyOf(f);
    currCounts[k] = (currCounts[k] ?? 0) + 1;
    checks[k] = f.check;
  }

  final added = <WatchDeltaEntry>[];
  final resolved = <WatchDeltaEntry>[];
  var unchanged = 0;

  for (final e in currCounts.entries) {
    final before = prevCounts[e.key] ?? 0;
    unchanged += e.value < before ? e.value : before;
    if (e.value > before) {
      added.add(
        WatchDeltaEntry(
          key: e.key,
          count: e.value - before,
          check: checks[e.key] ?? '',
        ),
      );
    }
  }
  for (final e in prevCounts.entries) {
    final after = currCounts[e.key] ?? 0;
    if (e.value > after) {
      resolved.add(
        WatchDeltaEntry(
          key: e.key,
          count: e.value - after,
          check: checks[e.key] ?? '',
        ),
      );
    }
  }

  int cmp(WatchDeltaEntry a, WatchDeltaEntry b) {
    final p = a.key.$1.compareTo(b.key.$1);
    if (p != 0) return p;
    final path = a.key.$3.compareTo(b.key.$3);
    if (path != 0) return path;
    final line = a.key.$4.compareTo(b.key.$4);
    if (line != 0) return line;
    return a.key.$2.compareTo(b.key.$2);
  }

  added.sort(cmp);
  resolved.sort(cmp);
  return WatchDelta(added: added, resolved: resolved, unchanged: unchanged);
}

String _excerpt(String text, int maxChars) {
  final single = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (single.length <= maxChars) return single;
  return '${single.substring(0, maxChars - 1)}…';
}

String _renderDelta(int cycle, WatchDelta delta, String scopeNote) {
  final addedTotal = delta.added.fold(0, (s, e) => s + e.count);
  final resolvedTotal = delta.resolved.fold(0, (s, e) => s + e.count);
  final buf = StringBuffer()
    ..writeln(
      '[watch cycle $cycle] +$addedTotal new, -$resolvedTotal resolved, '
      '${delta.unchanged} unchanged ($scopeNote)',
    );
  if (delta.added.isEmpty && delta.resolved.isEmpty) {
    buf.writeln('no finding changes');
    return buf.toString();
  }
  for (final e in delta.added) {
    final mult = e.count > 1 ? ' (x${e.count})' : '';
    final fix = _excerpt(e.check, 110);
    buf.writeln(
      '+ ${e.key.$1.padRight(3)} ${e.key.$2} ${e.key.$3}:${e.key.$4}$mult -> $fix',
    );
  }
  for (final e in delta.resolved) {
    final mult = e.count > 1 ? ' (x${e.count})' : '';
    buf.writeln(
      '- ${e.key.$1.padRight(3)} ${e.key.$2} ${e.key.$3}:${e.key.$4}$mult',
    );
  }
  return buf.toString();
}

List<String> _collectScopeDartFiles(String root, List<String> scopes) {
  final out = <String>[];
  void walk(FileSystemEntity entity) {
    final type = FileSystemEntity.typeSync(entity.path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      if (entity.path.endsWith('.dart') && !isGenerated(entity.path)) {
        out.add(p.normalize(entity.path));
      }
      return;
    }
    if (type != FileSystemEntityType.directory) return;
    for (final child in Directory(entity.path).listSync(followLinks: false)) {
      final name = p.basename(child.path);
      if (_excludedDirs.contains(name)) continue;
      final rel = p.relative(child.path, from: root);
      if (p.split(rel).length == 1 && _platformDirs.contains(name)) continue;
      walk(child);
    }
  }

  for (final scope in scopes) {
    walk(
      FileSystemEntity.isDirectorySync(scope) ? Directory(scope) : File(scope),
    );
  }
  out.sort();
  return out;
}

String _fingerprintFiles(String root, List<String> files) {
  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  void feed(List<int> bytes) {
    for (final b in bytes) {
      hash = ((hash ^ BigInt.from(b)) * prime) & mask;
    }
  }

  for (final abs in files) {
    final rel = p.posix.joinAll(p.split(p.relative(abs, from: root)));
    feed(utf8.encode(rel));
    feed([0]);
    try {
      feed([1]);
      feed(File(abs).readAsBytesSync());
    } on FileSystemException {
      feed([2]);
    }
    feed([0]);
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

Future<int> runWatchCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final ArgResults args;
  try {
    args = _watchParser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(watchUsage);
    return _exitUsage;
  }
  if (args.flag('help')) {
    out.writeln(watchUsage);
    return _exitOk;
  }

  int usageError(String message) {
    err
      ..writeln('Error: $message')
      ..writeln(watchUsage);
    return _exitUsage;
  }

  final intervalMs = int.tryParse(args.option('interval-ms')!);
  if (intervalMs == null || intervalMs < 100) {
    return usageError('--interval-ms must be an integer >= 100.');
  }
  final maxCyclesArg = args.option('max-cycles');
  int? maxCycles;
  if (maxCyclesArg != null) {
    maxCycles = int.tryParse(maxCyclesArg);
    if (maxCycles == null || maxCycles < 1) {
      return usageError('--max-cycles must be a positive integer.');
    }
  }
  if (args.flag('once')) {
    maxCycles = 1;
  }
  final limit = int.tryParse(args.option('limit')!);
  if (limit == null || limit < 1) {
    return usageError('--limit must be a positive integer.');
  }
  final largeFileLines = int.tryParse(args.option('large-file-lines')!);
  if (largeFileLines == null || largeFileLines < 1) {
    return usageError('--large-file-lines must be a positive integer.');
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

  final rootArg = args.option('root')!;
  if (!Directory(rootArg).existsSync()) {
    return usageError('--root is not an existing directory: $rootArg');
  }
  final root = p.normalize(Directory(rootArg).resolveSymbolicLinksSync());
  final changedBase = args.option('changed-base')!;
  final failOn = args.option('fail-on');
  final verbose = args.flag('verbose');

  final scopes = <String>[];
  for (final scope in args.multiOption('path')) {
    final joined = p.join(root, scope);
    if (FileSystemEntity.typeSync(joined) == FileSystemEntityType.notFound) {
      if (args.wasParsed('path')) {
        return usageError('--path does not exist: $joined');
      }
      continue;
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
  final fallbackScopes = scopes.isEmpty ? [root] : scopes;

  ProjectRules? rules;
  final config = File(p.join(root, '.flutter-rails.yaml'));
  if (config.existsSync()) {
    try {
      rules = ProjectRules.parse(config.readAsStringSync());
    } on FormatException catch (e) {
      return usageError(e.message);
    }
  }

  var cycle = 0;
  String? prevFp;
  List<Finding>? prevFindings;
  var lastExit = _exitOk;
  var warnedFallback = false;

  while (true) {
    List<String>? explicitFiles;
    List<String>? scopeLabels;
    var usedGit = false;
    try {
      explicitFiles = await gitChangedDartFiles(
        root,
        base: changedBase,
        withinScopes: args.wasParsed('path') ? scopes : null,
      );
      scopeLabels = ['changed($changedBase)'];
      usedGit = true;
    } on FormatException {
      if (!warnedFallback) {
        warnedFallback = true;
        err.writeln(
          '[watch] Git unavailable or not a work tree; falling back to full source scan',
        );
      }
      explicitFiles = null;
    }

    final targetFiles = usedGit
        ? explicitFiles!
        : _collectScopeDartFiles(root, fallbackScopes);
    final fp = _fingerprintFiles(root, targetFiles);
    if (prevFp == fp) {
      if (maxCycles != null && cycle >= maxCycles) break;
      await Future<void>.delayed(Duration(milliseconds: intervalMs));
      continue;
    }
    prevFp = fp;
    cycle++;

    final report = await auditProject(
      root,
      fallbackScopes,
      largeFileLines: largeFileLines,
      rules: rules,
      resolve: resolve,
      maxMemoryMb: maxMemoryMb,
      explicitFiles: usedGit ? explicitFiles : null,
      scopeLabels: usedGit ? scopeLabels : null,
    );
    final scopeNote = usedGit
        ? 'changed vs $changedBase'
        : 'full scan fallback';
    if (prevFindings == null) {
      final rendered = renderAgent(
        report,
        failOn: failOn,
        limit: limit,
        verbose: verbose,
        rulesReminder: projectRulesReminder(root),
      );
      out.write('[watch cycle $cycle] ($scopeNote)\n$rendered');
    } else {
      final delta = computeWatchDelta(prevFindings, report.findings);
      out.write(_renderDelta(cycle, delta, scopeNote));
    }
    prevFindings = report.findings;
    lastExit =
        failOn != null &&
            report.findings.any((f) => f.priority.compareTo(failOn) <= 0)
        ? _exitFindings
        : _exitOk;

    if (maxCycles != null && cycle >= maxCycles) break;
    await Future<void>.delayed(Duration(milliseconds: intervalMs));
  }
  return lastExit;
}
