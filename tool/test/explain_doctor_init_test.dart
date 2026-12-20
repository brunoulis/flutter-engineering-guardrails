import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:flutter_rails_audit/src/explain_cmd.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  test('explain lists all rules and prints playbook for one rule', () async {
    final (cList, listOut, _) = await run(['explain']);
    expect(cList, 0);
    for (final playbook in rulePlaybooks) {
      expect(listOut, contains(playbook.id));
    }

    final (cOne, oneOut, _) = await run([
      'explain',
      'setstate-async-callback',
      '--format',
      'json',
    ]);
    expect(cOne, 0);
    final doc = jsonDecode(oneOut) as Map<String, Object?>;
    expect(doc['id'], 'setstate-async-callback');
    expect(doc['minimal'], isNotEmpty);

    final (cBad, _, errBad) = await run(['explain', 'no-such-rule']);
    expect(cBad, 64);
    expect(errBad, contains('unknown rule'));
  });

  test(
    'doctor reports environment and flags malformed .flutter-rails.yaml',
    () async {
      final root = await Directory.systemTemp.createTemp('rails_doctor_');
      addTearDown(() => root.delete(recursive: true));
      await File(p.join(root.path, 'pubspec.yaml'))
          .writeAsString('name: demo\n');
      await File(p.join(root.path, '.flutter-rails.yaml'))
          .writeAsString('rules: [not, a, map]\n');

      final (code, out, _) = await run([
        'doctor',
        '--root',
        root.path,
        '--format',
        'json',
      ]);
      expect(code, 0);
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['tool'], 'flutter-rails-doctor');
      final checks = (doc['checks'] as List).cast<Map<String, Object?>>();
      expect(
        checks.any((c) => c['id'] == 'auditor' && c['status'] == 'ok'),
        isTrue,
      );
      expect(
        checks.any((c) => c['id'] == 'config' && c['status'] == 'fail'),
        isTrue,
      );
    },
  );

  test(
    'init tailors config for pure Dart vs Flutter, respects dry-run and force',
    () async {
      final dartRoot = await Directory.systemTemp.createTemp(
        'rails_init_dart_',
      );
      addTearDown(() => dartRoot.delete(recursive: true));
      await File(p.join(dartRoot.path, 'pubspec.yaml'))
          .writeAsString('name: my_cli\n');
      await Directory(p.join(dartRoot.path, 'bin')).create();

      final (cDry, dryOut, _) = await run([
        'init',
        '--root',
        dartRoot.path,
        '--dry-run',
        '--format',
        'json',
      ]);
      expect(cDry, 0);
      final dryJson = jsonDecode(dryOut) as Map<String, Object?>;
      expect(dryJson['written'], isFalse);
      expect(dryJson['kind'], 'dart');
      expect(dryJson['content'], contains('"dart_cli"'));
      expect(dryJson['content'], isNot(contains('preferred_state')));
      expect(
        File(p.join(dartRoot.path, '.flutter-rails.yaml')).existsSync(),
        isFalse,
      );

      final (cWrite, _, _) = await run(['init', '--root', dartRoot.path]);
      expect(cWrite, 0);
      expect(
        File(p.join(dartRoot.path, '.flutter-rails.yaml')).existsSync(),
        isTrue,
      );

      final (cDup, _, _) = await run(['init', '--root', dartRoot.path]);
      expect(cDup, 64);

      final (cForce, _, _) = await run([
        'init',
        '--root',
        dartRoot.path,
        '--force',
      ]);
      expect(cForce, 0);

      final flRoot = await Directory.systemTemp.createTemp(
        'rails_init_flutter_',
      );
      addTearDown(() => flRoot.delete(recursive: true));
      await File(p.join(flRoot.path, 'pubspec.yaml')).writeAsString('''
name: my_app
dependencies:
  flutter:
    sdk: flutter
  go_router: ^14.0.0
  flutter_riverpod: ^2.0.0
''');
      await Directory(p.join(flRoot.path, 'macos')).create();
      final (cFl, flOut, _) = await run([
        'init',
        '--root',
        flRoot.path,
        '--format',
        'json',
      ]);
      expect(cFl, 0);
      final flJson = jsonDecode(flOut) as Map<String, Object?>;
      expect(flJson['kind'], 'flutter');
      expect(flJson['content'], contains('"flutter_app"'));
      expect(flJson['content'], contains('platforms: [macos]'));
      expect(flJson['content'], contains('preferred_state: "riverpod"'));
      expect(flJson['content'], contains('routing: "go_router"'));
    },
  );
}
