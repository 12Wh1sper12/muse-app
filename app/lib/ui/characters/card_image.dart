import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Decodes a card image once at the size needed by the surface. The source
/// bytes are released after the codec produces the downsampled frame.
class DownsampledCardImage extends StatefulWidget {
  final File? file;
  final Uint8List? bytes;

  /// Change when a file or buffer is overwritten without changing its identity.
  final String? cacheKey;
  final int maxDimension;
  final BoxFit fit;
  final Widget Function(Object error)? errorBuilder;

  const DownsampledCardImage({
    super.key,
    this.file,
    this.bytes,
    this.cacheKey,
    required this.maxDimension,
    this.fit = BoxFit.cover,
    this.errorBuilder,
  })  : assert(file != null || bytes != null),
        assert(maxDimension > 0);

  @override
  State<DownsampledCardImage> createState() => _DownsampledCardImageState();
}

class _DownsampledCardImageState extends State<DownsampledCardImage> {
  int _decodeGeneration = 0;
  ui.Image? _decoded;
  Object? _decodeError;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(covariant DownsampledCardImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file?.path != widget.file?.path ||
        oldWidget.bytes != widget.bytes ||
        oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.maxDimension != widget.maxDimension) {
      _decodeError = null;
      _decode();
    }
  }

  Future<void> _decode() async {
    final generation = ++_decodeGeneration;
    final maxDimension = widget.maxDimension;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      final bytes = widget.bytes ?? await widget.file!.readAsBytes();
      if (!mounted || generation != _decodeGeneration) return;
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (!mounted || generation != _decodeGeneration) return;

      final scale = math.min(
        1.0,
        maxDimension / math.max(descriptor.width, descriptor.height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      final frame = await codec.getNextFrame();
      if (!mounted || generation != _decodeGeneration) {
        frame.image.dispose();
        return;
      }
      final previous = _decoded;
      setState(() => _decoded = frame.image);
      // RenderImage owns its own clone until the next build.
      previous?.dispose();
    } catch (error) {
      if (!mounted || generation != _decodeGeneration) return;
      final previous = _decoded;
      setState(() {
        _decoded = null;
        _decodeError = error;
      });
      previous?.dispose();
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  Widget _error(Object error) =>
      widget.errorBuilder?.call(error) ??
      const Center(
          child: Tooltip(
              message: '图片解码失败', child: Icon(Icons.broken_image_outlined)));

  @override
  Widget build(BuildContext context) {
    final image = _decoded;
    if (image != null) return RawImage(image: image, fit: widget.fit);
    final error = _decodeError;
    if (error != null) return _error(error);
    return Center(
      child: MediaQuery.disableAnimationsOf(context)
          ? const Icon(Icons.image_outlined)
          : const CircularProgressIndicator(),
    );
  }

  @override
  void dispose() {
    _decodeGeneration++;
    _decoded?.dispose();
    super.dispose();
  }
}
