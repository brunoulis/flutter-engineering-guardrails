import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/source/line_info.dart';

import 'finding.dart';

/// Types whose instances must be disposed by the object that creates them.
/// Syntactic match on the class name: subclasses and aliases are not seen.
const disposableTypes = {
  'AnimationController',
  'CarouselController',
  'DraggableScrollableController',
  'FixedExtentScrollController',
  'FocusNode',
  'FocusScopeNode',
  'PageController',
  'ScrollController',
  'SearchController',
  'TabController',
  'TextEditingController',
  'TrackingScrollController',
  'TransformationController',
  'UndoHistoryController',
  'ValueNotifier',
  'WidgetStatesController',
};

/// Methods where a class releases what it owns.
const _releaseMethods = {'dispose', 'close', 'onClose'};

const _asyncBuilders = {'FutureBuilder', 'StreamBuilder'};
const _getxNavigation = {
  'to', 'toNamed', 'off', 'offNamed', 'offAll', 'offAllNamed', 'back', //
};
const _goRouterNavigation = {
  'go', 'goNamed', 'push', 'pushNamed', 'pushReplacement', //
  'pushReplacementNamed', 'replace', 'replaceNamed', 'pop', 'canPop',
};

final _ignoreForFile = RegExp(r'^\s*//\s*ignore_for_file\s*:');

/// Result of auditing one file.
final class FileAudit {
  FileAudit(this.findings, this.navigationStyles, this.parseErrors, this.lines);

  final List<Finding> findings;

  /// Navigation API family (`navigator`, `getx`, `go_router`) → first line.
  final Map<String, int> navigationStyles;

  /// Syntax errors as `line:column message`. The file is still audited.
  final List<String> parseErrors;
  final int lines;
}

/// Audits Dart [content]. Syntactic by default; pass [resolved] (the resolved
/// unit of the same file) to classify created types by their real supertypes.
/// [indexedDisposables] are project classes that extend a disposable type
/// (see `indexDisposableSubtypes`); [path] is only used for reporting.
FileAudit auditSource(
  String path,
  String content, {
  int largeFileLines = 700,
  ResolvedUnitResult? resolved,
  Set<String> indexedDisposables = const {},
}) {
  final parsed = resolved == null
      ? parseString(content: content, path: path, throwIfDiagnostics: false)
      : null;
  final unit = resolved?.unit ?? parsed!.unit;
  final lineInfo = resolved?.lineInfo ?? parsed!.lineInfo;
  final diagnostics = resolved == null
      ? parsed!.errors
      : [
          for (final e in resolved.diagnostics)
            if (e.diagnosticCode.type.name == 'SYNTACTIC_ERROR') e,
        ];
  final sourceLines = content.split('\n');
  final lines = content.endsWith('\n')
      ? sourceLines.length - 1
      : sourceLines.length;

  final collector = _Collector(
    path,
    content,
    lineInfo,
    indexedDisposables,
    resolved != null,
  );
  unit.accept(collector);

  for (var i = 0; i < sourceLines.length; i++) {
    if (_ignoreForFile.hasMatch(sourceLines[i])) {
      collector.addAtLine(
        i + 1,
        rule: 'filewide-lint-suppression',
        priority: 'P3',
        title: 'File-wide lint suppression',
        check:
            'Justify each suppressed rule; narrow it to a line-level '
            '`// ignore:` where possible.',
      );
    }
  }
  if (lines > largeFileLines) {
    collector.addAtLine(
      1,
      rule: 'large-dart-file',
      priority: 'P3',
      title: 'File has $lines lines (threshold $largeFileLines)',
      check: 'Review cohesion and responsibilities; never split by size alone.',
    );
  }

  final errors = [
    for (final e in diagnostics)
      () {
        final loc = lineInfo.getLocation(e.offset);
        return '${loc.lineNumber}:${loc.columnNumber} ${e.message}';
      }(),
  ];
  return FileAudit(collector.findings, collector.navigation, errors, lines);
}

final class _Collector extends RecursiveAstVisitor<void> {
  _Collector(
    this.path,
    this.content,
    this.lineInfo,
    this.indexed,
    this.resolved,
  );

  final String path;
  final String content;
  final LineInfo lineInfo;
  final Set<String> indexed;
  final bool resolved;
  final findings = <Finding>[];
  final navigation = <String, int>{};

  int _line(int offset) => lineInfo.getLocation(offset).lineNumber;

  void addAtLine(
    int line, {
    required String rule,
    required String priority,
    required String title,
    required String check,
    String basis = 'syntax-tree',
  }) {
    final start = lineInfo.getOffsetOfLine(line - 1);
    final end = line < lineInfo.lineCount
        ? lineInfo.getOffsetOfLine(line)
        : content.length;
    var evidence = content.substring(start, end).trim();
    if (evidence.length > 140) evidence = evidence.substring(0, 140);
    findings.add(
      Finding(
        rule: rule,
        priority: priority,
        path: path,
        line: line,
        title: title,
        evidence: evidence,
        check: check,
        basis: basis,
      ),
    );
  }

  void _add(
    AstNode node, {
    required String rule,
    required String priority,
    required String title,
    required String check,
    String basis = 'syntax-tree',
  }) => addAtLine(
    _line(node.offset),
    rule: rule,
    priority: priority,
    title: title,
    check: check,
    basis: basis,
  );

  /// Disposable created by [e], by resolved supertypes or the project index
  /// when available, else by the syntactic name list.
  ({String type, String basis})? _classify(Expression e) {
    final name = createdType(e);
    if (name == null) return null;
    final inner = _unwrap(e);
    final type = inner.staticType;
    if (type is InterfaceType) {
      // Resolved: `Foo.of(context)` is a lookup, not a creation.
      if (inner is! InstanceCreationExpression) return null;
      final element = type.element;
      final names = {
        element.name,
        for (final s in element.allSupertypes) s.element.name,
      };
      return names.any(disposableTypes.contains)
          ? (type: name, basis: 'resolved-types')
          : null;
    }
    if (disposableTypes.contains(name)) {
      return (type: name, basis: 'syntax-tree');
    }
    if (indexed.contains(name)) return (type: name, basis: 'project-index');
    return null;
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    AstNode child = node;
    for (var parent = child.parent; parent != null; parent = child.parent) {
      if (parent is FunctionBody) break;
      if (parent is TryStatement && identical(parent.finallyBlock, child)) {
        _add(
          node,
          rule: 'return-in-finally',
          priority: 'P2',
          title: 'Returning from finally can replace a pending error or result',
          check:
              'Exercise a failing try body and check what the caller receives.',
        );
        break;
      }
      child = parent;
    }
    super.visitReturnStatement(node);
  }

  // ---- class-level ownership: controllers and timers ----

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _auditOwnership(node);
    _auditActionReadability(node);
    super.visitClassDeclaration(node);
  }

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    _auditOwnership(node);
    super.visitMixinDeclaration(node);
  }

  void _auditOwnership(AstNode owner) {
    final scan = _OwnershipScan(_classify)..run(owner);
    for (final MapEntry(key: name, value: created) in scan.owned.entries) {
      if (scan.released.contains(name)) continue;
      _add(
        created.node,
        rule: 'undisposed-controller',
        priority: 'P2',
        title:
            'No disposal found for field `$name` (${created.type}) '
            'created here',
        check:
            'Confirm the real owner: if this class created it, dispose it '
            'in dispose()/close(); if ownership is handed elsewhere, say where. '
            'App-lifetime objects (bindings, singletons) may never need it.',
        basis: created.basis,
      );
    }
  }

  static const _actionClassSuffixes = [
    'ViewModel',
    'Controller',
    'Notifier',
    'Cubit',
    'Bloc',
    'Service',
  ];

  void _auditActionReadability(ClassDeclaration node) {
    final className = node.namePart.typeName.lexeme;
    final baseName = node.extendsClause?.superclass.name.lexeme ?? '';
    final isActionOwner =
        _actionClassSuffixes.any(className.endsWith) ||
        baseName == 'ChangeNotifier' ||
        _actionClassSuffixes.any(baseName.endsWith);
    if (!isActionOwner) return;
    final body = node.body;
    if (body is! BlockClassBody) return;

    final ladderLines = <int>[];
    for (final m in body.members.whereType<MethodDeclaration>()) {
      if (m.isGetter || m.isSetter || m.isStatic) continue;
      final scan = _ActionReadabilityScan();
      m.body.accept(scan);
      if (scan.tries.length >= 2) {
        _add(
          scan.tries[1],
          rule: 'action-multiple-try',
          priority: 'P3',
          title:
              '${scan.tries.length} try blocks in `$className.${m.name.lexeme}` '
              'split its error path',
          check:
              'Consolidate into one try/catch around the action body with a '
              'single state-publishing path unless distinct fallback semantics '
              'are tested.',
        );
      }
      if (scan.maxTypedCatches >= 2) {
        ladderLines.add(_line(m.offset));
      }
      for (final guard in scan.compoundGuards) {
        _add(
          guard.node,
          rule: 'compound-guard',
          priority: 'P3',
          title:
              '${guard.checks} checks across ${guard.fields} fields joined '
              'with `||` share one error branch',
          check:
              'Use one guard per field with a specific reason or extract one '
              'typed validator function.',
        );
      }
    }
    if (ladderLines.length >= 2) {
      addAtLine(
        ladderLines.first,
        rule: 'action-error-ladder',
        priority: 'P3',
        title:
            'Typed catch ladder repeated in ${ladderLines.length} methods of '
            '`$className` (lines ${ladderLines.join(', ')})',
        check:
            'Extract one shared error-mapping helper so every action uses a '
            'single consistent error path.',
      );
    }
  }

  // ---- expression-level rules ----

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final target = node.realTarget;

    if (name == 'setState') _auditSetState(node);

    if (name == 'periodic' &&
        target is SimpleIdentifier &&
        target.name == 'Timer') {
      _auditPeriodicTimer(node);
    }

    if (target is SimpleIdentifier) {
      final style = switch (target.name) {
        'Navigator' => 'navigator',
        'Get' when _getxNavigation.contains(name) => 'getx',
        'GoRouter' => 'go_router',
        'context' when _goRouterNavigation.contains(name) => 'go_router',
        _ => null,
      };
      // Navigator.pop/maybePop only close dialogs/routes; they do not make a
      // second routing style, so only push-like calls count.
      const pops = {'pop', 'maybePop', 'canPop', 'popUntil'};
      final outer = node.parent;
      final popOnly =
          style == 'navigator' &&
          (pops.contains(name) ||
              // Navigator.of(context) alone (stored, passed around) is not a
              // routing call; only a push-like call on it is.
              (name == 'of' || name == 'maybeOf') &&
                  !(outer is MethodInvocation &&
                      outer.target == node &&
                      !pops.contains(outer.methodName.name)));
      if (style != null && !popOnly) {
        navigation.putIfAbsent(style, () => _line(node.offset));
      }
    }

    if (target == null && !node.isCascaded && _asyncBuilders.contains(name)) {
      _auditAsyncBuilder(node, node.argumentList);
    }
    _auditCreationInBuild(node);
    super.visitMethodInvocation(node);
  }

  void _auditSetState(MethodInvocation call) {
    if (call.argumentList.arguments.length != 1) return;
    final callback = _unwrap(
      call.argumentList.arguments.single.argumentExpression,
    );
    final literalAsync =
        callback is FunctionExpression &&
        callback.body.isAsynchronous &&
        !callback.body.isGenerator;

    if (resolved) {
      final method = call.methodName.element?.baseElement;
      if (method is! MethodElement ||
          method.enclosingElement?.name != 'State' ||
          method.library.uri.toString() !=
              'package:flutter/src/widgets/framework.dart') {
        return;
      }
      final type = callback.staticType;
      if (!literalAsync &&
          !(type is FunctionType && _isFuture(type.returnType)) &&
          !_returnsFutureExpression(callback)) {
        return;
      }
    } else {
      final receiver = call.realTarget;
      if (!literalAsync ||
          call.isCascaded ||
          (receiver != null &&
              receiver is! ThisExpression &&
              receiver is! SuperExpression)) {
        return;
      }
      final owner = call.thisOrAncestorOfType<ClassDeclaration>();
      if (owner == null ||
          owner.extendsClause?.superclass.name.lexeme != 'State') {
        return;
      }
      if (receiver is! SuperExpression &&
          owner.body.members.whereType<MethodDeclaration>().any(
            (m) => m.name.lexeme == 'setState',
          )) {
        return;
      }
    }

    _add(
      call,
      rule: 'setstate-async-callback',
      priority: resolved ? 'P1' : 'P2',
      basis: resolved ? 'resolved-types' : 'syntax-tree',
      title: resolved
          ? 'Flutter State.setState receives a Future-returning callback'
          : 'Possible async callback on State.setState',
      check:
          'Verify the callback result on a mounted widget. Flutter debug builds '
          'assert when State.setState receives a Future result.',
    );
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (_asyncBuilders.contains(node.constructorName.type.name.lexeme)) {
      _auditAsyncBuilder(node, node.argumentList);
    }
    _auditCreationInBuild(node);
    super.visitInstanceCreationExpression(node);
  }

  void _auditAsyncBuilder(Expression node, ArgumentList arguments) {
    if (!_insideBuild(node)) return;
    for (final arg in arguments.arguments) {
      if (arg is! NamedArgument) continue;
      final label = arg.name.lexeme;
      if (label != 'future' && label != 'stream') continue;
      final value = _unwrap(arg.argumentExpression);
      if (value is MethodInvocation ||
          value is FunctionExpressionInvocation ||
          value is InstanceCreationExpression) {
        _add(
          arg,
          rule: 'future-created-in-build',
          priority: 'P2',
          title:
              'The `$label:` of a ${label == 'future' ? 'FutureBuilder' : 'StreamBuilder'} '
              'contains a call inside build()',
          check:
              'Check whether this call returns a new future/stream or an '
              'existing cached value. If it starts new work per rebuild, '
              'store it with the owner and refresh when its inputs change.',
        );
      }
    }
  }

  void _auditCreationInBuild(Expression node) {
    final found = _classify(node);
    if (found == null) return;
    final type = found.type;
    if (!_insideBuild(node)) return;
    if (_insideProviderCreate(node)) {
      return; // the provider owns and disposes it
    }
    AstNode? parent = node.parent;
    while (parent is CascadeExpression || parent is ParenthesizedExpression) {
      parent = parent!.parent;
    }
    if (parent is AssignmentExpression) {
      final name = refName(parent.leftHandSide);
      if (parent.operator.type == TokenType.QUESTION_QUESTION_EQ &&
          name != null &&
          _fieldsOfEnclosingType(node).contains(name)) {
        return; // a field can cache across builds; a local variable cannot
      }
      if (name != null && _disposedBefore(parent, name)) {
        return; // direct replacement after release in the same block
      }
    }
    _add(
      node,
      rule: 'controller-created-in-build',
      priority: 'P2',
      title: '$type is constructed inside build()',
      check:
          'Check repeated builds: replacing a field can lose the previous '
          'instance even if dispose() releases the last value. Reuse it, or '
          'verify replacement releases the old instance and preserves state.',
      basis: found.basis,
    );
  }

  void _auditPeriodicTimer(MethodInvocation node) {
    final parent = node.parent;
    String? holder;
    if (parent is VariableDeclaration && parent.initializer == node) {
      holder = parent.name.lexeme;
    } else if (parent is AssignmentExpression && parent.rightHandSide == node) {
      holder = refName(parent.leftHandSide);
    } else if (parent is ReturnStatement ||
        parent is ExpressionFunctionBody ||
        parent is ArgumentList ||
        parent is NamedArgument ||
        parent is ListLiteral ||
        parent is SetOrMapLiteral) {
      return; // handed to the caller or a collection that owns it
    }

    final AstNode scope =
        node.thisOrAncestorOfType<ClassDeclaration>() ??
        node.thisOrAncestorOfType<MixinDeclaration>() ??
        node.root;

    if (holder != null) {
      final scan = _OwnershipScan(_classify)..run(scope);
      if (scan.cancelled.contains(holder) || scan.released.contains(holder)) {
        return;
      }
      _add(
        node,
        rule: 'uncancelled-periodic-timer',
        priority: 'P2',
        title: 'No cancellation found for Timer.periodic stored in `$holder`',
        check: 'Cancel it in dispose()/close() or when its work is done.',
      );
      return;
    }

    // Result discarded: only the callback itself can stop the timer.
    final callback = node.argumentList.arguments.length > 1
        ? node.argumentList.arguments[1].argumentExpression
        : null;
    if (callback is FunctionExpression) {
      final param = callback.parameters?.parameters.firstOrNull?.name?.lexeme;
      if (param != null && param != '_') {
        final scan = _OwnershipScan(_classify)..run(callback.body);
        if (scan.cancelled.contains(param)) return;
      }
    }
    _add(
      node,
      rule: 'uncancelled-periodic-timer',
      priority: 'P2',
      title: 'Timer.periodic result is discarded; no self-cancellation found',
      check:
          'Keep the Timer and cancel it with its owner, or cancel it from '
          'the callback when done.',
    );
  }

  /// True when [node] sits inside a `create: (...) => ...` callback.
  bool _insideProviderCreate(AstNode node) {
    for (
      AstNode? n = node.parent;
      n != null && n is! MethodDeclaration;
      n = n.parent
    ) {
      if (n is NamedArgument && n.name.lexeme == 'create') return true;
    }
    return false;
  }

  bool _insideBuild(AstNode node) =>
      node.thisOrAncestorOfType<MethodDeclaration>()?.name.lexeme == 'build';

  Set<String> _fieldsOfEnclosingType(AstNode node) {
    final AstNode? owner =
        node.thisOrAncestorOfType<ClassDeclaration>() ??
        node.thisOrAncestorOfType<MixinDeclaration>();
    if (owner == null) return const {};
    return (_OwnershipScan(_classify)..run(owner)).fields;
  }

  bool _disposedBefore(AstNode node, String name) {
    final statement = node.thisOrAncestorOfType<Statement>();
    final block = statement?.parent;
    if (block is! Block) return false;
    final index = block.statements.indexOf(statement!);
    if (index < 1) return false;
    final previous = block.statements[index - 1];
    if (previous is! ExpressionStatement) return false;
    final expression = previous.expression;
    return expression is MethodInvocation &&
        expression.methodName.name == 'dispose' &&
        refName(expression.realTarget) == name;
  }
}

final class _Created {
  _Created(this.type, this.node, this.basis);
  final String type;
  final AstNode node;
  final String basis;
}

/// Collects, within one class/mixin (or any subtree):
/// - [owned]: fields that the scope itself assigns a fresh disposable to;
/// - [released]: names disposed directly or referenced inside a release method;
/// - [cancelled]: names on which `.cancel()` is called.
final class _OwnershipScan extends RecursiveAstVisitor<void> {
  _OwnershipScan(this.classify);

  final ({String type, String basis})? Function(Expression) classify;
  final owned = <String, _Created>{};
  final released = <String>{};
  final cancelled = <String>{};

  /// Instance field names declared in the scanned scope.
  final fields = <String>{};
  final _pendingAssignments = <String, _Created>{};

  void run(AstNode node) {
    node.accept(this);
    for (final entry in _pendingAssignments.entries) {
      if (fields.contains(entry.key)) {
        owned.putIfAbsent(entry.key, () => entry.value);
      }
    }
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (!node.isStatic) {
      for (final v in node.fields.variables) {
        final name = v.name.lexeme;
        fields.add(name);
        final init = v.initializer;
        final found = init == null ? null : classify(init);
        if (found != null) owned[name] = _Created(found.type, v, found.basis);
      }
    }
    super.visitFieldDeclaration(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final name = refName(node.leftHandSide);
    final found = classify(node.rightHandSide);
    if (name != null && found != null) {
      _pendingAssignments.putIfAbsent(
        name,
        () => _Created(found.type, node, found.basis),
      );
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = refName(node.realTarget);
    if (name != null) {
      if (node.methodName.name == 'dispose') released.add(name);
      if (node.methodName.name == 'cancel') cancelled.add(name);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (_releaseMethods.contains(node.name.lexeme)) {
      node.body.accept(_NameCollector(released));
    }
    super.visitMethodDeclaration(node);
  }
}

final class _NameCollector extends RecursiveAstVisitor<void> {
  _NameCollector(this.names);
  final Set<String> names;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => names.add(node.name);
}

bool _isFuture(DartType? type) =>
    type != null &&
    type.isDartAsyncFuture &&
    type.nullabilitySuffix == NullabilitySuffix.none;

bool _returnsFutureExpression(Expression callback) => switch (callback) {
  FunctionExpression(body: ExpressionFunctionBody(:final expression)) =>
    _isFuture(expression.staticType),
  _ => false,
};

Expression _unwrap(Expression e) => switch (e) {
  ParenthesizedExpression(:final expression) => _unwrap(expression),
  CascadeExpression(:final target) => _unwrap(target),
  _ => e,
};

/// Name of a field/variable reference: `x`, `this.x`, `(x)`, `x!`.
String? refName(Expression? e) => switch (e) {
  SimpleIdentifier(:final name) => name,
  PropertyAccess(target: ThisExpression(), :final propertyName) =>
    propertyName.name,
  ParenthesizedExpression(:final expression) => refName(expression),
  PostfixExpression(:final operand, :final operator)
      when operator.type == TokenType.BANG =>
    refName(operand),
  _ => null,
};

/// Class name constructed by [expression], seen syntactically.
///
/// Without resolution, `Foo()` and `Foo.named()` parse as method invocations,
/// so an upper-case invocation name (or target) is treated as a constructor.
String? createdType(Expression expression) {
  final e = _unwrap(expression);
  if (e is InstanceCreationExpression) {
    return e.constructorName.type.name.lexeme;
  }
  if (e is MethodInvocation && !e.isCascaded) {
    final name = e.methodName.name;
    final target = e.target;
    if (target == null) return _isUpper(name) ? name : null;
    if (target is SimpleIdentifier) {
      if (_isUpper(name)) return name; // import prefix: `m.Foo()`
      if (_isUpper(target.name)) return target.name; // `Foo.named()`
    }
  }
  return null;
}

bool _isUpper(String s) {
  final c = s.replaceFirst(RegExp(r'^_+'), '');
  return c.isNotEmpty &&
      c[0].toUpperCase() == c[0] &&
      c[0].toLowerCase() != c[0];
}

final class _ActionReadabilityScan extends RecursiveAstVisitor<void> {
  final tries = <TryStatement>[];
  var maxTypedCatches = 0;
  final compoundGuards = <({IfStatement node, int checks, int fields})>[];

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // Nested closures own their own control flow and error paths.
  }

  @override
  void visitTryStatement(TryStatement node) {
    tries.add(node);
    final typed = node.catchClauses
        .where((c) => c.exceptionType != null)
        .length;
    if (typed > maxTypedCatches) maxTypedCatches = typed;
    super.visitTryStatement(node);
  }

  @override
  void visitIfStatement(IfStatement node) {
    final checks = _joinedOrChecks(node.expression);
    if (checks >= 5) {
      final fields = _guardFields(node.expression);
      if (fields >= 2 && _hasEarlyExitOrError(node.thenStatement)) {
        compoundGuards.add((node: node, checks: checks, fields: fields));
      }
    }
    super.visitIfStatement(node);
  }

  static int _joinedOrChecks(Expression expr) {
    final e = _unwrap(expr);
    if (e is BinaryExpression && e.operator.type == TokenType.BAR_BAR) {
      return _joinedOrChecks(e.leftOperand) + _joinedOrChecks(e.rightOperand);
    }
    return 1;
  }

  static int _guardFields(Expression expr) {
    final names = <String>{};
    final visitor = _GuardFieldCollector(names);
    expr.accept(visitor);
    return names.length;
  }

  static bool _hasEarlyExitOrError(Statement stmt) {
    final finder = _EarlyExitFinder();
    stmt.accept(finder);
    return finder.found;
  }
}

final class _GuardFieldCollector extends RecursiveAstVisitor<void> {
  _GuardFieldCollector(this.names);
  final Set<String> names;

  static const _ignoredProps = {'length', 'isEmpty', 'isNotEmpty', 'trim'};

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    final prop = node.identifier.name;
    if (_ignoredProps.contains(prop)) {
      names.add(node.prefix.name);
    } else {
      names.add('${node.prefix.name}.$prop');
    }
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    final prop = node.propertyName.name;
    final target = node.target;
    if (_ignoredProps.contains(prop) && target != null) {
      target.accept(this);
    } else {
      names.add(prop);
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final parent = node.parent;
    if (parent is MethodInvocation && identical(parent.methodName, node)) {
      return;
    }
    final n = node.name;
    if (n.isNotEmpty &&
        !_isUpper(n) &&
        n != 'null' &&
        n != 'true' &&
        n != 'false') {
      names.add(n);
    }
  }
}

final class _EarlyExitFinder extends RecursiveAstVisitor<void> {
  var found = false;

  @override
  void visitReturnStatement(ReturnStatement node) {
    found = true;
  }

  @override
  void visitThrowExpression(ThrowExpression node) {
    found = true;
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    found = true;
  }
}
