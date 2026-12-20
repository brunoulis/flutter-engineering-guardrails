import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rails_rules_');
  });

  tearDown(() => root.delete(recursive: true));

  test('rules prints empty message when file does not exist', () async {
    final (code, out, _) = await run(['rules', '--root', root.path]);
    expect(code, 0);
    expect(out, contains('no project rules'));
    expect(File(p.join(root.path, 'dart', 'RULES.md')).existsSync(), isFalse);
  });

  test('rules --add creates file, deduplicates, preserves prose, and supports json', () async {
    final (c1, out1, _) = await run([
      'rules',
      '--root',
      root.path,
      '--add',
      'Return typed   errors instead of dynamic.',
      '--add',
      'Return typed errors instead of dynamic.',
      '--format',
      'json',
    ]);
    expect(c1, 0);
    final j1 = jsonDecode(out1) as Map<String, Object?>;
    expect(j1['tool'], 'flutter-rails-rules');
    expect(j1['rules'], ['Return typed errors instead of dynamic.']);
    expect(j1['added'], ['Return typed errors instead of dynamic.']);
    expect(j1['skipped'], ['Return typed errors instead of dynamic.']);

    final file = File(p.join(root.path, 'dart', 'RULES.md'));
    expect(file.existsSync(), isTrue);
    final content = file.readAsStringSync();
    await file.writeAsString('$content\n## Extra heading\nSome note.\n');

    final (c2, out2, _) = await run([
      'rules',
      '--root',
      root.path,
      '--add',
      'Await stream cancellation on dispose.',
    ]);
    expect(c2, 0);
    expect(out2, contains('added: Await stream cancellation on dispose.'));
    final updated = file.readAsStringSync();
    expect(updated, contains('## Extra heading'));
    expect(updated, contains('Some note.'));
    expect(updated, contains('- Await stream cancellation on dispose.'));
  });

  test('rules rejects empty --add text with exit 64', () async {
    final (code, _, err) = await run([
      'rules',
      '--root',
      root.path,
      '--add',
      '   ',
    ]);
    expect(code, 64);
    expect(err, contains('--add'));
  });
}
