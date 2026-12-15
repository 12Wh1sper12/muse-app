/// A message's HTML panel drawn as a quiet native card.
///
/// The card keeps the structure (lines, bold, foldable sections, rules) and
/// ignores the card author's CSS: colours, gradients and animations come from
/// Muse's own reading style. "源码" shows the HTML as written.
library;

import 'package:flutter/material.dart';

import 'package:muse_app/core/chat/html_panel.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'narrative_style.dart';

class NarrativePanelCard extends StatefulWidget {
  final NarrativeBlock block;
  final NarrativeStyle style;
  final TextScaler textScaler;

  /// Draws one line of segments in the reading style.
  final Widget Function(List<NarrativeSegment> segments) line;

  const NarrativePanelCard({
    super.key,
    required this.block,
    required this.style,
    required this.line,
    this.textScaler = TextScaler.noScaling,
  });

  @override
  State<NarrativePanelCard> createState() => _NarrativePanelCardState();
}

class _NarrativePanelCardState extends State<NarrativePanelCard> {
  bool _source = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final caption = TextStyle(
      fontSize: style.fontSize * 0.72,
      height: 1.2,
      color: style.narrationColor,
      fontFamily: style.fontFamily,
      locale: style.locale,
    );
    return Container(
      key: const Key('narrative-panel'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: style.blockquoteBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: style.blockquoteBarColor.withValues(alpha: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('面板', style: caption, textScaler: widget.textScaler),
              ),
              TextButton(
                key: const Key('narrative-panel-source'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => setState(() => _source = !_source),
                child: Text(_source ? '收起源码' : '源码',
                    style: caption, textScaler: widget.textScaler),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _source ? _sourceView() : _nodes(widget.block.panel),
          ),
        ],
      ),
    );
  }

  Widget _sourceView() {
    final style = widget.style;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SelectableText(
        widget.block.source,
        key: const Key('narrative-panel-source-text'),
        textScaler: widget.textScaler,
        style: TextStyle(
          fontSize: style.fontSize * 0.8,
          height: 1.4,
          color: style.codeColor,
          fontFamily: style.monoFontFamily,
        ),
      ),
    );
  }

  Widget _nodes(List<PanelNode> nodes) {
    final children = <Widget>[];
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      switch (node.kind) {
        case PanelNodeKind.line:
          children.add(node.segments.isEmpty
              ? SizedBox(height: widget.style.fontSize * 0.6)
              : widget.line(node.segments));
        case PanelNodeKind.rule:
          children.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(
                height: 1,
                color: widget.style.blockquoteBarColor.withValues(alpha: 0.5)),
          ));
        case PanelNodeKind.details:
          children.add(_PanelDetails(
            node: node,
            style: widget.style,
            textScaler: widget.textScaler,
            line: widget.line,
            body: _nodes,
          ));
      }
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

class _PanelDetails extends StatefulWidget {
  final PanelNode node;
  final NarrativeStyle style;
  final TextScaler textScaler;
  final Widget Function(List<NarrativeSegment>) line;
  final Widget Function(List<PanelNode>) body;

  const _PanelDetails({
    required this.node,
    required this.style,
    required this.textScaler,
    required this.line,
    required this.body,
  });

  @override
  State<_PanelDetails> createState() => _PanelDetailsState();
}

class _PanelDetailsState extends State<_PanelDetails> {
  late bool _open = widget.node.open;

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            key: const Key('narrative-panel-details'),
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(Icons.chevron_right,
                        size: style.fontSize, color: style.narrationColor),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: widget.line([
                      for (final s in widget.node.segments)
                        NarrativeSegment(s.text,
                            semantics: {...s.semantics, InlineSem.strong}),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: EdgeInsets.only(left: style.fontSize + 4, bottom: 4),
                  child: widget.body(widget.node.children),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
