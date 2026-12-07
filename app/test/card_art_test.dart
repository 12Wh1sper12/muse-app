// CardArtStore 契约测试（M1 P0-2）。
//
// 覆盖：保存返回相对路径且内容一致、同 id 覆盖写、删除幂等、
// fileFor 绝对路径拼接。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/card_art.dart';

void main() {
  late Directory tmp;
  late CardArtStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('card_art_test');
    store = CardArtStore(tmp.path);
  });

  tearDown(() async => tmp.delete(recursive: true));

  test('保存立绘：返回相对路径、文件存在、内容一致', () async {
    final bytes = Uint8List.fromList(utf8.encode('fake-png-bytes'));
    final rel = await store.saveForCard('c1', bytes);
    expect(rel, 'avatars/c1.png');
    final f = store.fileFor(rel);
    expect(await f.exists(), isTrue);
    expect(await f.readAsBytes(), bytes);
  });

  test('保存立绘：自定义扩展名（jpeg 选图）', () async {
    final bytes = Uint8List.fromList(utf8.encode('jpeg-bytes'));
    final rel = await store.saveForCard('c1', bytes, ext: 'jpeg');
    expect(rel, 'avatars/c1.jpeg');
    expect(await store.fileFor(rel).exists(), isTrue);
  });

  test('同 id 覆盖写：路径不变、内容更新', () async {
    await store.saveForCard('c1', Uint8List.fromList(utf8.encode('v1')));
    final rel2 = await store.saveForCard('c1', Uint8List.fromList(utf8.encode('v2')));
    expect(rel2, 'avatars/c1.png');
    expect(await store.fileFor(rel2).readAsBytes(),
        Uint8List.fromList(utf8.encode('v2')));
  });

  test('删除立绘：文件移除，重复删除静默成功', () async {
    final rel = await store.saveForCard('c1', Uint8List.fromList(utf8.encode('x')));
    expect(await store.fileFor(rel).exists(), isTrue);
    await store.deleteForCard('c1');
    expect(await store.fileFor(rel).exists(), isFalse);
    await store.deleteForCard('c1'); // 幂等
  });

  test('fileFor：绝对路径拼接正确', () {
    expect(store.fileFor('avatars/c1.png').path,
        '${tmp.path}/avatars/c1.png');
  });
}
