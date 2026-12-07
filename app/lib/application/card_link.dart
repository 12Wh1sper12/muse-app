import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/cards.dart';

typedef CharacterLinkReader = Future<({List<int> bytes, String name})> Function(
    Uri);

Future<({List<int> bytes, String name})> readCharacterLink(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    var target = uri;
    for (var redirects = 0; redirects <= 5; redirects++) {
      validateCharacterLink(target);
      final request =
          await client.getUrl(target).timeout(const Duration(seconds: 20));
      request.followRedirects = false;
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.isRedirect && redirects < 5) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null) throw const FormatException('链接重定向缺少地址。');
        await response.drain<void>().timeout(const Duration(seconds: 20));
        target = target.resolve(location);
        continue;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw FormatException('链接返回 HTTP ${response.statusCode}。');
      }
      final pathName = target.pathSegments.lastOrNull ?? '';
      final lowerName = pathName.toLowerCase();
      String? format = lowerName.endsWith('.png')
          ? 'png'
          : lowerName.endsWith('.json')
              ? 'json'
              : null;
      final bytes = BytesBuilder(copy: false);
      final elapsed = Stopwatch()..start();
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        if (elapsed.elapsed > const Duration(minutes: 2)) {
          throw TimeoutException('链接下载超时。');
        }
        if (format == null && chunk.isNotEmpty && bytes.isEmpty) {
          format = chunk.first == 0x89 ? 'png' : 'json';
        }
        final limit = maxCardBytesForFormat(format ?? 'json');
        if (response.contentLength > limit ||
            bytes.length + chunk.length > limit) {
          throw const FormatException('链接文件超过角色卡大小上限。');
        }
        bytes.add(chunk);
      }
      final suffix = format ?? 'json';
      final name = lowerName.endsWith('.$suffix') ? pathName : '角色卡.$suffix';
      return (bytes: bytes.takeBytes(), name: name);
    }
    throw const FormatException('链接重定向次数过多。');
  } finally {
    client.close(force: true);
  }
}

void validateCharacterLink(Uri uri) {
  if ((uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('请输入完整的 HTTP 或 HTTPS 角色卡链接。');
  }
}
