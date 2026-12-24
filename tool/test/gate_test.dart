import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:flutter_rails_audit/src/gate.dart';
import 'package:flutter_rails_audit/src/git_scope.dart';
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

  test('matchesGlob handles exact paths, *, **, and ?', () {
    expect(matchesGlob('lib/auth/**', 'lib/auth/login.dart'), isTrue);
    expect(matchesGlob('lib/auth/**', 'lib/auth/sub/token.dart'), isTrue);
    expect(matchesGlob('lib/auth/**', 'lib/billing/invoice.dart'), isFalse);
    expect(matchesGlob('lib/**/*.dart', 'lib/sample.dart'), isTrue);
    expect(matchesGlob('lib/**/*.dart', 'lib/a/b/c.dart'), isTrue);
    expect(matchesGlob('test/*_test.dart', 'test/sample_test.dart'), isTrue);
    expect(
      matchesGlob('test/*_test.dart', 'test/sub/sample_test.dart'),
      isFalse,
    );
    expect(matchesGlob('lib/?.dart', 'lib/a.dart'), isTrue);
    expect(matchesGlob('lib/?.dart', 'lib/ab.dart'), isFalse);
    // Non-segment-bounded **/ must not make the slash optional.
    expect(matchesGlob('lib/auth**/index.dart', 'lib/authindex.dart'), isFalse);
    expect(
      matchesGlob('lib/auth**/index.dart', 'lib/auth_v2/index.dart'),
      isTrue,
    );
    // Windows separators, leading ./, and regex metacharacters.
    expect(matchesGlob(r'.\lib\a+b(1).dart', 'lib/a+b(1).dart'), isTrue);
    expect(matchesGlob('lib/a+b(1).dart', 'lib/aab1.dart'), isFalse);
  });

  test(
    '--write-scope rejects empty globs and unexpected positional args',
    () async {
      final (emptyCode, _, emptyErr) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        ' , ',
      ]);
      expect(emptyCode, 64);
      expect(
        emptyErr,
        contains('--write-scope requires at least one non-empty glob'),
      );

      final (posCode, _, posErr) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
        'test/**',
      ]);
      expect(posCode, 64);
      expect(posErr, contains('Unexpected positional arguments'));
    },
  );

  test('--no-update-baseline enforces ratchet without creating or modifying baseline', () async {
    final baseline = File(
      p.join(root.path, '.flutter-guardrails', 'gate-baseline.json'),
    );

    final (c0, out0, _) = await runGate([
      '--skip',
      'format,analyze,test',
      '--no-update-baseline',
      '--format',
      'json',
    ]);
    expect(c0, 0, reason: out0);
    expect(baseline.existsSync(), isFalse);
    final parsed0 = jsonDecode(out0) as Map<String, Object?>;
    expect((parsed0['baseline'] as Map)['written'], isFalse);
    expect(
      (parsed0['notes'] as List).join('\n'),
      contains('--no-update-baseline'),
    );

    // Create baseline normally, then add a test and verify --no-update-baseline preserves it.
    final (c1, _, _) = await runGate(['--skip', 'format,analyze,test']);
    expect(c1, 0);
    final before = baseline.readAsStringSync();
    await File(p.join(root.path, 'test', 'sample_test.dart')).writeAsString('''
void main() {
  test('adds numbers', () {
    expect(add(1, 2), equals(3));
    expect(add(0, 0), 0);
  });
  test('extra', () {
    expect(add(2, 2), equals(4));
  });
}
''');
    final (c2, out2, _) = await runGate([
      '--skip',
      'format,analyze,test',
      '--no-update-baseline',
    ]);
    expect(c2, 0, reason: out2);
    expect(out2, contains('unchanged (--no-update-baseline'));
    expect(baseline.readAsStringSync(), before);

    // Dropping a test still fails even with --no-update-baseline.
    await File(p.join(root.path, 'test', 'sample_test.dart')).writeAsString('''
void main() {
  test('adds numbers', () {
    expect(add(1, 2), equals(3));
  });
}
''');
    final (c3, out3, _) = await runGate([
      '--skip',
      'format,analyze,test',
      '--no-update-baseline',
    ]);
    expect(c3, 1);
    expect(out3, contains('FAIL  test-count'));
    expect(baseline.readAsStringSync(), before);
  });

  test(
    '--write-scope passes in-scope/exempt edits and fails outside-scope edits',
    () async {
      // Non-git directory fails honestly.
      final (noGitCode, noGitOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
      ]);
      expect(noGitCode, 1);
      expect(noGitOut, contains('FAIL  write-scope'));

      // Initialize git repo and commit baseline.
      Future<void> git(List<String> args) async {
        final res = await Process.run(
          'git',
          ['-C', root.path, ...args],
          environment: {
            ...Platform.environment,
            'GIT_AUTHOR_NAME': 'Test',
            'GIT_AUTHOR_EMAIL': 'test@example.com',
            'GIT_COMMITTER_NAME': 'Test',
            'GIT_COMMITTER_EMAIL': 'test@example.com',
          },
        );
        expect(res.exitCode, 0, reason: 'git $args failed: ${res.stderr}');
      }

      await git(['init', '-q']);
      await git(['add', '.']);
      await git(['commit', '-q', '-m', 'init']);

      // Edit inside scope + exempt dart/RULES.md => PASS.
      await File(p.join(root.path, 'lib', 'sample.dart')).writeAsString('''
int add(int a, int b) => a + b + 0;
''');
      await File(p.join(root.path, 'dart', 'RULES.md')).create(recursive: true);
      await File(p.join(root.path, 'dart', 'RULES.md'))
          .writeAsString('- keep pure\n');

      final (passCode, passOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
        '--no-update-baseline',
      ]);
      expect(passCode, 0, reason: passOut);
      expect(passOut, contains('pass  write-scope'));

      // Edit outside scope (test/sample_test.dart) => FAIL.
      await File(p.join(root.path, 'test', 'sample_test.dart'))
          .writeAsString('''
void main() {
  test('adds numbers', () {
    expect(add(1, 2), equals(3));
    expect(add(0, 0), equals(0));
  });
}
''');
      final (failCode, failOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
        '--no-update-baseline',
      ]);
      expect(failCode, 1, reason: failOut);
      expect(failOut, contains('FAIL  write-scope'));
      expect(failOut, contains('test/sample_test.dart: outside --write-scope'));

      // Rename from outside scope into scope must STILL fail (--no-renames).
      await git(['checkout', '--', 'test/sample_test.dart']);
      await File(p.join(root.path, 'README.md'))
          .writeAsString('# outside scope content for rename detection\n');
      await git(['add', 'README.md']);
      await git(['commit', '-q', '-m', 'add readme']);
      await git(['mv', 'README.md', 'lib/README.md']);
      final (mvCode, mvOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
        '--no-update-baseline',
      ]);
      expect(mvCode, 1, reason: mvOut);
      expect(mvOut, contains('FAIL  write-scope'));
      expect(mvOut, contains('README.md: outside --write-scope'));

      // Invalid --base (or non-commit ref) fails honestly.
      final (badBaseCode, badBaseOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
        '--base',
        'HEAD:pubspec.yaml',
        '--no-update-baseline',
      ]);
      expect(badBaseCode, 1, reason: badBaseOut);
      expect(badBaseOut, contains('FAIL  write-scope'));
      expect(badBaseOut, contains('Invalid --base revision'));
    },
  );

  test(
    '--write-scope supports unborn HEAD and --format pr renders notes',
    () async {
      Future<void> git(List<String> args) async {
        final res = await Process.run(
          'git',
          ['-C', root.path, ...args],
          environment: {
            ...Platform.environment,
            'GIT_AUTHOR_NAME': 'Test',
            'GIT_AUTHOR_EMAIL': 'test@example.com',
            'GIT_COMMITTER_NAME': 'Test',
            'GIT_COMMITTER_EMAIL': 'test@example.com',
          },
        );
        expect(res.exitCode, 0, reason: 'git $args failed: ${res.stderr}');
      }

      await git(['init', '-q']);
      await git(['add', 'lib/sample.dart']);

      // Unborn HEAD with staged lib/sample.dart and untracked test/pubspec outside lib/** fails.
      final (unbornFail, unbornOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        'lib/**',
        '--no-update-baseline',
      ]);
      expect(unbornFail, 1, reason: unbornOut);
      expect(unbornOut, contains('pubspec.yaml: outside --write-scope'));

      // With full scope matching all files, unborn HEAD passes and PR format includes baseline note.
      final (prCode, prOut, _) = await runGate([
        '--skip',
        'format,analyze,test',
        '--write-scope',
        '**',
        '--no-update-baseline',
        '--format',
        'pr',
      ]);
      expect(prCode, 0, reason: prOut);
      expect(prOut, contains('#### Notes'));
      expect(prOut, contains('--no-update-baseline'));
    },
  );
}
