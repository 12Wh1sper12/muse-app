import 'package:flutter/material.dart';

import '../../api.dart';
import '../theme/muse_shell_tokens.dart';

/// A front-end card's web side: what it carries and its switches. On import
/// only web mode itself can be turned on; on the detail page "允许联网资源"
/// and "检查更新" come too.
class WebModePanel extends StatelessWidget {
  final WebCardSignals signals;
  final WebCardSettings settings;

  /// Null disables the switches (busy, or not offered).
  final ValueChanged<WebCardSettings>? onChanged;

  /// Detail page: the network switch and cache tools.
  final bool detail;
  final VoidCallback? onCheckUpdates;
  final VoidCallback? onClearCache;

  const WebModePanel({
    super.key,
    required this.signals,
    required this.settings,
    this.onChanged,
    this.detail = false,
    this.onCheckUpdates,
    this.onClearCache,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final carries = [
      if (signals.pageScripts > 0) '${signals.pageScripts} 个网页界面',
      if (signals.helperScripts > 0) '${signals.helperScripts} 个酒馆助手脚本',
    ].join('、');
    final note = StringBuffer('这张卡带$carries。网页模式默认关着，关着时网页按代码显示。打开后，'
        '游戏聊天里会运行卡自带的网页：它和 Muse 隔开，默认不能联网，'
        '读不到你的密钥、别的角色和幕后内容。');
    if (signals.helperScripts > 0) note.write('卡的后台脚本暂时不会运行。');
    if (signals.usesNetwork && !detail) {
      note.write('它的网页要从网上加载资源，导入后可以在角色详情里打开“允许联网资源”。');
    }
    final caption = MuseShellType.label.copyWith(color: palette.ink2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('网页', style: MuseShellType.title.copyWith(color: palette.ink)),
        const SizedBox(height: 4),
        Text(note.toString(), key: const Key('web-mode-note'), style: caption),
        _SwitchRow(
          key: const Key('web-mode-enabled'),
          title: detail ? '网页模式' : '导入后打开网页模式',
          value: settings.enabled,
          onChanged: onChanged == null
              ? null
              : (value) => onChanged!(settings.copyWith(enabled: value)),
        ),
        if (detail && signals.usesNetwork) ...[
          _SwitchRow(
            key: const Key('web-mode-network'),
            title: '允许联网资源',
            subtitle: settings.network
                ? '只从这些地方取，只读不写：${settings.hosts.join('、')}'
                : '网页里的图片、界面代码和库要从网上取。关着时取不到，网页可能显示不全。',
            value: settings.network,
            onChanged: onChanged == null || !settings.enabled
                ? null
                : (value) async {
                    if (!value) {
                      onChanged!(settings.copyWith(network: false, hosts: []));
                      return;
                    }
                    if (await confirmWebHosts(context, signals.hosts)) {
                      onChanged!(settings.copyWith(
                          network: true, hosts: signals.hosts));
                    }
                  },
          ),
          if (settings.network)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  key: const Key('web-mode-check-updates'),
                  onPressed: onCheckUpdates,
                  child: const Text('检查更新'),
                ),
                TextButton(
                  key: const Key('web-mode-clear-cache'),
                  onPressed: onClearCache,
                  child: const Text('清除已下载的资源'),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _SwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: MuseShellType.body.copyWith(color: palette.ink)),
                  if (subtitle != null)
                    Text(subtitle!,
                        style: MuseShellType.caption
                            .copyWith(color: palette.ink3)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// Lists the hosts the card names and asks before allowing them.
Future<bool> confirmWebHosts(BuildContext context, List<String> hosts) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('允许联网资源'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('这张卡的网页会从下面这些地方取图片、界面代码和库。'
                  'Muse 替网页去取，只读不写，取到后存在本机，之后一直用存下的，'
                  '不会自己更新。这些网站能看到你的网络地址和取了什么。'),
              const SizedBox(height: 12),
              for (final host in hosts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('· $host', key: Key('web-host-$host')),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消')),
          TextButton(
              key: const Key('web-hosts-allow'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('允许')),
        ],
      ),
    ) ??
    false;
