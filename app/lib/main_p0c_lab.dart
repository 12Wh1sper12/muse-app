// Independent P0-c acceptance entry. Does not open or replace the user's DB.
import 'package:flutter/material.dart';

import 'application/p0c_lab_fixture.dart';
import 'ui/chat/p0c_lab_page.dart';
import 'ui/narrative/narrative_style.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final fixture = await P0cLabFixture.create();
  final style = NarrativeStyle.immersiveDefault();
  runApp(MaterialApp(
    title: 'muse P0-c acceptance',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: style.backgroundColor,
        colorScheme: ColorScheme.dark(
            primary: style.dialogueColor, surface: style.surfaceColor),
        textTheme: ThemeData.dark()
            .textTheme
            .apply(bodyColor: style.bodyColor, displayColor: style.bodyColor)),
    home: P0cLabPage(fixture: fixture),
  ));
}
