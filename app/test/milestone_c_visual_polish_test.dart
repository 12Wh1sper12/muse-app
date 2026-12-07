import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/chat/chat_design.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_theme.dart';

import 'card_foundation_test.dart' show cardPng;
import 'support/session_isolation_fixture.dart';

void main() {
  testWidgets(
      'museTheme keeps Denova pure-black studio palette, danger semantics, and segmented theme',
      (t) async {
    final theme = museTheme();
    expect(theme.scaffoldBackgroundColor, museCanvas);
    expect(theme.colorScheme.primary, musePrimaryCta);
    expect(theme.colorScheme.onPrimary, museOnPrimaryCta);
    expect(theme.colorScheme.error, museDanger);
    expect(theme.colorScheme.surface, museSurface);
    expect(theme.colorScheme.onSurface, museText);
    expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
    expect(theme.snackBarTheme.backgroundColor, isNot(Colors.white));
    expect(theme.bottomSheetTheme.showDragHandle, isTrue);

    final destructiveStyle = destructiveFilledButtonStyle();
    expect(destructiveStyle.backgroundColor?.resolve({}), museDanger);
    expect(destructiveStyle.foregroundColor?.resolve({}), museOnDanger);

    final segStyle = theme.segmentedButtonTheme.style!;
    expect(segStyle.foregroundColor?.resolve({WidgetState.selected}),
        museOnPrimaryCta);
    expect(segStyle.backgroundColor?.resolve({WidgetState.selected}),
        musePrimaryCta);
  });

  testWidgets(
      'ChatAvatar renders real portrait file when available and falls back to monogram',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('muse-milestone-c-');
    addTearDown(() async {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      for (var attempt = 0; attempt < 10; attempt++) {
        try {
          if (dir.existsSync()) {
            dir.deleteSync(recursive: true);
          }
          break;
        } on FileSystemException catch (e) {
          if (e.osError?.errorCode != 32 || attempt == 9) {
            rethrow;
          }
          await Future<void>.delayed(const Duration(milliseconds: 80));
        }
      }
    });
    final file = File('${dir.path}/portrait.png')
      ..writeAsBytesSync(cardPng(null), flush: true);

    await t.pumpWidget(MaterialApp(
      theme: museTheme(),
      home: Scaffold(
        body: Row(
          children: [
            ChatAvatar('林砚', avatarPath: file.path),
            const ChatAvatar('周野'),
          ],
        ),
      ),
    ));
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('周野'), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 6; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
  });

  testWidgets(
      'ChatPage top bar opens config directly, long-press opens message menu, and empty draft offers 1-tap continue',
      (t) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(storage, (_) async => null);
    final db = AppDatabase.forValidation();
    final api = legacyChatApi(db);
    addTearDown(() async {
      await db.close();
      messenger.setMockMethodCallHandler(storage, null);
    });

    final workspace = (await t.runAsync(() async {
      final card = await api.createCard({'name': '守灯人'});
      final cardId = card['id'] as String;
      final session =
          await api.createSession(mode: 'single', memberIds: [cardId]);
      final now = DateTime.now();
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'u1',
            sessionId: session.id,
            role: 'user',
            content: const Value('用户的测试消息'),
            createdAt: Value(now),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'a1',
            sessionId: session.id,
            role: 'assistant',
            content: const Value('角色的测试回复'),
            characterId: Value(cardId),
            createdAt: Value(now.add(const Duration(seconds: 1))),
          ));
      return ChatWorkspace.open(
        api,
        session.id,
        [cardId],
        versionHistory: MessageVersionHistory(db),
      );
    }))!;

    await t.pumpWidget(MaterialApp(
      theme: museTheme(),
      home: ChatPage(workspace: workspace),
    ));
    await t.pumpAndSettle();

    // 1. Top bar de-duplication: direct model/session config button (no duplicate 会话菜单).
    expect(find.byTooltip('会话菜单'), findsNothing);
    expect(find.byKey(const Key('chat-top-config')), findsOneWidget);
    expect(find.byTooltip('对话菜单'), findsOneWidget);
    expect(find.byTooltip('对话工具'), findsOneWidget);

    await t.runAsync(() => t.tap(find.byKey(const Key('chat-top-config'))));
    await t.pumpAndSettle();
    await t.tap(find.text('会话设置'));
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pumpAndSettle();
    expect(find.byType(ChatConfigurationSheet), findsOneWidget);
    Navigator.of(t.element(find.byType(ChatConfigurationSheet))).pop();
    for (var i = 0; i < 20 && !workspace.canSend; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    await t.pumpAndSettle();

    // 2. Empty formal chat input offers 1-tap 继续; typing switches to 发送回应.
    final emptySend = t.widget<IconButton>(find.byKey(const Key('chat-send')));
    expect(emptySend.tooltip, '继续');
    expect(emptySend.onPressed, isNotNull);
    expect(find.byKey(const Key('chat-continue-empty')), findsOneWidget);

    await t.enterText(find.byKey(const Key('chat-draft')), '继续往灯塔走');
    await t.pump();
    final typedSend = t.widget<IconButton>(find.byKey(const Key('chat-send')));
    expect(typedSend.tooltip, '发送回应');
    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);

    await t.enterText(find.byKey(const Key('chat-draft')), '');
    await t.pump();
    expect(
        t.widget<IconButton>(find.byKey(const Key('chat-send'))).tooltip, '继续');

    // 3. SillyTavern-style inline action icons exist directly on messages (no bottom menu / 查看消息原文).
    expect(find.byKey(const Key('message-menu-u1')), findsOneWidget);
    expect(find.byKey(const Key('message-menu-a1')), findsOneWidget);
    await t.tap(find.byKey(const Key('message-menu-u1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('msg-copy-u1')), findsOneWidget);
    expect(find.byKey(const Key('msg-delete-u1')), findsOneWidget);
    expect(find.text('从此分叉故事线'), findsNothing);
    expect(find.text('回档至此'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('msg-regenerate')), findsOneWidget);
    expect(find.text('查看消息原文'), findsNothing);
    expect(find.text('旅人'), findsNothing);

    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
