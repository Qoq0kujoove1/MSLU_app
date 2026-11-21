// Тесты рисуют настоящими шрифтами приложения (иначе тестовый шрифт шире и вёрстка не та).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (family, file) in [('Golos', 'assets/fonts/golos.ttf'), ('SourceSerif', 'assets/fonts/serif.ttf')]) {
    await (FontLoader(family)..addFont(rootBundle.load(file))).load();
  }
  await testMain();
}
