import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'application/bootstrap.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'application/greeting_preview.dart';
import 'core/card_art.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/engine.dart';
import 'ui/library/bookshelf_candidate_page.dart';
import 'ui/library/library_navigation.dart';
import 'ui/muse_theme.dart';

/// Only this isolated entry redirects both artwork stores; no production API or
/// user data-root change is needed for the visual candidate.
class BookshelfCandidateApi extends ApiClient {
  final String resourceRoot;
  BookshelfCandidateApi(super.db, this.resourceRoot)
      : super.forDatabase(cardArtStore: CardArtStore(resourceRoot));
  @override
  Future<CardArtStore?> get coverStore async =>
      CardArtStore(resourceRoot, subdir: novelCoverDir);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const empty = bool.fromEnvironment('BOOKSHELF_CANDIDATE_EMPTY');
  final dir = await getApplicationDocumentsDirectory();
  const name = empty ? 'bookshelf_fui2v_empty' : 'bookshelf_fui2v_candidate';
  final root = p.join(dir.path, name);
  final engine =
      await Engine.initForTesting(filePath: p.join(dir.path, '$name.db'));
  final api = BookshelfCandidateApi(engine.db, root);
  await recoverBusinessFiles(api);
  if (!empty && (await api.listNovels()).isEmpty) {
    await seedBookshelfCandidate(api);
  }
  final recovery = ChatRecoveryStore(p.join(root, 'recovery'));
  final drafts = ChatDraftFileStore(p.join(root, 'drafts'));
  await drafts.pruneTempFiles();
  runApp(MaterialApp(
      title: 'muse · 书架候选',
      debugShowCheckedModeBanner: false,
      theme: museTheme(),
      home: BookshelfCandidatePage(
          api: api,
          navigation: LibraryNavigation(
              api: api,
              versionHistory: MessageVersionHistory(engine.db),
              recoveryStore: recovery,
              draftStore: ChatVerifiedDraftStore(
                  drafts, recovery, ChatRecoveryIdentity(engine.db),
                  directoryPath: p.join(root, 'drafts'))))));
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
