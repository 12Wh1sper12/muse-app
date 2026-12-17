/// Which message blocks are web pages (front-end cards).
///
/// A front-end card usually has a display-only regex script that turns a tag
/// in the reply into a whole HTML page inside a code fence. A fenced block
/// whose text has a document-level tag (`<!DOCTYPE html>`, `<html>`, `<head>`
/// or `<body>`) is such a page; any other fenced HTML stays a code block.
///
/// Pure Dart: no Flutter import.
library;

final _documentTag = RegExp(
  r'<(?:!doctype\s+html|/?html[\s>]|head[\s>]|body[\s>/])',
  caseSensitive: false,
);

/// Whether the text of a fenced code block is a web page.
bool isWebPageSource(String code) => _documentTag.hasMatch(code);
