import 'package:flutter/material.dart';

import '../../api.dart';
import '../roster/card_portrait.dart';
import '../theme/muse_shell_tokens.dart';

/// What the person chose in [BookAddCharacterSheet].
sealed class BookAddCharacterChoice {
  const BookAddCharacterChoice();
}

/// A card from the character library.
class AddFromLibrary extends BookAddCharacterChoice {
  final String cardId;
  final String name;
  const AddFromLibrary(this.cardId, this.name);
}

/// Import a card file first; it goes into the library, then into the book.
class ImportIntoBook extends BookAddCharacterChoice {
  const ImportIntoBook();
}

/// 添加角色: every character comes from the character library. Pick one
/// there, or import a file (which is saved to the library too). Pops with
/// a [BookAddCharacterChoice]; the book page does the copying.
class BookAddCharacterSheet extends StatefulWidget {
  final ApiClient api;

  /// Library cards already in the book.
  final Set<String> inBook;

  /// What the work is called (书 or 副本), and the prefix of the keys.
  final String noun, keyPrefix;

  const BookAddCharacterSheet({
    super.key,
    required this.api,
    required this.inBook,
    this.noun = '书',
    this.keyPrefix = 'book',
  });

  @override
  State<BookAddCharacterSheet> createState() => _BookAddCharacterSheetState();
}

class _BookAddCharacterSheetState extends State<BookAddCharacterSheet> {
  late final Future<List<GameCardSummary>> _cards = widget.api.listGameCards();
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final height = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('添加角色',
                        style:
                            MuseShellType.title.copyWith(color: palette.ink)),
                  ),
                  TextButton.icon(
                    key: Key('${widget.keyPrefix}-add-import'),
                    onPressed: () => Navigator.of(context)
                        .pop<BookAddCharacterChoice>(const ImportIntoBook()),
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: const Text('导入角色卡'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('从角色库选一张。${widget.noun}里放的是复制品，改了不影响角色库。',
                  style: MuseShellType.label.copyWith(color: palette.ink2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: TextField(
                key: Key('${widget.keyPrefix}-add-search'),
                controller: _query,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: '搜索角色',
                  prefixIcon: Icon(Icons.search, size: 18),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<GameCardSummary>>(
                future: _cards,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: Text('角色库没能读出来。',
                          style: MuseShellType.label
                              .copyWith(color: palette.danger)),
                    );
                  }
                  final cards = snapshot.data;
                  if (cards == null) {
                    return const Center(
                        child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2)));
                  }
                  final q = _query.text.trim().toLowerCase();
                  final shown = [
                    for (final card in cards)
                      if (q.isEmpty ||
                          '${card.name}\n${card.description}'
                              .toLowerCase()
                              .contains(q))
                        card,
                  ];
                  if (cards.isEmpty) {
                    return Center(
                      child: Text('角色库还是空的，先导入一张角色卡。',
                          key: Key('${widget.keyPrefix}-add-empty'),
                          style: MuseShellType.label
                              .copyWith(color: palette.ink2)),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: shown.length,
                    itemBuilder: (context, index) {
                      final card = shown[index];
                      final added = widget.inBook.contains(card.id);
                      return ListTile(
                        key: Key('${widget.keyPrefix}-add-card-${card.id}'),
                        enabled: !added,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 20),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox.square(
                            dimension: 40,
                            child: CardArt(
                              api: widget.api,
                              name: card.name,
                              path: card.avatarPath,
                              maxDimension: 120,
                            ),
                          ),
                        ),
                        title: Text(card.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MuseShellType.body.copyWith(
                                color: added ? palette.ink3 : palette.ink)),
                        subtitle: card.description.trim().isEmpty
                            ? null
                            : Text(card.description.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MuseShellType.caption
                                    .copyWith(color: palette.ink3)),
                        trailing: added
                            ? Text('已在${widget.noun}里',
                                style: MuseShellType.caption
                                    .copyWith(color: palette.ink3))
                            : Icon(Icons.add, color: palette.accent),
                        onTap: () => Navigator.of(context)
                            .pop<BookAddCharacterChoice>(
                                AddFromLibrary(card.id, card.name)),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
