import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'audit_project.dart';

/// Directory names excluded when filtering Git-changed Dart files.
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

/// Platform folders excluded only directly under the package root.
const _platformDirs = {'android', 'ios', 'linux', 'macos', 'web', 'windows'};

bool _isExcludedRelative(String relPosix) {
  final parts = relPosix.split('/');
  if (parts.isEmpty) return true;
  if (_platformDirs.contains(parts.first) && parts.length > 1) return true;
  // Check parent directory segments for excluded directory names.
  for (var i = 0; i < parts.length - 1; i++) {
    if (_excludedDirs.contains(parts[i])) return true;
  }
  return false;
}

bool _isSafeRelative(String rel) {
  if (rel.isEmpty || p.isAbsolute(rel)) return false;
  final parts = rel.split('/');
  return parts.every((seg) => seg.isNotEmpty && seg != '.' && seg != '..');
}

String _firstLine(String text) {
  final line = text
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  return line;
}

Future<ProcessResult> _runGit(String root, List<String> args) {
  return Process.run(
    'git',
    ['-c', 'core.fsmonitor=false', '-C', root, ...args],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
}

/// Returns sorted absolute paths of non-generated `.dart` files inside [root]
/// changed against [base] (staged, unstaged, renamed, or untracked non-ignored).
///
/// An unborn `HEAD` (fresh repository with no commits) falls back to staged
/// plus untracked files. Throws [FormatException] when [root] is not a Git work
/// tree, `git` is unavailable, or [base] is not a valid revision.
Future<List<String>> gitChangedDartFiles(
  String root, {
  String base = 'HEAD',
  List<String>? withinScopes,
}) async {
  final ProcessResult probe;
  try {
    probe = await _runGit(root, ['rev-parse', '--is-inside-work-tree']);
  } on ProcessException catch (e) {
    throw FormatException('Cannot run git for --changed: ${e.message}');
  }
  if (probe.exitCode != 0) {
    final detail = _firstLine('${probe.stderr}');
    throw FormatException(
      '--changed requires a Git work tree${detail.isEmpty ? '' : ': $detail'}',
    );
  }

  final revCheck = await _runGit(root, [
    'rev-parse',
    '--verify',
    '--quiet',
    '$base^{commit}',
  ]);
  final candidates = <String>{};

  Future<void> collect(List<String> args) async {
    final res = await _runGit(root, args);
    if (res.exitCode != 0) {
      final detail = _firstLine('${res.stderr}');
      throw FormatException(
        'git ${args.join(' ')} failed${detail.isEmpty ? '' : ': $detail'}',
      );
    }
    final stdout = '${res.stdout}';
    for (final raw in stdout.split('\u0000')) {
      if (raw.isEmpty) continue;
      final norm = raw.replaceAll(r'\', '/').replaceFirst(RegExp(r'/$'), '');
      if (!_isSafeRelative(norm)) {
        throw FormatException('Git path escapes --root: $norm');
      }
      candidates.add(norm);
    }
  }

  if (revCheck.exitCode == 0) {
    await collect([
      'diff',
      '--name-only',
      '--no-renames',
      '--relative',
      '-z',
      base,
      '--',
    ]);
  } else if (base == 'HEAD') {
    await collect(['ls-files', '--cached', '-z', '--', '.']);
  } else {
    throw FormatException('Invalid --changed-base revision: $base');
  }
  await collect([
    'ls-files',
    '--others',
    '--exclude-standard',
    '-z',
    '--',
    '.',
  ]);

  final result = <String>[];
  for (final rel in candidates) {
    if (!rel.endsWith('.dart')) continue;
    if (_isExcludedRelative(rel)) continue;
    final abs = p.normalize(p.joinAll([root, ...rel.split('/')]));
    if (!p.isWithin(root, abs) && !p.equals(root, abs)) continue;
    if (isGenerated(abs)) continue;
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type != FileSystemEntityType.file) continue;
    if (withinScopes != null &&
        !withinScopes.any((s) => p.equals(s, abs) || p.isWithin(s, abs))) {
      continue;
    }
    result.add(abs);
  }
  result.sort();
  return result;
}

/// Returns sorted POSIX relative paths of all files under [root] changed
/// against [base] (staged, unstaged, renamed, deleted, or untracked non-ignored).
///
/// Unlike [gitChangedDartFiles], this includes non-Dart files so `gate
/// --write-scope` catches edits to manifests, configs, and platform files too.
Future<List<String>> gitChangedAllFiles(
  String root, {
  String base = 'HEAD',
}) async {
  final ProcessResult probe;
  try {
    probe = await _runGit(root, ['rev-parse', '--is-inside-work-tree']);
  } on ProcessException catch (e) {
    throw FormatException('Cannot run git: ${e.message}');
  }
  if (probe.exitCode != 0) {
    final detail = _firstLine('${probe.stderr}');
    throw FormatException(
      'requires a Git work tree${detail.isEmpty ? '' : ': $detail'}',
    );
  }

  final revCheck = await _runGit(root, [
    'rev-parse',
    '--verify',
    '--quiet',
    '$base^{commit}',
  ]);
  final candidates = <String>{};

  Future<void> collect(List<String> args) async {
    final res = await _runGit(root, args);
    if (res.exitCode != 0) {
      final detail = _firstLine('${res.stderr}');
      throw FormatException(
        'git ${args.join(' ')} failed${detail.isEmpty ? '' : ': $detail'}',
      );
    }
    final stdout = '${res.stdout}';
    for (final raw in stdout.split('\u0000')) {
      if (raw.isEmpty) continue;
      final norm = raw.replaceAll(r'\', '/').replaceFirst(RegExp(r'/$'), '');
      if (!_isSafeRelative(norm)) {
        throw FormatException('Git path escapes --root: $norm');
      }
      candidates.add(norm);
    }
  }

  if (revCheck.exitCode == 0) {
    await collect([
      'diff',
      '--name-only',
      '--no-renames',
      '--relative',
      '-z',
      base,
      '--',
    ]);
  } else if (base == 'HEAD') {
    await collect(['ls-files', '--cached', '-z', '--', '.']);
  } else {
    throw FormatException('Invalid --base revision: $base');
  }
  await collect([
    'ls-files',
    '--others',
    '--exclude-standard',
    '-z',
    '--',
    '.',
  ]);

  final sorted = candidates.toList()..sort();
  return sorted;
}

/// Matches a POSIX relative [path] against a glob [pattern] supporting `*`,
/// `**`, and `?`.
bool matchesGlob(String pattern, String path) {
  final pat = pattern.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\./'), '');
  final target = path.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\./'), '');
  final buf = StringBuffer('^');
  for (var i = 0; i < pat.length; i++) {
    final ch = pat[i];
    if (ch == '*') {
      if (i + 1 < pat.length && pat[i + 1] == '*') {
        // `/**/` or leading `**/` matches zero or more path segments.
        final atSegmentStart = i == 0 || pat[i - 1] == '/';
        if (atSegmentStart && i + 2 < pat.length && pat[i + 2] == '/') {
          buf.write('(?:.*/)?');
          i += 2;
        } else {
          buf.write('.*');
          i += 1;
        }
      } else {
        buf.write('[^/]*');
      }
    } else if (ch == '?') {
      buf.write('[^/]');
    } else if (r'\.+^$()[]{}|'.contains(ch)) {
      buf.write('\\$ch');
    } else {
      buf.write(ch);
    }
  }
  buf.write(r'$');
  return RegExp(buf.toString()).hasMatch(target);
}

/// Reads the committed `HEAD` contents of [absolutePath] inside [root].
/// Returns `null` when not inside a Git repo, when `HEAD` has no commit, or
/// when the file is not tracked at `HEAD`.
String? gitShowFileAtHead(String root, String absolutePath) {
  final normRoot = p.normalize(root);
  final normPath = p.normalize(absolutePath);
  if (!p.isWithin(normRoot, normPath)) return null;
  final rel = p.posix.joinAll(p.split(p.relative(normPath, from: normRoot)));
  if (!_isSafeRelative(rel)) return null;

  try {
    final res = Process.runSync(
      'git',
      ['-c', 'core.fsmonitor=false', '-C', normRoot, 'show', 'HEAD:./$rel'],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (res.exitCode != 0) return null;
    return '${res.stdout}';
  } on ProcessException {
    return null;
  }
}
