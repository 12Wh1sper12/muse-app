import '../api.dart';
import 'worldbook_pinyin_data.dart';

final _readings = <int, String>{
  for (final group in worldbookPinyinGroups.entries)
    for (final rune in group.value.runes) rune: group.key,
};
String entryPinyin(String text) {
  final out = StringBuffer();
  for (final rune in text.toLowerCase().trim().runes) {
    out.write(_readings[rune] ?? String.fromCharCode(rune));
  }
  final key = out.toString();
  return RegExp(r'^[a-z]').hasMatch(key) ? key : '~$key';
}

class EntryListRow {
  final int index, group;
  final String title, content, keywords, sortKey;
  final bool enabled, compatible;
  EntryListRow._(this.index, this.group, this.title, this.content,
      this.keywords, this.enabled, this.compatible)
      : sortKey = entryPinyin(title);
  factory EntryListRow(WorldbookEntryDocument doc, int index) {
    Object? read(String key) {
      try {
        return doc.value(index, key);
      } catch (_) {
        return null;
      }
    }

    final title = (() {
      try {
        return doc.displayTitle(index);
      } catch (_) {
        return '未命名条目';
      }
    })();
    final content = read('content');
    final keys = read('keys') ?? read('key');
    final constant = read('constant');
    final resident =
        doc.loadMode == 'resident' || read('library_resident') == true;
    final compatible =
        !doc.editable || constant != null && constant is! bool || resident;
    final group = constant == true || resident
        ? 0
        : constant == false || constant == null
            ? 1
            : 2;
    return EntryListRow._(
        index,
        group,
        title,
        content is String ? content : '',
        keys is String
            ? keys
            : keys is List
                ? keys.whereType<String>().join(' ')
                : '',
        read('enabled') != false && read('enabled') != 0,
        compatible);
  }
  bool matches(String query) => '$title\n$content\n$keywords'
      .toLowerCase()
      .contains(query.trim().toLowerCase());
}

List<EntryListRow> entryListRows(WorldbookEntryDocument doc,
    [String query = '']) {
  final rows = [
    for (var i = 0; i < (doc.entryCount ?? 0); i++) EntryListRow(doc, i)
  ].where((r) => r.matches(query)).toList();
  rows.sort((a, b) {
    var c = a.group.compareTo(b.group);
    if (c == 0) c = a.sortKey.compareTo(b.sortKey);
    return c == 0 ? a.index.compareTo(b.index) : c;
  });
  return rows;
}
