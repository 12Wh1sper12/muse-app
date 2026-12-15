import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/core/card_art.dart';

/// Test-only API that redirects both artwork stores into [resourceRoot]; no
/// production API or user data-root change is needed.
class BookshelfCandidateApi extends ApiClient {
  final String resourceRoot;
  BookshelfCandidateApi(super.db, this.resourceRoot)
      : super.forDatabase(cardArtStore: CardArtStore(resourceRoot));
  @override
  Future<CardArtStore?> get coverStore async =>
      CardArtStore(resourceRoot, subdir: novelCoverDir);
}

/// Clearly scoped acceptance records, written through the actual business API.
/// The one PNG is a labeled format fixture, not invented story cover art.
Future<void> seedBookshelfCandidate(ApiClient api) async {
  final first = await api.createNovel(
      name: '雾港来信', description: 'F-UI-2V独立验收资料', data: {'mode': 'single'});
  await api.createNovel(
      name: '长夜里的第十三封信：那些没有说出口的话',
      description: '长标题排版验收',
      data: {'mode': 'single'});
  await api.createNovel(
      name: '雨停以前', description: '无封面文字书封验收', data: {'mode': 'group'});
  final cover = await api.createNovel(
      name: '封面读取样本',
      description: '标注的PNG封面读取验收素材，不是故事插画',
      data: {'mode': 'single'});
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 300, 400),
      Paint()..color = const Color(0xFFC9BEA3));
  canvas.drawRect(
      const Rect.fromLTWH(18, 18, 264, 364),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xFF716C5E));
  final text = TextPainter(
      text: const TextSpan(
          text: 'PNG\n3 : 4\n\n封面读取样本',
          style: TextStyle(
              color: Color(0xFF393B34),
              fontSize: 27,
              height: 1.5,
              fontFamily: 'NotoSansSC')),
      textDirection: TextDirection.ltr)
    ..layout(maxWidth: 230);
  text.paint(canvas, const Offset(35, 70));
  final picture = recorder.endRecording();
  final image = await picture.toImage(300, 400);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  await api.setNovelCover(cover, bytes!.buffer.asUint8List(), 'png');
  image.dispose();
  picture.dispose();
  final card = (await api.createCard(
          {'name': '林灯', 'first_mes': '“灯还亮着，故事可以继续。”'}, novelId: first))['id']
      as String;
  final preview = await GreetingPreview.load(api, card);
  await api.createSessionFromNovel(first,
      memberIds: [card],
      name: '书房的夜晚',
      openingCardId: card,
      opening: preview.selected);
}
