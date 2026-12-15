// 角色卡解析：V2/V3 JSON + PNG(tEXt/zTXt/iTXt 块) 读取（翻译自 Python app/cards.py）。
//
// PNG 元数据块三种：
// - tEXt：keyword\0 明文文本（ST 导出用这种）
// - zTXt：keyword\0 压缩方法(0=zlib) zlib 压缩文本（图片压缩/编辑器重存常见）
// - iTXt：keyword\0 压缩标志(1) 压缩方法(0) lang\0 translated\0 文本（UTF-8）
// 三种都读；压缩统一 zlib 解包。报错信息带已找到的 chunk 键列表，便于诊断。
// 无第三方依赖。
library;

import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

const cardParserVersion = 'muse-card-2';
const maxCardFileBytes = 32 * 1024 * 1024;

/// PNG character cards may contain a large original image. Keep the legacy
/// JSON/resource budget unchanged, but validate PNG files against the R2 cap.
const maxPngCardFileBytes = 64 * 1024 * 1024;
const maxPngPixels = 32 * 1000 * 1000;
const maxPngDimension = 8192;
const maxEmbeddedCardJsonBytes = 8 * 1024 * 1024;

int maxCardBytesForFormat(String format) =>
    format.toLowerCase() == 'png' ? maxPngCardFileBytes : maxCardFileBytes;

String cardFileFingerprint(List<int> bytes) => sha256.convert(bytes).toString();
void validatePngImage(Uint8List bytes) {
  _readPngTextChunks(bytes);
}

class _LimitedBytes implements Sink<List<int>> {
  final int limit;
  final _builder = BytesBuilder(copy: false);
  _LimitedBytes(this.limit);
  @override
  void add(List<int> data) {
    if (_builder.length + data.length > limit) {
      throw const FormatException('decompressed PNG data too large');
    }
    _builder.add(data);
  }

  @override
  void close() {}
  Uint8List takeBytes() => _builder.takeBytes();
}

Uint8List _inflateLimited(List<int> data, int limit) {
  final output = _LimitedBytes(limit);
  final input = zlib.decoder.startChunkedConversion(output);
  for (var i = 0; i < data.length; i += 4096) {
    input.add(data.sublist(i, i + 4096 < data.length ? i + 4096 : data.length));
  }
  input.close();
  return output.takeBytes();
}

/// An immutable, non-persisted preview. Maps and bytes are returned as copies.
class CardImportPreview {
  final Uint8List _bytes;
  final String fileName;
  final String format;
  final String fingerprint;
  final String rawJson;
  final String _cardJson;
  final String _reportJson;
  final List<String> duplicateArchiveIds;
  CardImportPreview._(this._bytes, this.fileName, this.format, this.fingerprint,
      this.rawJson, this._cardJson, this._reportJson, this.duplicateArchiveIds);
  Uint8List get bytes => Uint8List.fromList(_bytes);
  Map<String, dynamic> get card =>
      jsonDecode(_cardJson) as Map<String, dynamic>;
  Map<String, dynamic> get compatibility =>
      jsonDecode(_reportJson) as Map<String, dynamic>;
  CardImportPreview withDuplicates(List<String> ids) => CardImportPreview._(
      _bytes,
      fileName,
      format,
      fingerprint,
      rawJson,
      _cardJson,
      _reportJson,
      List.unmodifiable(ids));
}

/// Parses without writing a card, resource, archive, or operation record.
CardImportPreview previewCardFile(List<int> bytes, String fileName) {
  final format = fileName.toLowerCase().split('.').last;
  if (format != 'json' && format != 'png') {
    throw const FormatException(
        'unsupported character format; JSON/PNG only (CHARX unsupported)');
  }
  if (bytes.isEmpty || bytes.length > maxCardBytesForFormat(format)) {
    throw FormatException('character file is empty or exceeds '
        '${format == 'png' ? '64' : '32'} MiB');
  }
  final original = Uint8List.fromList(bytes);
  final rawJson = format == 'png'
      ? readPngCardJson(original, requireImage: true)
      : utf8.decode(original);
  final raw = jsonDecode(rawJson);
  _assertFiniteCardNumbers(raw, r'$');
  if (raw is! Map<String, dynamic>) {
    throw const FormatException('character JSON must be an object');
  }
  final payload = cardFieldsInDataLayer(raw) ? raw['data'] : raw;
  if (payload is! Map<String, dynamic> ||
      ![
        'name',
        'description',
        'personality',
        'scenario',
        'first_mes',
        'system_prompt'
      ].any((k) =>
          payload[k] is String && (payload[k] as String).trim().isNotEmpty)) {
    throw const FormatException('no character content found');
  }
  for (final key in [
    'name',
    'description',
    'personality',
    'scenario',
    'first_mes',
    'mes_example',
    'system_prompt',
    'post_history_instructions',
    'creator_notes',
    'creator',
    'character_version'
  ]) {
    if (payload[key] != null && payload[key] is! String) {
      throw FormatException('$key must be text');
    }
  }
  for (final key in ['alternate_greetings', 'tags', 'assets']) {
    if (payload[key] != null && payload[key] is! List) {
      throw FormatException('$key must be a list');
    }
  }
  if (payload['alternate_greetings'] is List &&
      (payload['alternate_greetings'] as List).any((e) => e is! String)) {
    throw const FormatException('alternate_greetings must contain text');
  }
  for (final key in ['extensions', 'character_book']) {
    if (payload[key] != null && payload[key] is! Map) {
      throw FormatException('$key must be an object');
    }
  }
  final book = payload['character_book'];
  if (book is Map &&
      book['entries'] != null &&
      (book['entries'] is! List ||
          (book['entries'] as List).any((e) => e is! Map))) {
    final entries = book['entries'];
    if (entries is List) {
      final index = entries.indexWhere((entry) => entry is! Map);
      throw FormatException('character_book.entries[$index] must be an object');
    }
    throw const FormatException('character_book.entries must be a list');
  }
  final card = normalizeCard(raw);
  // Imported paths/URLs are retained in the archive, never trusted as local assets.
  card.remove('avatar');
  final report = cardCompatibility(card);
  if (raw['avatar'] != null || payload['avatar'] != null) {
    report['imported_avatar'] =
        'needs_mapping: source path retained in original only';
  }
  return CardImportPreview._(
      original,
      fileName,
      format,
      sha256.convert(original).toString(),
      rawJson,
      jsonEncode(card),
      jsonEncode(report), const []);
}

Map<String, dynamic> cardCompatibility(Map<String, dynamic> card) => {
      'parser_version': cardParserVersion,
      'fields': {
        for (final key in card.keys)
          key: [
            'name',
            'description',
            'personality',
            'scenario',
            'system_prompt',
            'mes_example'
          ].contains(key)
              ? 'effective_with_existing_prompt_rules'
              : key == 'character_book'
                  ? 'needs_mapping: existing entry rules only; unknown rules saved'
                  : [
                      'assets',
                      'post_history_instructions',
                      'first_mes',
                      'alternate_greetings',
                      'extensions'
                    ].contains(key)
                      ? 'needs_mapping: preserved; no new runtime behavior'
                      : 'saved_only',
      },
      'warnings': [
        'system_prompt replaces default description/personality/scenario slot when nonempty',
        'unknown worldbook rules, macros and extensions are preserved, not certified compatible',
        if (card.containsKey('assets'))
          'V3 asset references preserved; external/resource packages unsupported',
      ],
    };

void _assertFiniteCardNumbers(Object? value, String path) {
  if (value is num && !value.isFinite) {
    throw FormatException('$path: number cannot be represented safely');
  }
  if (value is Map) {
    for (final entry in value.entries) {
      _assertFiniteCardNumbers(entry.value, '$path.${entry.key}');
    }
  } else if (value is List) {
    for (var index = 0; index < value.length; index++) {
      _assertFiniteCardNumbers(value[index], '$path[$index]');
    }
  }
}

/// Recursive field patch. Lists are explicit replacements; nested maps preserve unknown keys.
Map<String, dynamic> patchCard(
    Map<String, dynamic> original, Map<String, dynamic> patch,
    {Iterable<String> removeKeys = const []}) {
  final out = jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
  for (final entry in patch.entries) {
    final old = out[entry.key];
    out[entry.key] =
        old is Map<String, dynamic> && entry.value is Map<String, dynamic>
            ? patchCard(old, entry.value as Map<String, dynamic>)
            : entry.value;
  }
  for (final key in removeKeys) {
    out.remove(key);
  }
  return out;
}

/// 读取 PNG 的文本块，返回 {key: value}。
/// 块结构：4 字节大端长度 + 4 字节类型 + 数据 + 4 字节 CRC。
Map<String, String> _readPngTextChunks(Uint8List png,
    {bool requireImage = true}) {
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (png.length < 8 || png.length > maxPngCardFileBytes) {
    throw const FormatException('invalid PNG length');
  }
  for (var i = 0; i < 8; i++) {
    if (png[i] != signature[i]) {
      throw const FormatException('not a PNG file');
    }
  }

  final chunks = <String, String>{};
  var i = 8;
  final bytes = ByteData.sublistView(png);
  var header = false;
  var image = false;
  var ended = false;
  Uint8List? ihdr;
  _PngImageValidatorSink? imageSink;
  ByteConversionSink? imageInput;
  while (i + 12 <= png.length) {
    final length = bytes.getUint32(i, Endian.big);
    if (i + 12 + length > png.length) {
      throw const FormatException('truncated PNG chunk');
    }
    final typeBytes = png.sublist(i + 4, i + 8);
    if (typeBytes.any((byte) =>
        !(byte >= 0x41 && byte <= 0x5a) && !(byte >= 0x61 && byte <= 0x7a))) {
      throw const FormatException('invalid PNG chunk type');
    }
    final ctype = latin1.decode(typeBytes);
    final data = png.sublist(i + 8, i + 8 + length);
    var crc = 0xffffffff;
    for (var j = i + 4; j < i + 8 + length; j++) {
      crc ^= png[j];
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    if ((crc ^ 0xffffffff) != bytes.getUint32(i + 8 + length, Endian.big)) {
      throw const FormatException('PNG CRC mismatch');
    }
    if (!header && ctype != 'IHDR') {
      throw const FormatException('PNG missing IHDR');
    }
    if (ctype == 'IHDR') {
      if (header ||
          length != 13 ||
          ByteData.sublistView(data).getUint32(0, Endian.big) == 0 ||
          ByteData.sublistView(data).getUint32(4, Endian.big) == 0) {
        throw const FormatException('invalid IHDR');
      }
      header = true;
      ihdr = data;
      final headerData = ByteData.sublistView(data);
      final width = headerData.getUint32(0, Endian.big);
      final height = headerData.getUint32(4, Endian.big);
      _validatePngHeader(data, width, height);
      if (requireImage) {
        imageSink =
            _PngImageValidatorSink(width, height, data[8], data[9], data[12]);
        imageInput = zlib.decoder.startChunkedConversion(imageSink);
      }
    }
    if (ctype == 'IDAT') {
      image = true;
      if (requireImage) {
        try {
          imageInput!.add(data);
        } catch (error) {
          throw FormatException('PNG image decode failed: $error');
        }
      }
    }
    if (ctype == 'IEND') {
      if (length != 0 || (requireImage && !image) || i + 12 != png.length) {
        throw const FormatException('invalid PNG end');
      }
      if (requireImage) {
        try {
          imageInput!.close();
          imageSink!.finish();
        } catch (error) {
          throw FormatException('PNG image decode failed: $error');
        }
      }
      ended = true;
      break;
    }
    // Advance before decoding: malformed optional chunks must never loop forever.
    i += 12 + length;
    if (ctype == 'tEXt') {
      final sep = data.indexOf(0);
      if (sep < 0) continue;
      final key = latin1.decode(data.sublist(0, sep));
      final val = latin1.decode(data.sublist(sep + 1));
      chunks[key] = val;
    } else if (ctype == 'zTXt') {
      // keyword\0 压缩方法(0=zlib) 压缩文本
      final sep = data.indexOf(0);
      if (sep < 0 || sep + 2 > data.length) continue;
      if (data[sep + 1] != 0) continue; // 未知压缩方法，跳过
      final key = latin1.decode(data.sublist(0, sep));
      try {
        chunks[key] = utf8.decode(
            _inflateLimited(data.sublist(sep + 2), maxEmbeddedCardJsonBytes));
      } catch (_) {
        continue; // 解压失败跳过（不因单块坏数据整体失败）
      }
    } else if (ctype == 'iTXt') {
      // keyword\0 压缩标志(1) 压缩方法(1) lang\0 translated\0 文本
      final sep = data.indexOf(0);
      if (sep < 0 || sep + 3 > data.length) continue;
      final flag = data[sep + 1];
      final method = data[sep + 2];
      var pos = sep + 3;
      final langEnd = data.indexOf(0, pos);
      if (langEnd < 0) continue;
      pos = langEnd + 1;
      final transEnd = data.indexOf(0, pos);
      if (transEnd < 0) continue;
      pos = transEnd + 1;
      final textBytes = data.sublist(pos);
      final key = latin1.decode(data.sublist(0, sep));
      try {
        chunks[key] = flag == 1 && method == 0
            ? utf8.decode(_inflateLimited(textBytes, maxEmbeddedCardJsonBytes))
            : utf8.decode(textBytes);
      } catch (_) {
        continue;
      }
    }
  }
  if (!ended) throw const FormatException('PNG missing image or end');
  if (!header || ihdr == null || (requireImage && !image)) {
    throw const FormatException('PNG missing IHDR or IDAT');
  }
  return chunks;
}

void _validatePngHeader(Uint8List h, int width, int height) {
  final depth = h[8];
  final color = h[9];
  final channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color];
  final depths = {
    0: [1, 2, 4, 8, 16],
    2: [8, 16],
    3: [1, 2, 4, 8],
    4: [8, 16],
    6: [8, 16]
  };
  if (channels == null ||
      !depths[color]!.contains(depth) ||
      h[10] != 0 ||
      h[11] != 0 ||
      h[12] > 1 ||
      width > maxPngDimension ||
      height > maxPngDimension ||
      width * height > maxPngPixels) {
    throw const FormatException('unsupported or invalid PNG header');
  }
}

class _PngImageValidatorSink implements Sink<List<int>> {
  final List<int> _rowSizes;
  var _row = 0;
  var _offset = 0;

  _PngImageValidatorSink(
      int width, int height, int depth, int color, int interlace)
      : _rowSizes = _pngRowSizes(width, height, depth, color, interlace);

  @override
  void add(List<int> data) {
    var index = 0;
    while (index < data.length) {
      if (_row >= _rowSizes.length) {
        throw const FormatException('PNG image has trailing scanline data');
      }
      final rowSize = _rowSizes[_row];
      if (_offset == 0 && data[index] > 4) {
        throw const FormatException('invalid PNG filter type');
      }
      final take = (rowSize - _offset).clamp(1, data.length - index);
      _offset += take;
      index += take;
      if (_offset == rowSize) {
        _row++;
        _offset = 0;
      }
    }
  }

  @override
  void close() {}

  void finish() {
    if (_row != _rowSizes.length || _offset != 0) {
      throw const FormatException('PNG image data is truncated');
    }
  }
}

List<int> _pngRowSizes(
    int width, int height, int depth, int color, int interlace) {
  final channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color]!;
  final passes = interlace == 0
      ? const [
          [0, 0, 1, 1]
        ]
      : const [
          [0, 0, 8, 8],
          [4, 0, 8, 8],
          [0, 4, 4, 8],
          [2, 0, 4, 4],
          [0, 2, 2, 4],
          [1, 0, 2, 2],
          [0, 1, 1, 2],
        ];
  final rows = <int>[];
  for (final pass in passes) {
    final w = width <= pass[0] ? 0 : (width - pass[0] + pass[2] - 1) ~/ pass[2];
    final count =
        height <= pass[1] ? 0 : (height - pass[1] + pass[3] - 1) ~/ pass[3];
    if (w == 0) continue;
    final rowBytes = (w * channels * depth + 7) ~/ 8;
    for (var y = 0; y < count; y++) {
      rows.add(rowBytes + 1);
    }
  }
  return rows;
}

/// 从 PNG 文本块按 ccv3 > chara > ccv2 优先级还原角色卡 JSON。
Map<String, dynamic> readPngCard(Uint8List png) {
  return normalizeCard(
      jsonDecode(readPngCardJson(png)) as Map<String, dynamic>);
}

String readPngCardJson(Uint8List png, {bool requireImage = false}) {
  final chunks = _readPngTextChunks(png, requireImage: requireImage);
  for (final key in ['ccv3', 'chara', 'ccv2']) {
    final chunk = chunks[key];
    if (chunk != null) {
      final decoded = base64.decode(chunk);
      if (decoded.length > maxEmbeddedCardJsonBytes) {
        throw const FormatException('character metadata too large');
      }
      final raw = utf8.decode(decoded);
      if (jsonDecode(raw) is! Map<String, dynamic>) {
        throw const FormatException('character metadata must be an object');
      }
      return raw;
    }
  }
  throw FormatException(
      'no character metadata found in PNG (chunks: ${chunks.keys.toList()})');
}

/// Whether a card's fields live in its `data` object rather than at the top.
///
/// SillyTavern writes V2/V3 cards with the real fields in `data` and an older
/// V1 copy of a few fields at the top level. The spec makes `data`
/// authoritative, so a V2/V3 card whose `data` carries a name is read from
/// `data`; the top-level copy has no greetings, system prompt or book.
/// Cards without that spec keep the older rule: unwrap `data` only when the
/// top level has neither a name nor a description.
bool cardFieldsInDataLayer(Map<dynamic, dynamic> raw) {
  final data = raw['data'];
  if (data is! Map) return false;
  final spec = raw['spec'];
  if ((spec == 'chara_card_v2' || spec == 'chara_card_v3') &&
      data['name'] is String) {
    return true;
  }
  return raw['name'] == null && raw['description'] == null;
}

/// 对齐 V2/V3 常见字段，补全 spec 标记。
Map<String, dynamic> normalizeCard(Map<String, dynamic> raw) {
  var out = Map<String, dynamic>.from(raw);
  // V2/V3 cards keep their fields in `data` (see [cardFieldsInDataLayer]).
  // The top-level V1 copy and export bookkeeping are dropped; the original
  // JSON stays in the card archive.
  if (cardFieldsInDataLayer(raw)) {
    out = Map<String, dynamic>.from(raw['data'] as Map);
    // spec/spec_version sit outside `data`; restore them so a V3 card is not
    // downgraded to the v2 default below.
    for (final key in const ['spec', 'spec_version']) {
      final outer = raw[key];
      if (outer != null && !out.containsKey(key)) out[key] = outer;
    }
  }
  if (!out.containsKey('spec')) {
    out['spec'] = 'chara_card_v2';
  }
  // 导入空名清洗（DESIGN 附录 A-17）：null/空白统一回落 'Unnamed'，与
  // createCard 的 null 兜底同口径——下游「会话自动命名」才不会拿到空名。
  final name = out['name']?.toString() ?? '';
  if (name.trim().isEmpty) {
    out['name'] = 'Unnamed';
  }
  return out;
}
