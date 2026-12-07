// 嵌入（向量记忆的底座）——翻译自 Python app/embed.py。
//
// LocalHashEmbedder：字符级 n-gram 的哈希技巧生成定长向量并 L2 归一化，
// 余弦相似度≈字符重叠度，足以演示检索闭环且可测。无第三方依赖（除 crypto）。
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

const int dim = 512;

/// 字符级 n-gram（与 Python _char_ngrams 一致）：
/// - 1-gram：所有非空白字符
/// - 2-gram：原始文本中 i..i+2 切片，要求首尾字符均非空白
List<String> charNgrams(String text, {int n = 2}) {
  final chars = text.split('').where((c) => c.trim().isNotEmpty).toList();
  final grams = List<String>.from(chars); // 1-gram
  if (n >= 2) {
    for (var i = 0; i < text.length - n + 1; i++) {
      final a = text[i];
      final b = text[i + n - 1];
      if (a.trim().isNotEmpty && b.trim().isNotEmpty) {
        grams.add(text.substring(i, i + n));
      }
    }
  }
  return grams;
}

/// 嵌入器抽象。
abstract class Embedder {
  final int dim;
  Embedder({this.dim = 512});

  List<double> embed(String text);
}

/// 字符级 n-gram 哈希技巧 + L2 归一化。
class LocalHashEmbedder extends Embedder {
  LocalHashEmbedder({super.dim = 512});

  @override
  List<double> embed(String text) {
    final vec = List<double>.filled(dim, 0.0);
    for (final g in charNgrams(text)) {
      vec[_md5ToIndex(g) % dim] += 1.0;
    }
    var norm = 0.0;
    for (final v in vec) {
      norm += v * v;
    }
    norm = sqrt(norm);
    if (norm > 0) {
      return vec.map((v) => v / norm).toList();
    }
    return vec;
  }

  /// Python `int(hashlib.md5(g.encode()).hexdigest(), 16) % 512` 的 Dart 对齐。
  ///
  /// ⚠️ 必须用 UTF-8 字节（Python str.encode() 默认 UTF-8）。若用 codeUnits
  /// （UTF-16），中文的 MD5 与 Python 完全不同，向量会漂移。
  /// 512 = 2^9，取模只依赖最低 9 位，即 MD5 输出（16 字节大端）的最后两个字节
  /// 的 bit0-7 + bit8。逐字节 fold 进 64 位 int 后低位字节保持不变，取模结果
  /// 与 Python 完全一致。
  int _md5ToIndex(String g) {
    final bytes = md5.convert(utf8.encode(g)).bytes;
    var value = 0;
    for (final b in bytes) {
      value = (value << 8) | b;
    }
    return value;
  }
}

/// 两者均已 L2 归一化时，点积即余弦。
double cosine(List<double> a, List<double> b) {
  // 维度不一致视为不匹配（避免 min 截断产生假相似，C5）
  if (a.length != b.length) return 0.0;
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}
