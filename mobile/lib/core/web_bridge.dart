// Мост к браузеру для веб-версии (iPhone через сайт): Face ID / Touch ID через WebAuthn и перезагрузка
// на новую версию. На телефонной сборке и в тестах — заглушка (web_bridge_stub.dart).
export 'web_bridge_stub.dart' if (dart.library.js_interop) 'web_bridge_web.dart';
