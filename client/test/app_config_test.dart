import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cauce_stream/config/constants.dart';

/// `AppConfig.fullScreen` decide el arranque a pantalla completa del
/// kiosk de escritorio: solo `true` (mayúsculas irrelevantes) activa el
/// modo; cualquier otro contenido lo apaga. El resto de getters de
/// `AppConfig` ya se cubren/usen en otros tests con el `.env` real.
void main() {
  group('AppConfig.fullScreen (CAUCE_FULLSCREEN)', () {
    test('ausente → false (ventana normal)', () {
      dotenv.testLoad(fileInput: '');
      expect(AppConfig.fullScreen, isFalse);
    });

    test('true → true', () {
      dotenv.testLoad(fileInput: 'CAUCE_FULLSCREEN=true');
      expect(AppConfig.fullScreen, isTrue);
    });

    test('TRUE (mayúsculas y espacios) → true', () {
      dotenv.testLoad(fileInput: 'CAUCE_FULLSCREEN=  TRUE  ');
      expect(AppConfig.fullScreen, isTrue);
    });

    test('false o basura → false', () {
      dotenv.testLoad(fileInput: 'CAUCE_FULLSCREEN=false');
      expect(AppConfig.fullScreen, isFalse);
      dotenv.testLoad(fileInput: 'CAUCE_FULLSCREEN=1');
      expect(AppConfig.fullScreen, isFalse);
    });
  });
}
