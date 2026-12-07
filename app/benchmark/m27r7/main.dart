import '../m27r6/r5_chat_page.dart' as r5;
import '../m27r6/before_chat_page.dart' as before;
// Synthetic M2-7 measurement entry only; no production entry imports this file.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_page.dart' as original;
import 'package:muse_app/ui/chat/muse_chat_app.dart';

bool beforeSurface = false, r5Surface = true;
final control = _ObserverControl();

class _ObserverControl {
  Map<String, dynamic> last = {};
}

final events = <Map<String, dynamic>>[];
bool tracing = false;
void record(String kind, [Map<String, dynamic> extra = const {}]) {
  if (!tracing) return;
  if (events.length >= 4096) events.removeAt(0);
  events.add({
    'kind': kind,
    'us': DateTime.now().microsecondsSinceEpoch,
    'phase': SchedulerBinding.instance.schedulerPhase.name,
    ...extra
  });
}

final _host = GlobalKey<_HostState>();
String _hash(String text) => sha256.convert(utf8.encode(text)).toString();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  const dataset =
      String.fromEnvironment('CHAT_M27R7_DATASET', defaultValue: 'audit');
  const suffix = dataset == 'before' ? '' : '${dataset}_';
  var engine = await Engine.initForTesting(
      filePath: p.join(dir.path, 'chat_m27r7_${suffix}acceptance.db'));
  var api = ApiClient.forDatabase(engine.db);
  var scenarios = await seedM27(api, engine.db);
  // Same M27 seed and histories; only the synthetic provider namespace differs.
  for (final sid in scenarios.values) {
    await api.updateModelOverride(sid, 'm27r7local:actor');
  }
  await engine.db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
  final templatePath = p.join(dir.path, 'chat_m27r7_template.db');
  if (!await File(templatePath).exists()) {
    await File(p.join(dir.path, 'chat_m27r7_${suffix}acceptance.db'))
        .copy(templatePath);
  }
  final audit = File(p.join(dir.path, 'chat_m27r7_${suffix}http.jsonl'));
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var chunk = 64, interval = 5, reply = m27OriginalEighty, requests = 0;
  var slowOnce = false, slowRemaining = 0;
  Completer<void>? responseGate;
  var gateAssigned = false, holdAfter = 0;
  final wire = <Map<String, dynamic>>[];
  server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final slow = !slowOnce || slowRemaining-- > 0;
    final output = reply, size = slow ? chunk : 64, delay = slow ? interval : 5;
    final gate = gateAssigned ? null : responseGate;
    final holdAt = holdAfter;
    gateAssigned = true;
    final event = <String, dynamic>{
      'request': ++requests,
      'model': body['model'],
      'chars': output.length,
      'sha256': _hash(output),
      'chunk': size,
      'interval_ms': delay,
      'sent_chars': 0,
      'chunks': 0,
      'closed': false
    };
    wire.add(event);
    final sw = Stopwatch()..start();
    try {
      request.response.headers.contentType =
          ContentType('text', 'event-stream', charset: 'utf-8');
      for (var i = 0; i < output.length; i += size) {
        if (gate != null && i >= holdAt && !gate.isCompleted) {
          event['held'] = true;
          await gate.future;
          event['held'] = false;
        }
        final token = output.substring(i, math.min(i + size, output.length));
        request.response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': token}
                }
              ]
            })}\n\n');
        await request.response.flush();
        event['sent_chars'] = i + token.length;
        event['chunks'] = (event['chunks'] as int) + 1;
        await Future<void>.delayed(Duration(milliseconds: delay));
      }
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    } catch (_) {
      event['closed'] = true;
    } finally {
      event['duration_ms'] = sw.elapsedMilliseconds;
      await audit.writeAsString('${jsonEncode(event)}\n',
          mode: FileMode.append, flush: true);
    }
  });
  await KeyStore.writeBaseUrl(
      'm27r7local', 'http://127.0.0.1:${server.port}/v1');
  // Synthetic provider key only, isolated from all existing providers.
  await KeyStore.write('m27r7local', 'M27_SYNTHETIC_LOCAL_ONLY');
  final readingFile =
      File(p.join(dir.path, 'chat_m27r7_${suffix}reading.json'));
  final reading = ChatReadingPreferences(
      key: 'chat_m27r7_reading',
      read: () async =>
          await readingFile.exists() ? readingFile.readAsString() : '',
      write: (v) => readingFile.writeAsString(v, flush: true));
  await reading.load();
  var drafts =
      ChatDraftFileStore(p.join(dir.path, 'chat_m27r7_${suffix}drafts'));
  final timings = <List<int>>[];
  var measuring = false;
  final timingBatchSizes = <int>[];
  SchedulerBinding.instance.addTimingsCallback((batch) {
    if (measuring) {
      timingBatchSizes.add(batch.length);
      for (final f in batch) {
        if (timings.length < 60000) {
          timings.add([
            f.buildDuration.inMicroseconds,
            f.rasterDuration.inMicroseconds,
            f.totalSpan.inMicroseconds,
            f.vsyncOverhead.inMicroseconds,
            f.timestampInMicroseconds(ui.FramePhase.vsyncStart),
            f.timestampInMicroseconds(ui.FramePhase.buildStart),
            f.timestampInMicroseconds(ui.FramePhase.buildFinish),
            f.timestampInMicroseconds(ui.FramePhase.rasterStart),
            f.timestampInMicroseconds(ui.FramePhase.rasterFinish),
            f.frameNumber
          ]);
        }
      }
    }
  });
  ChatFrameProbe.install();
  var details = false;
  dev.registerExtension('ext.muse.m27.command', (_, args) async {
    final host = _host.currentState!;
    final op = args['op'];
    final result = <String, dynamic>{
      'op': op,
      'mode': kProfileMode ? 'profile' : 'debug'
    };
    switch (op) {
      case 'trace':
        result['events'] = List.of(events);
        if (args['enabled'] != null) tracing = args['enabled'] == 'true';
        if (args['clear'] == 'true') events.clear();
      case 'fixture':
        if (host.workspace != null) {
          throw StateError('Close the old workspace first');
        }
        final name = args['name']!;
        if (!RegExp(r'^[a-z0-9_]+$').hasMatch(name)) {
          throw ArgumentError('fixture name');
        }
        final path = p.join(dir.path, 'chat_m27r7_${name}_acceptance.db');
        if (await File(path).exists()) {
          throw StateError('Refuse to overwrite a prior sample');
        }
        Engine.reset();
        await File(templatePath).copy(path);
        engine = await Engine.initForTesting(filePath: path);
        api = ApiClient.forDatabase(engine.db);
        scenarios = await seedM27(api, engine.db);
        for (final sid in scenarios.values) { await api.updateModelOverride(sid, 'm27r7local:actor'); }
        drafts =
            ChatDraftFileStore(p.join(dir.path, 'chat_m27r7_${name}_drafts'));
        host.currentApi = api;
        result['fixture'] = name;
      case 'policy':
        beforeSurface = args['mode'] == 'before';
        r5Surface = args['mode'] == 'r5';
        result['policy'] = beforeSurface
            ? 'before'
            : r5Surface
                ? 'r5'
                : 'after';
      case 'latest':
        result['jump'] =
            await host.originalLatest(animate: args['animate'] == 'true');
      case 'jump-status':
        result.addAll(host.originalStatus());
        result['last_jump'] = control.last;
      case 'begin':
        timings.clear();
        timingBatchSizes.clear();
        ChatFrameProbe.counters.clear();
        ChatFrameProbe.active = true;
        measuring = true;
      case 'end':
        await Future<void>.delayed(const Duration(milliseconds: 160));
        measuring = false;
        ChatFrameProbe.active = false;
        result.addAll({
          'frames_us': List.of(timings),
          'timing_batch_sizes': List.of(timingBatchSizes),
          'counts': Map.of(ChatFrameProbe.counters)
        });
      case 'open':
        host.workspace?.suspend();
        await host.workspace?.store?.flush();
        final sw = Stopwatch()..start();
        final sid = scenarios[args['scenario']]!;
        final w = await ChatWorkspace.open(
            api, sid, await api.getSessionMembers(sid),
            versionHistory: MessageVersionHistory(engine.db),
            draftStore: drafts,
            gateway: args['full'] == 'true' ? M27HistoryGateway(api) : null);
        result['load_us'] = sw.elapsedMicroseconds;
        host.replace(w);
        await SchedulerBinding.instance.endOfFrame;
        result['first_frame_us'] = sw.elapsedMicroseconds;
        result['messages'] = w.chat!.state.messages.length;
      case 'close':
        host.workspace?.suspend();
        await host.workspace?.store?.flush();
        host.replace(null);
        await SchedulerBinding.instance.endOfFrame;
      case 'scroll':
        final c = host.scroll;
        final sw = Stopwatch()..start();
        final count = int.parse(args['count'] ?? '6');
        for (var i = 0; i < count; i++) {
          final target = i.isEven ? c.position.maxScrollExtent : 0.0;
          await c.animateTo(target,
              duration: const Duration(milliseconds: 450),
              curve: Curves.linear);
        }
        result['elapsed_us'] = sw.elapsedMicroseconds;
      case 'position':
        final c = host.scroll;
        c.jumpTo(args['where'] == 'latest'
            ? c.position.maxScrollExtent
            : double.parse(args['offset'] ?? '0'));
        await SchedulerBinding.instance.endOfFrame;
        result.addAll({
          'pixels': c.position.pixels,
          'extent': c.position.maxScrollExtent
        });
      case 'reading':
        final sw = Stopwatch()..start();
        await reading.save(ChatReadingValue(
            factor: double.parse(args['factor'] ?? '1'),
            plain: args['plain'] == 'true'));
        await SchedulerBinding.instance.endOfFrame;
        result['elapsed_us'] = sw.elapsedMicroseconds;
      case 'stream':
        holdAfter = int.parse(args['hold_after'] ?? '0');
        responseGate = holdAfter > 0 ? Completer<void>() : null;
        gateAssigned = false;
        slowOnce = args['slow_once'] == 'true';
        slowRemaining = 1;
        chunk = int.parse(args['chunk'] ?? '64');
        interval = int.parse(args['interval'] ?? '5');
        reply = args['workload'] == 'short'
            ? 'chat_m27r7 短回复。'
            : args['workload'] == 'paragraphs'
                ? m27LongText(80)
                : m27OriginalEighty;
        host.workspace!.updateDraft('chat_m27r7 controlled SSE');
        unawaited(host.workspace!.send());
      case 'release':
        if (responseGate != null && !responseGate!.isCompleted) {
          responseGate!.complete();
        }
        result['released'] = true;
      case 'stop':
        host.workspace!.chat!.stop();
      case 'auto':
        host.workspace!.chat!.toggleAutoMode();
      case 'draft':
        final value =
            args['text'] ?? List.filled(50, '中文长草稿，English。\n').join();
        final sw = Stopwatch()..start();
        host.workspace!.updateDraft(value);
        await SchedulerBinding.instance.endOfFrame;
        result.addAll({
          'elapsed_us': sw.elapsedMicroseconds,
          'sha256': _hash(host.workspace!.draft)
        });
      case 'line':
        final lines = host.workspace!.chat!.state.storyLines;
        await host.workspace!
            .switchStoryLine(args['where'] == 'main' ? 'main' : lines.last.id);
      case 'version':
        final w = host.workspace!;
        final m = w.chat!.state.messages.where((m) => m.groupId != null).last;
        final target = int.parse(args['index'] ?? '0');
        await w.chat!
            .switchVersion(m, target - w.chat!.state.versionOf(m).index);
      case 'projection':
        final w = host.workspace!;
        final rows = await (engine.db.select(engine.db.messages)
              ..where((t) => t.sessionId.equals(w.chat!.sessionId)))
            .get();
        result['rows'] = rows
            .map((r) => {
                  'id': r.id,
                  'line': r.storyLineId,
                  'role': r.role,
                  'character': r.characterId,
                  'group': r.groupId,
                  'version': r.version,
                  'selected': r.isSelected,
                  'chars': r.content.length,
                  'sha256': _hash(r.content),
                  'provenance': r.provenance
                })
            .toList();
      case 'details':
        details = args['enabled'] == 'true';
        debugProfileLayoutsEnabled = details;
        debugProfilePaintsEnabled = details;
        debugProfileBuildsEnabled = details;
        result['detailed_instrumentation'] = details;
      case 'peek':
        result.addAll(host.inspectTree());
      case 'scroll-viewports':
        final c = host.scroll;
        final distance = double.parse(args['distance'] ?? '420');
        final count = int.parse(args['count'] ?? '6');
        final sw = Stopwatch()..start();
        final positions = <Map<String, double>>[];
        for (var i = 0; i < count; i++) {
          final before = c.position.pixels;
          final target = (before +
                  (i < (count / 2).ceil() ? distance : -distance))
              .clamp(c.position.minScrollExtent, c.position.maxScrollExtent);
          await c.animateTo(target,
              duration: const Duration(milliseconds: 450),
              curve: Curves.linear);
          positions.add({
            'before': before,
            'after': c.position.pixels,
            'max': c.position.maxScrollExtent
          });
        }
        result.addAll(
            {'elapsed_us': sw.elapsedMicroseconds, 'positions': positions});
      case 'status':
        final w = host.workspace;
        result.addAll({
          'detailed_instrumentation': details,
          'surface': beforeSurface
              ? 'before'
              : r5Surface
                  ? 'r5'
                  : 'after',
          'boundaries': ChatFrameProbe.boundaries,
          'scenarios': scenarios.keys.toList(),
          'messages': w?.chat?.state.messages.length,
          'draft_revision': w?.chat?.draftRevision,
          'owner_is_current':
              w == null ? null : identical(w.draftOwnership.owner, w),
          'draft_read_only': w?.draftReadOnly,
          'requests': requests,
          'wire': wire,
          'events_count': events.length,
          'ready': w?.chat?.state.ready,
          'busy': w?.chat?.state.busy,
          'phase': w?.chat?.state.phase.name,
          'auto': w?.chat?.state.autoMode,
          'line': w?.chat?.state.storyLineId,
          'error': w?.error,
          'feedback': w?.chat?.state.feedback?.message,
          'stream_chars': w?.chat?.state.streamingMessage?.content.length,
          'last_chars': w?.chat?.state.messages.lastOrNull?.content.length,
          'last_sha256':
              w == null ? null : _hash(w.chat!.state.messages.last.content),
          'draft_chars': w?.draft.length,
          'draft_sha256': w == null ? null : _hash(w.draft),
          'hz': View.of(host.context).display.refreshRate,
          'reading_factor': reading.value.factor,
          'logical_width': MediaQuery.sizeOf(host.context).width,
          'logical_height': MediaQuery.sizeOf(host.context).height,
          'system_text_scale': MediaQuery.textScalerOf(host.context).scale(1),
          'device_pixel_ratio': MediaQuery.devicePixelRatioOf(host.context)
        });
      default:
        throw ArgumentError('Unknown M27 op: $op');
    }
    return dev.ServiceExtensionResponse.result(jsonEncode(result));
  });
  SchedulerBinding.instance.addPersistentFrameCallback((_) {
    if (tracing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_host.currentState?.workspace != null) {
          record('layout_postframe', _host.currentState!.position());
        }
      });
    }
  });
  runApp(_Host(key: _host, api: api, reading: reading));
}

class _Host extends StatefulWidget {
  final ApiClient api;
  final ChatReadingPreferences reading;
  const _Host({super.key, required this.api, required this.reading});
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  ChatWorkspace? workspace;
  ApiClient? currentApi;
  Map<String, dynamic> originalStatus() {
    RenderBox? reader, tail;
    void visit(Element e) {
      if (e.widget.runtimeType.toString() == 'ChatReadingView') {
        final r = e.findRenderObject();
        if (r is RenderBox && r.hasSize) reader = r;
      }
      if (e.widget.runtimeType.toString() == 'ChatFeedbackNotice') {
        final r = e.findRenderObject();
        if (r is RenderBox && r.hasSize) tail = r;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    final top = reader?.localToGlobal(Offset.zero).dy;
    final bottom = top == null ? null : top + reader!.size.height;
    final y = tail == null
        ? null
        : tail!.localToGlobal(Offset.zero).dy + tail!.size.height;
    return {
      'mode': beforeSurface
          ? 'frozen-before'
          : r5Surface
              ? 'frozen-r5'
              : 'formal-current',
      'follow': originalFollow,
      'tail_mounted': tail != null,
      'workspace_instance': identityHashCode(workspace),
      'tail_control': tailControl,
      'tail_visible':
          y != null && top != null && y >= top - 1 && y <= bottom! + 1,
      'tail_aligned':
          y != null && bottom != null && (bottom - y - 24).abs() < 2,
      'pixels': scroll.position.pixels,
      'min': scroll.position.minScrollExtent,
      'max': scroll.position.maxScrollExtent,
      'reader_geometry': {'top': top, 'bottom': bottom, 'tail_y': y},
      'line': workspace?.chat?.state.storyLineId
    };
  }

  bool? get originalFollow {
    bool? value;
    void visit(Element e) {
      if (e is StatefulElement &&
          e.widget.runtimeType.toString() == 'ChatPage') {
        final dynamic state = e.state;
        value = state.follow as bool;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return value;
  }

  Map<String, dynamic>? get tailControl {
    Map<String, dynamic>? result;
    void visit(Element e) {
      if (e is StatefulElement &&
          e.widget.runtimeType.toString() == 'ChatPage') {
        try {
          final dynamic state = e.state;
          result = state.tailFollow.snapshot as Map<String, dynamic>;
        } catch (_) {}
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return result;
  }

  Map<String, dynamic> position() => workspace == null ? {} : originalStatus();
  void observed() {
    if (!tracing) return;
    final state = workspace?.chat?.state;
    record('workspace', {
      'chars': state?.streamingMessage?.content.length,
      'phase_chat': state?.phase.name,
      'id': state?.streamingMessage?.messageId,
      'last_id': state?.messages.lastOrNull?.messageId,
      'choices': state?.choices.length,
      'position': position()
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && workspace != null) {
        record('workspace_postframe', position());
      }
    });
  }

  Future<Map<String, dynamic>> originalLatest({bool animate = false}) async {
    final sw = Stopwatch()..start();
    int? first;
    Future<void> frame() async {
      await SchedulerBinding.instance.endOfFrame;
      if (originalStatus()['tail_aligned'] == true) {
        first ??= sw.elapsedMicroseconds;
      }
    }

    VoidCallback? action;
    void visit(Element e) {
      if (e.widget case OutlinedButton(:final child, :final onPressed)) {
        if (child is Text && (child.data?.contains('回到最新') ?? false)) {
          action = onPressed;
        }
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    if (action != null) {
      action!();
    } else {
      return {'action': 'button-not-mounted', 'final': originalStatus()};
    }
    await frame();
    final navigation = sw.elapsedMicroseconds;
    for (var i = 0; i < 3 && first == null; i++) {
      await frame();
    }
    return {
      'mode': beforeSurface
          ? 'frozen-before'
          : r5Surface
              ? 'frozen-r5'
              : 'formal-current',
      'animate': animate,
      'elapsed_us': sw.elapsedMicroseconds,
      'navigation_us': navigation,
      'first_correct_framework_us': first,
      'final': originalStatus(),
      'observer':
          'Actual production ChatPage/ReadingView; VM action mirrors button jumpTo. Native button separately measured.'
    };
  }

  void replace(ChatWorkspace? w) {
    final old = workspace;
    old?.removeListener(observed);
    w?.addListener(observed);
    setState(() => workspace = w);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  ScrollController get scroll {
    ScrollController? result;
    void visit(Element e) {
      if (e.widget case CustomScrollView(:final controller)) {
        result = controller;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return result!;
  }

  Set<RenderObject> previousObjects = {};
  Map<String, dynamic> inspectTree() {
    final widgets = <String, int>{}, renders = <String, int>{};
    final now = <RenderObject>{};
    final paragraphs = <Map<String, dynamic>>[];
    var visibleParagraphs = 0, visibleRichText = 0;
    final viewport = Rect.fromLTWH(0, 0, MediaQuery.sizeOf(context).width,
        MediaQuery.sizeOf(context).height);
    void visit(Element e) {
      final name = e.widget.runtimeType.toString();
      widgets[name] = (widgets[name] ?? 0) + 1;
      final ro = e is RenderObjectElement ? e.renderObject : null;
      if (ro != null) {
        now.add(ro);
        final type = ro.runtimeType.toString();
        renders[type] = (renders[type] ?? 0) + 1;
      }
      if (name == '_Paragraph') {
        final box = e.findRenderObject();
        if (box is RenderBox &&
            box.hasSize &&
            box.attached &&
            (box.localToGlobal(Offset.zero) & box.size).overlaps(viewport)) {
          visibleParagraphs++;
        }
      }
      if (ro is RenderParagraph && ro.hasSize && ro.attached) {
        final bounds = ro.localToGlobal(Offset.zero) & ro.size;
        final visible = bounds.overlaps(viewport);
        if (visible) visibleRichText++;
        var spans = 0;
        void countSpans(InlineSpan span) {
          spans++;
          if (span is TextSpan) {
            for (final child in span.children ?? <InlineSpan>[]) {
              countSpans(child);
            }
          }
        }

        countSpans(ro.text);
        paragraphs.add({
          'chars': ro.text.toPlainText().length,
          'spans': spans,
          'height': ro.size.height,
          'width': ro.size.width,
          'visible': visible,
          'text': ro.text.toPlainText(),
          'y': bounds.top,
          'bottom': bounds.bottom
        });
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    final reused = now.intersection(previousObjects).length;
    previousObjects = now;
    return {
      'widgets': widgets,
      'renders': renders,
      'render_objects': now.length,
      'active_repaint_boundaries': now.where((r) => r.isRepaintBoundary).length,
      'reused_since_previous_peek': reused,
      'new_since_previous_peek': now.length - reused,
      'visible_paragraph_widgets': visibleParagraphs,
      'visible_render_paragraphs': visibleRichText,
      'paragraphs': paragraphs,
      if (workspace != null)
        'scroll': {
          'pixels': scroll.position.pixels,
          'extent': scroll.position.maxScrollExtent,
          'viewport': scroll.position.viewportDimension
        },
      'note':
          'Post-sample tree observation, not instrumentation inside timing window'
    };
  }

  @override
  Widget build(BuildContext context) {
    // Reuse exactly the production theme and actual ChatPage, no substitute UI.
    final template = MuseChatApp(
            api: currentApi ?? widget.api,
            versionHistory: MessageVersionHistory(Engine.instance.db))
        .build(context) as MaterialApp;
    final app = Listener(
        onPointerDown: (e) =>
            record('native-pointer', {'x': e.position.dx, 'y': e.position.dy}),
        child: MaterialApp(
            theme: template.theme,
            debugShowCheckedModeBanner: false,
            home: workspace == null
                ? const Scaffold(body: Center(child: Text('M27 合成性能资料已就绪')))
                : beforeSurface
                    ? before.ChatPage(
                        key: ObjectKey(workspace),
                        workspace: workspace!,
                        readingPreferences: widget.reading)
                    : r5Surface
                        ? r5.ChatPage(
                            key: ObjectKey(workspace),
                            workspace: workspace!,
                            readingPreferences: widget.reading)
                        : original.ChatPage(
                            key: ObjectKey(workspace),
                            workspace: workspace!,
                            readingPreferences: widget.reading)));
    return NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (tracing) {
            record('metrics', {
              'pixels': n.metrics.pixels,
              'max': n.metrics.maxScrollExtent,
              'min': n.metrics.minScrollExtent,
              'viewport': n.metrics.viewportDimension,
              'position': position()
            });
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              record('scroll', {
                'type': n.runtimeType.toString(),
                'pixels': n.metrics.pixels,
                'max': n.metrics.maxScrollExtent,
                'position': position(),
                'user_direction':
                    n is UserScrollNotification ? n.direction.name : null,
                'drag':
                    n is ScrollStartNotification ? n.dragDetails != null : null
              });
              return false;
            },
            child: app));
  }
}
