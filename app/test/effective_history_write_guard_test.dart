import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// These writers have a separate transaction protocol or operate on a
// non-effective row or a fixture. Review their callers before changing the
// inventory. The history tests exercise the scope and transaction semantics.
const _reviewedWrites = {
  // Restore replaces rows and imports, remaps and validates history identities
  // inside the same transaction.
  'api/backup.dart:_importAll': ['delete', 'into'],
  // The scopes are removed, including their active summary and Agent rows.
  'api/novels.dart:_deleteNovel': ['delete'],
  'api/sessions.dart:deleteSession': ['delete'],
  // Work-copy seeding preserves source rowids and never writes the live DB.
  'core/turn_working_copy.dart:capture': ['sql'],
  // These two apply methods are called inside TurnRepository.commit, which
  // compares effective history on both sides and writes the story revision.
  'core/turn_commit_buffer.dart:apply': ['into', 'update', 'delete'],
  'core/turn_working_copy.dart:apply': ['delete', 'into', 'update'],
  // The director ledger is a variant. Its receipt changes only provenance.
  'core/chat/generation_handler.dart:_handleUserLegacy': ['into'],
  'core/chat/director_batch.dart:save': ['update'],
  // Standalone acceptance entrypoints seed purpose-specific test data.
  'application/chat_m1_fixture.dart:createChatM1Fixture': ['into'],
  'application/chat_m24_fixture.dart:createChatM24Fixture': ['into'],
  'application/chat_m26dr1_fixture.dart:createSnapshotAcceptanceFixture': [
    'into'
  ],
  'application/chat_m27_fixture.dart:seedM27': ['insertAll', 'into'],
  'application/p0c_lab_fixture.dart:create': ['into', 'update', 'sql'],
  'main_phase4b_acceptance.dart:_seedHistoricalSchema': ['sql'],
  'main_worldbook_b2_acceptance.dart:main': ['into'],
};

void main() {
  test('message writes use a history transaction or a reviewed protocol', () {
    final lib = Directory('lib').absolute;
    expect(lib.existsSync(), isTrue, reason: 'Run from the app package.');
    final reviewed = <String, List<String>>{};
    final unguarded = <String>[];
    final files = lib
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) =>
            file.path.endsWith('.dart') && !file.path.endsWith('.g.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final path = p.split(p.relative(file.path, from: lib.path)).join('/');
      final parsed = parseString(
          content: file.readAsStringSync(),
          path: file.path,
          throwIfDiagnostics: false);
      final visitor = _MessageWrites();
      parsed.unit.accept(visitor);
      for (final (node, operation) in visitor.writes) {
        if (_hasHistoryTransaction(node)) continue;
        final owner = _owner(node);
        final site = '$path:$owner';
        // Pin known exceptions by owner and operation. Added writes in these
        // methods still fail the inventory comparison.
        if (_reviewedWrites.containsKey(site) &&
            _usesReviewedProtocol(site, node)) {
          reviewed.putIfAbsent(site, () => []).add(operation);
        } else {
          final line = parsed.lineInfo.getLocation(node.offset).lineNumber;
          unguarded.add('$path:$line $owner ($operation)');
        }
      }
    }
    expect(unguarded, isEmpty,
        reason: 'Route the write through the effective history transaction.');
    expect(reviewed, _reviewedWrites,
        reason: 'Review changes to the specialized message writers.');
  });
}

bool _usesReviewedProtocol(String site, AstNode write) {
  switch (site) {
    case 'api/backup.dart:_importAll':
      final transaction = _enclosingTransaction(write);
      if (transaction == null) return false;
      final calls = _Calls();
      transaction.body.accept(calls);
      return calls.before('_clearTurnJournal', write) &&
          calls.after('_importTurnJournal', write) &&
          calls.after('_validateImportedHistoryScopes', write);
    case 'api/novels.dart:_deleteNovel':
    case 'api/sessions.dart:deleteSession':
    case 'core/turn_working_copy.dart:capture':
      return _enclosingTransaction(write) != null;
    case 'core/chat/generation_handler.dart:_handleUserLegacy':
      final statement = write.thisOrAncestorOfType<Statement>()?.toSource();
      return _enclosingTransaction(write) != null &&
          (statement?.contains("variant: const Value('director_ledger')") ??
              false);
    case 'core/chat/director_batch.dart:save':
      final statement = write.thisOrAncestorOfType<Statement>()?.toSource();
      return statement?.endsWith(
              '.write(MessagesCompanion(provenance: Value(jsonEncode(metadata))));') ??
          false;
    default:
      return true;
  }
}

String _owner(AstNode node) {
  for (AstNode? ancestor = node.parent;
      ancestor != null;
      ancestor = ancestor.parent) {
    if (ancestor is MethodDeclaration) return ancestor.name.lexeme;
    if (ancestor is FunctionDeclaration && ancestor.parent is CompilationUnit) {
      return ancestor.name.lexeme;
    }
  }
  return '<top-level>';
}

Iterable<(FunctionExpression, MethodInvocation)> _enclosingCallbacks(
    AstNode write) sync* {
  for (AstNode? ancestor = write.parent;
      ancestor != null;
      ancestor = ancestor.parent) {
    if (ancestor is! FunctionExpression) continue;
    final arguments = ancestor.parent;
    final call = arguments is ArgumentList ? arguments.parent : null;
    if (call is MethodInvocation) yield (ancestor, call);
  }
}

FunctionExpression? _enclosingTransaction(AstNode write) =>
    _enclosingCallbacks(write)
        .where((entry) => entry.$2.methodName.name == 'transaction')
        .firstOrNull
        ?.$1;

bool _hasHistoryTransaction(AstNode write) {
  for (final (callback, call) in _enclosingCallbacks(write)) {
    final method = call.methodName.name;
    if (method == 'withEffectiveHistoryMutation' &&
        call.argumentList.arguments.length == 4 &&
        call.argumentList.arguments.last == callback) {
      return true;
    }
    if (method == 'transaction') {
      final calls = _Calls();
      callback.body.accept(calls);
      if (calls.before('captureEffectiveHistoryState', write) &&
          calls.after('finalizeEffectiveHistoryMutation', write)) {
        return true;
      }
    }
  }
  return false;
}

class _Calls extends RecursiveAstVisitor<void> {
  final _offsets = <String, List<int>>{};

  bool before(String method, AstNode node) =>
      _offsets[method]?.any((offset) => offset < node.offset) ?? false;

  bool after(String method, AstNode node) =>
      _offsets[method]?.any((offset) => offset > node.offset) ?? false;

  // Calls in another callback do not protect this transaction's writes.
  @override
  void visitFunctionExpression(FunctionExpression node) {}

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _offsets.putIfAbsent(node.methodName.name, () => []).add(node.offset);
    super.visitMethodInvocation(node);
  }
}

class _MessageWrites extends RecursiveAstVisitor<void> {
  static const _writeMethods = {
    'into',
    'insert',
    'insertAll',
    'insertAllOnConflictUpdate',
    'insertOnConflictUpdate',
    'update',
    'replace',
    'delete',
    'deleteAll',
    'deleteWhere',
  };
  static final _sqlMutation = RegExp(
    r'\b(?:(?:INSERT|REPLACE)(?:\s+OR\s+\w+)?\s+INTO|'
    r'UPDATE(?:\s+OR\s+\w+)?|DELETE\s+FROM)\s+["`\[]?messages\b',
    caseSensitive: false,
  );
  final writes = <(AstNode, String)>[];
  final _tableNames = {'messages'};

  bool _isMessageTable(Expression expression) => switch (expression) {
        SimpleIdentifier(:final name) => _tableNames.contains(name),
        PrefixedIdentifier(:final identifier) => identifier.name == 'messages',
        PropertyAccess(:final propertyName) => propertyName.name == 'messages',
        ParenthesizedExpression(:final expression) =>
          _isMessageTable(expression),
        _ => false,
      };

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final value = node.initializer;
    if (value != null && _isMessageTable(value)) {
      _tableNames.add(node.name.lexeme);
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final arguments = node.argumentList.arguments;
    final method = node.methodName.name;
    if (_writeMethods.contains(method) &&
        arguments.isNotEmpty &&
        _isMessageTable(arguments.first)) {
      writes.add((node, method));
    }
    super.visitMethodInvocation(node);
  }

  void _recordSql(StringLiteral node) {
    if (node.parent is! AdjacentStrings &&
        _sqlMutation.hasMatch(node.stringValue ?? node.toSource())) {
      writes.add((node, 'sql'));
    }
  }

  @override
  void visitAdjacentStrings(AdjacentStrings node) => _recordSql(node);

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => _recordSql(node);

  @override
  void visitStringInterpolation(StringInterpolation node) {
    _recordSql(node);
    super.visitStringInterpolation(node);
  }
}
