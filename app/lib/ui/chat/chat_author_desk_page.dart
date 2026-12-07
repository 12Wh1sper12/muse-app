import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/author_desk.dart';
import '../../core/chat/author_desk.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';

class ChatAuthorDeskPage extends StatefulWidget {
  final ApiClient api;
  final String sessionId;

  const ChatAuthorDeskPage(
      {super.key, required this.api, required this.sessionId});

  @override
  State<ChatAuthorDeskPage> createState() => _ChatAuthorDeskPageState();
}

class _ChatAuthorDeskPageState extends State<ChatAuthorDeskPage> {
  late final _service = AuthorDeskService(widget.api, widget.sessionId);
  final _input = TextEditingController();
  late Future<Map<String, dynamic>> _scene =
      widget.api.getAuthorDeskContext(widget.sessionId);
  late Future<List<Map<String, dynamic>>> _history =
      widget.api.getAuthorChat(widget.sessionId);
  final _proposals = <AuthorEdit>[];
  String? _notes;
  String? _feedback;
  bool _busy = false;

  Future<void> _send() async {
    final prompt = _input.text.trim();
    if (_busy || prompt.isEmpty || !_input.value.composing.isCollapsed) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final reply = await _service.send(prompt);
      if (!mounted) return;
      if (_input.text.trim() == prompt) _input.clear();
      setState(() {
        _history = widget.api.getAuthorChat(widget.sessionId);
        _proposals.addAll(reply.edits);
        if (reply.notes != null) _notes = reply.notes;
      });
    } catch (_) {
      if (mounted) setState(() => _feedback = '编剧回复未能确认，请重新读取后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(
    String title,
    String value,
    String scope,
    Future<void> Function() apply,
  ) async {
    if (_busy) return;
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final transition = MuseMotion.resolve(context, MuseMotion.enter);
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: AnimationStyle(duration: transition, reverseDuration: transition),
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: palette.backstageCanvas,
        surfaceTintColor: Colors.transparent,
        title: Text(title, style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _scope(scope, palette),
            const SizedBox(height: MuseSpacing.s12),
            SelectableText(
              value.isEmpty ? '清空当前内容' : value,
              style: MuseTypography.body.copyWith(color: palette.ink),
            ),
          ],
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 44),
              visualDensity: VisualDensity.standard,
              foregroundColor: palette.ink2,
              animationDuration: duration,
            ),
            onPressed: () => Navigator.pop(context),
            child: const Text('返回'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 44),
              visualDensity: VisualDensity.standard,
              backgroundColor: palette.ink,
              foregroundColor: palette.backstageCanvas,
              animationDuration: duration,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认应用'),
          ),
        ],
      ),
    );
    if (!mounted || !(confirmed ?? false) || _busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await apply();
    } catch (_) {
      if (mounted) setState(() => _feedback = '应用未能确认，提案已保留。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(AuthorEdit edit) => _review(
        switch (edit.kind) {
          'character_public' => '修改角色公开资料',
          'character_private' => '修改角色私密资料',
          'worldbook' => '修改世界书',
          'novel' => '修改作品信息',
          'world_state' => '修改舞台状态',
          'event_card' => '修改事件卡',
          _ => '审阅修改',
        },
        [if (edit.name.isNotEmpty) edit.name, edit.value].join('\n\n'),
        _scopeFor(edit),
        () async {
          final receipt = await _service.apply(edit);
          if (!mounted) return;
          setState(() {
            _feedback = (receipt['summary'] ?? receipt['reason'] ?? '已读取应用结果。')
                .toString();
            if (receipt['applied'] == true || receipt['ok'] == true) {
              _proposals.remove(edit);
            }
            _scene = widget.api.getAuthorDeskContext(widget.sessionId);
          });
        },
      );

  String _scopeFor(AuthorEdit edit) => switch (edit.kind) {
        'character_private' => '仅作者与该角色本人可见',
        'character_public' => '角色公开资料',
        'world_state' => '幕后舞台状态',
        'worldbook' => '世界书',
        'novel' => '作品信息',
        'event_card' => '事件卡',
        _ => '仅作者可见',
      };

  Widget _scope(String label, MusePaletteTheme palette) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline, size: 16, color: palette.ink2),
          const SizedBox(width: MuseSpacing.s8),
          Expanded(
            child: Text(label,
                style: MuseTypography.label.copyWith(color: palette.ink2)),
          ),
        ],
      );

  Widget _ledgerSection(String title, List<Widget> children,
      MusePaletteTheme palette, Duration duration) {
    return MuseSurfaceBox(
      child: Theme(
        data: Theme.of(context).copyWith(
          highlightColor: palette.surfaceHover,
          splashColor: palette.surfaceHover,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ExpansionTile(
            title: Text(title,
                style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
            subtitle: _scope('仅作者可见', palette),
            shape: const Border(),
            collapsedShape: const Border(),
            minTileHeight: 72,
            iconColor: palette.ink2,
            collapsedIconColor: palette.ink2,
            expansionAnimationStyle: AnimationStyle(
              duration: duration,
              reverseDuration: duration,
            ),
            children: children.isEmpty
                ? [ListTile(title: Text('暂无记录',
                    style: MuseTypography.body.copyWith(color: palette.ink2)))]
                : children,
          ),
        ),
      ),
    );
  }

  Widget _proposal(String title, String scope, VoidCallback onReview,
      MusePaletteTheme palette, Duration duration) => Padding(
        padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
        child: MuseSurfaceBox(
          padding: const EdgeInsets.all(MuseSpacing.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _scope(scope, palette),
              const SizedBox(height: MuseSpacing.s4),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  side: BorderSide.none,
                  backgroundColor: palette.surface2,
                  foregroundColor: palette.ink,
                  animationDuration: duration,
                ),
                onPressed: _busy ? null : onReview,
                child: Text(title),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final body = MuseTypography.body.copyWith(color: palette.ink);
    final caption = MuseTypography.label.copyWith(color: palette.ink2);
    const fieldBorder = OutlineInputBorder(
      borderRadius: MuseRadii.fieldBorder,
      borderSide: BorderSide.none,
    );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: palette.backstageCanvas,
        appBar: AppBar(
          backgroundColor: palette.backstageCanvas,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          title: Text('全知编剧台',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
          actions: [
            IconButton(
              style: IconButton.styleFrom(
                minimumSize: const Size(44, 44),
                visualDensity: VisualDensity.standard,
                animationDuration: duration,
              ),
              tooltip: '重新读取',
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _scene = widget.api.getAuthorDeskContext(widget.sessionId);
                        _history = widget.api.getAuthorChat(widget.sessionId);
                      }),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              const MuseBackstageHeaderBar(scopeLabel: '全知编剧 · 怀疑台账与幕后编辑'),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.symmetric(horizontal: inset, vertical: MuseSpacing.s12),
                  children: [
                    FutureBuilder<Map<String, dynamic>>(
                      future: _scene,
                      builder: (context, snapshot) {
                        final scene = snapshot.data;
                        if (snapshot.hasError) {
                          return const MuseInlineStatusBanner(
                            tone: MuseStatusTone.warn,
                            message: '剧情资料暂不可读取。',
                          );
                        }
                        if (scene == null) {
                          return LinearProgressIndicator(
                              color: palette.ink2, backgroundColor: palette.surface2);
                        }
                        final ledger = scene['suspicion'];
                        final suspicions = ledger is Map ? ledger['suspicion'] : null;
                        final truths = scene['revealed_truths'];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _ledgerSection('怀疑台账', [
                              if (suspicions is List)
                                for (final item in suspicions.whereType<Map>())
                                  ListTile(
                                    title: Text('${item['target_name']} · ${item['stage']}',
                                        style: body),
                                    subtitle: Text('${item['value']} · ${item['reason'] ?? ''}',
                                        style: caption),
                                  ),
                            ], palette, duration),
                            const SizedBox(height: MuseSpacing.s12),
                            _ledgerSection('已揭示真相', [
                              if (truths is List)
                                for (final truth in truths.whereType<Map>())
                                  ListTile(
                                    title: Text((truth['text'] ??
                                        truth['title'] ?? truth['content'] ??
                                        truth['truth'] ?? truth['label'] ??
                                        '已揭示真相').toString(), style: body),
                                    subtitle: truth['how'] == null
                                        ? null
                                        : Text(truth['how'].toString(), style: caption),
                                  ),
                            ], palette, duration),
                            const SizedBox(height: MuseSpacing.s12),
                          ],
                        );
                      },
                    ),
                    FutureBuilder<List<Map<String, dynamic>>>(
                      future: _history,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const MuseInlineStatusBanner(
                            tone: MuseStatusTone.warn,
                            message: '编剧对话暂不可读取。',
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final turn in snapshot.data ?? const []) ...[
                              MuseSurfaceBox(
                                color: turn['role'] == 'user' ? palette.surface2 : palette.surface,
                                padding: const EdgeInsets.all(MuseSpacing.s16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text(turn['role'] == 'user' ? '你' : '编剧',
                                        style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                                    _scope('编剧对话 · 角色不可见', palette),
                                    const SizedBox(height: MuseSpacing.s8),
                                    SelectableText((turn['content'] ?? '').toString(),
                                        style: body.copyWith(height: 1.7)),
                                  ],
                                ),
                              ),
                              const SizedBox(height: MuseSpacing.s12),
                            ],
                          ],
                        );
                      },
                    ),
                    for (final edit in _proposals)
                      _proposal(
                        edit.name.isEmpty ? '审阅修改提案' : '审阅 ${edit.name}',
                        _scopeFor(edit),
                        () => _apply(edit),
                        palette,
                        duration,
                      ),
                    if (_notes case final notes?)
                      _proposal(
                        '审阅舞台指令',
                        '幕后舞台指令 · 角色不可见',
                        () => _review(
                            '更新舞台指令', notes, '幕后舞台指令 · 角色不可见', () async {
                          final warnings = await widget.api.saveAuthorNotes(widget.sessionId, notes);
                          if (mounted) {
                            setState(() {
                              _notes = null;
                              _feedback = warnings.isEmpty
                                  ? '舞台指令已保存。'
                                  : '舞台指令已保存，请检查内容提示。';
                            });
                          }
                        }),
                        palette,
                        duration,
                      ),
                    if (_feedback case final feedback?)
                      MuseInlineStatusBanner(message: feedback),
                    if (_busy)
                      LinearProgressIndicator(
                          color: palette.ink2, backgroundColor: palette.surface2),
                  ],
                ),
              ),
              ColoredBox(
                color: palette.surface,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset, vertical: MuseSpacing.s8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            label: '和编剧讨论剧情',
                            child: TextField(
                              controller: _input,
                              minLines: 1,
                              maxLines: 4,
                              style: body,
                              cursorColor: palette.ink,
                              decoration: InputDecoration(
                                hintText: '和编剧讨论剧情',
                                hintStyle: body.copyWith(color: palette.ink2),
                                filled: true,
                                fillColor: palette.surface2,
                                border: fieldBorder,
                                enabledBorder: fieldBorder,
                                focusedBorder: fieldBorder.copyWith(
                                  borderSide: BorderSide(color: palette.ink2, width: 1.5),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: MuseSpacing.s8),
                        IconButton.filled(
                          tooltip: '发送给编剧',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            backgroundColor: palette.ink,
                            foregroundColor: palette.surface,
                            animationDuration: duration,
                          ),
                          onPressed: _busy ? null : _send,
                          icon: const Icon(Icons.arrow_upward),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
