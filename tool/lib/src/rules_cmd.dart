import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

const projectRulesRelativePath = 'dart/RULES.md';

const _rulesHeader =
    '# Dart and Flutter rules\n\n'
    'Corrections from the user that every change must follow. Agents read them '
    'before writing code (`flutter_rails_audit rules --root .`); add one with '
    '`flutter_rails_audit rules --root . --add "<rule>"`. Only `- ` bullets '
    'are rules; other text is kept as written.\n\n';

final _rulesParser = ArgParser()
  ..addOption(
    'root',
    abbr: 'r',
    defaultsTo: '.',
    help: 'Dart/Flutter project root.',
  )
  ..addMultiOption(
    'add',
    help: 'Append a rule bullet to dart/RULES.md (repeatable).',
  )
  ..addOption(
    'format',
    abbr: 'f',
    allowed: ['text', 'json'],
    defaultsTo: 'text',
    help: 'Output format.',
  )
  ..addOption(
    'output',
    abbr: 'o',
    help: 'Write the output to this file instead of stdout.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

String get rulesUsage =>
    'Usage: flutter_rails_audit rules [options]\n\n'
    'Read or append project rules stored in $projectRulesRelativePath.\n\n'
    '${_rulesParser.usage}';

/// Loads `- ` rule bullets from `<root>/dart/RULES.md` in file order.
/// Returns an empty list if the file does not exist.
List<String> loadProjectRules(String root) {
  final file = File(p.join(root, projectRulesRelativePath));
  if (!file.existsSync()) return const [];
  final text = file.readAsStringSync();
  final rules = <String>[];
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trimLeft();
    if (!trimmed.startsWith('- ')) continue;
    final body = trimmed.substring(2).trim();
    if (body.isNotEmpty) rules.add(body);
  }
  return rules;
}

/// One-line reminder emitted by `gate` and `--format agent` when rules exist.
String? projectRulesReminder(String root) {
  try {
    final count = loadProjectRules(root).length;
    if (count == 0) return null;
    return 'rules: $count project rule(s) in $projectRulesRelativePath; '
        'read them with `flutter_rails_audit rules --root .` before editing';
  } on FileSystemException {
    return null;
  }
}

/// Runs the `rules` subcommand. Returns the process exit code.
Future<int> runRulesCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final ArgResults args;
  try {
    args = _rulesParser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(rulesUsage);
    return 64;
  }
  if (args.flag('help')) {
    out.writeln(rulesUsage);
    return 0;
  }

  int usageError(String message) {
    err
      ..writeln('Error: $message')
      ..writeln(rulesUsage);
    return 64;
  }

  final rootArg = args.option('root')!;
  if (!Directory(rootArg).existsSync()) {
    return usageError('--root is not an existing directory: $rootArg');
  }
  final root = p.normalize(Directory(rootArg).resolveSymbolicLinksSync());
  final file = File(p.join(root, projectRulesRelativePath));

  final List<String> rules;
  try {
    rules = List<String>.from(loadProjectRules(root));
  } on FileSystemException catch (e) {
    err.writeln('Error: cannot read ${file.path}: ${e.message}');
    return 74;
  }

  final added = <String>[];
  final skipped = <String>[];
  for (final raw in args.multiOption('add')) {
    final normalized = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) {
      return usageError('--add needs non-empty rule text.');
    }
    if (rules.contains(normalized)) {
      skipped.add(normalized);
    } else {
      rules.add(normalized);
      added.add(normalized);
    }
  }

  if (added.isNotEmpty) {
    try {
      var text = file.existsSync() ? file.readAsStringSync() : _rulesHeader;
      if (text.isNotEmpty && !text.endsWith('\n')) {
        text = '$text\n';
      }
      final buf = StringBuffer(text);
      for (final rule in added) {
        buf.writeln('- $rule');
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(buf.toString());
    } on FileSystemException catch (e) {
      err.writeln('Error: cannot write ${file.path}: ${e.message}');
      return 74;
    }
  }

  final relFile = projectRulesRelativePath;
  final String rendered;
  if (args.option('format') == 'json') {
    rendered = const JsonEncoder.withIndent('  ').convert({
      'tool': 'flutter-rails-rules',
      'schema_version': 1,
      'file': relFile,
      'rules': rules,
      'added': added,
      'skipped': skipped,
    });
  } else {
    final buf = StringBuffer();
    for (final rule in added) {
      buf.writeln('added: $rule');
    }
    for (final rule in skipped) {
      buf.writeln('already present: $rule');
    }
    if (rules.isEmpty) {
      buf.writeln(
        'no project rules ($relFile does not exist or has no `- ` bullets)',
      );
    } else {
      buf.writeln(
        '${rules.length} project rule(s) in $relFile; follow every one:',
      );
      for (final rule in rules) {
        buf.writeln('- $rule');
      }
    }
    rendered = buf.toString();
  }

  final output = args.option('output');
  final withNewline = rendered.endsWith('\n') ? rendered : '$rendered\n';
  if (output == null) {
    out.write(withNewline);
    return 0;
  }
  try {
    final outFile = File(output);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsString(withNewline);
  } on FileSystemException catch (e) {
    err.writeln('Error: cannot write $output: ${e.message}');
    return 74;
  }
  out.writeln('Report written to $output');
  return 0;
}
