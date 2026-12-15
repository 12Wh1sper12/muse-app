import 'package:flutter/material.dart';

import '../../api.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';

/// 玩家设定：`{{user}}` 的名字和发给模型的自我介绍（酒馆的 persona）。
/// 全局一份，存在本机偏好里，所有书和副本共用。
class PlayerPersonaPage extends StatefulWidget {
  final ApiClient api;

  const PlayerPersonaPage({super.key, required this.api});

  @override
  State<PlayerPersonaPage> createState() => _PlayerPersonaPageState();
}

class _PlayerPersonaPageState extends State<PlayerPersonaPage> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  PlayerPersona? _saved;
  bool _loading = true, _saving = false;
  String? _error, _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final persona = await widget.api.playerPersona();
      if (!mounted) return;
      _name.text = persona.name;
      _description.text = persona.description;
      setState(() {
        _saved = persona;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '玩家设定没能读出来，请重试。';
        });
      }
    }
  }

  bool get _dirty {
    final saved = _saved;
    return saved != null &&
        (saved.name != _name.text || saved.description != _description.text);
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final saved = await widget.api.savePlayerPersona(
          PlayerPersona(name: _name.text, description: _description.text));
      if (!mounted) return;
      _name.text = saved.name;
      _description.text = saved.description;
      setState(() {
        _saved = saved;
        _saving = false;
        _notice = '已保存。新的回合会用这份设定。';
      });
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '${error.message}，请删短一些。';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '没能保存，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return MuseShellScope(
      palette: palette,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(
          title: const Text('玩家设定'),
          actions: [
            TextButton(
              key: const Key('persona-save'),
              onPressed:
                  _loading || _saving || _saved == null ? null : _save,
              child: Text(_saving ? '正在保存…' : '保存'),
            ),
          ],
        ),
        body: _loading
            ? const Center(
                child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  Text(
                    '角色卡和世界书里的 {{user}} 会换成这里的名字。介绍会随每一轮发给模型。'
                    '所有书和副本共用这一份。',
                    style: MuseShellType.label.copyWith(color: palette.ink2),
                  ),
                  const SizedBox(height: 20),
                  Text('名字',
                      style: MuseShellType.caption.copyWith(color: palette.ink3)),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('persona-name'),
                    controller: _name,
                    enabled: !_saving,
                    maxLength: PlayerPersona.maxNameLength,
                    onChanged: (_) => setState(() => _notice = null),
                    decoration: const InputDecoration(
                      hintText: '不填时提示词里叫"玩家"，开场里叫"你"',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('自我介绍',
                      style: MuseShellType.caption.copyWith(color: palette.ink3)),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('persona-description'),
                    controller: _description,
                    enabled: !_saving,
                    minLines: 5,
                    maxLines: 12,
                    maxLength: PlayerPersona.maxDescriptionLength,
                    onChanged: (_) => setState(() => _notice = null),
                    decoration: const InputDecoration(
                      hintText: '外貌、身份、说话方式……可不填',
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        key: const Key('persona-error'),
                        style:
                            MuseShellType.label.copyWith(color: palette.danger)),
                    if (_saved == null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                            onPressed: _load, child: const Text('重试')),
                      ),
                  ],
                  if (_notice != null && !_dirty) ...[
                    const SizedBox(height: 12),
                    Text(_notice!,
                        key: const Key('persona-notice'),
                        style: MuseShellType.label.copyWith(color: palette.ink2)),
                  ],
                ],
              ),
      ),
    );
  }
}
