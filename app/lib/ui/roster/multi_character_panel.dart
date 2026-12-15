import 'package:flutter/material.dart';

import '../../api.dart';
import '../components/muse_motion.dart';
import '../theme/muse_shell_tokens.dart';

/// One line per rule that fired, for the import preview.
String describeMultiCharacterEvidence(MultiCharacterEvidence evidence) =>
    switch (evidence.kind) {
      MultiCharacterEvidenceKind.tag => '标签：${evidence.detail}',
      MultiCharacterEvidenceKind.prompt => '设定里写着：${evidence.detail}',
      MultiCharacterEvidenceKind.cast => '列出的角色：${evidence.detail}',
    };

/// The multi-character decision for a card: a switch, and when it is on,
/// the card's seat in a 副本. Used by the import preview and card details.
///
/// [value] null means "not marked", which reads as a plain card.
class MultiCharacterPanel extends StatelessWidget {
  final MultiCharacterMark? value;
  final ValueChanged<MultiCharacterMark>? onChanged;

  /// Rule results to explain the suggestion (import only).
  final MultiCharacterDetection? detection;

  const MultiCharacterPanel({
    super.key,
    required this.value,
    required this.onChanged,
    this.detection,
  });

  bool get _on => value?.multiCharacter == true;

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final seat = value?.seat ?? CardSeat.host;
    final detection = this.detection;
    final enabled = onChanged != null;
    final String hint;
    if (detection == null) {
      hint = '一张卡里有多个角色时打开。拆分要等以后在副本里由导演来做。';
    } else if (detection.likely) {
      hint = '按规则看像是多角色卡，已替你打开。规则会看错，不对就关掉。';
    } else if (detection.singleTag != null) {
      hint = '作者标了单人卡（${detection.singleTag}）。卡里其实有多个角色时再打开。';
    } else {
      hint = '没看出多个角色。卡里其实有多个角色时再打开。';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('多角色卡',
                        style:
                            MuseShellType.title.copyWith(color: palette.ink)),
                    const SizedBox(height: 4),
                    Text(hint,
                        style:
                            MuseShellType.label.copyWith(color: palette.ink2)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(
                key: const Key('multi-character-switch'),
                value: _on,
                onChanged: !enabled
                    ? null
                    : (on) => onChanged!(on
                        ? MultiCharacterMark.multi(seat: seat)
                        : const MultiCharacterMark.single()),
              ),
            ],
          ),
        ),
        if (detection != null && detection.evidence.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final evidence in detection.evidence)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: Container(width: 8, height: 1, color: palette.ink3),
                  ),
                  Expanded(
                    child: Text(
                      describeMultiCharacterEvidence(evidence),
                      style:
                          MuseShellType.caption.copyWith(color: palette.ink3),
                    ),
                  ),
                ],
              ),
            ),
        ],
        MuseCollapse(
          open: _on,
          child: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('在副本里',
                    style:
                        MuseShellType.overline.copyWith(color: palette.ink3)),
                const SizedBox(height: 6),
                _SeatOption(
                  key: const Key('seat-host'),
                  title: '主持',
                  detail: '一个 Agent 扮演卡里的世界和全部角色。一个副本最多一位主持。',
                  selected: seat == CardSeat.host,
                  onTap: enabled && _on
                      ? () => onChanged!(
                          const MultiCharacterMark.multi(seat: CardSeat.host))
                      : null,
                ),
                _SeatOption(
                  key: const Key('seat-member'),
                  title: '普通角色',
                  detail: '和其它成员一样，只扮演卡名这一位。',
                  selected: seat == CardSeat.member,
                  onTap: enabled && _on
                      ? () => onChanged!(
                          const MultiCharacterMark.multi(seat: CardSeat.member))
                      : null,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SeatOption extends StatelessWidget {
  final String title, detail;
  final bool selected;
  final VoidCallback? onTap;

  const _SeatOption({
    super.key,
    required this.title,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.quick);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: '$title。$detail',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(6)),
            child: AnimatedContainer(
              duration: duration,
              curve: MuseShellMotion.ease,
              color: selected ? palette.accentTint : const Color(0x00000000),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AnimatedContainer(
                      duration: duration,
                      width: 2,
                      color: selected ? palette.accent : palette.hairline,
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: MuseShellType.label.copyWith(
                                    color:
                                        selected ? palette.accent : palette.ink,
                                    fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(detail,
                                style: MuseShellType.caption
                                    .copyWith(color: palette.ink2)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
