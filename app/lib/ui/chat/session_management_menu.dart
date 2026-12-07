import 'package:flutter/material.dart';

import '../../api.dart';
import '../components/muse_form_primitives.dart';
import '../theme/muse_tokens.dart';

Widget sessionManagementMenu({
  required Key key,
  required bool enabled,
  required ValueChanged<String> onSelected,
}) =>
    Builder(
      builder: (context) {
        final palette = MusePaletteTheme.of(context);
        return PopupMenuButton<String>(
          key: key,
          tooltip: '对话操作',
          enabled: enabled,
          onSelected: onSelected,
          style: museFormIconButtonStyle(context),
          color: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
          popUpAnimationStyle: museFormDialogAnimation(context),
          itemBuilder: (context) {
            final palette = MusePaletteTheme.of(context);
            return [
              PopupMenuItem(
                value: 'rename',
                child: Text('重命名对话',
                  style: MuseTypography.label.copyWith(color: palette.ink)),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text('删除对话',
                  style: MuseTypography.label.copyWith(color: palette.danger.fg)),
              ),
            ];
          },
        );
      },
    );

Future<bool> manageSession(
  BuildContext context, {
  required ApiClient api,
  required String action,
  required String id,
  required String name,
}) async {
  if (action == 'rename') {
    final newName = await showDialog<String>(
      context: context,
      animationStyle: museFormDialogAnimation(context),
      builder: (_) => _RenameSessionDialog(name: name),
    );
    if (newName == null || !context.mounted) return false;
    await api.renameSession(id, newName);
    return true;
  }
  if (action != 'delete') return false;
  final confirmed = await showDialog<bool>(
    context: context,
    animationStyle: museFormDialogAnimation(context),
    builder: (context) {
      final palette = MusePaletteTheme.of(context);
      return AlertDialog(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
        titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
        contentTextStyle: MuseTypography.body.copyWith(color: palette.ink2),
        scrollable: true,
        title: const Text('删除对话？'),
        content: Text('「$name」中的消息和角色代理状态将永久删除。'),
        actions: [
          TextButton(
            style: museFormButtonStyle(context),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-delete-session'),
            style: museFormButtonStyle(context, primary: true, destructive: true),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      );
    },
  );
  if (confirmed != true || !context.mounted) return false;
  await api.deleteSession(id);
  return true;
}

class _RenameSessionDialog extends StatefulWidget {
  final String name;

  const _RenameSessionDialog({required this.name});

  @override
  State<_RenameSessionDialog> createState() => _RenameSessionDialogState();
}

class _RenameSessionDialogState extends State<_RenameSessionDialog> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.name);

  void submit() {
    if (form.currentState!.validate()) {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.pop(context, name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return AlertDialog(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
      titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
      scrollable: true,
      title: const Text('重命名对话'),
      content: SizedBox(
        width: MuseSpacing.maxReadingWidth,
        child: Form(
          key: form,
          child: museFieldLabel(
            context,
            label: '对话名称',
            child: TextFormField(
              key: const Key('session-rename-name'),
              controller: name,
              style: MuseTypography.body.copyWith(color: palette.ink),
              decoration: museFieldDecoration(context),
              errorBuilder: museFieldError(context),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? '请填写对话名称。' : null,
              onFieldSubmitted: (_) => submit(),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          style: museFormButtonStyle(context),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          style: museFormButtonStyle(context, primary: true),
          onPressed: submit,
          child: const Text('保存'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }
}
