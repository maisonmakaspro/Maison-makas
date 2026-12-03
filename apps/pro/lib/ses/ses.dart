/// Yeni randevu geldiğinde çalan uyarı sesi.
///
/// Yalnız web sürümünde (kasadaki PC) çalışır; Android ve iOS'ta ses, sistem bildirimiyle gelir.
export 'ses_yok.dart' if (dart.library.js_interop) 'ses_web.dart';
