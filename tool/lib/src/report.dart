import 'dart:convert';

import 'audit_project.dart';
import 'baseline.dart';
import 'finding.dart';

const caveats = [
  'Leads from the syntax tree, a cross-file class index and (when the '
      'package is resolved) analyzer types; see `resolution` and each '
      'finding basis (`basis`). No runtime analysis.',
  'Findings are not confirmed bugs. Verify with code inspection and tests.',
  'Covers only rules that analyzer lints do not; run dart/flutter analyze '
      'for the rest.',
  'No source files modified.',
];

Map<String, int> _counts(ProjectReport r) {
  final counts = <String, int>{};
  for (final f in r.findings) {
    counts[f.priority] = (counts[f.priority] ?? 0) + 1;
  }
  return Map.fromEntries(
    counts.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

/// Findings per 1000 scanned lines, so projects of different size compare.
double perKloc(num count, ProjectReport r) => r.scannedLines == 0
    ? 0
    : double.parse((count * 1000 / r.scannedLines).toStringAsFixed(2));

Map<String, Object?> _rates(ProjectReport r) => {
  'findings_per_kloc': perKloc(r.findings.length, r),
  'by_priority_per_kloc': {
    for (final e in _counts(r).entries) e.key: perKloc(e.value, r),
  },
  if (r.slop != null)
    'anti_slop_items_per_kloc': {
      for (final d in r.slop!.dimensions)
        if (d.items != null) d.name: perKloc(d.items!.length, r),
    },
};

Map<String, Object> _baseline(BaselineDiff d) => {
  'new': d.added.length,
  'known': d.known.length,
  'fixed': d.fixed,
  'new_findings': [for (final f in d.added) f.toJson()],
};

String renderJson(ProjectReport r, {BaselineDiff? diff}) =>
    const JsonEncoder.withIndent('  ').convert({
      'tool': 'flutter_rails_audit',
      'root': r.root,
      'scopes': r.scopes,
      'scanned_files': r.scannedFiles,
      'scanned_lines': r.scannedLines,
      'resolution': r.resolution,
      'counts_by_priority': _counts(r),
      'rates': _rates(r),
      if (diff != null) 'baseline': _baseline(diff),
      'findings': [for (final f in r.findings) f.toJson()],
      'parse_errors': r.parseErrors,
      if (r.slop != null) 'anti_slop': r.slop!.toJson(),
      'skipped': r.skipped,
      'caveats': caveats,
    });

String renderText(ProjectReport r, {BaselineDiff? diff}) {
  final s = StringBuffer()
    ..writeln('Flutter Engineering Audit (heuristic leads)')
    ..writeln('Root: ${r.root} | scope: ${r.scopes.join(', ')}')
    ..writeln(
      'Files: ${r.scannedFiles} | lines: ${r.scannedLines} | '
      'signals: ${r.findings.length}',
    )
    ..writeln('Types: ${r.resolution}')
    ..writeln('Rate: ${perKloc(r.findings.length, r)} signals per 1000 lines');
  if (diff != null) {
    s.writeln(
      'Baseline: ${diff.added.length} new, ${diff.known.length} known, '
      '${diff.fixed} fixed',
    );
  }
  for (final f in r.findings) {
    s
      ..writeln()
      ..writeln('[${f.priority}] ${f.rule} | ${f.path}:${f.line}')
      ..writeln('  ${f.title}')
      ..writeln('  evidence: ${f.evidence}')
      ..writeln('  verify: ${f.check}')
      ..writeln('  basis: ${f.basis}');
  }
  if (r.parseErrors.isNotEmpty) {
    s
      ..writeln()
      ..writeln(
        'Files with syntax errors (audited anyway; results may be '
        'incomplete): ${r.parseErrors.keys.join(', ')}',
      );
  }
  if (r.skipped.isNotEmpty) {
    s
      ..writeln()
      ..writeln('Skipped: ${r.skipped.join('; ')}');
  }
  final slop = r.slop;
  if (slop != null) {
    s
      ..writeln()
      ..writeln(
        'Anti-Slop Score (3 = no evidence ... 0 = 10+; N/E = not evaluated; not summed)',
      );
    for (final d in slop.dimensions) {
      s.writeln(
        '  ${d.name}: ${d.grade ?? 'N/E'}${d.note == null ? '' : ' - ${d.note}'}',
      );
      for (final i in (d.items ?? const []).take(5)) {
        s.writeln('    ${i.path}:${i.line} ${i.title}');
      }
    }
  }
  s
    ..writeln()
    ..writeln(
      'CAVEAT: leads for inspection, NOT confirmed bugs. Run '
      'dart/flutter analyze for lint-covered rules. No source files '
      'modified.',
    );
  return s.toString();
}

String _excerpt(String text, int maxChars) {
  final single = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (single.length <= maxChars) return single;
  return '${single.substring(0, maxChars - 1)}…';
}

/// Compact output for coding agents: grouped by priority, rule, and file as
/// `P1  rule path:lines -> minimal check`. P3 findings, detailed hits,
/// Anti-Slop summary, and caveats appear only with [verbose].
String renderAgent(
  ProjectReport r, {
  BaselineDiff? diff,
  String? failOn,
  int limit = 10,
  bool verbose = false,
  String? rulesReminder,
}) {
  final s = StringBuffer()
    ..writeln(
      'flutter_rails_audit ${r.root} [${r.scopes.join(', ')}]: '
      '${r.scannedFiles} files, ${r.scannedLines} lines, types=${r.resolution}',
    );
  if (rulesReminder != null && rulesReminder.isNotEmpty) {
    s.writeln(rulesReminder);
  }
  final active = diff?.added ?? r.findings;
  final knownCount = diff?.known.length ?? 0;

  final counts = <String, int>{};
  final groups = <(String, String, String), List<Finding>>{};
  var unlistedP3 = 0;

  for (final f in active) {
    counts[f.priority] = (counts[f.priority] ?? 0) + 1;
    if (!verbose && f.priority == 'P3') {
      unlistedP3++;
      continue;
    }
    groups.putIfAbsent((f.priority, f.rule, f.path), () => []).add(f);
  }

  final sortedPriorities = counts.keys.toList()..sort();
  final summaryParts = <String>[
    if (sortedPriorities.isEmpty)
      'none'
    else
      sortedPriorities.map((k) => '${counts[k]} $k').join(', '),
    if (knownCount > 0) '$knownCount baseline not listed',
    if (unlistedP3 > 0) '$unlistedP3 P3 not listed (--verbose)',
  ];
  s.writeln('findings: ${summaryParts.join('; ')}');

  final keys = groups.keys.toList()
    ..sort((a, b) {
      final c1 = a.$1.compareTo(b.$1);
      if (c1 != 0) return c1;
      final c2 = a.$2.compareTo(b.$2);
      if (c2 != 0) return c2;
      return a.$3.compareTo(b.$3);
    });

  for (final key in keys.take(limit)) {
    final hits = groups[key]!;
    final lines = hits.map((f) => f.line).toList()..sort();
    final shownLines = lines.take(8).join(',');
    final more = lines.length > 8 ? ' (+${lines.length - 8})' : '';
    final fix = verbose ? hits.first.check : _excerpt(hits.first.check, 110);
    s.writeln(
      '${key.$1.padRight(3)} ${key.$2} ${key.$3}:$shownLines$more -> $fix',
    );
    if (verbose) {
      for (final h in hits) {
        s.writeln('    ${h.line}: ${h.title} | ${h.evidence}');
      }
    }
  }
  if (keys.length > limit) {
    s.writeln('... ${keys.length - limit} more group(s); raise --limit');
  }
  if (r.parseErrors.isNotEmpty) {
    final shown = r.parseErrors.keys.take(5).join(', ');
    final more = r.parseErrors.length > 5
        ? ', +${r.parseErrors.length - 5} more'
        : '';
    s.writeln('parse-errors: ${r.parseErrors.length} file(s) ($shown$more)');
  }
  if (r.skipped.isNotEmpty && verbose) {
    s.writeln('skipped: ${r.skipped.join('; ')}');
  }
  if (failOn != null) {
    final failed = active.any((f) => f.priority.compareTo(failOn) <= 0);
    s.writeln('fail-on $failOn: ${failed ? 'FAIL' : 'PASS'}');
  }
  if (verbose) {
    final slop = r.slop;
    if (slop != null) {
      s.writeln(
        'Anti-Slop Score (3 = no evidence ... 0 = 10+; N/E = not evaluated; not summed):',
      );
      for (final d in slop.dimensions) {
        s.writeln(
          '  ${d.name}: ${d.grade ?? 'N/E'}${d.note == null ? '' : ' - ${d.note}'}',
        );
      }
    }
    s.writeln('caveats:');
    for (final c in caveats) {
      s.writeln('  - $c');
    }
  }
  return s.toString();
}

String _md(String text) => text.replaceAll('|', r'\|').replaceAll('\n', ' ');

/// Compact GitHub PR Markdown comment table for `flutter_rails_audit`.
String renderPrMarkdown(
  ProjectReport r, {
  BaselineDiff? diff,
  String? failOn,
  int limit = 10,
  String? changedBase,
}) {
  final active = diff?.added ?? r.findings;
  final knownCount = diff?.known.length ?? 0;
  final failed =
      failOn != null && active.any((f) => f.priority.compareTo(failOn) <= 0);
  final badge = failOn == null ? '' : (failed ? ' — FAIL' : ' — PASS');

  final s = StringBuffer()..writeln('### flutter_rails_audit$badge\n');
  final scopePart = changedBase == null
      ? ''
      : ' · Scope: `changed vs $changedBase`';
  s.writeln(
    'Root: `${r.root}` · Scopes: `${r.scopes.join(', ')}` · '
    'Files: ${r.scannedFiles} · Types: `${r.resolution}`$scopePart\n',
  );

  final counts = <String, int>{};
  final groups = <(String, String, String), List<Finding>>{};
  var omittedP3 = 0;
  for (final f in active) {
    counts[f.priority] = (counts[f.priority] ?? 0) + 1;
    if (f.priority == 'P3') {
      omittedP3++;
      continue;
    }
    groups.putIfAbsent((f.priority, f.rule, f.path), () => []).add(f);
  }
  final sortedPriorities = counts.keys.toList()..sort();
  final summaryParts = <String>[
    if (sortedPriorities.isEmpty)
      'none'
    else
      sortedPriorities.map((k) => '${counts[k]} $k').join(', '),
    if (knownCount > 0) '$knownCount baseline',
    if (omittedP3 > 0) '$omittedP3 P3 omitted',
  ];
  s.writeln('**Findings:** ${summaryParts.join('; ')}');

  final keys = groups.keys.toList()
    ..sort((a, b) {
      final c1 = a.$1.compareTo(b.$1);
      if (c1 != 0) return c1;
      final c2 = a.$2.compareTo(b.$2);
      if (c2 != 0) return c2;
      return a.$3.compareTo(b.$3);
    });

  if (keys.isNotEmpty) {
    s
      ..writeln()
      ..writeln('| Priority | Rule | Location | Suggested check |')
      ..writeln('| --- | --- | --- | --- |');
    for (final key in keys.take(limit)) {
      final hits = groups[key]!;
      final lines = hits.map((f) => f.line).toList()..sort();
      final shownLines = lines.take(8).join(',');
      final more = lines.length > 8 ? ' (+${lines.length - 8})' : '';
      final loc = '${key.$3}:$shownLines$more';
      s.writeln(
        '| ${key.$1} | `${key.$2}` | `${_md(loc)}` | '
        '${_md(_excerpt(hits.first.check, 100))} |',
      );
    }
    if (keys.length > limit) {
      s.writeln(
        '\n_... ${keys.length - limit} more group(s); raise `--limit`._',
      );
    }
  }
  if (r.parseErrors.isNotEmpty) {
    s.writeln(
      '\n**Parse errors:** ${r.parseErrors.length} file(s) had syntax errors.',
    );
  }
  if (failOn != null) {
    s.writeln('\n**Gate (`--fail-on $failOn`):** ${failed ? 'FAIL' : 'PASS'}');
  }
  return s.toString();
}

const _sarifLevel = {'P0': 'error', 'P1': 'error', 'P2': 'warning'};

/// SARIF 2.1.0, one result per finding. With [diff], `baselineState` is
/// `new` or `unchanged`.
String renderSarif(ProjectReport r, {BaselineDiff? diff}) {
  final prints = fingerprints(r.findings);
  final added = diff == null
      ? null
      : (Set<Finding>.identity()..addAll(diff.added));
  final rules = {for (final f in r.findings) f.rule};
  return const JsonEncoder.withIndent('  ').convert({
    r'$schema': 'https://json.schemastore.org/sarif-2.1.0.json',
    'version': '2.1.0',
    'runs': [
      {
        'tool': {
          'driver': {
            'name': 'flutter_rails_audit',
            'rules': [
              for (final id in rules.toList()..sort()) {'id': id},
            ],
          },
        },
        'results': [
          for (var i = 0; i < r.findings.length; i++)
            {
              'ruleId': r.findings[i].rule,
              'level': _sarifLevel[r.findings[i].priority] ?? 'note',
              'message': {
                'text':
                    '${r.findings[i].title} (heuristic lead; '
                    'verify: ${r.findings[i].check})',
              },
              'locations': [
                {
                  'physicalLocation': {
                    'artifactLocation': {'uri': r.findings[i].path},
                    'region': {'startLine': r.findings[i].line},
                  },
                },
              ],
              'partialFingerprints': {'railsFingerprint/v1': prints[i]},
              if (added != null)
                'baselineState': added.contains(r.findings[i])
                    ? 'new'
                    : 'unchanged',
            },
        ],
      },
    ],
  });
}

/// Optional shared family export conforming to
/// `contracts/guardrails-report.schema.json` (schemaVersion 1.0.0).
String renderGuardrailsJson(ProjectReport r, {String? changedBase}) {
  final omissions = <Map<String, Object?>>[];
  if (changedBase != null) {
    omissions.add({
      'path': r.root,
      'reason': 'incremental --changed scope against $changedBase',
    });
  }
  if (r.scannedFiles == 0) {
    omissions.add({'path': r.root, 'reason': 'no Dart source files inspected'});
  }
  for (final entry in r.parseErrors.entries) {
    omissions.add({
      'path': entry.key,
      'reason': 'parse error: ${entry.value.first}',
    });
  }
  for (final entry in r.skipped) {
    final idx = entry.indexOf(':');
    final skipPath = idx > 0 ? entry.substring(0, idx).trim() : r.root;
    final skipReason = idx > 0 ? entry.substring(idx + 1).trim() : entry;
    omissions.add({'path': skipPath, 'reason': 'skipped: $skipReason'});
  }
  final complete = omissions.isEmpty;
  final sourceStatus = r.scannedFiles == 0 || r.parseErrors.isNotEmpty
      ? 'UNVERIFIED'
      : 'PASS';

  return const JsonEncoder.withIndent('  ').convert({
    'schemaVersion': '1.0.0',
    'producer': {
      'skill': 'flutter-engineering-guardrails',
      'skillVersion': '1.2.0',
      'tool': 'flutter_rails_audit',
      'toolVersion': '2.1.0',
    },
    'scope': {
      'root': r.root,
      'revision': null,
      'filesInspected': r.scannedFiles,
      'complete': complete,
      'omissions': omissions,
    },
    'analysisStatus': complete ? 'COMPLETE' : 'INCOMPLETE',
    'findings': [
      for (final f in r.findings)
        {
          'ruleId': f.rule,
          'severity': f.priority,
          'originalSeverity': f.priority,
          'confidence': 'heuristic',
          'message': f.title,
          'locations': [
            {'path': f.path, 'line': f.line < 1 ? 1 : f.line, 'column': null},
          ],
          'evidence': [
            {'kind': 'source', 'text': f.evidence},
            {'kind': 'note', 'text': 'basis: ${f.basis}'},
          ],
          'minimalFix': f.check,
          'disposition': 'REVIEW',
        },
    ],
    'checks': [
      {
        'id': 'source-audit',
        'status': sourceStatus,
        'command': null,
        'reason':
            '${r.scannedFiles} file(s), ${r.scannedLines} line(s), '
            'types=${r.resolution}',
        'counts': null,
      },
      {
        'id': 'runtime-tests',
        'status': 'UNVERIFIED',
        'command': null,
        'reason': 'flutter_rails_audit does not execute target runtime tests',
        'counts': null,
      },
    ],
    'measurements': <Object?>[],
  });
}
