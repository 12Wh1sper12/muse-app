import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/cards.dart';

const _signature = [137, 80, 78, 71, 13, 10, 26, 10];

Uint8List _chunk(String type, List<int> data, {bool badCrc = false}) {
  final out = Uint8List(12 + data.length);
  final view = ByteData.sublistView(out);
  view.setUint32(0, data.length);
  out.setRange(4, 8, ascii.encode(type));
  out.setRange(8, 8 + data.length, data);
  var crc = 0xffffffff;
  for (final byte in out.sublist(4, 8 + data.length)) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  view.setUint32(8 + data.length, badCrc ? crc : crc ^ 0xffffffff);
  return out;
}

Uint8List _ihdr(int width, int height,
    {int depth = 8,
    int color = 6,
    int compression = 0,
    int filter = 0,
    int interlace = 0,
    bool badCrc = false}) {
  final data = Uint8List(13);
  final view = ByteData.sublistView(data);
  view.setUint32(0, width);
  view.setUint32(4, height);
  data[8] = depth;
  data[9] = color;
  data[10] = compression;
  data[11] = filter;
  data[12] = interlace;
  return _chunk('IHDR', data, badCrc: badCrc);
}

Uint8List _png({
  int width = 1,
  int height = 1,
  int depth = 8,
  int color = 6,
  int compression = 0,
  int filter = 0,
  int interlace = 0,
  List<int>? idat,
  bool includeIdat = true,
  bool includeIend = true,
  bool badIhdrCrc = false,
  List<int> extra = const [],
}) {
  final channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color] ?? 4;
  final rowBytes = (width * channels * depth + 7) ~/ 8;
  final raw = <int>[];
  for (var y = 0; y < height; y++) {
    raw.add(0);
    raw.addAll(List<int>.filled(rowBytes, 0));
  }
  final compressed = idat ?? zlib.encode(raw);
  return Uint8List.fromList([
    ..._signature,
    ..._ihdr(width, height,
        depth: depth,
        color: color,
        compression: compression,
        filter: filter,
        interlace: interlace,
        badCrc: badIhdrCrc),
    ...extra,
    if (includeIdat) ..._chunk('IDAT', compressed),
    if (includeIend) ..._chunk('IEND', const []),
  ]);
}

void main() {
  test('B01 32,000,000 pixels and B02 8,192 edge pass', () {
    expect(() => validatePngImage(_png(width: 8000, height: 4000)),
        returnsNormally);
    expect(
        () => validatePngImage(_png(width: 8192, height: 1)), returnsNormally);
  });

  test('B03 32,000,001 pixels, B04 8,193 edge and zero dimensions reject', () {
    expect(() => validatePngImage(_png(width: 8001, height: 4000)),
        throwsFormatException);
    expect(() => validatePngImage(_png(width: 8193, height: 1)),
        throwsFormatException);
    expect(() => validatePngImage(_png(width: 0, height: 1)),
        throwsFormatException);
    expect(() => validatePngImage(_png(width: 1, height: 0)),
        throwsFormatException);
  });

  test('B05 illegal color type and B06 bit depth reject', () {
    expect(() => validatePngImage(_png(color: 1)), throwsFormatException);
    expect(() => validatePngImage(_png(color: 2, depth: 4)),
        throwsFormatException);
  });

  test('B07 compression/filter/interlace fields reject', () {
    expect(() => validatePngImage(_png(compression: 1)), throwsFormatException);
    expect(() => validatePngImage(_png(filter: 1)), throwsFormatException);
    expect(() => validatePngImage(_png(interlace: 2)), throwsFormatException);
  });

  test('B08 signature, B09 chunk length and B10 IHDR CRC reject', () {
    final badSignature = _png();
    badSignature[0] = 0;
    expect(() => validatePngImage(badSignature), throwsFormatException);

    final overrun = Uint8List.fromList([
      ..._signature,
      0xff,
      0xff,
      0xff,
      0xff,
      ...ascii.encode('IHDR'),
    ]);
    expect(() => validatePngImage(overrun), throwsFormatException);
    expect(
        () => validatePngImage(_png(badIhdrCrc: true)), throwsFormatException);
  });

  test('B11 missing IDAT and B12 missing IEND reject', () {
    expect(() => validatePngImage(_png(includeIdat: false)),
        throwsFormatException);
    expect(() => validatePngImage(_png(includeIend: false)),
        throwsFormatException);
  });

  test('B13 embedded base64 JSON limit is enforced', () {
    final oversized = List<int>.filled(11 * 1024 * 1024, 65);
    final png = _png(includeIdat: false, extra: [
      ..._chunk('tEXt', [...ascii.encode('ccv3'), 0, ...oversized])
    ]);
    expect(() => readPngCardJson(png), throwsFormatException);
  });

  test('B14 no chara metadata is an explicit failure', () {
    expect(() => readPngCardJson(_png()), throwsFormatException);
  });

  test('B15 damaged IDAT is rejected after CRC passes', () {
    final valid = zlib.encode([0, 1, 2, 3, 255]);
    final damaged = valid.toList()..[valid.length - 2] ^= 0xff;
    final png = _png(idat: damaged);
    expect(() => validatePngImage(png), throwsFormatException);
  });
}
