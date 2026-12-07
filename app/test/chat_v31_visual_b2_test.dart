import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_header.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/workspace_tabs.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/narrative/narrative_style.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';

import 'support/session_isolation_fixture.dart';

class _HeldRecovery extends ChatRecoveryStore {
  _HeldRecovery() : super('unused-v31-recovery');

  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, dynamic>?> read(String key) async => null;

  @override
  Future<void> write(String key, Map<String, dynamic> value) {
    entered.complete();
    return release.future;
  }

  @override
  Future<void> remove(String key) async {}
}

class _HeldReply extends ApiChatGateway {
  _HeldReply(super.api, this.db);

  final AppDatabase db;
  final started = Completer<void>();
  final _result = Completer<ChatTurnResult>();
  late ChatTurnRequest _request;
  late void Function(ChatEvent) _emit;

  String get actor => _request.cards.keys.single;
  static const reply = '“我听见了。”';

  @override
  Future<ChatTurnResult> generate(
    ChatTurnRequest request,
    ChatCancellation cancellation,
    void Function(ChatEvent) onEvent,
  ) {
    _request = request;
    _emit = onEvent;
    _emit(SpeakerStart(actor, '林砚'));
    started.complete();
    return _result.future;
  }

  void streamReply() => _emit(Token(actor, reply));

  Future<void> finish() async {
    const id = 'v31-reply';
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: _request.sessionId,
          storyLineId: Value(_request.storyLineId),
          role: 'assistant',
          characterId: Value(actor),
          content: const Value(reply),
        ));
    _emit(SpeakerEnd(actor, id, reply));
    _result.complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
  }
}

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.dark,
  double scale = 1,
  bool disableAnimations = false,
}) =>
    MaterialApp(
      theme: museTheme(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: disableAnimations,
        ),
        child: child!,
      ),
      home: child,
    );

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 40 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue);
}

Finder _key(String value) => find.byKey(ValueKey(value));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('V3.1 reading typography preserves the legacy emphasis path',
      (tester) async {
    Future<Text> render(NarrativeStyle style) async {
      await tester.pumpWidget(_host(Scaffold(
        body: NarrativeText(data: '叙述 *动作* *whisper* “对白” **强调**', style: style),
      )));
      return tester.widget<Text>(find.descendant(
        of: find.byType(NarrativeText),
        matching: find.byType(Text),
      ));
    }

    TextStyle segment(Text text, String needle) =>
        (text.textSpan! as TextSpan)
            .children!
            .whereType<TextSpan>()
            .firstWhere((run) => run.text?.contains(needle) == true)
            .style!;

    for (final brightness in Brightness.values) {
      final palette = brightness == Brightness.dark
          ? MusePaletteTheme.dark
          : MusePaletteTheme.light;
      final text = await render(NarrativeStyle.reading(brightness));
      expect(text.style!.fontSize, 17);
      expect(text.style!.height, 1.7);
      expect(text.style!.color, palette.narration);
      expect(text.style!.locale, MuseTypography.locale);
      expect(text.style!.leadingDistribution, TextLeadingDistribution.even);
      expect(text.textHeightBehavior, museTextHeightBehavior);
      final cjk = segment(text, '动作');
      expect(cjk.color, palette.ink2);
      expect(cjk.fontStyle, FontStyle.normal);
      expect(segment(text, 'whisper').fontStyle, FontStyle.italic);
      final dialogue = segment(text, '对白');
      expect(dialogue.color, palette.dialogue);
      expect(dialogue.fontWeight, FontWeight.w500);
      expect(dialogue.fontVariations!.single.value, 500);
      expect(segment(text, '强调').fontWeight, FontWeight.w600);
      expect(segment(text, '强调').fontVariations!.single.value, 600);
    }

    final legacy = await render(NarrativeStyle.immersiveDefault());
    expect(legacy.textHeightBehavior, isNull);
    expect(segment(legacy, '动作').fontStyle, FontStyle.italic);
    expect(segment(legacy, '对白').fontWeight, FontWeight.w600);
    expect(segment(legacy, '对白').fontVariations, isNull);
  });

  group('V3.1 chat and workspace', () {
    late AppDatabase db;
    late ApiClient api;
    late String card;
    late ChatReadingPreferences reading;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      db = AppDatabase.forValidation();
      api = legacyChatApi(db);
      card = (await api.createCard({'name': '林砚'}))['id'] as String;
      reading = ChatReadingPreferences(
        key: 'chat_v31_visual_b2',
        read: () async => '',
        write: (_) async {},
      );
      await reading.load();
    });

    tearDown(() => db.close());

    Future<ChatWorkspace> open({
      bool player = false,
      bool hasHistory = true,
      ChatGateway? gateway,
      ChatRecoveryStore? recovery,
    }) async {
      final session = await api.createSession(
        mode: 'single',
        memberIds: [card],
        name: '夜读对话',
      );
      if (player) {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'v31-player',
              sessionId: session.id,
              role: 'user',
              content: const Value('“有人吗？”'),
              createdAt: Value(DateTime.utc(2026, 1, 1)),
            ));
      }
      if (hasHistory) {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'v31-character',
              sessionId: session.id,
              role: 'assistant',
              characterId: Value(card),
              content: const Value('“我在。”'),
              createdAt: Value(DateTime.utc(2026, 1, 2)),
            ));
      }
      return ChatWorkspace.open(
        api,
        session.id,
        [card],
        versionHistory: MessageVersionHistory(db),
        gateway: gateway,
        recoveryStore: recovery,
        coordinator: false,
      );
    }

    testWidgets('player shares the prose axis with a 2dp bar and 12dp inset',
        (tester) async {
      final w = (await tester.runAsync(() => open(player: true)))!;
      await tester.pumpWidget(_host(ChatPage(workspace: w, readingPreferences: reading)));
      await tester.pumpAndSettle();
      final player = _key('chat-prose-v31-player');
      final character = _key('chat-prose-v31-character');
      final playerBounds = tester.getRect(player);
      final characterBounds = tester.getRect(character);
      expect(playerBounds.left, characterBounds.left);
      expect(playerBounds.right, characterBounds.right);
      expect(playerBounds.width, MuseSpacing.maxReadingWidth);

      const palette = MusePaletteTheme.dark;
      final byline = tester.widget<Text>(
        find.descendant(of: player, matching: find.text('你')),
      );
      expect(byline.style!.fontSize, 12);
      expect(byline.style!.color, palette.ink3);
      final bar = tester.widget<Container>(_key('chat-player-bar-v31-player'));
      final border = (bar.decoration! as BoxDecoration).border! as BorderDirectional;
      expect(border.start.width, 2);
      expect(border.start.color, palette.playerBar);
      expect(bar.padding, const EdgeInsetsDirectional.only(start: 12));

      final playerText = find.descendant(of: player, matching: find.byType(NarrativeText));
      final replyText = find.descendant(of: character, matching: find.byType(NarrativeText));
      expect(tester.getTopLeft(playerText).dx - tester.getTopLeft(replyText).dx, 14);
      expect(tester.widget<NarrativeText>(playerText).style.dialogueColor, palette.dialogue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('normal, override and missing routes update on route return',
        (tester) async {
      final w = (await tester.runAsync(() async {
        await KeyStore.writeDefaultModel('  provider:vendor/default-v31  ');
        return open();
      }))!;
      final session = w.chat!.sessionId;
      Future<void> changeRoute(String modelOverride, String defaultModel) async {
        await (db.update(db.conversations)..where((row) => row.id.equals(session)))
            .write(ConversationsCompanion(modelOverride: Value(modelOverride)));
        await KeyStore.writeDefaultModel(defaultModel);
      }

      await tester.pumpWidget(_host(ChatPage(workspace: w, readingPreferences: reading)));
      await _pumpUntil(tester, () => find.text('default-v31').evaluate().isNotEmpty);
      final route = _key('chat-header-route');
      final header = find.byType(ChatAppBar);
      final line = find.descendant(of: header, matching: find.text(w.chat!.state.storyLineName));
      expect(route, findsNothing);
      expect(line, findsOneWidget);
      expect(await tester.runAsync(w.loadActiveModelRoute),
          const ChatActiveModelRoute(label: 'default-v31', kind: ChatModelRouteKind.normal));

      await tester.tap(_key('chat-top-config'));
      await tester.pumpAndSettle();
      expect(find.text('当前：default-v31 · 模型、世界书与规则'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      final navigator = Navigator.of(tester.element(header));
      Future<void> changeWhileCovered(String modelOverride, String defaultModel) async {
        final covered = navigator.push<void>(MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('测试设置页')),
        ));
        await tester.pumpAndSettle();
        await tester.runAsync(() => changeRoute(modelOverride, defaultModel));
        navigator.pop();
        await tester.pumpAndSettle();
        await covered;
      }

      await changeWhileCovered('provider:vendor/session-v31', 'provider:default-v31');
      Finder routeLabel(String text) => find.descendant(of: route, matching: find.text(text));
      await _pumpUntil(tester, () => routeLabel('session-v31').evaluate().isNotEmpty);
      expect(line, findsOneWidget);
      expect(await tester.runAsync(w.loadActiveModelRoute),
          const ChatActiveModelRoute(label: 'session-v31', kind: ChatModelRouteKind.override));

      await changeWhileCovered('', '');
      await _pumpUntil(tester, () => routeLabel('未配置模型').evaluate().isNotEmpty);
      expect(tester.widget<Text>(routeLabel('未配置模型')).style!.color,
          MusePaletteTheme.dark.warn.fg);
      expect(line, findsOneWidget);
      expect(await tester.runAsync(w.loadActiveModelRoute),
          const ChatActiveModelRoute(label: '未配置模型', kind: ChatModelRouteKind.abnormal));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('preparing skeleton fades on delay and yields to the streaming reply',
        (tester) async {
      final (w, recovery, gateway) = (await tester.runAsync(() async {
        final recovery = _HeldRecovery();
        final gateway = _HeldReply(api, db);
        final workspace =
            await open(hasHistory: false, gateway: gateway, recovery: recovery);
        return (workspace, recovery, gateway);
      }))!;
      final haptics = <Object?>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(_host(
        ChatPage(workspace: w, readingPreferences: reading),
      ));
      await tester.pumpAndSettle();
      final slot = _key('chat-preparing-slot');
      final send = _key('chat-send');
      expect(_key('send-ready'), findsOneWidget);
      expect(tester.getSize(send), const Size(44, 44));
      final onSend = tester.widget<IconButton>(send).onPressed!;
      await tester.runAsync(() async {
        onSend();
        await recovery.entered.future;
      });
      await tester.pump();
      expect(w.chat!.state.preparingTurn, isTrue);
      expect(slot, findsOneWidget);
      expect(find.descendant(of: slot, matching: find.byType(MuseCharacterAvatar)), findsOneWidget);
      final skeletons = tester.widgetList<FractionallySizedBox>(
        find.descendant(of: slot, matching: find.byType(FractionallySizedBox)),
      );
      expect(skeletons.map((bar) => bar.widthFactor), [0.82, 0.56]);
      expect(_key('send-preparing'), findsOneWidget);
      expect(tester.widget<AnimatedSwitcher>(find.descendant(
        of: send, matching: find.byType(AnimatedSwitcher),
      )).duration, MuseMotion.state);
      expect(haptics, ['HapticFeedbackType.lightImpact']);

      final status = find.text('正在整理上下文…');
      await tester.pump(const Duration(milliseconds: 1199));
      expect(status, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(status, findsOneWidget);
      final opacity = tester.widget<AnimatedOpacity>(
        find.descendant(of: slot, matching: find.byType(AnimatedOpacity)),
      );
      expect(opacity.opacity, 1);
      expect(opacity.duration, MuseMotion.enter);
      final fade = find.descendant(of: slot, matching: find.byType(FadeTransition));
      expect(tester.widget<FadeTransition>(fade).opacity.value, 0);
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.widget<FadeTransition>(fade).opacity.value, closeTo(0.5, 0.01));
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
      final replyTop = tester.getTopLeft(slot);

      await tester.runAsync(() async {
        recovery.release.complete();
        await gateway.started.future;
      });
      gateway.streamReply();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(MuseMotion.state);
      expect(slot, findsNothing);
      expect(_key('send-preparing'), findsNothing);
      expect(_key('send-stop'), findsOneWidget);
      final stream = _key('chat-prose-stream-${w.chat!.state.streamingIndex}');
      expect(stream, findsOneWidget);
      expect(tester.getTopLeft(stream), replyTop);
      final reserve = find.descendant(
        of: stream,
        matching: find.byWidgetPredicate((w) => w is SizedBox && w.height == 32),
      );
      expect(reserve, findsOneWidget);
      expect(find.ancestor(
        of: stream,
        matching: find.byWidgetPredicate(
          (w) => w is SelectionContainer && w.registrar == null && w.delegate == null,
        ),
      ), findsOneWidget);

      await tester.runAsync(gateway.finish);
      await _pumpUntil(tester, () => !w.chat!.state.busy);
      await tester.pumpAndSettle();
      expect(_key('msg-regenerate'), findsOneWidget);
      expect(_key('send-ready'), findsOneWidget);
      expect(haptics, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('opening drag clamps, cancels, and changes only past threshold',
        (tester) async {
      final w = (await tester.runAsync(() async {
        await KeyStore.writeDefaultModel('provider:global');
        final previewCard = (await api.createCard({
          'name': '引路人',
          'default_model_id': 'provider:vendor/preview-v31',
          'first_mes': '初见。',
          'alternate_greetings': ['第二种开场。'],
        }))['id'] as String;
        return ChatWorkspace.prepare(
          api,
          previewCard,
          versionHistory: MessageVersionHistory(db),
        );
      }))!;
      await tester.pumpWidget(_host(
        ChatPage(workspace: w, readingPreferences: reading),
        disableAnimations: true,
      ));
      await _pumpUntil(tester, () => _key('chat-header-route').evaluate().isNotEmpty);
      expect(await tester.runAsync(w.loadActiveModelRoute), const ChatActiveModelRoute(
        label: 'preview-v31',
        kind: ChatModelRouteKind.override,
      ));
      final heading = find.text('开场 01');
      final origin = tester.getTopLeft(heading);
      final start = origin + const Offset(150, 8);
      final cancelled = await tester.startGesture(start);
      await cancelled.moveBy(const Offset(-55, 0));
      await tester.pump();
      expect(tester.getTopLeft(heading).dx, origin.dx - 48);
      await cancelled.cancel();
      await tester.pump();
      expect(tester.getTopLeft(heading), origin);
      expect(w.preview!.index, 0);
      await tester.dragFrom(start, const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(w.preview!.index, 1);
      expect(tester.getTopLeft(find.text('开场 02')), origin);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final brightness in Brightness.values) {
      testWidgets('conversation filters and shapes at 320dp 150% ${brightness.name}',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 760);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final (standalone, archive, novel) = (await tester.runAsync(() async {
          final book = await api.createNovel(name: '江雨', data: {});
          final indie = await api.createSession(
            mode: 'single', memberIds: [card], name: '独立夜谈',
          );
          final saved = await api.createSession(
            mode: 'single', memberIds: [card], novelId: book, name: '江雨归档',
          );
          return (indie.id, saved.id, book);
        }))!;
        await tester.pumpWidget(_host(
          WorkspaceTabs(
            api: api,
            navigation: LibraryNavigation(api: api, versionHistory: MessageVersionHistory(db)),
            showResume: false,
          ),
          brightness: brightness,
          scale: 1.5,
          disableAnimations: true,
        ));
        final indie = _key('workspace-session-$standalone');
        final saved = _key('workspace-session-$archive');
        await _pumpUntil(tester, () => indie.evaluate().isNotEmpty && saved.evaluate().isNotEmpty);
        expect(find.byWidgetPredicate((w) => w is MuseSegmentedPill<Object>), findsOneWidget);
        expect(tester.widget<AnimatedPositionedDirectional>(_key('segmented-thumb')).duration,
            Duration.zero);
        expect(tester.getTopLeft(indie).dx, 20);
        expect(tester.getSize(_key('workspace-session-menu-$standalone')), const Size(44, 44));

        final avatar = find.descendant(of: indie, matching: find.byType(MuseCharacterAvatar));
        expect(tester.widget<MuseCharacterAvatar>(avatar).cardId, card);
        expect(find.descendant(of: avatar, matching: find.byType(ClipOval)), findsOneWidget);
        final cover = find.descendant(of: saved, matching: find.byType(MuseBookCover));
        expect(tester.widget<MuseBookCover>(cover).novelId, novel);
        expect(tester.widget<MuseBookCover>(cover).compact, isTrue);
        expect(tester.getSize(cover), const Size(36, 48));
        final clip = find.descendant(of: cover, matching: find.byType(ClipRRect));
        expect(tester.widget<ClipRRect>(clip).borderRadius, MuseRadii.coverSmBorder);

        final palette = brightness == Brightness.dark ? MusePaletteTheme.dark : MusePaletteTheme.light;
        expect(tester.widget<Text>(find.text('独立夜谈')).style!.color, palette.ink);
        await tester.tap(find.text('独立对话'));
        await tester.pumpAndSettle();
        expect(indie, findsOneWidget);
        expect(saved, findsNothing);
        await tester.tap(find.text('作品存档'));
        await tester.pumpAndSettle();
        expect(indie, findsNothing);
        expect(saved, findsOneWidget);
        await tester.tap(find.text('全部'));
        await tester.pumpAndSettle();
        expect(indie, findsOneWidget);
        expect(saved, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });
}
