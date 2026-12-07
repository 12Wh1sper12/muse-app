// Regression for provider model discovery: a bare provider id used to be fed
// to `resolveLlm`, which treats "no colon" as the mock provider, so the
// "获取模型列表" action never reached the configured endpoint. The response
// parse also used a dynamic `map` callback, whose inferred
// `(dynamic) => dynamic` signature made `where` throw and the failure was
// swallowed into an empty list.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/core/llm/resolve.dart';
import 'package:muse_app/core/services/key_store.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// The widget test binding installs a mock HttpClient that answers 400, so the
/// focused checks below run inside a zone that restores the real client.
class _RealHttpOverrides extends HttpOverrides {}

Future<T> _withRealHttp<T>(Future<T> Function() body) =>
    HttpOverrides.runWithHttpOverrides(body, _RealHttpOverrides());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final values = <String, String>{};
  final requests = <Map<String, Object?>>[];
  var status = 200;
  late HttpServer server;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      final args = (call.arguments as Map).cast<String, dynamic>();
      final key = args['key'] as String;
      switch (call.method) {
        case 'read':
          return values[key];
        case 'write':
          values[key] = args['value'] as String;
        case 'delete':
          values.remove(key);
      }
      return null;
    });
    requests.clear();
    status = 200;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add({
        'method': request.method,
        'path': request.uri.path,
        'authorization': request.headers.value('authorization')
      });
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'data': [
          {'id': 'qa-discovered'},
          {'id': 'qa-second'}
        ]
      }));
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    values.clear();
    requests.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('discovery calls the requested provider, not the mock fallback',
      () async {
    await KeyStore.write('qa-provider', 'synthetic-key');
    await KeyStore.writeBaseUrl(
        'qa-provider', 'http://127.0.0.1:${server.port}/v1');

    final models = await _withRealHttp(() => fetchModelsFor('qa-provider'));

    expect(models, ['qa-discovered', 'qa-second']);
    expect(requests, [
      {
        'method': 'GET',
        'path': '/v1/models',
        'authorization': 'Bearer synthetic-key'
      }
    ]);
  });

  test('discoverWith uses unsaved fields without reading or writing storage',
      () async {
    values['api_key_qa-provider'] = 'stored-key';
    values['base_url_qa-provider'] = 'http://127.0.0.1:1/v1';
    final before = Map<String, String>.from(values);

    final models = await _withRealHttp(
      () => ProviderSettingsService().discoverWith(
        provider: 'qa-provider',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        apiKey: 'unsaved-key',
      ),
    );

    expect(models, ['qa-discovered', 'qa-second']);
    expect(requests, [
      {
        'method': 'GET',
        'path': '/v1/models',
        'authorization': 'Bearer unsaved-key'
      }
    ]);
    expect(values, before);
  });

  test('discovery returns an empty list when the provider rejects the call',
      () async {
    status = 503;
    await KeyStore.write('qa-provider', 'synthetic-key');
    await KeyStore.writeBaseUrl(
        'qa-provider', 'http://127.0.0.1:${server.port}/v1');

    expect(await _withRealHttp(() => fetchModelsFor('qa-provider')), isEmpty);
    expect(requests, hasLength(1));
    expect(requests.single['path'], '/v1/models');
  });
}
