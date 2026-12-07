import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/llm/providers.dart';

class _UnprintableFailure implements Exception {
  @override
  String toString() => throw StateError('exception payload must never be read');
}

void main() {
  test('HTTP diagnostic keeps status and stage without body or partial plan',
      () {
    final diagnostic = directorFailureDiagnostic(
      status: DirectorRunStatus.failed,
      stage: DirectorFailureStage.planning,
      error: LLMHttpException('PRIVATE_BODY api_key=SECRET',
          statusCode: 503, partialContent: 'PRIVATE_PLAN'),
    );
    expect(diagnostic, {
      'status': 'failed',
      'stage': 'planning',
      'error_type': 'LLMHttpException',
      'http_status': 503,
    });
    expect(jsonEncode(diagnostic), isNot(contains('PRIVATE')));
    expect(jsonEncode(diagnostic), isNot(contains('SECRET')));
  });

  test('configuration error records original cause type without key-store text',
      () {
    expect(
        directorFailureDiagnostic(
          status: DirectorRunStatus.unavailable,
          stage: DirectorFailureStage.modelResolution,
          error: StateError('SECRET_KEY_STORE'),
        ),
        {
          'status': 'unavailable',
          'stage': 'modelResolution',
          'error_type': 'StateError'
        });
  });

  test('commit failure records stage without SQL or message content', () {
    final diagnostic = directorFailureDiagnostic(
      status: DirectorRunStatus.failed,
      stage: DirectorFailureStage.commit,
      error: const FormatException('PRIVATE_SQL', 'PRIVATE_MESSAGE'),
    );
    expect(diagnostic, {
      'status': 'failed',
      'stage': 'commit',
      'error_type': 'FormatException'
    });
    expect(jsonEncode(diagnostic), isNot(contains('PRIVATE')));
  });

  test('diagnostic never invokes exception toString', () {
    final diagnostic = directorFailureDiagnostic(
      status: DirectorRunStatus.failed,
      stage: DirectorFailureStage.planning,
      error: _UnprintableFailure(),
    );
    expect(diagnostic['error_type'], '_UnprintableFailure');
    expect(() => jsonEncode(diagnostic), returnsNormally);
  });
}
