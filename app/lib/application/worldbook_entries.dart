/// Default lore entry data formerly constructed by the editor widget.
/// Field keys/defaults are engine input compatibility, not UI design.
Map<String, dynamic> newWorldbookEntry() => {
      'keys': <String>[],
      'content': '',
      'enabled': true,
      'order': 100,
      'position': 'after_char',
      'depth': 0,
      'selectiveLogic': 0,
      'selective': false,
      'secondary_keys': <String>[],
      'sticky': 0,
      'cooldown': 0,
      'delay': 0,
      'probability': 100,
      'preventRecursion': false,
      'constant': false,
      'match_mode': 'literal',
      'ignoreBudget': false,
      'scan_depth': 0,
    };

bool isPlaceholderEntry(Map<String, dynamic> entry) =>
    (entry['content'] ?? '').toString().contains('占位');
