import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/audit_project.dart';
import 'package:flutter_rails_audit/src/cli.dart';
import 'package:flutter_rails_audit/src/import_graph.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  Future<void> put(String rel, String content) async {
    final file = File(p.join(root.path, rel));
    await file.create(recursive: true);
    await file.writeAsString(content);
  }

  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rails_mem_');
    await put('pubspec.yaml', 'name: mem_test\nenvironment:\n  sdk: ^3.0.0\n');
    await put(
      '.dart_tool/package_config.json',
      '{"configVersion":2,"packages":[{"name":"mem_test","rootUri":"../",'
          '"packageUri":"lib/","languageVersion":"3.0"}]}',
    );
  });

  tearDown(() => root.delete(recursive: true));

  test('--max-memory-mb rejects invalid values with exit 64', () async {
    for (final bad in const ['0', '32', 'abc']) {
      final (code, _, err) = await run([
        '--root',
        root.path,
        '--max-memory-mb',
        bad,
      ]);
      expect(code, 64, reason: bad);
      expect(err, contains('--max-memory-mb'));
    }
  });

  test('--low-memory forces syntax-only resolution', () async {
    await put('lib/a.dart', 'class A {}\n');
    final (code, out, _) = await run([
      '--root',
      root.path,
      '--low-memory',
      '--format',
      'json',
    ]);
    expect(code, 0);
    final report = jsonDecode(out) as Map<String, Object?>;
    expect(report['resolution'], 'syntax-only (resolution disabled)');
  });

  test('skips type resolution when budget is below minimum', () async {
    await put('lib/a.dart', 'class A {}\n');
    final report = await auditProject(
      root.path,
      [p.join(root.path, 'lib')],
      resolve: true,
      maxMemoryMb: 256,
      rssMbProvider: () => 50,
    );
    expect(report.resolution, 'syntax-only (memory budget 256MB)');
  });

  test('skips type resolution when initial RSS exceeds 80% budget', () async {
    await put('lib/a.dart', 'class A {}\n');
    final report = await auditProject(
      root.path,
      [p.join(root.path, 'lib')],
      resolve: true,
      maxMemoryMb: 600,
      rssMbProvider: () => 500,
    );
    expect(report.resolution, 'syntax-only (memory budget 600MB)');
  });

  test('downgrades mid-run when RSS exceeds 85% budget', () async {
    for (var i = 0; i < 18; i++) {
      final name = i.toString().padLeft(2, '0');
      await put('lib/f_$name.dart', 'class C$i {}\n');
    }
    var checks = 0;
    final report = await auditProject(
      root.path,
      [p.join(root.path, 'lib')],
      resolve: true,
      maxMemoryMb: 600,
      rssMbProvider: () {
        checks++;
        // First check (pre-run) stays under 80%; interval check hits > 85%.
        return checks == 1 ? 100 : 520;
      },
    );
    expect(report.scannedFiles, 18);
    expect(
      report.resolution,
      'resolved (downgraded to syntax-only after 15 files: '
      'memory budget 600MB reached)',
    );
  });

  test('ImportGraphCollector matches auditImportGraph', () {
    final sources = <String, String>{
      'lib/data/a.dart': "import 'package:mem_test/ui/b.dart';",
      'lib/ui/b.dart': "import '../data/a.dart';",
      'lib/ui/c.dart': "import 'd.dart';",
      'lib/ui/d.dart': "import 'c.dart';",
    };
    final collector = ImportGraphCollector(root.path);
    for (final MapEntry(key: rel, value: content) in sources.entries) {
      collector.addFile(rel, content);
    }
    final incremental = collector.buildFindings();
    final batch = auditImportGraph(root.path, sources);
    expect(
      incremental.map((f) => '${f.priority}:${f.rule}:${f.path}:${f.line}'),
      batch.map((f) => '${f.priority}:${f.rule}:${f.path}:${f.line}'),
    );
  });
}
