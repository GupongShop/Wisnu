/// Konfigurasi server AI (API enrai). Key tertanam di aplikasi, tidak ada input key di UI.
/// Bisa ditimpa saat build: flutter build apk --dart-define=ENRAI_API_KEY=sk-enrai-...
class AppConfig {
  static const baseUrl = String.fromEnvironment('ENRAI_BASE_URL', defaultValue: 'https://enrai.web.id/v1');
  static const apiKey = String.fromEnvironment(
    'ENRAI_API_KEY',
    defaultValue: 'sk-enrai-m86e7J5bA3eUsxCCAmBkBPNq5hZX8XdDpmzcHqWx',
  );

  /// Model cadangan bila daftar dari server belum bisa dimuat.
  static const fallbackModels = ['Chatgpt', 'Deepseek', 'GLM'];
  static const defaultModel = 'Chatgpt';
}
