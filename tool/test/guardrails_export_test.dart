import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  test(
    '--format guardrails emits valid v1 complete and incomplete exports',
    () async {
      final root = await Directory.systemTemp.createTemp('rails_guardrails_');
      addTearDown(() => root.delete(recursive: true));
      await File(p.join(root.path, 'lib', 'ok.dart')).create(recursive: true);
      await File(p.join(root.path, 'lib', 'ok.dart')).writeAsString('''
class S extends State<W> {
  final c = TextEditingController();
}
''');

      final (c1, out1, _) = await run([
        '--root',
        root.path,
        '--format',
        'guardrails',
      ]);
      expect(c1, 0);
      final doc = jsonDecode(out1) as Map<String, Object?>;
      expect(doc['schemaVersion'], '1.0.0');
      expect(doc['analysisStatus'], 'COMPLETE');
      final producer = doc['producer'] as Map<String, Object?>;
      expect(producer['skill'], 'flutter-engineering-guardrails');
      expect(producer['tool'], 'flutter_rails_audit');
      final scope = doc['scope'] as Map<String, Object?>;
      expect(scope['complete'], isTrue);
      expect(scope['filesInspected'], 1);
      expect(scope['omissions'], isEmpty);
      final checks = (doc['checks'] as List).cast<Map<String, Object?>>();
      expect(
        checks.any(
          (c) => c['id'] == 'runtime-tests' && c['status'] == 'UNVERIFIED',
        ),
        isTrue,
      );
      final findings = (doc['findings'] as List).cast<Map<String, Object?>>();
      expect(findings.single['ruleId'], 'undisposed-controller');
      expect(findings.single['severity'], 'P2');
      expect(findings.single['disposition'], 'REVIEW');

      // Parse error produces INCOMPLETE with an explicit omission.
      await File(p.join(root.path, 'lib', 'bad.dart')).writeAsString('class {');
      final (c2, out2, _) = await run([
        '--root',
        root.path,
        '--format',
        'guardrails',
      ]);
      expect(c2, 0);
      final doc2 = jsonDecode(out2) as Map<String, Object?>;
      expect(doc2['analysisStatus'], 'INCOMPLETE');
      final scope2 = doc2['scope'] as Map<String, Object?>;
      expect(scope2['complete'], isFalse);
      final omissions = (scope2['omissions'] as List)
          .cast<Map<String, Object?>>();
      expect(omissions.any((o) => o['path'] == 'lib/bad.dart'), isTrue);
    },
  );

  test(
    '--format guardrails marks incremental --changed runs as INCOMPLETE',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'rails_guardrails_chg_',
      );
      addTearDown(() => root.delete(recursive: true));
      await File(p.join(root.path, 'lib', 'a.dart')).create(recursive: true);
      await File(p.join(root.path, 'lib', 'a.dart'))
          .writeAsString('final x = 1;\n');
      await Process.run('git', ['-C', root.path, 'init', '--quiet']);
      await Process.run('git', ['-C', root.path, 'add', '.']);

      final (code, out, _) = await run([
        '--root',
        root.path,
        '--changed',
        '--format',
        'guardrails',
      ]);
      expect(code, 0);
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['analysisStatus'], 'INCOMPLETE');
      final omissions = ((doc['scope'] as Map)['omissions'] as List)
          .cast<Map<String, Object?>>();
      expect(
        omissions.any((o) => '${o['reason']}'.contains('--changed')),
        isTrue,
      );
    },
  );
}
