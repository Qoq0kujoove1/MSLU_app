// Не веб: ничего из браузера нет.
Future<bool> webBioAvailable() async => false;
Future<bool> webBioConfirm(String name) async => false;
void webBioForget() {}
void webReload() {}
