import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'audit_project.dart';

const _traceExitOk = 0;
const _traceExitUsage = 64;
const _traceExitIo = 74;

const _excludedTraceDirs = {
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
  'test',
  'integration_test',
};

const _entryBaseClasses = {'StatelessWidget', 'StatefulWidget', 'State'};
const _entryClassSuffixes = ['Screen', 'Page', 'View', 'Widget', 'ViewModel'];

final _traceParser = ArgParser()
  ..addOption('root', abbr: 'r', defaultsTo: '.', help: 'Package root.')
  ..addOption(
    'max-hops',
    defaultsTo: '2',
    help: 'Maximum call hops before flagging PINBALL_INDIRECTION.',
  )
  ..addOption(
    'format',
    abbr: 'f',
    allowed: ['text', 'agent', 'json'],
    defaultsTo: 'agent',
    help: 'Output format.',
  )
  ..addOption(
    'output',
    abbr: 'o',
    help: 'Write the trace output to this file instead of stdout.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show trace help.');

String get traceUsage =>
    'Usage: flutter_rails_audit trace [options]\n\n'
    'Trace UI/ViewModel action call chains across local Dart files to detect\n'
    'PINBALL_INDIRECTION (> --max-hops or >= 4 files).\n\n'
    '${_traceParser.usage}';

final class TraceEntry {
  const TraceEntry({
    required this.label,
    required this.file,
    required this.line,
    required this.maxHops,
    required this.filesTouched,
    required this.chain,
    required this.flags,
  });

  final String label;
  final String file;
  final int line;
  final int maxHops;
  final List<String> filesTouched;
  final List<String> chain;
  final List<String> flags;

  Map<String, Object?> toJson() => {
    'label': label,
    'file': file,
    'line': line,
    'maxHops': maxHops,
    'filesTouched': filesTouched,
    'chain': chain,
    'flags': flags,
  };
}

final class TraceReport {
  const TraceReport({
    required this.root,
    required this.filesInspected,
    required this.maxHopsLimit,
    required this.entries,
    required this.pinballCount,
  });

  final String root;
  final int filesInspected;
  final int maxHopsLimit;
  final List<TraceEntry> entries;
  final int pinballCount;

  Map<String, Object?> toJson() => {
    'root': root,
    'filesInspected': filesInspected,
    'maxHopsLimit': maxHopsLimit,
    'pinballCount': pinballCount,
    'entries': [for (final e in entries) e.toJson()],
  };
}

final class _FnNode {
  _FnNode({
    required this.key,
    required this.file,
    required this.name,
    required this.callees,
  });

  final String key;
  final String file;
  final String name;
  final List<String> callees;
}

final class _RawEntry {
  _RawEntry({
    required this.label,
    required this.file,
    required this.line,
    required this.fnKey,
  });

  final String label;
  final String file;
  final int line;
  final String fnKey;
}

const _ignoredStdMethods = {
  'toString',
  'copyWith',
  'map',
  'where',
  'toList',
  'toSet',
  'add',
  'addAll',
  'putIfAbsent',
  'contains',
  'isEmpty',
  'isNotEmpty',
  'length',
  'notifyListeners',
  'setState',
  'dispose',
  'build',
  'cast',
  'forEach',
  'fold',
  'join',
  'split',
  'trim',
  'get',
  'set',
  'of',
  'maybeOf',
};

final class _CallCollector extends RecursiveAstVisitor<void> {
  final calls = <String>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (name.isNotEmpty && !_ignoredStdMethods.contains(name)) {
      final code = name.codeUnitAt(0);
      if (code < 65 || code > 90) calls.add(name);
    }
    super.visitMethodInvocation(node);
  }
}

void _collectDartFiles(Directory dir, List<String> out) {
  for (final entity in dir.listSync(followLinks: false)) {
    final base = p.basename(entity.path);
    if (entity is Directory) {
      if (_excludedTraceDirs.contains(base)) continue;
      _collectDartFiles(entity, out);
    } else if (entity is File &&
        entity.path.endsWith('.dart') &&
        !isGenerated(entity.path)) {
      out.add(entity.path);
    }
  }
}

TraceReport traceProject(String root, {int maxHopsLimit = 2}) {
  final libDir = Directory(p.join(root, 'lib'));
  final scanRoot = libDir.existsSync() ? libDir : Directory(root);
  final files = <String>[];
  if (scanRoot.existsSync()) _collectDartFiles(scanRoot, files);
  files.sort();

  final nodes = <String, _FnNode>{};
  final byName = <String, List<String>>{};
  final rawEntries = <_RawEntry>[];

  for (final file in files) {
    final rel = p.posix.joinAll(p.split(p.relative(file, from: root)));
    final String content;
    try {
      content = File(file).readAsStringSync();
    } on Exception {
      continue;
    }
    final parsed = parseString(content: content, throwIfDiagnostics: false);
    final lines = parsed.lineInfo;

    for (final decl in parsed.unit.declarations) {
      if (decl is FunctionDeclaration && !decl.isGetter && !decl.isSetter) {
        final name = decl.name.lexeme;
        final collector = _CallCollector();
        decl.functionExpression.body.accept(collector);
        final key = '$rel::$name';
        nodes[key] = _FnNode(
          key: key,
          file: rel,
          name: name,
          callees: collector.calls,
        );
        byName.putIfAbsent(name, () => []).add(key);
      } else if (decl is ClassDeclaration) {
        final className = decl.namePart.typeName.lexeme;
        final base = decl.extendsClause?.superclass.name.lexeme ?? '';
        final isEntryOwner =
            _entryBaseClasses.contains(base) ||
            _entryClassSuffixes.any(className.endsWith);
        final body = decl.body;
        if (body is! BlockClassBody) continue;
        for (final m in body.members.whereType<MethodDeclaration>()) {
          if (m.isGetter || m.isSetter || m.isOperator) continue;
          final methodName = m.name.lexeme;
          final collector = _CallCollector();
          m.body.accept(collector);
          final key = '$rel::$className.$methodName';
          nodes[key] = _FnNode(
            key: key,
            file: rel,
            name: '$className.$methodName',
            callees: collector.calls,
          );
          byName.putIfAbsent(methodName, () => []).add(key);
          byName.putIfAbsent('$className.$methodName', () => []).add(key);
          if (isEntryOwner &&
              methodName != 'dispose' &&
              methodName != 'initState') {
            rawEntries.add(
              _RawEntry(
                label: '$className.$methodName',
                file: rel,
                line: lines.getLocation(m.offset).lineNumber,
                fnKey: key,
              ),
            );
          }
        }
      }
    }
  }

  String? resolveCallee(String name, String currentFile, Set<String> visited) {
    final candidates = byName[name];
    if (candidates == null || candidates.isEmpty) return null;
    for (final k in candidates) {
      if (nodes[k]!.file != currentFile && !visited.contains(k)) return k;
    }
    for (final k in candidates) {
      if (!visited.contains(k)) return k;
    }
    return null;
  }

  final entries = <TraceEntry>[];
  var pinballCount = 0;

  for (final raw in rawEntries) {
    final touched = <String>{raw.file};
    var bestHops = 0;
    var bestChain = <String>['${raw.label} (${raw.file})'];
    final visited = <String>{raw.fnKey};
    final curChain = <String>[];
    var visits = 0;

    void walk(String key, int depth) {
      const maxDepth = 8;
      const maxVisits = 256;
      if (visits >= maxVisits) return;
      visits++;
      final node = nodes[key];
      if (node == null) return;
      touched.add(node.file);
      curChain.add('${node.name} (${node.file})');
      if (depth > bestHops) {
        bestHops = depth;
        bestChain = List<String>.of(curChain);
      }
      if (depth < maxDepth) {
        for (final callee in node.callees) {
          if (visits >= maxVisits) break;
          final next = resolveCallee(callee, node.file, visited);
          if (next != null && visited.add(next)) {
            walk(next, depth + 1);
            visited.remove(next);
          }
        }
      }
      curChain.removeLast();
    }

    walk(raw.fnKey, 0);
    final filesList = touched.toList()..sort();
    final flags = <String>[
      if (bestHops > maxHopsLimit || filesList.length >= 4)
        'PINBALL_INDIRECTION',
    ];
    if (flags.isNotEmpty) pinballCount++;
    entries.add(
      TraceEntry(
        label: raw.label,
        file: raw.file,
        line: raw.line,
        maxHops: bestHops,
        filesTouched: filesList,
        chain: bestChain,
        flags: flags,
      ),
    );
  }

  return TraceReport(
    root: root,
    filesInspected: files.length,
    maxHopsLimit: maxHopsLimit,
    entries: entries,
    pinballCount: pinballCount,
  );
}

String formatTraceAgent(TraceReport r) {
  final b = StringBuffer()
    ..writeln(
      'trace: ${r.entries.length} entries, ${r.pinballCount} pinball '
      '(max-hops=${r.maxHopsLimit}, files=${r.filesInspected})',
    );
  for (final e in r.entries) {
    final flag = e.flags.isEmpty ? 'OK' : e.flags.join(',');
    b.writeln(
      '  [$flag] ${e.label} (${e.file}:${e.line}) '
      'hops=${e.maxHops} files=${e.filesTouched.length} '
      'chain=${e.chain.join(' -> ')}',
    );
  }
  return b.toString();
}

String formatTraceText(TraceReport r) {
  final b = StringBuffer()
    ..writeln('flutter_rails_audit trace — ${r.root}')
    ..writeln(
      'files inspected: ${r.filesInspected} | entries: ${r.entries.length} '
      '| pinball: ${r.pinballCount} (max-hops ${r.maxHopsLimit})',
    );
  for (final e in r.entries) {
    final flags = e.flags.isEmpty ? 'none' : e.flags.join(', ');
    b
      ..writeln('\n${e.label} (${e.file}:${e.line})')
      ..writeln(
        '  hops: ${e.maxHops} | files: ${e.filesTouched.length} | flags: $flags',
      )
      ..writeln('  chain: ${e.chain.join(' -> ')}');
  }
  return b.toString();
}

Future<int> runTraceCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final ArgResults args;
  try {
    args = _traceParser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(traceUsage);
    return _traceExitUsage;
  }
  if (args.flag('help')) {
    out.writeln(traceUsage);
    return _traceExitOk;
  }
  final maxHops = int.tryParse(args.option('max-hops')!);
  if (maxHops == null || maxHops < 0) {
    err.writeln('Error: --max-hops must be a non-negative integer.');
    return _traceExitUsage;
  }
  final rootArg = args.option('root')!;
  if (!Directory(rootArg).existsSync()) {
    err.writeln('Error: --root is not an existing directory: $rootArg');
    return _traceExitUsage;
  }
  final root = p.normalize(Directory(rootArg).resolveSymbolicLinksSync());
  final report = traceProject(root, maxHopsLimit: maxHops);
  final formatted = switch (args.option('format')) {
    'json' =>
      '${const JsonEncoder.withIndent('  ').convert(report.toJson())}\n',
    'text' => formatTraceText(report),
    _ => formatTraceAgent(report),
  };
  final outputPath = args.option('output');
  if (outputPath != null) {
    try {
      File(outputPath).writeAsStringSync(formatted);
    } on FileSystemException catch (e) {
      err.writeln('Error writing $outputPath: ${e.message}');
      return _traceExitIo;
    }
  } else {
    out.write(formatted);
  }
  return _traceExitOk;
}
