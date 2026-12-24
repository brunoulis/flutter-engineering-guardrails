import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'audit_project.dart';
import 'git_scope.dart';
import 'project_rules.dart';
import 'rules_cmd.dart';

typedef CommandOutput = ({int exitCode, String stdout, String stderr});
typedef ProcessRunner = Future<CommandOutput> Function(
  String executable,
  List<String> args, {
  required String workingDirectory,
});

const _skippable = ['format', 'analyze', 'test'];
const _stallAfter = 3;
final _infoNotice = RegExp(r'^info\s+[-•]\s');
const _defaultBaselineRel = '.flutter-guardrails/gate-baseline.json';
const _historyRel = '.flutter-guardrails/gate-history.jsonl';
const _historyGitignoreRel = '.flutter-guardrails/.gitignore';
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

final _gateParser = ArgParser()
  ..addOption(
    'root',
    abbr: 'r',
    defaultsTo: '.',
    help: 'Dart/Flutter package root.',
  )
  ..addMultiOption(
    'skip',
    help: 'Omit checks: format,analyze,test (reported as skip, never pass).',
  )
  ..addOption(
    'repeat',
    defaultsTo: '1',
    help: 'Run tests N times to surface intermittent failures (>= 1).',
  )
  ..addOption(
    'fail-on',
    allowed: ['P0', 'P1', 'P2', 'P3'],
    defaultsTo: 'P1',
    help: 'Audit finding priority threshold that fails the `audit` check.',
  )
  ..addOption(
    'format',
    abbr: 'f',
    allowed: ['text', 'json', 'pr'],
    defaultsTo: 'text',
    help: 'Output format.',
  )
  ..addOption(
    'output',
    abbr: 'o',
    help: 'Write the report to this file instead of stdout.',
  )
  ..addOption(
    'limit',
    defaultsTo: '5',
    help: 'Maximum detail lines shown per check in text output.',
  )
  ..addOption(
    'gate-baseline',
    help: 'Test-count baseline file (default ROOT/$_defaultBaselineRel).',
  )
  ..addFlag(
    'no-update-baseline',
    negatable: false,
    help:
        'Check against the existing baseline without writing updates '
        '(for parallel worktree workers and read-only CI).',
  )
  ..addMultiOption(
    'write-scope',
    help: 'Glob(s) of files a change may touch (repeatable).',
  )
  ..addOption(
    'base',
    defaultsTo: 'HEAD',
    help: 'Git revision --write-scope compares against (default HEAD).',
  )
  ..addOption(
    'large-file-lines',
    defaultsTo: '700',
    help: 'Line count above which the auditor reports a large file.',
  )
  ..addFlag(
    'resolve',
    defaultsTo: true,
    help: 'Resolve types with the analyzer when package_config.json exists.',
  )
  ..addOption(
    'max-memory-mb',
    help: 'Soft RSS budget in MB (>= 64) passed to the auditor.',
  )
  ..addFlag(
    'low-memory',
    negatable: false,
    help: 'Disable type resolution and default --max-memory-mb to 512.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

String get gateUsage =>
    'Usage: flutter_rails_audit gate [options]\n\n'
    'Executable done-check: format, analyze, test (with --repeat), source '
    'parsing,\nunfinished UnimplementedError, structural audit, and test-count '
    'ratchet.\n\n'
    '${_gateParser.usage}';

/// Returns true when `<root>/pubspec.yaml` declares a direct `flutter` dependency.
bool isFlutterPackage(String root) {
  final pubspec = File(p.join(root, 'pubspec.yaml'));
  if (!pubspec.existsSync()) return false;
  try {
    final doc = loadYaml(pubspec.readAsStringSync());
    if (doc is! YamlMap) return false;
    final deps = doc['dependencies'];
    if (deps is YamlMap && deps.containsKey('flutter')) return true;
    final devDeps = doc['dev_dependencies'];
    if (devDeps is YamlMap && devDeps.containsKey('flutter_test')) return true;
  } on Object {
    return false;
  }
  return false;
}

final class GateCheck {
  GateCheck({
    required this.id,
    required this.status,
    required this.summary,
    this.details = const [],
    this.fix,
  });

  final String id;

  /// `pass`, `FAIL`, or `skip`.
  final String status;
  final String summary;
  final List<String> details;
  final String? fix;

  Map<String, Object?> toJson() => {
    'id': id,
    'status': status,
    'summary': summary,
    'details': details,
    'fix': fix,
  };
}

final class TestCounts {
  const TestCounts({
    this.tests = 0,
    this.expects = 0,
    this.strong = 0,
    this.skipped = 0,
  });

  final int tests;
  final int expects;
  final int strong;
  final int skipped;

  Map<String, int> toJson() => {
    'tests': tests,
    'expects': expects,
    'strong': strong,
    'skipped': skipped,
  };

  factory TestCounts.fromJson(Map<String, Object?> json) => TestCounts(
    tests: (json['tests'] as num?)?.toInt() ?? 0,
    expects: (json['expects'] as num?)?.toInt() ?? 0,
    strong: (json['strong'] as num?)?.toInt() ?? 0,
    skipped: (json['skipped'] as num?)?.toInt() ?? 0,
  );

  @override
  bool operator ==(Object other) =>
      other is TestCounts &&
      tests == other.tests &&
      expects == other.expects &&
      strong == other.strong &&
      skipped == other.skipped;

  @override
  int get hashCode => Object.hash(tests, expects, strong, skipped);
}

final class _GateBaseline {
  _GateBaseline(this.files);

  final Map<String, TestCounts> files;

  static _GateBaseline? parse(String raw, String source) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw FormatException('$source: expected a JSON object');
    }
    final rawFiles = decoded['files'];
    if (rawFiles is! Map<String, Object?>) {
      throw FormatException('$source: missing `files` object');
    }
    final files = <String, TestCounts>{};
    for (final entry in rawFiles.entries) {
      final v = entry.value;
      if (v is! Map<String, Object?>) {
        throw FormatException('$source: invalid counts for ${entry.key}');
      }
      files[entry.key] = TestCounts.fromJson(v);
    }
    return _GateBaseline(files);
  }

  static _GateBaseline? readFile(File file) {
    if (!file.existsSync()) return null;
    return parse(file.readAsStringSync(), file.path);
  }

  static _GateBaseline? readHead(String root, String baselinePath) {
    final content = gitShowFileAtHead(root, baselinePath);
    if (content == null) return null;
    try {
      return parse(content, 'HEAD:$baselinePath');
    } on FormatException {
      return null;
    }
  }

  /// Enforces the stricter of working copy and committed `HEAD` baseline so
  /// editing or deleting the working copy cannot lower the ratchet.
  static _GateBaseline? merge(_GateBaseline? a, _GateBaseline? b) {
    if (a == null) return b;
    if (b == null) return a;
    final merged = <String, TestCounts>{};
    final keys = {...a.files.keys, ...b.files.keys};
    for (final k in keys) {
      final x = a.files[k];
      final y = b.files[k];
      if (x == null) {
        merged[k] = y!;
      } else if (y == null) {
        merged[k] = x;
      } else {
        merged[k] = TestCounts(
          tests: x.tests > y.tests ? x.tests : y.tests,
          expects: x.expects > y.expects ? x.expects : y.expects,
          strong: x.strong > y.strong ? x.strong : y.strong,
          skipped: x.skipped < y.skipped ? x.skipped : y.skipped,
        );
      }
    }
    return _GateBaseline(merged);
  }

  String toJsonString() => const JsonEncoder.withIndent('  ').convert({
    'schema_version': 1,
    'files': {
      for (final k in files.keys.toList()..sort()) k: files[k]!.toJson(),
    },
  });

  @override
  bool operator ==(Object other) {
    if (other is! _GateBaseline || files.length != other.files.length) {
      return false;
    }
    for (final entry in files.entries) {
      if (other.files[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hashAll(files.entries.map((e) => Object.hash(e.key, e.value)));
}

/// Finds `UnimplementedError` instantiations in production Dart code via AST
/// (ignores comments and string literals).
List<String> findUnfinished(String relPath, String content) {
  final parsed = parseString(content: content, throwIfDiagnostics: false);
  final visitor = _UnfinishedVisitor(relPath, parsed.lineInfo);
  parsed.unit.accept(visitor);
  return visitor.hits;
}

class _UnfinishedVisitor extends RecursiveAstVisitor<void> {
  _UnfinishedVisitor(this.relPath, this.lineInfo);

  final String relPath;
  final LineInfo lineInfo;
  final List<String> hits = [];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.name.lexeme == 'UnimplementedError') {
      final line = lineInfo.getLocation(node.offset).lineNumber;
      hits.add('$relPath:$line UnimplementedError');
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // Unparsed-as-constructor form: `throw UnimplementedError(...)`
    if (node.target == null && node.methodName.name == 'UnimplementedError') {
      final line = lineInfo.getLocation(node.offset).lineNumber;
      hits.add('$relPath:$line UnimplementedError');
    }
    super.visitMethodInvocation(node);
  }
}

/// Counts Dart test functions, `expect`/`expectLater` calls, strong asserts,
/// and skipped tests using the syntax tree.
TestCounts countDartTests(String content) {
  final parsed = parseString(content: content, throwIfDiagnostics: false);
  final visitor = _TestCountVisitor();
  parsed.unit.accept(visitor);
  return TestCounts(
    tests: visitor.tests,
    expects: visitor.expects,
    strong: visitor.strong,
    skipped: visitor.skipped,
  );
}

class _TestCountVisitor extends RecursiveAstVisitor<void> {
  int tests = 0;
  int expects = 0;
  int strong = 0;
  int skipped = 0;

  bool _isWeakMatcher(Expression expr) {
    final text = expr.toSource().trim();
    return text == 'isNotNull' || text == 'anything';
  }

  bool _isTrivialBoolExpect(List<Expression> positional) {
    if (positional.length < 2) return false;
    final actual = positional[0];
    final matcher = positional[1].toSource().trim();
    if (actual is BooleanLiteral) {
      return (actual.value && (matcher == 'isTrue' || matcher == 'true')) ||
          (!actual.value && (matcher == 'isFalse' || matcher == 'false'));
    }
    return false;
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target == null) {
      final name = node.methodName.name;
      if (name == 'test' || name == 'testWidgets') {
        tests++;
        for (final arg in node.argumentList.arguments) {
          if (arg is NamedArgument && arg.name.lexeme == 'skip') {
            final v = arg.argumentExpression;
            final isDisabled =
                (v is BooleanLiteral && !v.value) || v is NullLiteral;
            if (!isDisabled) skipped++;
            break;
          }
        }
      } else if (name == 'expect' || name == 'expectLater') {
        expects++;
        final positional = [
          for (final a in node.argumentList.arguments)
            if (a is Expression) a,
        ];
        final isWeak =
            positional.length < 2 ||
            _isWeakMatcher(positional[1]) ||
            _isTrivialBoolExpect(positional);
        if (!isWeak) strong++;
      }
    }
    super.visitMethodInvocation(node);
  }
}

/// Runs one gate command and captures its output.
///
/// On Windows the Flutter SDK ships `flutter` (and `dart`) as `.bat` files,
/// which only the shell can find by bare name. A missing executable is returned
/// as a failed command so the gate reports a FAIL check instead of crashing.
Future<CommandOutput> runGateProcess(
  String executable,
  List<String> args, {
  required String workingDirectory,
}) async {
  // cmd.exe writes its own messages in the OEM code page, not UTF-8.
  const lenientUtf8 = Utf8Codec(allowMalformed: true);
  try {
    final res = await Process.run(
      executable,
      args,
      workingDirectory: workingDirectory,
      runInShell: Platform.isWindows,
      stdoutEncoding: lenientUtf8,
      stderrEncoding: lenientUtf8,
    );
    return (
      exitCode: res.exitCode,
      stdout: '${res.stdout}',
      stderr: '${res.stderr}',
    );
  } on ProcessException catch (e) {
    return (
      exitCode: 127,
      stdout: '',
      stderr: 'cannot start $executable: ${e.message}',
    );
  }
}

List<String> _collectDartFiles(String root, String dirName) {
  final dir = Directory(p.join(root, dirName));
  if (!dir.existsSync()) return const [];
  final out = <String>[];
  void walk(Directory d) {
    for (final entity in d.listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is Directory) {
        if (_excludedDirs.contains(name)) continue;
        if (p.equals(d.path, root) && _platformDirs.contains(name)) continue;
        walk(entity);
      } else if (entity is File &&
          name.endsWith('.dart') &&
          !isGenerated(entity.path)) {
        out.add(p.normalize(entity.path));
      }
    }
  }

  walk(dir);
  out.sort();
  return out;
}

String _relPosix(String root, String absPath) =>
    p.posix.joinAll(p.split(p.relative(absPath, from: root)));

String _firstLine(String s) => s
    .split(RegExp(r'\r?\n'))
    .map((l) => l.trim())
    .firstWhere((l) => l.isNotEmpty, orElse: () => '');

bool _reportsNoTests(String stdout, String stderr) {
  final combined = '$stdout\n$stderr'.toLowerCase();
  return combined.contains('no tests ran') ||
      combined.contains('0 tests passed') ||
      combined.contains('all tests skipped') ||
      combined.contains('did not match any tests');
}

String _sourceHash(String root, List<String> files) {
  // FNV-1a 64-bit over relative paths and contents (stable, no crypto dep).
  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  void feed(List<int> bytes) {
    for (final b in bytes) {
      hash = ((hash ^ BigInt.from(b)) * prime) & mask;
    }
  }

  for (final file in files) {
    feed(utf8.encode(_relPosix(root, file)));
    feed([0]);
    try {
      feed(File(file).readAsBytesSync());
    } on FileSystemException {
      feed([1]);
    }
    feed([0]);
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

({bool stalled, int bestBefore}) _trackStall(
  String root,
  String checkSet,
  String hash,
  int failingItems,
) {
  final historyFile = File(p.join(root, _historyRel));
  if (failingItems == 0) {
    if (historyFile.existsSync()) {
      try {
        historyFile.deleteSync();
      } on FileSystemException {
        // non-fatal cleanup
      }
    }
    return (stalled: false, bestBefore: 0);
  }

  final entries = <Map<String, Object?>>[];
  if (historyFile.existsSync()) {
    try {
      for (final line in historyFile.readAsLinesSync()) {
        if (line.trim().isEmpty) continue;
        final decoded = jsonDecode(line);
        if (decoded is Map<String, Object?>) entries.add(decoded);
      }
    } on Object {
      entries.clear();
    }
  }

  final matching = [
    for (final e in entries)
      if (e['checks'] == checkSet) e,
  ];
  final lastHash = matching.isEmpty ? null : matching.last['hash'] as String?;
  final updated = lastHash == hash
      ? matching
      : [
          ...matching,
          {'checks': checkSet, 'hash': hash, 'failing_items': failingItems},
        ];

  if (lastHash != hash) {
    try {
      historyFile.parent.createSync(recursive: true);
      final gitignore = File(p.join(root, _historyGitignoreRel));
      if (!gitignore.existsSync()) {
        gitignore.writeAsStringSync('gate-history.jsonl\n');
      }
      final sink = StringBuffer();
      for (final e in updated) {
        sink.writeln(jsonEncode(e));
      }
      historyFile.writeAsStringSync(sink.toString());
    } on FileSystemException {
      // non-fatal history persistence
    }
  }

  if (updated.length < _stallAfter + 1) {
    return (stalled: false, bestBefore: 0);
  }
  final earlier = updated.sublist(0, updated.length - _stallAfter);
  final recent = updated.sublist(updated.length - _stallAfter);
  final bestBefore = earlier
      .map((e) => (e['failing_items'] as num).toInt())
      .reduce((a, b) => a < b ? a : b);
  final stalled = recent.every(
    (e) => (e['failing_items'] as num).toInt() >= bestBefore,
  );
  return (stalled: stalled, bestBefore: bestBefore);
}

Future<int> runGateCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
  ProcessRunner? runner,
}) async {
  final ArgResults args;
  try {
    args = _gateParser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(gateUsage);
    return 64;
  }
  if (args.flag('help')) {
    out.writeln(gateUsage);
    return 0;
  }

  int usageError(String message) {
    err
      ..writeln('Error: $message')
      ..writeln(gateUsage);
    return 64;
  }

  if (args.rest.isNotEmpty) {
    return usageError(
      'Unexpected positional arguments: ${args.rest.join(' ')}',
    );
  }

  final skipSet = <String>{};
  for (final raw in args.multiOption('skip')) {
    for (final part in raw.split(',')) {
      final s = part.trim();
      if (s.isEmpty) continue;
      if (!_skippable.contains(s)) {
        return usageError(
          'Unknown check in --skip: $s (allowed: ${_skippable.join(', ')})',
        );
      }
      skipSet.add(s);
    }
  }

  final repeat = int.tryParse(args.option('repeat')!);
  if (repeat == null || repeat < 1) {
    return usageError('--repeat must be a positive integer.');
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
  final noUpdateBaseline = args.flag('no-update-baseline');
  final writeScope = [
    for (final raw in args.multiOption('write-scope'))
      for (final part in raw.split(','))
        if (part.trim().isNotEmpty) part.trim(),
  ];
  if (args.wasParsed('write-scope') && writeScope.isEmpty) {
    return usageError('--write-scope requires at least one non-empty glob.');
  }
  final baseRef = args.option('base')!;

  final rootArg = args.option('root')!;
  if (!Directory(rootArg).existsSync()) {
    return usageError('--root is not an existing directory: $rootArg');
  }
  final root = p.normalize(Directory(rootArg).resolveSymbolicLinksSync());
  final failOn = args.option('fail-on')!;
  final runProc = runner ?? runGateProcess;
  final flutterPkg = isFlutterPackage(root);

  final baselineArg = args.option('gate-baseline');
  final baselinePath = baselineArg == null
      ? p.join(root, _defaultBaselineRel)
      : p.normalize(
          p.isAbsolute(baselineArg) ? baselineArg : p.join(root, baselineArg),
        );
  final baselineFile = File(baselinePath);
  final _GateBaseline? previous;
  try {
    previous = _GateBaseline.merge(
      _GateBaseline.readFile(baselineFile),
      _GateBaseline.readHead(root, baselinePath),
    );
  } on Object catch (e) {
    return usageError('Cannot read gate baseline $baselinePath: $e');
  }

  final prodDirs = [
    for (final d in ['lib', 'bin'])
      if (Directory(p.join(root, d)).existsSync()) d,
  ];
  final prodFiles = [for (final d in prodDirs) ..._collectDartFiles(root, d)];
  final testFiles = _collectDartFiles(root, 'test');

  final checks = <GateCheck>[];

  // 1. format
  if (skipSet.contains('format')) {
    checks.add(GateCheck(id: 'format', status: 'skip', summary: '--skip'));
  } else if (prodDirs.isEmpty && testFiles.isEmpty) {
    checks.add(
      GateCheck(
        id: 'format',
        status: 'FAIL',
        summary: 'no lib/, bin/, or test/ directories found',
        fix: 'run gate on a Dart or Flutter package root',
      ),
    );
  } else {
    final dirs = [
      ...prodDirs,
      if (Directory(p.join(root, 'test')).existsSync()) 'test',
    ];
    final res = await runProc('dart', [
      'format',
      '--output=none',
      '--set-exit-if-changed',
      ...dirs,
    ], workingDirectory: root);
    if (res.exitCode == 0) {
      checks.add(GateCheck(id: 'format', status: 'pass', summary: ''));
    } else {
      final details = [
        for (final l in '${res.stdout}\n${res.stderr}'.split(RegExp(r'\r?\n')))
          if (l.trim().isNotEmpty) l.trim(),
      ];
      checks.add(
        GateCheck(
          id: 'format',
          status: 'FAIL',
          summary: 'formatting diff detected',
          details: details,
          fix: 'dart format ${dirs.join(' ')}',
        ),
      );
    }
  }

  // 2. analyze
  if (skipSet.contains('analyze')) {
    checks.add(GateCheck(id: 'analyze', status: 'skip', summary: '--skip'));
  } else {
    final exe = flutterPkg ? 'flutter' : 'dart';
    // `dart analyze` already passes with info notices; make Flutter match.
    final cmdArgs = flutterPkg
        ? ['analyze', '--no-pub', '--no-fatal-infos']
        : ['analyze'];
    final res = await runProc(exe, cmdArgs, workingDirectory: root);
    final lines = [
      for (final l in '${res.stdout}\n${res.stderr}'.split(RegExp(r'\r?\n')))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    final infos = lines.where(_infoNotice.hasMatch).toList();
    if (res.exitCode == 0) {
      checks.add(
        GateCheck(
          id: 'analyze',
          status: 'pass',
          summary: infos.isEmpty ? exe : '$exe, ${infos.length} info notice(s)',
          details: infos,
        ),
      );
    } else {
      final details = [
        for (final l in lines)
          if (!_infoNotice.hasMatch(l)) l,
        ...infos,
      ];
      checks.add(
        GateCheck(
          id: 'analyze',
          status: 'FAIL',
          summary: '$exe analyze exited ${res.exitCode}',
          details: details,
          fix: '$exe ${cmdArgs.join(' ')}',
        ),
      );
    }
  }

  // 3. test (supports --repeat N)
  if (skipSet.contains('test')) {
    checks.add(GateCheck(id: 'test', status: 'skip', summary: '--skip'));
  } else {
    final exe = flutterPkg ? 'flutter' : 'dart';
    final cmdArgs = flutterPkg ? ['test', '--no-pub'] : ['test'];
    var failedRuns = 0;
    final details = <String>[];
    for (var i = 0; i < repeat; i++) {
      final res = await runProc(exe, cmdArgs, workingDirectory: root);
      final noTests =
          res.exitCode == 0 && _reportsNoTests(res.stdout, res.stderr);
      if (res.exitCode != 0 || noTests) {
        failedRuns++;
        final msg = noTests
            ? 'run ${i + 1}/$repeat: zero tests executed'
            : 'run ${i + 1}/$repeat: ${_firstLine('${res.stderr}\n${res.stdout}')}';
        details.add(msg);
      }
    }
    if (failedRuns == 0) {
      final note = repeat > 1 ? '$repeat/$repeat clean runs' : exe;
      checks.add(GateCheck(id: 'test', status: 'pass', summary: note));
    } else {
      final intermittent = repeat > 1 && failedRuns < repeat;
      final summary = intermittent
          ? 'failed $failedRuns of $repeat runs (intermittent)'
          : repeat > 1
          ? 'failed $failedRuns of $repeat runs'
          : '$exe test failed';
      checks.add(
        GateCheck(
          id: 'test',
          status: 'FAIL',
          summary: summary,
          details: details,
          fix: '$exe ${cmdArgs.join(' ')}',
        ),
      );
    }
  }

  // 4. source + 6. audit (single pass via auditProject)
  ProjectRules? rules;
  final configFile = File(p.join(root, '.flutter-rails.yaml'));
  if (configFile.existsSync()) {
    try {
      rules = ProjectRules.parse(configFile.readAsStringSync());
    } on FormatException catch (e) {
      return usageError(e.message);
    }
  }
  final scopeDirs = [for (final d in prodDirs) p.join(root, d)];
  final report = await auditProject(
    root,
    scopeDirs,
    largeFileLines: largeFileLines,
    rules: rules,
    resolve: resolve,
    maxMemoryMb: maxMemoryMb,
    explicitFiles: prodFiles,
  );
  if (prodFiles.isEmpty) {
    checks.add(
      GateCheck(
        id: 'source',
        status: 'FAIL',
        summary: 'no production Dart files found',
        fix: 'run gate on a package with lib/ or bin/ Dart sources',
      ),
    );
  } else if (report.parseErrors.isNotEmpty) {
    checks.add(
      GateCheck(
        id: 'source',
        status: 'FAIL',
        summary:
            '${report.parseErrors.length} file(s) had syntax errors: checks incomplete',
        details: [
          for (final e in report.parseErrors.entries)
            '${e.key}: ${e.value.first}',
        ],
        fix: 'fix the Dart syntax error(s) and re-run gate',
      ),
    );
  } else {
    checks.add(
      GateCheck(
        id: 'source',
        status: 'pass',
        summary: '${report.scannedFiles} production files parsed',
      ),
    );
  }

  // 5. unfinished (UnimplementedError in production code)
  final unfinishedHits = <String>[];
  for (final file in prodFiles) {
    try {
      unfinishedHits.addAll(
        findUnfinished(_relPosix(root, file), File(file).readAsStringSync()),
      );
    } on Object {
      // already captured if unreadable/invalid
    }
  }
  if (unfinishedHits.isEmpty) {
    checks.add(GateCheck(id: 'unfinished', status: 'pass', summary: ''));
  } else {
    checks.add(
      GateCheck(
        id: 'unfinished',
        status: 'FAIL',
        summary: '${unfinishedHits.length} occurrence(s)',
        details: unfinishedHits,
        fix: 'implement the path or return an explicit typed error instead of UnimplementedError',
      ),
    );
  }

  // 6. audit findings threshold
  final gated = [
    for (final f in report.findings)
      if (f.priority.compareTo(failOn) <= 0) f,
  ];
  if (gated.isEmpty) {
    checks.add(
      GateCheck(id: 'audit', status: 'pass', summary: '0 findings >= $failOn'),
    );
  } else {
    checks.add(
      GateCheck(
        id: 'audit',
        status: 'FAIL',
        summary: '${gated.length} finding(s) >= $failOn',
        details: [
          for (final f in gated) '${f.priority} ${f.rule} ${f.path}:${f.line}',
        ],
        fix: 'run flutter_rails_audit --root . --format agent and resolve or justify each finding',
      ),
    );
  }

  // 7. test-count ratchet
  final currentCounts = <String, TestCounts>{};
  for (final file in testFiles) {
    try {
      currentCounts[_relPosix(root, file)] = countDartTests(
        File(file).readAsStringSync(),
      );
    } on Object {
      // skip unreadable test file
    }
  }
  final totalTests = currentCounts.values.fold(0, (a, b) => a + b.tests);
  final totalExpects = currentCounts.values.fold(0, (a, b) => a + b.expects);
  final totalStrong = currentCounts.values.fold(0, (a, b) => a + b.strong);
  final totalSkipped = currentCounts.values.fold(0, (a, b) => a + b.skipped);
  final testRegressions = <String>[];
  if (previous != null) {
    for (final entry in previous.files.entries) {
      final before = entry.value;
      final after = currentCounts[entry.key] ?? const TestCounts();
      if (after.tests < before.tests) {
        testRegressions.add(
          '${entry.key}: tests ${before.tests} -> ${after.tests}',
        );
      }
      if (after.expects < before.expects) {
        testRegressions.add(
          '${entry.key}: expects ${before.expects} -> ${after.expects}',
        );
      }
      if (after.strong < before.strong) {
        testRegressions.add(
          '${entry.key}: strong expects ${before.strong} -> ${after.strong}',
        );
      }
      if (after.skipped > before.skipped) {
        testRegressions.add(
          '${entry.key}: skipped tests ${before.skipped} -> ${after.skipped}',
        );
      }
    }
  }
  if (testRegressions.isEmpty) {
    checks.add(
      GateCheck(
        id: 'test-count',
        status: 'pass',
        summary:
            '$totalTests tests, $totalExpects expects ($totalStrong strong), '
            '$totalSkipped skipped',
      ),
    );
  } else {
    checks.add(
      GateCheck(
        id: 'test-count',
        status: 'FAIL',
        summary: '${testRegressions.length} test ratchet regression(s)',
        details: testRegressions,
        fix:
            'restore removed tests/expects or ask the user to approve committing a lowered $_defaultBaselineRel',
      ),
    );
  }

  // 8. write-scope (optional: enforces worker file ownership against --base)
  if (writeScope.isNotEmpty) {
    try {
      final changed = await gitChangedAllFiles(root, base: baseRef);
      final nonExempt = [
        for (final f in changed)
          if (!f.startsWith('.flutter-guardrails/') &&
              !f.contains('/.flutter-guardrails/') &&
              f != 'dart/RULES.md' &&
              !f.endsWith('/dart/RULES.md'))
            f,
      ];
      final outside = [
        for (final f in nonExempt)
          if (!writeScope.any((g) => matchesGlob(g, f)))
            '$f: outside --write-scope',
      ];
      if (outside.isEmpty) {
        checks.add(
          GateCheck(
            id: 'write-scope',
            status: 'pass',
            summary:
                '${nonExempt.length} changed file(s) against $baseRef, all within --write-scope',
          ),
        );
      } else {
        checks.add(
          GateCheck(
            id: 'write-scope',
            status: 'FAIL',
            summary:
                '${outside.length} changed file(s) outside the agreed scope',
            details: outside,
            fix: 'revert those changes, or ask the user to widen --write-scope',
          ),
        );
      }
    } on FormatException catch (e) {
      checks.add(
        GateCheck(
          id: 'write-scope',
          status: 'FAIL',
          summary: 'changed files could not be listed',
          details: [e.message],
          fix: 'run gate inside a Git work tree with a valid --base, or remove --write-scope',
        ),
      );
    }
  }

  final failedIds = [
    for (final c in checks)
      if (c.status == 'FAIL') c.id,
  ];
  final skippedIds = [
    for (final c in checks)
      if (c.status == 'skip') c.id,
  ];

  final notes = <String>[];
  final reminder = projectRulesReminder(root);
  if (reminder != null) notes.add(reminder);

  var baselineWritten = false;
  if (failedIds.isEmpty) {
    final next = _GateBaseline(currentCounts);
    if (previous != next) {
      if (noUpdateBaseline) {
        notes.add(
          'baseline: unchanged (--no-update-baseline; ${baselineFile.path} not written)',
        );
      } else {
        try {
          await baselineFile.parent.create(recursive: true);
          await baselineFile.writeAsString('${next.toJsonString()}\n');
          baselineWritten = true;
          notes.add('baseline: wrote ${baselineFile.path}');
        } on FileSystemException catch (e) {
          err.writeln('Error: cannot write ${baselineFile.path}: ${e.message}');
          return 74;
        }
      }
    }
  }

  final failingItems = checks
      .where((c) => c.status == 'FAIL')
      .fold(0, (sum, c) => sum + (c.details.isEmpty ? 1 : c.details.length));
  final attempted = [
    for (final c in checks)
      if (c.status != 'skip') c.id,
  ].join(',');
  final hash = _sourceHash(root, [...prodFiles, ...testFiles]);
  final trend = _trackStall(root, attempted, hash, failingItems);
  if (trend.stalled) {
    notes.add(
      'stalled: the last $_stallAfter changes did not get below '
      '${trend.bestBefore} failing item(s) (now $failingItems); stop editing, '
      'show the user what still fails and ask how to proceed',
    );
  }

  final verdict = failedIds.isNotEmpty
      ? 'gate: FAIL (${failedIds.join(', ')})'
      : skippedIds.isNotEmpty
      ? 'gate: PASS (skipped: ${skippedIds.join(', ')})'
      : 'gate: PASS';

  final String rendered;
  if (args.option('format') == 'json') {
    rendered = const JsonEncoder.withIndent('  ').convert({
      'tool': 'flutter-rails-gate',
      'schema_version': 1,
      'status': failedIds.isEmpty ? 'PASS' : 'FAIL',
      'verdict': verdict,
      'failing_items': failingItems,
      'stalled': trend.stalled,
      'notes': notes,
      'checks': [for (final c in checks) c.toJson()],
      'baseline': {'path': baselinePath, 'written': baselineWritten},
    });
  } else if (args.option('format') == 'pr') {
    String mdCell(String text) =>
        text.replaceAll('|', r'\|').replaceAll('\n', ' ');
    final badge = failedIds.isEmpty ? 'PASS' : 'FAIL';
    final buf = StringBuffer()
      ..writeln('### flutter_rails_audit gate — $badge\n')
      ..writeln('| Check | Status | Summary |')
      ..writeln('| --- | --- | --- |');
    for (final c in checks) {
      buf.writeln('| `${c.id}` | ${c.status} | ${mdCell(c.summary)} |');
    }
    final failedChecks = checks.where((c) => c.status == 'FAIL').toList();
    if (failedChecks.isNotEmpty) {
      buf.writeln('\n#### Action required\n');
      for (final c in failedChecks) {
        buf.writeln('- **`${c.id}`** — ${mdCell(c.summary)}');
        for (final d in c.details.take(limit)) {
          buf.writeln('  - `${d.replaceAll('`', "'").replaceAll('\n', ' ')}`');
        }
        if (c.details.length > limit) {
          buf.writeln(
            '  - _... ${c.details.length - limit} more (`--limit N`)_',
          );
        }
        if (c.fix != null) {
          buf.writeln('  - fix: `${c.fix!.replaceAll('`', "'")}`');
        }
      }
    }
    if (notes.isNotEmpty) {
      buf.writeln('\n#### Notes\n');
      for (final n in notes) {
        buf.writeln('- ${mdCell(n)}');
      }
    }
    buf.writeln('\n`$verdict`');
    rendered = buf.toString();
  } else {
    final buf = StringBuffer();
    for (final c in checks) {
      final line = '${c.status.padRight(4)}  ${c.id.padRight(14)} ${c.summary}'
          .trimRight();
      buf.writeln(line);
      if (c.status == 'FAIL' || c.details.isNotEmpty) {
        for (final d in c.details.take(limit)) {
          buf.writeln('      $d');
        }
        if (c.details.length > limit) {
          buf.writeln('      ... ${c.details.length - limit} more (--limit N)');
        }
        if (c.fix != null) {
          buf.writeln('      fix: ${c.fix}');
        }
      }
    }
    for (final n in notes) {
      buf.writeln(n);
    }
    buf.writeln(verdict);
    rendered = buf.toString();
  }

  final output = args.option('output');
  final withNewline = rendered.endsWith('\n') ? rendered : '$rendered\n';
  if (output == null) {
    out.write(withNewline);
  } else {
    try {
      final outFile = File(output);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsString(withNewline);
    } on FileSystemException catch (e) {
      err.writeln('Error: cannot write $output: ${e.message}');
      return 74;
    }
    out.writeln('Report written to $output');
  }
  return failedIds.isEmpty ? 0 : 1;
}
