import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:flutter_rails_audit/src/gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rails_gate_');
    await File(p.join(root.path, 'pubspec.yaml')).writeAsString('''
name: sample_pkg
environment:
  sdk: ^3.13.0
''');
    await File(p.join(root.path, 'lib', 'sample.dart')).create(recursive: true);
    await File(p.join(root.path, 'lib', 'sample.dart')).writeAsString('''
int add(int a, int b) => a + b;
''');
    await File(p.join(root.path, 'test', 'sample_test.dart'))
        .create(recursive: true);
    await File(p.join(root.path, 'test', 'sample_test.dart')).writeAsString('''
void main() {
  test('adds numbers', () {
    expect(add(1, 2), equals(3));
    expect(add(0, 0), 0);
  });
}
''');
  });

  tearDown(() => root.delete(recursive: true));

  ProcessRunner okRunner() =>
      (exe, args, {required workingDirectory}) async =>
          (exitCode: 0, stdout: '00:01 +1: All tests passed!\n', stderr: '');

  Future<(int, String, String)> runGate(
    List<String> args, {
    ProcessRunner? runner,
  }) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(
      ['gate', '--root', root.path, ...args],
      out: out,
      err: err,
      gateRunner: runner ?? okRunner(),
    );
    return (code, out.toString(), err.toString());
  }

  test('countDartTests counts tests, expects, strong expects, and skipped', () {
    final counts = countDartTests('''
void main() {
  test('strong', () {
    expect(1 + 1, 2);
    expectLater(fut, completes);
  });
  testWidgets('weak and skip', (t) {
    expect(value, isNotNull);
    expect(true, isTrue);
    expect(other, anything);
  }, skip: 'later');
  test('skip false does not count', () {}, skip: false);
}
''');
    expect(counts.tests, 3);
    expect(counts.expects, 5);
    expect(counts.strong, 2);
    expect(counts.skipped, 1);
  });

  test('findUnfinished detects AST UnimplementedError and ignores comments/strings', () {
    final hits = findUnfinished('lib/a.dart', '''
// throw UnimplementedError('comment');
const s = "UnimplementedError()";
void f() {
  throw UnimplementedError('todo');
}
void g() {
  throw new UnimplementedError();
}
''');
    expect(hits, hasLength(2));
    expect(hits.first, 'lib/a.dart:4 UnimplementedError');
    expect(hits.last, 'lib/a.dart:7 UnimplementedError');
  });

  test('passing gate writes baseline; weakened tests fail ratchet', () async {
    final (c1, out1, _) = await runGate([]);
    expect(c1, 0, reason: out1);
    expect(out1, contains('gate: PASS'));
    final baseline = File(
      p.join(root.path, '.flutter-guardrails', 'gate-baseline.json'),
    );
    expect(baseline.existsSync(), isTrue);

    // Replace strong expect with weak matcher.
    await File(p.join(root.path, 'test', 'sample_test.dart')).writeAsString('''
void main() {
  test('adds numbers', () {
    expect(add(1, 2), isNotNull);
    expect(add(0, 0), 0);
  });
}
''');
    final (c2, out2, _) = await runGate([]);
    expect(c2, 1);
    expect(out2, contains('FAIL  test-count'));
    expect(out2, contains('strong expects 2 -> 1'));
  });

  test('--repeat flags intermittent test failures', () async {
    var calls = 0;
    ProcessRunner flakyRunner() =>
        (exe, args, {required workingDirectory}) async {
          if (args.contains('test')) {
            calls++;
            if (calls == 2) {
              return (exitCode: 1, stdout: '', stderr: 'flaky failure');
            }
          }
          return (exitCode: 0, stdout: '+1: All tests passed!\n', stderr: '');
        };

    final (code, out, _) = await runGate([
      '--skip',
      'format,analyze',
      '--repeat',
      '3',
    ], runner: flakyRunner());
    expect(code, 1);
    expect(out, contains('failed 1 of 3 runs (intermittent)'));
    expect(out, contains('skip  format'));
    expect(out, contains('skip  analyze'));
  });

  test('stall detection triggers after 3 non-improving changes', () async {
    await File(p.join(root.path, 'lib', 'sample.dart')).writeAsString('''
int add(int a, int b) => throw UnimplementedError('v0');
''');

    for (var i = 0; i < 4; i++) {
      await File(p.join(root.path, 'lib', 'sample.dart')).writeAsString('''
int add(int a, int b) => throw UnimplementedError('v$i');
''');
      final (code, out, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--format',
        'json',
      ]);
      expect(code, 1);
      final parsed = jsonDecode(out) as Map<String, Object?>;
      if (i < 3) {
        expect(parsed['stalled'], isFalse, reason: 'iteration $i');
      } else {
        expect(
          parsed['stalled'],
          isTrue,
          reason: 'should stall on 3rd non-improving change',
        );
        expect((parsed['notes'] as List).join('\n'), contains('stalled:'));
      }
    }

    // Passing run deletes gate-history.jsonl.
    await File(p.join(root.path, 'lib', 'sample.dart')).writeAsString('''
int add(int a, int b) => a + b;
''');
    final (passCode, _, _) = await runGate(['--skip', 'format,analyze,test']);
    expect(passCode, 0);
    expect(
      File(p.join(root.path, '.flutter-guardrails', 'gate-history.jsonl'))
          .existsSync(),
      isFalse,
    );
  });

  test('gate detects Flutter package via pubspec.yaml', () async {
    await File(p.join(root.path, 'pubspec.yaml')).writeAsString('''
name: app
dependencies:
  flutter:
    sdk: flutter
''');
    final calls = <String>[];
    ProcessRunner spy() => (exe, args, {required workingDirectory}) async {
      calls.add('$exe ${args.join(' ')}');
      return (exitCode: 0, stdout: '+1: All tests passed!\n', stderr: '');
    };
    final (code, _, _) = await runGate([], runner: spy());
    expect(code, 0);
    expect(calls, contains('flutter analyze --no-pub --no-fatal-infos'));
    expect(calls, contains('flutter test --no-pub'));
  });

  test('process runner starts .bat tools such as flutter on Windows', () async {
    await File(p.join(root.path, 'rails_fake_tool.bat'))
        .writeAsString('@echo ran %1\r\n@exit /b 3\r\n');
    final res = await runGateProcess(p.join(root.path, 'rails_fake_tool'), [
      'analyze',
    ], workingDirectory: root.path);
    expect(res.exitCode, 3);
    expect(res.stdout, contains('ran analyze'));
  }, testOn: 'windows');

  test('process runner reports a missing tool instead of throwing', () async {
    final res = await runGateProcess(
      'rails_missing_tool',
      const [],
      workingDirectory: root.path,
    );
    expect(res.exitCode, isNot(0));
    expect(res.stderr, contains('rails_missing_tool'));
  });

  test('analyze shows info notices without failing', () async {
    ProcessRunner withInfo(int analyzeExit, String extra) =>
        (exe, args, {required workingDirectory}) async =>
            args.first == 'analyze'
            ? (
                exitCode: analyzeExit,
                stdout:
                    '   info - old import - lib/a.dart:1:1 - deprecated\n'
                    '   info • old call • lib/b.dart:2:1 • deprecated\n$extra',
                stderr: '',
              )
            : (exitCode: 0, stdout: '+1: All tests passed!\n', stderr: '');

    final (code, out, _) = await runGate([], runner: withInfo(0, ''));
    expect(code, 0);
    expect(out, matches(RegExp(r'pass +analyze +dart, 2 info notice\(s\)')));
    expect(out, contains('lib/a.dart:1:1'));

    // Blocking diagnostics come first, so --limit cannot hide them.
    final (failCode, failOut, _) = await runGate([
      '--limit',
      '1',
    ], runner: withInfo(1, 'warning - unused - lib/c.dart:3:1 - unused\n'));
    expect(failCode, 1);
    expect(failOut, contains('lib/c.dart:3:1'));
    expect(failOut, isNot(contains('lib/a.dart:1:1')));
  });
}
