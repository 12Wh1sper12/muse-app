import 'package:flutter/material.dart';
import '../../api.dart';
import 'bookshelf_candidate_page.dart';
import 'library_navigation.dart';

/// Approved bookshelf layout, using the production API and existing navigation.
/// No acceptance database or fixture is imported into this route.
class BookshelfPage extends StatelessWidget {
  final ApiClient api;
  final LibraryNavigation navigation;
  const BookshelfPage({super.key, required this.api, required this.navigation});
  @override
  Widget build(BuildContext context) => BookshelfCandidatePage(
      api: api, navigation: navigation, production: true);
}
