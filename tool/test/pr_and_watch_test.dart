import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:flutter_rails_audit/src/finding.dart';
import 'package:flutter_rails_audit/src/watch_cmd.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Finding _finding({
  required String priority,
  required String rule,
  required String path,
  required int line,
  String title = 'sample finding',
  String check = 'verify it',
}) => Finding(
  rule: rule,
  priority: priority,
  path: path,
  line: line,
  title: title,
  evidence: 'evidence line',
  check: check,
);

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('flutter_rails_pr_watch_');
    tempDir = Directory(tempDir.resolveSymbolicLinksSync());
    Directory(p.join(tempDir.path, 'lib')).createSync(recursive: true);
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync(
      'name: demo_pkg\nenvironment:\n  sdk: ">=3.0.0 <4.0.0"\n',
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'audit --format pr renders compact Markdown table and fail-on verdict',
    () async {
      File(p.join(tempDir.path, 'lib', 'bad.dart')).writeAsStringSync('''
Future<void> f() async {
  try {
    await Future<void>.value();
  } finally {
    return;
  }
}
''');
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runCli(
        [
          'audit',
          '--root',
          tempDir.path,
          '--format',
          'pr',
          '--fail-on',
          'P2',
          '--no-resolve',
        ],
        out: out,
        err: err,
      );
      expect(code, 1, reason: '$out\n$err');
      final text = out.toString();
      expect(text, contains('### flutter_rails_audit — FAIL'));
      expect(
        text,
        contains('| Priority | Rule | Location | Suggested check |'),
      );
      expect(text, contains('`return-in-finally`'));
      expect(text, contains('**Gate (`--fail-on P2`):** FAIL'));
    },
  );

  test('gate --format pr renders PASS and FAIL Markdown tables', () async {
    File(p.join(tempDir.path, 'lib', 'ok.dart'))
        .writeAsStringSync('int add(int a, int b) => a + b;\n');
    Directory(p.join(tempDir.path, 'test')).createSync(recursive: true);
    File(p.join(tempDir.path, 'test', 'ok_test.dart'))
        .writeAsStringSync('void main() { expect(1 + 1, 2); }\n');

    final passOut = StringBuffer();
    final passErr = StringBuffer();
    final passCode = await runCli(
      [
        'gate',
        '--root',
        tempDir.path,
        '--skip',
        'format,analyze,test',
        '--format',
        'pr',
        '--no-resolve',
      ],
      out: passOut,
      err: passErr,
    );
    expect(passCode, 0, reason: '$passOut\n$passErr');
    expect(passOut.toString(), contains('### flutter_rails_audit gate — PASS'));
    expect(passOut.toString(), contains('| `source` | pass |'));
    expect(
      passOut.toString(),
      contains('`gate: PASS (skipped: format, analyze, test)`'),
    );

    final failOut = StringBuffer();
    final failErr = StringBuffer();
    final failCode = await runCli(
      [
        'gate',
        '--root',
        tempDir.path,
        '--skip',
        'format,analyze',
        '--format',
        'pr',
        '--no-resolve',
      ],
      out: failOut,
      err: failErr,
      gateRunner: (exe, args, {required workingDirectory}) async =>
          (exitCode: 1, stdout: 'Some tests failed.\n', stderr: ''),
    );
    expect(failCode, 1, reason: '$failOut\n$failErr');
    final failText = failOut.toString();
    expect(failText, contains('### flutter_rails_audit gate — FAIL'));
    expect(failText, contains('#### Action required'));
    expect(failText, contains('**`test`**'));
    expect(failText, contains('fix: `'));
  });

  test(
    'computeWatchDelta tracks added, resolved, unchanged, and duplicates',
    () {
      final prev = [
        _finding(
          priority: 'P2',
          rule: 'return-in-finally',
          path: 'lib/a.dart',
          line: 5,
        ),
        _finding(
          priority: 'P2',
          rule: 'return-in-finally',
          path: 'lib/a.dart',
          line: 5,
        ),
        _finding(
          priority: 'P1',
          rule: 'setstate-async-callback',
          path: 'lib/b.dart',
          line: 10,
        ),
      ];
      final curr = [
        _finding(
          priority: 'P2',
          rule: 'return-in-finally',
          path: 'lib/a.dart',
          line: 5,
        ),
        _finding(
          priority: 'P2',
          rule: 'future-created-in-build',
          path: 'lib/c.dart',
          line: 3,
        ),
      ];
      final delta = computeWatchDelta(prev, curr);
      expect(delta.unchanged, 1);
      expect(delta.added.length, 1);
      expect(delta.added.first.key.$2, 'future-created-in-build');
      expect(delta.added.first.count, 1);
      expect(delta.resolved.length, 2);
      expect(delta.resolved[0].key.$2, 'setstate-async-callback');
      expect(delta.resolved[1].key.$2, 'return-in-finally');
      expect(delta.resolved[1].count, 1);

      final same = computeWatchDelta(curr, curr);
      expect(same.unchanged, 2);
      expect(same.added, isEmpty);
      expect(same.resolved, isEmpty);
    },
  );

  test('watch --once falls back outside Git and respects --fail-on', () async {
    File(p.join(tempDir.path, 'lib', 'bad.dart')).writeAsStringSync('''
Future<void> f() async {
  try {
    await Future<void>.value();
  } finally {
    return;
  }
}
''');
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(
      [
        'watch',
        '--root',
        tempDir.path,
        '--once',
        '--fail-on',
        'P2',
        '--no-resolve',
      ],
      out: out,
      err: err,
    );
    expect(code, 1, reason: '$out\n$err');
    expect(out.toString(), contains('[watch cycle 1] (full scan fallback)'));
    expect(out.toString(), contains('return-in-finally'));
    expect(err.toString(), contains('falling back to full source scan'));
  });

  test('watch --once scans only Git-changed files', () async {
    File(p.join(tempDir.path, 'lib', 'clean.dart'))
        .writeAsStringSync('int clean() => 1;\n');
    void git(List<String> args) {
      final res = Process.runSync('git', ['-C', tempDir.path, ...args]);
      expect(res.exitCode, 0, reason: 'git $args failed: ${res.stderr}');
    }

    git(['init', '-b', 'main']);
    git(['config', 'user.email', 'test@example.com']);
    git(['config', 'user.name', 'Test']);
    git(['add', '.']);
    git(['commit', '-m', 'init']);

    File(p.join(tempDir.path, 'lib', 'added.dart'))
        .writeAsStringSync('int added() => 2;\n');
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(
      ['watch', '--root', tempDir.path, '--once', '--no-resolve'],
      out: out,
      err: err,
    );
    expect(code, 0, reason: '$out\n$err');
    expect(out.toString(), contains('[watch cycle 1] (changed vs HEAD)'));
    expect(out.toString(), contains('1 files'));
  });
}
