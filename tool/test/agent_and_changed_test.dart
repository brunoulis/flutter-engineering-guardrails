import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  Future<void> git(List<String> args) async {
    final res = await Process.run('git', ['-C', root.path, ...args]);
    expect(res.exitCode, 0, reason: 'git ${args.join(' ')}: ${res.stderr}');
  }

  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rails_agent_changed_');
    await File(p.join(root.path, 'lib', 'clean.dart')).create(recursive: true);
    await File(p.join(root.path, 'lib', 'clean.dart')).writeAsString('''
class CleanState extends State<W> {
  final c = TextEditingController();
}
''');
    await File(p.join(root.path, 'lib', 'edited.dart')).writeAsString('''
class EditedState extends State<W> {
  final s = ScrollController();
}
''');
  });

  tearDown(() => root.delete(recursive: true));

  test(
    '--format agent groups findings, hides P3 by default, shows reminder',
    () async {
      await File(p.join(root.path, 'lib', 'clean.dart')).writeAsString('''
// ignore_for_file: avoid_print
class CleanState extends State<W> {
  final c = TextEditingController();
}
''');
      await File(p.join(root.path, 'dart', 'RULES.md')).create(recursive: true);
      await File(p.join(root.path, 'dart', 'RULES.md'))
          .writeAsString('- Always dispose controllers.\n');

      final (code, out, _) = await run([
        '--root',
        root.path,
        '--format',
        'agent',
        '--fail-on',
        'P1',
        '--limit',
        '1',
      ]);
      expect(code, 0);
      expect(out, contains('rules: 1 project rule(s) in dart/RULES.md'));
      expect(out, contains('1 P3 not listed (--verbose)'));
      expect(out, contains('P2  undisposed-controller'));
      expect(out, contains('... 1 more group(s); raise --limit'));
      expect(out, contains('fail-on P1: PASS'));

      final (codeV, outV, _) = await run([
        '--root',
        root.path,
        '--format',
        'agent',
        '--verbose',
        '--fail-on',
        'P2',
      ]);
      expect(codeV, 1);
      expect(outV, contains('filewide-lint-suppression'));
      expect(outV, contains('caveats:'));
      expect(outV, contains('fail-on P2: FAIL'));
    },
  );

  test('--changed audits only modified and untracked Dart files', () async {
    await git(['init', '--quiet']);
    await git(['config', 'user.email', 'test@example.com']);
    await git(['config', 'user.name', 'Test']);
    await git(['add', '.']);
    await git(['commit', '-m', 'init', '--quiet']);

    // Clean tree -> 0 files scanned.
    final (c0, out0, _) = await run([
      '--root',
      root.path,
      '--changed',
      '--format',
      'json',
    ]);
    expect(c0, 0);
    final j0 = jsonDecode(out0) as Map<String, Object?>;
    expect(j0['scanned_files'], 0);
    expect(j0['scopes'], ['changed(HEAD)']);

    // Edit one file and add one untracked file.
    await File(p.join(root.path, 'lib', 'edited.dart')).writeAsString('''
class EditedState extends State<W> {
  final s = ScrollController();
  final t = FocusNode();
}
''');
    await File(p.join(root.path, 'lib', 'added.dart')).writeAsString('''
class AddedState extends State<W> {
  final a = PageController();
}
''');
    final (c1, out1, _) = await run([
      '--root',
      root.path,
      '--changed',
      '--format',
      'json',
    ]);
    expect(c1, 0);
    final j1 = jsonDecode(out1) as Map<String, Object?>;
    expect(j1['scanned_files'], 2);
    final findings = (j1['findings'] as List).cast<Map<String, Object?>>();
    expect(findings.any((f) => f['path'] == 'lib/edited.dart'), isTrue);
    expect(findings.any((f) => f['path'] == 'lib/added.dart'), isTrue);
    expect(findings.any((f) => f['path'] == 'lib/clean.dart'), isFalse);

    // Commit and compare against HEAD~1.
    await git(['add', '.']);
    await git(['commit', '-m', 'second', '--quiet']);
    final (c2, out2, _) = await run([
      '--root',
      root.path,
      '--changed-base',
      'HEAD~1',
      '--format',
      'json',
    ]);
    expect(c2, 0);
    final j2 = jsonDecode(out2) as Map<String, Object?>;
    expect(j2['scanned_files'], 2);
  });

  test('--changed handles unborn HEAD, rejects invalid base, non-git, and --write-baseline', () async {
    // Non-git directory.
    final (cNonGit, _, errNonGit) = await run([
      '--root',
      root.path,
      '--changed',
    ]);
    expect(cNonGit, 64);
    expect(errNonGit, contains('Git work tree'));

    // Cannot combine --changed with --write-baseline.
    final (cWrite, _, errWrite) = await run([
      '--root',
      root.path,
      '--changed',
      '--write-baseline',
      p.join(root.path, 'b.json'),
    ]);
    expect(cWrite, 64);
    expect(errWrite, contains('--write-baseline'));

    // Fresh repo with unborn HEAD.
    await git(['init', '--quiet']);
    await git(['add', 'lib/clean.dart']);
    final (cUnborn, outUnborn, _) = await run([
      '--root',
      root.path,
      '--changed',
      '--format',
      'json',
    ]);
    expect(cUnborn, 0);
    expect((jsonDecode(outUnborn) as Map)['scanned_files'], 2);

    // Invalid revision.
    final (cBad, _, errBad) = await run([
      '--root',
      root.path,
      '--changed-base',
      'no-such-ref-xyz',
    ]);
    expect(cBad, 64);
    expect(errBad, contains('Invalid --changed-base'));
  });

  test('explicit audit subcommand matches flag-only invocation', () async {
    final (c1, out1, _) = await run([
      'audit',
      '--root',
      root.path,
      '--format',
      'json',
    ]);
    final (c2, out2, _) = await run(['--root', root.path, '--format', 'json']);
    expect(c1, 0);
    expect(c2, 0);
    expect(out1, out2);
  });
}
