import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

final class RulePlaybook {
  const RulePlaybook({
    required this.id,
    required this.category,
    required this.defaultPriority,
    required this.title,
    required this.why,
    required this.keep,
    required this.minimal,
    required this.structural,
    required this.verify,
    required this.reference,
  });

  final String id;
  final String category;
  final String defaultPriority;
  final String title;
  final String why;
  final String keep;
  final String minimal;
  final String structural;
  final List<String> verify;
  final String reference;

  Map<String, Object?> toJson() => {
    'id': id,
    'category': category,
    'default_priority': defaultPriority,
    'title': title,
    'why': why,
    'keep': keep,
    'minimal': minimal,
    'structural': structural,
    'verify': verify,
    'reference': reference,
  };
}

const List<RulePlaybook> rulePlaybooks = [
  RulePlaybook(
    id: 'setstate-async-callback',
    category: 'lifecycle',
    defaultPriority: 'P1/P2',
    title:
        'Flutter State.setState receives an async or Future-returning callback',
    why:
        'Flutter asserts in debug builds when State.setState receives a callback '
        'that returns a Future, hiding async timing errors and risking updates '
        'after disposal.',
    keep: 'Only if resolved receiver is an unrelated API named setState.',
    minimal:
        'Await async work before setState, check `if (!mounted) return;`, and '
        'pass a synchronous void callback.',
    structural:
        'Move async coordination into a controller/ViewModel with explicit '
        'loading/error/data states and cancellation.',
    verify: [
      'Run the affected widget test in debug mode',
      'Test unmount while the async operation is still pending',
    ],
    reference: 'references/async-lifecycle-and-errors.md',
  ),
  RulePlaybook(
    id: 'undisposed-controller',
    category: 'ownership',
    defaultPriority: 'P2',
    title:
        'Disposable field created by a class without a matching dispose call',
    why:
        'Undisposed controllers, FocusNodes, and ValueNotifiers retain listeners '
        'and resources beyond the owner lifetime.',
    keep:
        'If ownership is explicitly transferred or managed by a list/helper '
        'invoked in dispose()/close()/onClose().',
    minimal:
        'Call `.dispose()` on the field inside `dispose()` (or `close()`).',
    structural:
        'Clarify single ownership: either inject externally owned instances or '
        'co-locate creation and disposal inside one controller/State.',
    verify: [
      'Run widget tests with `leak_tracker` / `experimentalLeakTesting`',
      'Confirm no other object still uses the controller after disposal',
    ],
    reference: 'references/refactor-audit.md',
  ),
  RulePlaybook(
    id: 'controller-created-in-build',
    category: 'lifecycle',
    defaultPriority: 'P2',
    title: 'Disposable object constructed inside build()',
    why:
        'build() can run many times per second; creating a controller there '
        'leaks instances and resets focus, scroll position, or text input.',
    keep:
        'Rarely valid; only if explicitly lazy-initialized once (`??=`) or '
        'disposed before replacement with clear invariants.',
    minimal:
        'Create the controller in `initState()` (or the owning ViewModel) and '
        'dispose it in `dispose()`.',
    structural:
        'Lift mutable form/scroll state out of transient widget build methods '
        'into a stable state owner.',
    verify: [
      'Trigger a rebuild in a widget test and verify state/focus persists',
      'Run with `leak_tracker` enabled to confirm zero leaks',
    ],
    reference: 'references/ui-state-and-layout.md',
  ),
  RulePlaybook(
    id: 'future-created-in-build',
    category: 'lifecycle',
    defaultPriority: 'P2',
    title: 'FutureBuilder/StreamBuilder argument invokes a call inside build()',
    why:
        'Starting a new Future or Stream on every rebuild re-triggers I/O, '
        'causes flicker, and invites stale completion races.',
    keep: 'If the call strictly returns an already-cached Future/Stream field.',
    minimal:
        'Store the Future/Stream in State (initialized in `initState()` or '
        '`didUpdateWidget()` when inputs change).',
    structural:
        'Manage async data fetching in a ViewModel/controller with explicit '
        'stale-result guards and refresh triggers.',
    verify: [
      'Rebuild the widget and assert the data loader ran only once',
      'Test out-of-order completion and unmount while pending',
    ],
    reference: 'references/async-lifecycle-and-errors.md',
  ),
  RulePlaybook(
    id: 'return-in-finally',
    category: 'correctness',
    defaultPriority: 'P2',
    title: 'return statement inside a finally block',
    why:
        'A return inside `finally` silently discards any pending exception or '
        'earlier return value from the try/catch block.',
    keep: 'Only if swallowing errors is an explicit, documented contract.',
    minimal:
        'Move the return outside `finally` and keep `finally` strictly for '
        'cleanup.',
    structural:
        'Model completion/failure explicitly with typed results and deterministic '
        'resource cleanup.',
    verify: [
      'Add a unit test throwing inside try and verify the error propagates',
    ],
    reference: 'references/dart-async-and-io.md',
  ),
  RulePlaybook(
    id: 'uncancelled-periodic-timer',
    category: 'lifecycle',
    defaultPriority: 'P2',
    title: 'Timer.periodic without a visible cancel() path',
    why:
        'An uncancelled periodic timer keeps firing after a screen or service '
        'closes, leaking work and crashing on disposed state.',
    keep:
        'Only if the timer is returned to a caller that owns cancellation or '
        'cancels itself on a guaranteed termination condition.',
    minimal:
        'Store the `Timer` in a field and call `_timer?.cancel()` inside '
        '`dispose()`/`close()`.',
    structural:
        'Encapsulate polling/ticks in a disposable service with explicit start '
        'and awaited stop semantics.',
    verify: ['Unmount/dispose the owner and assert no further callbacks fire'],
    reference: 'references/async-lifecycle-and-errors.md',
  ),
  RulePlaybook(
    id: 'mixed-navigation-styles',
    category: 'architecture',
    defaultPriority: 'P2',
    title: 'Multiple navigation APIs used in the same scope',
    why:
        'Mixing Navigator, GetX, and go_router creates inconsistent back stacks, '
        'broken deep links, and confusing route ownership.',
    keep: 'During an active incremental migration with documented boundaries.',
    minimal:
        'Standardize new routes on the primary router already used by the app.',
    structural:
        'Complete a scoped migration to one routing authority with integration '
        'tests for deep links and back navigation.',
    verify: ['Exercise push/pop/deep-link flows across the mixed boundary'],
    reference: 'references/ui-state-and-layout.md',
  ),
  RulePlaybook(
    id: 'import-cycle',
    category: 'architecture',
    defaultPriority: 'P2/P3',
    title: 'Circular imports between source files',
    why:
        'Cross-directory import cycles blur module boundaries, complicate '
        'refactoring, and make isolated testing harder.',
    keep: 'Small sibling cycles or barrel re-exports when clearly intentional.',
    minimal:
        'Break one edge by moving a shared type or callback to a leaf file.',
    structural:
        'Invert dependencies around clear feature or layer boundaries aligned '
        'with the project layout.',
    verify: ['Re-run `flutter_rails_audit` and verify the cycle disappears'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'high-fan-out',
    category: 'architecture',
    defaultPriority: 'P3',
    title: 'File imports more than 20 project files',
    why:
        'Very high fan-out often signals a file coordinating too many unrelated '
        'responsibilities or bypassing feature boundaries.',
    keep: 'Composition roots, app wiring, or intentional barrel exports.',
    minimal:
        'Review whether unrelated helpers can stay closer to their callers.',
    structural:
        'Split cohesive sub-responsibilities only when it improves readability '
        'or testability.',
    verify: ['Check whether affected unit tests become smaller and simpler'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'filewide-lint-suppression',
    category: 'hygiene',
    defaultPriority: 'P3',
    title: 'File-wide // ignore_for_file: directive',
    why:
        'File-wide suppressions hide future regressions across the entire file '
        'instead of justifying one specific line.',
    keep: 'Generated code or narrow test fixtures with an explicit reason.',
    minimal:
        'Narrow to a line-level `// ignore: <lint>` with a concise rationale.',
    structural: 'Fix the underlying lint warning where practical.',
    verify: ['Run `dart analyze` / `flutter analyze --no-pub`'],
    reference: 'references/quality-gates-and-ci.md',
  ),
  RulePlaybook(
    id: 'large-dart-file',
    category: 'hygiene',
    defaultPriority: 'P3',
    title: 'File exceeds --large-file-lines threshold',
    why:
        'Large files are harder to review, diff, and test safely—though size '
        'alone is never a reason to split arbitrarily.',
    keep:
        'Cohesive data tables, generated code, or declarative widget catalogs.',
    minimal: 'No edit required unless a concrete change becomes painful.',
    structural:
        'Extract cohesive collaborators with clear responsibilities and tests.',
    verify: ['Confirm no public API or UX regressions after extraction'],
    reference: 'references/refactor-execution.md',
  ),
  RulePlaybook(
    id: 'project-viewmodel-base-class',
    category: 'project-rule',
    defaultPriority: 'P2',
    title: 'ViewModel does not extend the base class required by .flutter-rails.yaml',
    why:
        'Enforces the repository-declared ViewModel inheritance contract for '
        'consistent lifecycle and state behavior.',
    keep:
        'Add the class name to `exclude:` in `.flutter-rails.yaml` if exempt.',
    minimal:
        'Extend the configured base class and reuse its lifecycle helpers.',
    structural:
        'Align the module with the repository state contract or revise the rule '
        'with the team.',
    verify: ['Re-run `flutter_rails_audit` and relevant ViewModel tests'],
    reference: 'templates/project-profile.yaml',
  ),
  RulePlaybook(
    id: 'project-forbidden-import',
    category: 'project-rule',
    defaultPriority: 'P2',
    title: 'Import forbidden in this path by .flutter-rails.yaml',
    why:
        'Prevents layer violations (for example, importing HTTP clients directly '
        'inside presentation code).',
    keep: 'Update `.flutter-rails.yaml` only if the architectural boundary changed.',
    minimal: 'Move the call behind the repository/data boundary.',
    structural:
        'Inject an interface or datasource abstraction so UI remains testable.',
    verify: ['Re-run `flutter_rails_audit` and layer tests'],
    reference: 'templates/project-profile.yaml',
  ),
  RulePlaybook(
    id: 'project-forbidden-type',
    category: 'project-rule',
    defaultPriority: 'P2',
    title: 'Type forbidden in this class by .flutter-rails.yaml',
    why:
        'Prevents coupling logic classes (such as ViewModels) to UI types like '
        '`BuildContext`.',
    keep: 'Update `.flutter-rails.yaml` if the contract intentionally changed.',
    minimal:
        'Pass only the resolved data/callbacks needed instead of the forbidden '
        'type.',
    structural:
        'Keep navigation and theme lookups in the widget layer and expose events '
        'from the ViewModel.',
    verify: ['Unit-test the logic class without Flutter widget dependencies'],
    reference: 'templates/project-profile.yaml',
  ),
  RulePlaybook(
    id: 'single-impl-interface',
    category: 'simplicity',
    defaultPriority: 'P3',
    title: 'Abstract interface has a single implementing class in scope',
    why:
        'A single-implementation abstract interface adds extra indirection '
        'without runtime polymorphism. Sealed ADTs and native/FFI/platform '
        'bridges are excluded.',
    keep:
        'A genuine external I/O seam tested with a deterministic fake or '
        'planned second runtime implementation.',
    minimal:
        'Use the concrete class or plain functions directly until a second '
        'implementation exists.',
    structural:
        'Follow the Progressive Structure Ladder (Level 0 -> 1 -> 2) and '
        'Abstraction Budget Gate.',
    verify: ['Run `dart analyze` and affected widget/unit tests'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'passthrough-function',
    category: 'simplicity',
    defaultPriority: 'P3',
    title:
        'Function or method forwards identical arguments without added logic',
    why:
        'Exact pass-through functions and single-call UseCase wrappers force '
        'extra file hops without adding validation, invariants, or boundary '
        'isolation.',
    keep: 'A public compatibility shim or intentional API facade.',
    minimal: 'Call the underlying function or service directly and inline it.',
    structural:
        'Collapse `ViewModel -> UseCase -> Repository -> DataSource` chains '
        'where layers only forward arguments.',
    verify: ['Run `dart analyze` and affected tests'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'delegating-layer',
    category: 'simplicity',
    defaultPriority: 'P3',
    title: 'Class forwards every method 1:1 to a single field with no contract',
    why:
        'Pure forwarding wrapper classes add boilerplate and jump overhead '
        'without introducing state, invariants, or polymorphism.',
    keep:
        'A deliberate API facade or layer mandated by repository conventions.',
    minimal: 'Use the wrapped service/client directly and remove the wrapper.',
    structural:
        'Apply the Abstraction Budget Gate before adding new service or '
        'repository classes.',
    verify: ['Run `dart analyze` and affected tests'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'action-error-ladder',
    category: 'readability',
    defaultPriority: 'P3',
    title:
        'Typed `on <Exception>` catch ladder repeated across multiple actions',
    why:
        'Copying the same multi-catch error mapping across ViewModel or '
        'service methods causes inconsistent error states and messages.',
    keep: 'Actions with genuinely different per-operation recovery semantics.',
    minimal:
        'Extract one shared error-mapping helper or guard wrapper per '
        'controller/service.',
    structural:
        'Give every controller action one consistent error path so flows read '
        'validate -> call -> map error once.',
    verify: ['Run failure-path unit/widget tests for each affected action'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'action-multiple-try',
    category: 'readability',
    defaultPriority: 'P3',
    title: 'Multiple `try` blocks inside one controller or service action',
    why:
        'Splitting one action across several `try/catch` blocks fragments '
        'loading/error state updates and risks partial failure bugs.',
    keep: 'A deliberate best-effort cleanup or fallback step that is tested.',
    minimal:
        'Consolidate into one `try/catch` around the action body with a '
        'single state-publishing path.',
    structural:
        'Move distinct fallible sub-steps into a cohesive service operation '
        'with explicit error types.',
    verify: ['Test failure on both the first and second step of the action'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'compound-guard',
    category: 'readability',
    defaultPriority: 'P3',
    title: '5+ checks across multiple fields joined with `||` behind one error',
    why:
        'Bundling many unrelated field checks into one `||` condition hides '
        'which field failed from users and tests.',
    keep: 'Validation checks on a single field or a deliberate opaque check.',
    minimal:
        'Split into one guard per field with a specific reason, or extract '
        'one typed validator function.',
    structural:
        'Validate form/input fields explicitly at the boundary with per-field '
        'error feedback.',
    verify: ['Add negative tests asserting the exact error per invalid field'],
    reference: 'references/architecture-and-modularity.md',
  ),
  RulePlaybook(
    id: 'pinball-indirection',
    category: 'simplicity',
    defaultPriority: 'P3',
    title: 'Action call chain exceeds max hops or spans 4+ files',
    why:
        'Bouncing through `screen -> vm -> usecase -> repo -> datasource` '
        'makes a single user action hard to trace in under 30 seconds.',
    keep:
        'A genuinely multi-consumer flow with real caching, offline sync, or '
        'native/FFI boundaries.',
    minimal:
        'Inline pass-through UseCase/Repository layers and call the concrete '
        'service directly.',
    structural:
        'Start features at Level 0/1 of the Progressive Structure Ladder and '
        'escalate only on concrete reuse or boundary needs.',
    verify: ['Re-run `flutter_rails_audit trace --root .` and affected tests'],
    reference: 'references/architecture-and-modularity.md',
  ),
];

RulePlaybook? findRulePlaybook(String id) {
  for (final r in rulePlaybooks) {
    if (r.id == id) return r;
  }
  return null;
}

final _explainParser = ArgParser()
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

String get explainUsage =>
    'Usage: flutter_rails_audit explain [RULE] [options]\n\n'
    'Show the playbook for one rule (or list every rule when RULE is omitted).\n\n'
    '${_explainParser.usage}';

Future<int> runExplainCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final ArgResults args;
  try {
    args = _explainParser.parse(arguments);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(explainUsage);
    return 64;
  }
  if (args.flag('help')) {
    out.writeln(explainUsage);
    return 0;
  }
  if (args.rest.length > 1) {
    err
      ..writeln('Error: expected at most one rule ID.')
      ..writeln(explainUsage);
    return 64;
  }

  final ruleId = args.rest.isEmpty ? null : args.rest.single;
  final isJson = args.option('format') == 'json';
  final String rendered;

  if (ruleId == null) {
    if (isJson) {
      rendered = const JsonEncoder.withIndent('  ').convert({
        'tool': 'flutter-rails-explain',
        'schema_version': 1,
        'rules': [for (final r in rulePlaybooks) r.toJson()],
      });
    } else {
      final buf = StringBuffer(
        'Rules (id — category/default priority — title):\n',
      );
      for (final r in rulePlaybooks) {
        buf.writeln(
          '  ${r.id.padRight(30)} ${r.category.padRight(13)} '
          '${r.defaultPriority.padRight(6)} ${r.title}',
        );
      }
      rendered = buf.toString();
    }
  } else {
    final r = findRulePlaybook(ruleId);
    if (r == null) {
      err.writeln(
        'Error: unknown rule: $ruleId '
        '(run `flutter_rails_audit explain` for the list)',
      );
      return 64;
    }
    if (isJson) {
      rendered = const JsonEncoder.withIndent('  ').convert(r.toJson());
    } else {
      final buf = StringBuffer()
        ..writeln('${r.id} — ${r.title}')
        ..writeln()
        ..writeln(
          'category: ${r.category}   default priority: ${r.defaultPriority}',
        )
        ..writeln()
        ..writeln('why:        ${r.why}')
        ..writeln('keep:       ${r.keep}')
        ..writeln('minimal:    ${r.minimal}')
        ..writeln('structural: ${r.structural}')
        ..writeln()
        ..writeln('verify:');
      for (final v in r.verify) {
        buf.writeln('  - $v');
      }
      buf
        ..writeln()
        ..writeln('reference:  ${r.reference}');
      rendered = buf.toString();
    }
  }

  final withNewline = rendered.endsWith('\n') ? rendered : '$rendered\n';
  final output = args.option('output');
  if (output == null) {
    out.write(withNewline);
    return 0;
  }
  try {
    final file = File(output);
    await file.parent.create(recursive: true);
    await file.writeAsString(withNewline);
  } on FileSystemException catch (e) {
    err.writeln('Error: cannot write $output: ${e.message}');
    return 74;
  }
  out.writeln('Report written to $output');
  return 0;
}
