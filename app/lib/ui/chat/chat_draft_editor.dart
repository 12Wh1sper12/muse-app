import 'package:flutter/widgets.dart';
import '../../application/chat_workspace.dart';

/// The IME owns selection/composing. Application state owns draft text only.
/// Equal text notifications must never reconstruct the live editing value.
///
/// M2-2：编辑事件同时把光标元数据转交给工作区，供草稿持久化快照使用；
/// 构造时按工作区的恢复种子还原光标。composing 不参与持久化。
class ChatDraftEditor extends TextEditingController {
  ChatWorkspace _workspace;
  bool _receiving = false;
  String? _pendingExternalDraft;
  late TextEditingValue _previous;

  ChatDraftEditor(ChatWorkspace workspace)
      : _workspace = workspace,
        super(text: workspace.draft) {
    final seed = workspace.draftSeed;
    if (seed != null &&
        seed.text == text &&
        (seed.selectionBase != null || seed.selectionExtent != null)) {
      final length = text.length;
      int clamp(int? offset) {
        final v = offset ?? length;
        return v < 0 || v > length ? length : v;
      }

      final base = clamp(seed.selectionBase);
      final extent = clamp(seed.selectionExtent);
      value = TextEditingValue(
          text: text,
          selection: TextSelection(baseOffset: base, extentOffset: extent));
    }
    _previous = value;
    addListener(_edited);
    _workspace.addListener(_receive);
  }

  bool get isComposing =>
      value.composing.isValid && !value.composing.isCollapsed;

  void bind(ChatWorkspace workspace) {
    if (identical(_workspace, workspace)) return;
    _workspace.removeListener(_receive);
    _workspace = workspace;
    _workspace.addListener(_receive);
    _pendingExternalDraft = null;
    _replace(workspace.draft);
  }

  void _edited() {
    if (_receiving || value == _previous) return;
    final textChanged = text != _previous.text;
    _previous = value;
    if (textChanged) {
      _pendingExternalDraft = null;
    } else if (!isComposing && _pendingExternalDraft != null) {
      final pending = _pendingExternalDraft!;
      _pendingExternalDraft = null;
      if (pending == _workspace.draft && pending != text) {
        _replace(pending);
        return;
      }
    }
    final selection = value.selection;
    final base = selection.baseOffset >= 0 ? selection.baseOffset : null;
    final extent = selection.extentOffset >= 0 ? selection.extentOffset : null;
    if (text != _workspace.draft) {
      _workspace.updateDraftValue(text,
          selectionBase: base, selectionExtent: extent);
    } else {
      // Selection/composing can change without changing the String. They still
      // represent a newer user edit than an in-flight send/retry receipt.
      _workspace.noteDraftInteraction(
          selectionBase: base, selectionExtent: extent);
    }
  }

  void _receive() {
    final next = _workspace.draft;
    if (next == text) {
      _pendingExternalDraft = null;
    } else if (isComposing) {
      _pendingExternalDraft = next;
    } else {
      _pendingExternalDraft = null;
      _replace(next);
    }
  }

  void _replace(String next) {
    _receiving = true;
    try {
      value = TextEditingValue(
          text: next, selection: TextSelection.collapsed(offset: next.length));
      _previous = value;
    } finally {
      _receiving = false;
    }
  }

  @override
  void dispose() {
    _workspace.removeListener(_receive);
    removeListener(_edited);
    super.dispose();
  }
}
