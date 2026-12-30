import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Minimum normalized tokens for a body to count as a duplication candidate.
const _minCloneTokens = 60;

/// Cyclomatic complexity above which a function is reported.
const complexityLimit = 15;

const _uiBases = {'StatelessWidget', 'StatefulWidget', 'State'};
const _ioNames = {
  'Dio',
  'HttpClient',
  'SharedPreferences',
  'jsonDecode',
  'http',
};
const _uiInViewModel = {
  'BuildContext', 'Navigator', 'showDialog', 'ScaffoldMessenger', //
};
const _logicSuffixes = [
  'ViewModel',
  'Repository',
  'RepositoryImpl',
  'DataSource',
  'Service',
  'UseCase',
];
const _bridgeImports = [
  'dart:ffi',
  'package:flutter_rust_bridge/',
  'package:pigeon/',
];
const _bridgeNames = {
  'MethodChannel',
  'EventChannel',
  'BasicMessageChannel',
  'HostApi',
  'FlutterApi',
};
const _implicitDeps = {
  'flutter',
  'flutter_localizations',
  'flutter_web_plugins',
  'cupertino_icons',
};

/// One piece of evidence behind a grade.
final class SlopItem {
  const SlopItem(this.path, this.line, this.title);
  final String path;
  final int line;
  final String title;

  Map<String, Object> toJson() => {'path': path, 'line': line, 'title': title};
}

/// A dimension is `null`-graded (N/E) when the project gives no evidence to
/// measure it. Grades follow [gradeFor]; they are never summed.
final class SlopDimension {
  const SlopDimension(this.name, this.items, {this.note});
  final String name;

  /// `null` = not evaluated (nothing to measure).
  final List<SlopItem>? items;
  final String? note;

  int? get grade => items == null ? null : gradeFor(items!.length);
}

/// 3 = no evidence, 2 = 1-2 items, 1 = 3-9, 0 = 10+. Heuristic bands, not
/// benchmarks; they exist so a report can be compared with itself over time.
int gradeFor(int count) => count == 0
    ? 3
    : count <= 2
    ? 2
    : count < 10
    ? 1
    : 0;

final class SlopReport {
  const SlopReport(this.dimensions);
  final List<SlopDimension> dimensions;

  Map<String, Object?> toJson() => {
    'scale':
        '3 = no evidence ... 0 = 10+ items; null = not evaluated. Not summed.',
    'dimensions': {
      for (final d in dimensions)
        d.name: {
          'grade': d.grade,
          'evidence': [
            for (final i in d.items ?? const <SlopItem>[]) i.toJson(),
          ],
          if (d.note != null) 'note': d.note,
        },
    },
  };
}

/// Evidence-based slop signals over [files] (absolute paths under [root]).
/// Never scores file length, widget count or layer count by themselves.
SlopReport computeSlop(String root, List<String> files) {
  final clones = <String, List<SlopItem>>{};
  final complex = <SlopItem>[];
  final mixed = <SlopItem>[];
  final wrappers = <SlopItem>[];
  final logicFiles = <String, String>{}; // rel path under lib -> report path
  final parsedUnits =
      <({String rel, CompilationUnit unit, int Function(AstNode) lineOf})>[];

  for (final file in files) {
    final rel = p.posix.joinAll(p.split(p.relative(file, from: root)));
    final String content;
    try {
      content = File(file).readAsStringSync();
    } on Exception {
      continue;
    }
    final parsed = parseString(content: content, throwIfDiagnostics: false);
    final lines = parsed.lineInfo;
    int lineOf(AstNode n) => lines.getLocation(n.offset).lineNumber;
    parsedUnits.add((rel: rel, unit: parsed.unit, lineOf: lineOf));

    final scan = _SlopVisitor(lineOf);
    parsed.unit.accept(scan);
    for (final b in scan.bodies) {
      final key = _normalized(b.body);
      if (key != null) {
        clones
            .putIfAbsent(key, () => [])
            .add(SlopItem(rel, lineOf(b.owner), b.name));
      }
      final c = _complexity(b.body);
      // copyWith has one `??` per field: branches, but not real complexity.
      if (c > complexityLimit && b.name != 'copyWith') {
        complex.add(
          SlopItem(rel, lineOf(b.owner), '${b.name}: cyclomatic complexity $c'),
        );
      }
    }
    for (final m in scan.mixed) {
      mixed.add(SlopItem(rel, m.$1, m.$2));
    }
    for (final w in scan.wrappers) {
      wrappers.add(SlopItem(rel, w.$1, w.$2));
    }
    if (rel.startsWith('lib/') && scan.hasLogicClass) {
      logicFiles[rel.substring(4)] = rel;
    }
  }

  wrappers
    ..addAll(_findSingleImplInterfaces(parsedUnits))
    ..addAll(_findPassthroughFunctions(parsedUnits));

  final duplicates = <SlopItem>[
    for (final group in clones.values)
      if (group.length > 1)
        for (final i in group)
          SlopItem(
            i.path,
            i.line,
            '${i.title}: same normalized body as ${group.length - 1} other(s), '
            'e.g. ${group.firstWhere((o) => o != i).path}:'
            '${group.firstWhere((o) => o != i).line}',
          ),
  ];

  return SlopReport([
    SlopDimension(
      'duplication',
      duplicates,
      note:
          'Bodies of >= $_minCloneTokens tokens equal after renaming '
          'variables (literals, called functions and named arguments kept).',
    ),
    SlopDimension(
      'complexity',
      complex,
      note: 'Cyclomatic complexity > $complexityLimit per function.',
    ),
    SlopDimension(
      'mixed-responsibilities',
      mixed,
      note: 'Widgets doing I/O; view models touching BuildContext/navigation.',
    ),
    SlopDimension(
      'useless-layers',
      wrappers,
      note:
          'Forwarding wrapper classes (1:1 to one field with no contract), '
          'single-implementation abstract interfaces (excluding sealed ADTs '
          'and native/FFI/platform bridges), and exact pass-through functions.',
    ),
    _unusedDependencies(root),
    _untestedLogic(root, logicFiles),
  ]);
}

SlopDimension _unusedDependencies(String root) {
  final pubspec = File(p.join(root, 'pubspec.yaml'));
  if (!pubspec.existsSync()) return const SlopDimension('dependencies', null);
  final Object? yaml;
  try {
    yaml = loadYaml(pubspec.readAsStringSync());
  } on YamlException {
    return const SlopDimension(
      'dependencies',
      null,
      note: 'pubspec unreadable',
    );
  }
  final deps = yaml is YamlMap ? yaml['dependencies'] : null;
  if (deps is! YamlMap) return const SlopDimension('dependencies', null);

  final used = <String>{};
  final re = RegExp(r'''package:([a-z0-9_]+)/''');
  for (final dir in ['lib', 'bin', 'test', 'integration_test']) {
    final d = Directory(p.join(root, dir));
    if (!d.existsSync()) continue;
    for (final e in d.listSync(recursive: true, followLinks: false)) {
      if (e is File && e.path.endsWith('.dart')) {
        try {
          used.addAll(re.allMatches(e.readAsStringSync()).map((m) => m[1]!));
        } on Exception {
          continue;
        }
      }
    }
  }
  return SlopDimension(
    'dependencies',
    [
      for (final k in deps.keys.cast<String>())
        if (!_implicitDeps.contains(k) && !used.contains(k))
          SlopItem('pubspec.yaml', 0, '`$k` is never imported'),
    ],
    note:
        'Plugin-implementation or config-only packages (e.g. launcher icons) '
        'can be used without an import: verify each.',
  );
}

SlopDimension _untestedLogic(String root, Map<String, String> logicFiles) {
  if (logicFiles.isEmpty) return const SlopDimension('tests', null);
  final imported = <String>{};
  final names = <String>{};
  final re = RegExp(r'''import\s+['"]([^'"]+)['"]''');
  for (final dir in ['test', 'integration_test']) {
    final d = Directory(p.join(root, dir));
    if (!d.existsSync()) continue;
    for (final e in d.listSync(recursive: true, followLinks: false)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      names.add(p.basename(e.path));
      try {
        imported.addAll(
          re.allMatches(e.readAsStringSync()).map((m) => p.basename(m[1]!)),
        );
      } on Exception {
        continue;
      }
    }
  }
  return SlopDimension(
    'tests',
    [
      for (final MapEntry(key: lib, value: rel) in logicFiles.entries)
        if (!imported.contains(p.basename(lib)) &&
            !names.contains('${p.basenameWithoutExtension(lib)}_test.dart'))
          SlopItem(rel, 1, 'logic file not imported by any test'),
    ],
    note:
        'Matches by file name only: an import is not coverage. Run '
        '`flutter test --coverage` to confirm.',
  );
}

String? _normalized(FunctionBody body) {
  final out = <String>[];
  final end = body.endToken;
  for (Token? t = body.beginToken; t != null; t = t.next) {
    // Keep call targets and named-argument labels: two bodies that call
    // different functions with different parameters are 1:1 delegation to
    // different things (e.g. repository -> datasource), not clones.
    final next = t.next?.type;
    final keep = next == TokenType.OPEN_PAREN || next == TokenType.COLON;
    out.add(t.type == TokenType.IDENTIFIER && !keep ? 'I' : t.lexeme);
    if (t == end || t.isEof) break;
  }
  return out.length >= _minCloneTokens ? out.join(' ') : null;
}

int _complexity(FunctionBody body) {
  final v = _Complexity();
  body.accept(v);
  return v.count + 1;
}

final class _Complexity extends RecursiveAstVisitor<void> {
  int count = 0;

  @override
  void visitIfStatement(IfStatement node) {
    count++;
    super.visitIfStatement(node);
  }

  @override
  void visitIfElement(IfElement node) {
    count++;
    super.visitIfElement(node);
  }

  @override
  void visitForStatement(ForStatement node) {
    count++;
    super.visitForStatement(node);
  }

  @override
  void visitForElement(ForElement node) {
    count++;
    super.visitForElement(node);
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    count++;
    super.visitWhileStatement(node);
  }

  @override
  void visitDoStatement(DoStatement node) {
    count++;
    super.visitDoStatement(node);
  }

  @override
  void visitCatchClause(CatchClause node) {
    count++;
    super.visitCatchClause(node);
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    count++;
    super.visitConditionalExpression(node);
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    count += node.members.length;
    super.visitSwitchStatement(node);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    count += node.cases.length;
    super.visitSwitchExpression(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final t = node.operator.type;
    if (t == TokenType.AMPERSAND_AMPERSAND ||
        t == TokenType.BAR_BAR ||
        t == TokenType.QUESTION_QUESTION) {
      count++;
    }
    super.visitBinaryExpression(node);
  }
}

typedef _Body = ({String name, AstNode owner, FunctionBody body});

final class _SlopVisitor extends RecursiveAstVisitor<void> {
  _SlopVisitor(this.lineOf);
  final int Function(AstNode) lineOf;

  final bodies = <_Body>[];
  final mixed = <(int, String)>[];
  final wrappers = <(int, String)>[];
  bool hasLogicClass = false;

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    bodies.add((name: node.name.lexeme, owner: node, body: node.body));
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    bodies.add((
      name: node.name.lexeme,
      owner: node,
      body: node.functionExpression.body,
    ));
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final name = node.namePart.typeName.lexeme;
    final base = node.extendsClause?.superclass.name.lexeme ?? '';
    if (_logicSuffixes.any(name.endsWith)) hasLogicClass = true;

    final names = <String>{};
    node.accept(_Names(names));
    if (_uiBases.contains(base)) {
      final io = names.intersection(_ioNames);
      if (io.isNotEmpty) {
        mixed.add((
          lineOf(node),
          '$name (widget) uses ${io.join(', ')} directly',
        ));
      }
    } else if (base.endsWith('ViewModel') || base == 'ChangeNotifier') {
      final ui = names.intersection(_uiInViewModel);
      if (ui.isNotEmpty) {
        mixed.add((lineOf(node), '$name (view model) uses ${ui.join(', ')}'));
      }
    }

    final w = _wrapperTarget(node);
    if (w != null) {
      wrappers.add((lineOf(node), '$name forwards every method to `$w`'));
    }
    super.visitClassDeclaration(node);
  }
}

final class _Names extends RecursiveAstVisitor<void> {
  _Names(this.names);
  final Set<String> names;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => names.add(node.name);

  @override
  void visitNamedType(NamedType node) {
    names.add(node.name.lexeme);
    super.visitNamedType(node);
  }
}

/// Field name when every method of [node] is `=> field.sameName(sameArgs)`,
/// there are at least 2 methods and the class implements no contract.
String? _wrapperTarget(ClassDeclaration node) {
  if (node.implementsClause != null) return null;
  final body = node.body;
  if (body is! BlockClassBody) return null;
  final methods = body.members.whereType<MethodDeclaration>().where(
    (m) => !m.isGetter && !m.isSetter && !m.isStatic,
  );
  if (methods.length < 2) return null;
  String? target;
  for (final m in methods) {
    final b = m.body;
    final Expression? e = switch (b) {
      ExpressionFunctionBody(:final expression) => expression,
      BlockFunctionBody(
        block: Block(statements: [ReturnStatement(:final expression)]),
      ) =>
        expression,
      _ => null,
    };
    if (e is! MethodInvocation ||
        e.methodName.name != m.name.lexeme ||
        e.target is! SimpleIdentifier) {
      return null;
    }
    final t = (e.target as SimpleIdentifier).name;
    if (target != null && target != t) return null;
    target = t;
  }
  return target;
}

typedef _ParsedUnit = ({
  String rel,
  CompilationUnit unit,
  int Function(AstNode) lineOf,
});

bool _isBridgeFile(CompilationUnit unit) {
  for (final d in unit.directives.whereType<ImportDirective>()) {
    final uri = d.uri.stringValue ?? '';
    if (_bridgeImports.any(uri.startsWith)) return true;
  }
  final names = <String>{};
  unit.accept(_Names(names));
  return names.intersection(_bridgeNames).isNotEmpty;
}

List<SlopItem> _findSingleImplInterfaces(List<_ParsedUnit> units) {
  final declCount = <String, int>{};
  final abstractDecls = <({String rel, int line, String name, bool bridge})>[];
  final extended = <String>{};
  final implementers = <String, List<({String name, bool bridge})>>{};

  for (final entry in units) {
    final bridge = _isBridgeFile(entry.unit);
    for (final c in entry.unit.declarations.whereType<ClassDeclaration>()) {
      final name = c.namePart.typeName.lexeme;
      final isAbstract = c.abstractKeyword != null;
      final isSealed = c.sealedKeyword != null;
      final hasMethods =
          c.body is BlockClassBody &&
          (c.body as BlockClassBody).members.whereType<MethodDeclaration>().any(
            (m) => !m.isStatic && !m.isGetter && !m.isSetter,
          );

      if (isAbstract && !isSealed && hasMethods) {
        declCount[name] = (declCount[name] ?? 0) + 1;
        abstractDecls.add((
          rel: entry.rel,
          line: entry.lineOf(c),
          name: name,
          bridge: bridge,
        ));
      }

      final sup = c.extendsClause?.superclass.name.lexeme;
      if (sup != null) {
        if (isAbstract) {
          extended.add(sup);
        } else {
          implementers.putIfAbsent(sup, () => []).add((
            name: name,
            bridge: bridge,
          ));
        }
      }
      final impls = c.implementsClause?.interfaces ?? const <NamedType>[];
      for (final iface in impls) {
        final target = iface.name.lexeme;
        if (isAbstract) {
          extended.add(target);
        } else {
          implementers.putIfAbsent(target, () => []).add((
            name: name,
            bridge: bridge,
          ));
        }
      }
    }
  }

  final out = <SlopItem>[];
  for (final d in abstractDecls) {
    if (d.bridge) continue;
    if (declCount[d.name] != 1 || extended.contains(d.name)) continue;
    final impls = implementers[d.name];
    if (impls != null && impls.length == 1) {
      if (impls.first.bridge) continue;
      out.add(
        SlopItem(
          d.rel,
          d.line,
          'single-impl-interface: `${d.name}` has only one implementation '
          '(`${impls.first.name}`) in scope',
        ),
      );
    }
  }
  return out;
}

Expression _unwrapExpr(Expression expr) {
  var cur = expr;
  while (true) {
    if (cur is ParenthesizedExpression) {
      cur = cur.expression;
    } else if (cur is AwaitExpression) {
      cur = cur.expression;
    } else {
      return cur;
    }
  }
}

Expression? _singleBodyExpression(FunctionBody body) => switch (body) {
  ExpressionFunctionBody(:final expression) => _unwrapExpr(expression),
  BlockFunctionBody(
    block: Block(statements: [ReturnStatement(:final expression?)]),
  ) =>
    _unwrapExpr(expression),
  _ => null,
};

bool _hasOverrideAnnotation(NodeList<Annotation> metadata) =>
    metadata.any((a) => a.name.name == 'override');

bool _argsMatchParams(
  NodeList<FormalParameter> params,
  NodeList<Argument> args,
) {
  if (params.isEmpty || params.length != args.length) return false;
  for (var i = 0; i < params.length; i++) {
    final param = params[i];
    if (param.defaultClause != null) return false;
    final pName = param.name?.lexeme;
    if (pName == null) return false;
    final arg = args[i];
    if (param.isNamed) {
      if (arg is! NamedArgument) return false;
      if (arg.name.lexeme != pName) return false;
      final val = _unwrapExpr(arg.argumentExpression);
      if (val is! SimpleIdentifier || val.name != pName) return false;
    } else {
      if (arg is! Expression) return false;
      final val = _unwrapExpr(arg);
      if (val is! SimpleIdentifier || val.name != pName) return false;
    }
  }
  return true;
}

String? _targetRootName(Expression? target) => switch (target) {
  SimpleIdentifier(:final name) => name,
  PrefixedIdentifier(:final prefix) => prefix.name,
  _ => null,
};

String? _passthroughTarget(
  String fnName,
  FormalParameterList? paramList,
  FunctionBody body,
) {
  final params = paramList?.parameters;
  if (params == null || params.isEmpty) return null;
  final expr = _singleBodyExpression(body);
  if (expr is! MethodInvocation || expr.typeArguments != null) return null;
  final calleeName = expr.methodName.name;
  // Skip constructors (PascalCase) and direct self-recursion.
  if (calleeName.isEmpty) return null;
  final firstCode = calleeName.codeUnitAt(0);
  if (firstCode >= 65 && firstCode <= 90) return null;
  if (expr.target == null && calleeName == fnName) return null;
  if (expr.target != null &&
      expr.target is! SimpleIdentifier &&
      expr.target is! PrefixedIdentifier &&
      expr.target is! ThisExpression) {
    return null;
  }
  // Skip named constructors / static factories (e.g. `User.fromJson(json)`)
  // and self-receiver operations (e.g. `int f(int x) => x.compareTo(x)`).
  final targetRoot = _targetRootName(expr.target);
  if (targetRoot != null && targetRoot.isNotEmpty) {
    final tCode = targetRoot.codeUnitAt(0);
    if (tCode >= 65 && tCode <= 90) return null;
    if (params.any((p) => p.name?.lexeme == targetRoot)) return null;
  }
  if (!_argsMatchParams(params, expr.argumentList.arguments)) return null;
  final prefix = expr.target == null ? '' : '${expr.target}.';
  return '$prefix$calleeName';
}

List<SlopItem> _findPassthroughFunctions(List<_ParsedUnit> units) {
  final out = <SlopItem>[];
  for (final entry in units) {
    for (final decl in entry.unit.declarations) {
      if (decl is FunctionDeclaration) {
        if (decl.isGetter ||
            decl.isSetter ||
            decl.functionExpression.typeParameters != null) {
          continue;
        }
        final name = decl.name.lexeme;
        final target = _passthroughTarget(
          name,
          decl.functionExpression.parameters,
          decl.functionExpression.body,
        );
        if (target != null) {
          out.add(
            SlopItem(
              entry.rel,
              entry.lineOf(decl),
              'passthrough-function: `$name` forwards unchanged args to '
              '`$target`',
            ),
          );
        }
      } else if (decl is ClassDeclaration) {
        // Multi-method forwarding classes are handled by `_wrapperTarget`; here
        // catch single-method forwarding wrappers (such as UseCase.call) that
        // implement or extend no contract.
        if (decl.implementsClause != null || decl.extendsClause != null) {
          continue;
        }
        final body = decl.body;
        if (body is! BlockClassBody) continue;
        final methods = body.members
            .whereType<MethodDeclaration>()
            .where(
              (m) => !m.isGetter && !m.isSetter && !m.isOperator && !m.isStatic,
            )
            .toList();
        if (methods.length != 1) continue;
        final m = methods.single;
        if (m.typeParameters != null || _hasOverrideAnnotation(m.metadata)) {
          continue;
        }
        final className = decl.namePart.typeName.lexeme;
        final target = _passthroughTarget(m.name.lexeme, m.parameters, m.body);
        if (target != null) {
          out.add(
            SlopItem(
              entry.rel,
              entry.lineOf(m),
              'passthrough-function: `$className.${m.name.lexeme}` '
              'forwards unchanged args to `$target`',
            ),
          );
        }
      }
    }
  }
  return out;
}
