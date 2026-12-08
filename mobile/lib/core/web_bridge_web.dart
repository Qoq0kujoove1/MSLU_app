// Веб: функции window.msluWeb из web/index.html.
import 'dart:js_interop';

@JS('msluWeb.bioAvailable')
external JSPromise<JSBoolean> _bioAvailable();
@JS('msluWeb.bioConfirm')
external JSPromise<JSBoolean> _bioConfirm(JSString name);
@JS('msluWeb.bioForget')
external void _bioForget();
@JS('msluWeb.reload')
external void _reload();

Future<bool> webBioAvailable() async {
  try { return (await _bioAvailable().toDart).toDart; } catch (_) { return false; }
}

Future<bool> webBioConfirm(String name) async {
  try { return (await _bioConfirm(name.toJS).toDart).toDart; } catch (_) { return false; }
}

void webBioForget() { try { _bioForget(); } catch (_) {} }
void webReload() { try { _reload(); } catch (_) {} }
