import 'package:flutter/material.dart';
import '../../application/worldbook_management.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_widgets.dart';

class WorldbookCreatePage extends StatefulWidget {
  final WorldbookManagementController controller;
  const WorldbookCreatePage({super.key, required this.controller});
  @override
  State<WorldbookCreatePage> createState() => _WorldbookCreatePageState();
}

class _WorldbookCreatePageState extends State<WorldbookCreatePage> {
  final name = TextEditingController(), description = TextEditingController();
  final form = GlobalKey<FormState>();
  String mode = 'auto';
  bool submitting = false,
      terminal = false,
      leaving = false,
      confirming = false;
  String? message;
  bool get dirty =>
      name.text.isNotEmpty || description.text.isNotEmpty || mode != 'auto';

  Future<void> leave() async {
    if (submitting || confirming) return;
    confirming = true;
    final discard = !dirty ||
        terminal ||
        await worldbookConfirm(context,
            title: '放弃新建？', message: '尚未提交的名称和描述将被放弃。', confirm: '放弃新建');
    confirming = false;
    if (!mounted || !discard) return;
    setState(() => leaving = true);
    Navigator.pop(context);
  }

  Future<void> save() async {
    if (submitting || terminal || !form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => submitting = true);
    final result =
        await widget.controller.create(name.text, description.text, mode);
    if (!mounted) return;
    if (result.status == WorldbookWriteStatus.success) {
      setState(() {
        submitting = false;
        leaving = true;
      });
      Navigator.pop(context);
    } else {
      setState(() {
        submitting = false;
        terminal = result.status == WorldbookWriteStatus.uncertain;
        message = widget.controller.notice ?? '当前上下文不可提交，请返回列表重新读取。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final editable = !submitting && !terminal;
    final fieldStyle = MuseTypography.body.copyWith(color: palette.ink);
    return PopScope(
      canPop: leaving || (!submitting && (!dirty || terminal)),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) leave();
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: worldbookAppBar(context, '新建空世界书',
          leading: IconButton(
            tooltip: '返回',
            constraints: worldbookIconConstraints,
            style: worldbookIconStyle(context),
            onPressed: submitting ? null : leave,
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        body: worldbookBody(
          context,
          child: Form(
            key: form,
            onChanged: () => setState(() {}),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s20),
                    children: [
                      Text(widget.controller.owner, style: MuseTypography.label.copyWith(color: palette.ink2)),
                      const SizedBox(height: MuseSpacing.s20),
                      worldbookFieldLabel(
                        context,
                        label: '世界书名称（必填）',
                        child: TextFormField(
                          key: const Key('worldbook-name'),
                          controller: name,
                          enabled: editable,
                          maxLines: null,
                          style: fieldStyle,
                          validator: (value) =>
                              value == null || value.trim().isEmpty ? '请填写世界书名称' : null,
                          errorBuilder: worldbookFieldError(context),
                          decoration: worldbookFieldDecoration(context),
                        ),
                      ),
                      const SizedBox(height: MuseSpacing.s16),
                      worldbookFieldLabel(
                        context,
                        label: '描述（选填）',
                        child: TextFormField(
                          key: const Key('worldbook-description'),
                          controller: description,
                          enabled: editable,
                          minLines: 3,
                          maxLines: null,
                          style: fieldStyle,
                          errorBuilder: worldbookFieldError(context),
                          decoration: worldbookFieldDecoration(context),
                        ),
                      ),
                      const SizedBox(height: MuseSpacing.s16),
                      worldbookFieldLabel(
                        context,
                        label: '加载模式',
                        child: DropdownButtonFormField<String>(
                          initialValue: mode,
                          isExpanded: true,
                          style: fieldStyle,
                          dropdownColor: palette.surface,
                          decoration: worldbookFieldDecoration(context),
                          errorBuilder: worldbookFieldError(context),
                          items: const [
                            DropdownMenuItem(
                              value: 'auto',
                              child: Text('按需加载（auto）',
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'resident',
                              child: Text('常驻加载（resident）',
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          ],
                          onChanged: editable ? (value) => setState(() => mode = value!) : null,
                        ),
                      ),
                      const SizedBox(height: MuseSpacing.s16),
                      Text('默认按需加载：在符合触发条件时使用。常驻加载会持续提供内容。\n本次仅创建空世界书，不包含条目。', style: MuseTypography.body.copyWith(color: palette.ink2)),
                    ],
                  ),
                ),
                if (submitting) const LinearProgressIndicator(),
                if (message case final text?)
                  Padding(
                    padding: const EdgeInsets.only(top: MuseSpacing.s8),
                    child: WorldbookNotice(
                      text,
                      tone: terminal ? MuseStatusTone.warn : MuseStatusTone.danger,
                    ),
                  ),
                ColoredBox(
                  color: palette.canvas,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton(
                          key: const Key('worldbook-save'),
                          style: worldbookButtonStyle(context, primary: true, height: 48),
                          onPressed: editable ? save : null,
                          child: Text(submitting ? '正在创建…' : '创建空世界书'),
                        ),
                        TextButton(
                          style: worldbookButtonStyle(context),
                          onPressed: submitting ? null : leave,
                          child: Text(terminal ? '返回列表核实' : '取消'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }
}
