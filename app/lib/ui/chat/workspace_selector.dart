import 'package:flutter/widgets.dart';
import '../../application/chat_workspace.dart';

/// Rebuild only the section whose selected value changes (draft ≠ message body).
class WorkspaceSelector<T> extends StatefulWidget {
  final ChatWorkspace workspace;
  final T Function(ChatWorkspace) select;
  final Widget Function(BuildContext, T) builder;
  const WorkspaceSelector(
      {super.key,
      required this.workspace,
      required this.select,
      required this.builder});
  @override
  State<WorkspaceSelector<T>> createState() => _WorkspaceSelectorState<T>();
}

class _WorkspaceSelectorState<T> extends State<WorkspaceSelector<T>> {
  late T value;
  @override
  void initState() {
    super.initState();
    value = widget.select(widget.workspace);
    widget.workspace.addListener(changed);
  }

  void changed() {
    final next = widget.select(widget.workspace);
    if (next != value && mounted) setState(() => value = next);
  }

  @override
  void didUpdateWidget(covariant WorkspaceSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.removeListener(changed);
      widget.workspace.addListener(changed);
    }
    value = widget.select(widget.workspace);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, value);
  @override
  void dispose() {
    widget.workspace.removeListener(changed);
    super.dispose();
  }
}
