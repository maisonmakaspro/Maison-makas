import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web (kasadaki PC): yeni randevu ya da iptal gelince kısa bir zil sesi çalar.
///
/// Ses dosyası gerekmez; tarayıcının kendi ses motoruyla üretilir. Tarayıcılar, sayfada hiç tıklama
/// olmadan ses çalmaya izin vermez: uygulamayı açtıktan sonra ekrana bir kez tıklamak yeter.
class MaisonSes {
  const MaisonSes._();

  static web.AudioContext? _baglam;
  static bool _dinleniyor = false;

  static web.AudioContext? _al() {
    try {
      return _baglam ??= web.AudioContext();
    } catch (_) {
      return null;
    }
  }

  static void _ac() {
    try {
      final web.AudioContext? baglam = _al();
      if (baglam != null && baglam.state != 'running') {
        baglam.resume();
      }
    } catch (_) {
      // Ses motoru açılamazsa randevu akışı etkilenmesin.
    }
  }

  /// İlk tıklama ya da tuş basışında ses motorunu açar. Bir kez çağrılması yeter.
  static void hazirla() {
    if (_dinleniyor) {
      return;
    }
    _dinleniyor = true;
    _al();
    web.window.addEventListener('pointerdown', ((web.Event _) => _ac()).toJS);
    web.window.addEventListener('keydown', ((web.Event _) => _ac()).toJS);
  }

  /// Yeni randevu zili: iki notalık kısa bir melodi, iki kez.
  static void cal() {
    try {
      final web.AudioContext? baglam = _al();
      if (baglam == null) {
        return;
      }
      _ac();
      final double t = baglam.currentTime + 0.05;
      for (int tekrar = 0; tekrar < 2; tekrar++) {
        final double basla = t + tekrar * 1.0;
        _nota(baglam, 880.0, basla, 0.45);
        _nota(baglam, 1318.5, basla + 0.22, 0.6);
      }
    } catch (_) {
      // Ses çalınamazsa sessizce geçilir.
    }
  }

  static void _nota(web.AudioContext baglam, double frekans, double basla, double sure) {
    final web.OscillatorNode osilator = baglam.createOscillator();
    final web.GainNode kazanc = baglam.createGain();
    osilator.type = 'sine';
    osilator.frequency.value = frekans;
    kazanc.gain.setValueAtTime(0.0001, basla);
    kazanc.gain.linearRampToValueAtTime(0.45, basla + 0.02);
    kazanc.gain.exponentialRampToValueAtTime(0.0001, basla + sure);
    osilator.connect(kazanc);
    kazanc.connect(baglam.destination);
    osilator.start(basla);
    osilator.stop(basla + sure + 0.05);
  }
}
