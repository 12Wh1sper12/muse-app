import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/character_detail.dart';
import '../../application/web_mode.dart' show WebCardCacheTools, WebUpdateState;
import '../characters/character_editor_page.dart';
import '../theme/muse_shell_tokens.dart';
import 'card_portrait.dart';
import 'multi_character_panel.dart';
import 'regex_scripts_panel.dart';
import 'web_mode_panel.dart';
import '../web/web_mode_host.dart' show currentWebModeEnvironment;

/// A library card: its art, the text that drives the character, and the
/// multi-character mark. Editing the fields uses the existing editor.
class RosterDetailPage extends StatefulWidget {
  final ApiClient api;
  final String cardId;
  final CardImagePicker? pickImage;

  const RosterDetailPage({
    super.key,
    required this.api,
    required this.cardId,
    this.pickImage,
  });

  @override
  State<RosterDetailPage> createState() => _RosterDetailPageState();
}

class _RosterDetailPageState extends State<RosterDetailPage> {
  late final _controller = CharacterDetailController(
      api: widget.api, cardId: widget.cardId, allowAdd: false);
  int _mediaVersion = 0;
  bool _navigating = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    unawaited(_controller.load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  void _say(String message) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(message)));

  Future<void> _edit() async {
    if (_navigating || _controller.busy) return;
    setState(() => _navigating = true);
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) =>
            CharacterEditorPage(api: widget.api, cardId: widget.cardId)));
    if (!mounted) return;
    setState(() => _navigating = false);
    if (id != null) _controller.markChanged();
    await _controller.refresh();
    if (mounted) setState(() => _mediaVersion++);
  }

  Future<void> _replaceArt() async {
    if (_controller.busy) return;
    try {
      final picked = await (widget.pickImage ?? pickCardImage)();
      if (picked == null || !mounted) return;
      await _controller.replaceAvatar(picked.bytes, picked.ext);
      if (mounted) setState(() => _mediaVersion++);
    } catch (_) {
      if (mounted) _say('图片没能换上，请重试。');
    }
  }

  Future<void> _setMark(MultiCharacterMark mark) async {
    try {
      await _controller.setMultiCharacterMark(mark);
    } catch (_) {
      if (mounted) _say('没能保存，请重试。');
    }
  }

  Future<void> _toggleRegex(CardRegexScript script, bool enabled) async {
    try {
      await _controller.setRegexScriptEnabled(script, enabled);
    } catch (_) {
      if (mounted) _say('没能保存，请重试。');
    }
  }

  Future<void> _setWeb(WebCardSettings settings) async {
    try {
      await _controller.setWebSettings(settings);
    } catch (_) {
      if (mounted) _say('没能保存，请重试。');
    }
  }

  WebCardCacheTools _webCache() => WebCardCacheTools(
      currentWebModeEnvironment(), widget.cardId, _controller.webSettings);

  Future<void> _checkWebUpdates() async {
    if (_controller.busy) return;
    _say('正在检查…');
    try {
      final tools = _webCache();
      final updates = await tools.checkUpdates();
      if (!mounted) return;
      final changed =
          updates.where((u) => u.state == WebUpdateState.changed).length;
      final failed =
          updates.where((u) => u.state == WebUpdateState.failed).length;
      if (updates.isEmpty) {
        _say('还没有下载过这张卡的资源。');
        return;
      }
      if (changed == 0) {
        _say(failed == 0 ? '都是最新的。' : '没有变化；$failed 个没能检查，稍后再试。');
        return;
      }
      final use = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('有更新'),
          content: Text('$changed 个资源和存下的不一样了。卡作者可能改了网页，'
              '换成新的以后，正在玩的故事线里网页也会跟着变。'
              '${failed == 0 ? '' : '另有 $failed 个没能检查。'}'),
          actions: [
            TextButton(
                key: const Key('web-updates-keep'),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('先不换')),
            TextButton(
                key: const Key('web-updates-use'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('换成新的')),
          ],
        ),
      );
      if (use == true) {
        await tools.applyUpdates();
        if (mounted) _say('已换成新的，重新打开聊天后生效。');
      } else {
        await tools.discardUpdates();
      }
    } catch (_) {
      if (mounted) _say('没能检查更新，请重试。');
    }
  }

  Future<void> _clearWebCache() async {
    try {
      await _webCache().clear();
      if (mounted) _say('已清除，下次打开网页时重新下载。');
    } catch (_) {
      if (mounted) _say('没能清除，请重试。');
    }
  }

  Future<void> _delete() async {
    if (_controller.busy) return;
    final references = await _controller.checkReferencingSessions();
    if (!mounted) return;
    if (references.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('还不能删除'),
          content: Text('有 ${references.length} 段对话在用这个角色：'
              '${references.take(3).map((r) => r.name.isEmpty ? '未命名' : r.name).join('、')}'
              '${references.length > 3 ? ' 等' : ''}。先删掉这些对话再删角色。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('知道了')),
          ],
        ),
      );
      return;
    }
    final name = _controller.card?.name ?? '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final palette = MuseShellPalette.of(context);
        return AlertDialog(
          title: Text('删除「$name」？'),
          content: const Text('只从角色库删除。已经复制进副本或书的角色不受影响。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消')),
            FilledButton(
              key: const Key('roster-confirm-delete'),
              style: FilledButton.styleFrom(
                  backgroundColor: palette.danger,
                  foregroundColor: palette.canvas),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    try {
      final result = await _controller.deleteCard();
      if (!mounted) return;
      if (result.status == CardDeleteStatus.referenced) {
        _say('这个角色刚被对话用上了，暂时不能删除。');
        return;
      }
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _say('没能删除，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final card = _controller.card;
    if (card == null) {
      return Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(),
        body: Center(
          child: _controller.loading
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _controller.notFound ? '这张角色卡已经不在角色库里了。' : '没能读取这张角色卡。',
                    style: MuseShellType.body.copyWith(color: palette.ink2),
                  ),
                ),
        ),
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    final artHeight = (width * 1.05).clamp(280.0, 460.0);
    final mark = _controller.multiCharacterMark;
    final label = multiCharacterLabel(mark);
    final tags = [
      if (card.data['tags'] case final List list)
        for (final tag in list)
          if (tag is String && tag.trim().isNotEmpty) tag.trim(),
    ];
    final book = card.data['character_book'];
    final loreCount = book is Map && book['entries'] is List
        ? (book['entries'] as List).length
        : 0;
    final greetings = card.alternateGreetings.length;
    return Scaffold(
      backgroundColor: palette.canvas,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: artHeight,
            backgroundColor: palette.canvas,
            foregroundColor: palette.ink,
            actions: [
              IconButton(
                key: const Key('roster-detail-edit'),
                tooltip: '编辑',
                onPressed: _controller.busy ? null : _edit,
                icon: const Icon(Icons.edit_outlined, size: 21),
              ),
              PopupMenuButton<String>(
                key: const Key('roster-detail-more'),
                tooltip: '更多',
                icon: const Icon(Icons.more_horiz),
                onSelected: (value) => switch (value) {
                  'art' => _replaceArt(),
                  'delete' => _delete(),
                  _ => null,
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'art', child: Text('更换立绘')),
                  PopupMenuItem(
                      key: Key('roster-detail-delete'),
                      value: 'delete',
                      child: Text('删除')),
                ],
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Stack(fit: StackFit.expand, children: [
                CardArt(
                  api: widget.api,
                  name: card.name,
                  path: card.avatar ?? card.data['avatar']?.toString(),
                  maxDimension: 1024,
                  mediaVersion: _mediaVersion,
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.25, 0.6, 1],
                      colors: [
                        palette.canvas.withValues(alpha: 0.55),
                        palette.canvas.withValues(alpha: 0),
                        palette.canvas.withValues(alpha: 0.2),
                        palette.canvas,
                      ],
                    ),
                  ),
                ),
              ]),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (label != null) ...[
                    Align(
                        alignment: Alignment.centerLeft,
                        child: PortraitLabel(label, accent: true)),
                    const SizedBox(height: 10),
                  ],
                  Text(card.name,
                      key: const Key('roster-detail-name'),
                      style:
                          MuseShellType.display.copyWith(color: palette.ink)),
                  const SizedBox(height: 6),
                  Text(
                    [
                      '${(card.firstMes.trim().isEmpty ? 0 : 1) + greetings} 个开场',
                      if (loreCount > 0) '内嵌世界书 $loreCount 条',
                      if (card.creator.isNotEmpty) '作者 ${card.creator}',
                      if (card.characterVersion.isNotEmpty)
                        'v${card.characterVersion}',
                    ].join(' · '),
                    style: MuseShellType.caption.copyWith(color: palette.ink3),
                  ),
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(tags.map((t) => '#$t').join('  '),
                        style: MuseShellType.caption
                            .copyWith(color: palette.ink2)),
                  ],
                  _TextSection(title: '简介', text: card.description),
                  _TextSection(title: '性格', text: card.personality),
                  _TextSection(title: '场景', text: card.scenario),
                  _TextSection(
                    title: '开场白',
                    text: card.firstMes,
                    footnote: greetings == 0 ? null : '另有 $greetings 个备选开场',
                  ),
                  _TextSection(title: '系统提示', text: card.systemPrompt),
                  _TextSection(title: '作者说明', text: card.creatorNotes),
                  Container(
                      height: 1,
                      margin: const EdgeInsets.symmetric(vertical: 24),
                      color: palette.hairline),
                  MultiCharacterPanel(
                    key: const Key('roster-detail-multi'),
                    value: mark,
                    onChanged: _controller.busy ? null : _setMark,
                  ),
                  if (_controller.regexScripts.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    RegexScriptsPanel(
                      key: const Key('roster-detail-regex'),
                      scripts: _controller.regexScripts,
                      editable: true,
                      onToggle: _controller.busy ? null : _toggleRegex,
                    ),
                  ],
                  if (_controller.webSignals case final signals?
                      when signals.isFrontEnd ||
                          _controller.webSettings.enabled) ...[
                    const SizedBox(height: 24),
                    WebModePanel(
                      key: const Key('roster-detail-web'),
                      signals: signals,
                      settings: _controller.webSettings,
                      detail: true,
                      onChanged: _controller.busy ? null : _setWeb,
                      onCheckUpdates: _checkWebUpdates,
                      onClearCache: _clearWebCache,
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text('改动会存成新的修订；已经复制进副本或书的角色不受影响。',
                      style:
                          MuseShellType.caption.copyWith(color: palette.ink3)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A titled block of card text, folded after a few lines when long.
class _TextSection extends StatefulWidget {
  final String title, text;
  final String? footnote;

  const _TextSection({required this.title, required this.text, this.footnote});

  @override
  State<_TextSection> createState() => _TextSectionState();
}

class _TextSectionState extends State<_TextSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final text = widget.text.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final long = text.length > 220 || '\n'.allMatches(text).length > 5;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title,
              style: MuseShellType.overline.copyWith(color: palette.ink3)),
          const SizedBox(height: 8),
          AnimatedSize(
            duration: MuseShellMotion.resolve(context, MuseShellMotion.state),
            curve: MuseShellMotion.ease,
            alignment: Alignment.topCenter,
            child: SelectableText(
              text,
              maxLines: long && !_open ? 6 : null,
              style: MuseShellType.body.copyWith(color: palette.ink),
            ),
          ),
          if (long)
            TextButton(
              style: TextButton.styleFrom(
                  padding: EdgeInsets.zero, minimumSize: const Size(44, 36)),
              onPressed: () => setState(() => _open = !_open),
              child: Text(_open ? '收起' : '展开'),
            ),
          if (widget.footnote case final note?) ...[
            const SizedBox(height: 6),
            Text(note,
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
          ],
        ],
      ),
    );
  }
}
