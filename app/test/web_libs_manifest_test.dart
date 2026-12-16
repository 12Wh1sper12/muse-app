// The bundled library copies (assets/web_libs): every manifest entry has its
// file and license, and the URLs cards use are answered offline.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/web/web_library.dart';

void main() {
  final dir = Directory('assets/web_libs');
  final manifest = WebLibraryManifest.fromJson(
      jsonDecode(File('${dir.path}/manifest.json').readAsStringSync()));

  test('every entry has its file and license text', () {
    final raw =
        (jsonDecode(File('${dir.path}/manifest.json').readAsStringSync())
            as Map)['libraries'] as List;
    expect(manifest.libraries, hasLength(raw.length), reason: 'none skipped');
    for (final library in manifest.libraries) {
      expect(File('${dir.path}/${library.file}').existsSync(), isTrue,
          reason: library.file);
      expect(library.licenseFile, isNotNull, reason: library.id);
      expect(File('${dir.path}/${library.licenseFile}').existsSync(), isTrue,
          reason: library.id);
      expect(library.license, isNotEmpty, reason: library.id);
    }
  });

  test('Tavern Helper globals are preloaded', () {
    final globals = manifest.preloads.map((l) => l.global).whereType<String>();
    expect(globals, containsAll(['jQuery', '_', 'z', 'YAML', 'toastr', 'Vue']));
    expect(manifest.preloads.map((l) => l.file),
        containsAll(['fontawesome.all.min.css', 'tailwindcss.browser.js']));
  });

  test('CDN URLs cards use are answered by the copies', () {
    String? file(String url) => manifest.match(url)?.file;
    expect(file('https://testingcf.jsdelivr.net/npm/jquery/dist/jquery.min.js'),
        'jquery.min.js');
    expect(file('https://cdn.jsdelivr.net/npm/jquery@3.7.1'), 'jquery.min.js');
    expect(file('https://fastly.jsdelivr.net/npm/pinia/+esm'), 'pinia.esm.js');
    expect(file('https://testingcf.jsdelivr.net/npm/zod/+esm'), 'zod.esm.js');
    expect(file('https://testingcf.jsdelivr.net/npm/zod@4'), 'zod.global.js');
    expect(
        file(
            'https://testingcf.jsdelivr.net/npm/vue/dist/vue.runtime.global.prod.min.js'),
        'vue.global.js');
    expect(
        file(
            'https://testingcf.jsdelivr.net/npm/vue-router/dist/vue-router.global.prod.min.js'),
        'vue-router.global.js');
    expect(file('https://testingcf.jsdelivr.net/npm/klona@2.0.6/+esm'),
        'klona.esm.js');
    expect(file('https://testingcf.jsdelivr.net/npm/async-wait-until'),
        'async-wait-until.esm.js');
    expect(
        file(
            'https://testingcf.jsdelivr.net/npm/jquery-ui/themes/base/theme.min.css'),
        'jquery-ui.min.css');
    expect(
        file(
            'https://testingcf.jsdelivr.net/npm/@fortawesome/fontawesome-free/css/all.min.css'),
        'fontawesome.all.min.css');
    expect(
        file(
            'https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.5.1/css/all.min.css'),
        'fontawesome.all.min.css');
    expect(
        file(
            'https://cdn.jsdelivr.net/npm/@fortawesome/fontawesome-free@6/webfonts/fa-solid-900.woff2'),
        'fa-solid-900.woff2');
    expect(manifest.match('https://cdn.jsdelivr.net/npm/vuex'), isNull);
    expect(
        manifest.match(
            'https://testingcf.jsdelivr.net/gh/someone/repo/dist/index.html'),
        isNull);
    expect(manifest.hosts,
        containsAll(['cdn.jsdelivr.net', 'testingcf.jsdelivr.net']));
  });

  test('styles point their fonts and images at /~lib/', () {
    final fa = File('${dir.path}/fontawesome.all.min.css').readAsStringSync();
    expect(fa, contains('url(/~lib/fa-solid-900.woff2)'));
    expect(fa, isNot(contains('../webfonts/')));
    final ui = File('${dir.path}/jquery-ui.min.css').readAsStringSync();
    expect(ui, contains('/~lib/jquery-ui-ui-icons_'));
    expect(manifest.byFile('fa-solid-900.woff2')!.contentType, 'font/woff2');
    expect(manifest.byFile('jquery-ui.min.css')!.contentType, 'text/css');
  });

  test('module builds share Muse\'s one Vue', () {
    for (final f in ['pinia.esm.js', 'vue-router.esm.js']) {
      final text = File('${dir.path}/$f').readAsStringSync();
      expect(text, contains('"/~lib/vue.esm.js"'), reason: f);
    }
  });
}
