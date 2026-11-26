import 'package:flutter/material.dart';

import 'session_store.dart';

/// Device-only appearance and introduction settings. No user data is stored here.
class EchoExperience extends ChangeNotifier {
  EchoExperience(this.store);
  final SessionStore store;
  static const _key = 'echo.appearance.v1';
  static const _dataKey = 'echo.data-saver.v1';
  static const _autoplayKey = 'echo.autoplay.v1';
  static const _languageKey = "echo.language.v1";
  static const _introKey = 'echo.introduction.v1';

  ThemeMode theme = ThemeMode.system;
  String language = 'system';
  Locale? get locale => language == 'system' ? null : Locale(language);
  bool introduced = true, dataSaver = false, autoplay = true;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  Future<void> load() async {
    try {
      final values = await Future.wait([
        store.read(_key),
        store.read(_introKey),
        store.read(_dataKey),
        store.read(_autoplayKey),
        store.read(_languageKey),
      ]);
      if (_disposed) return;
      theme = ThemeMode.values.byName(values.first ?? ThemeMode.system.name);
      introduced = values[1] == 'done';
      dataSaver = values[2] == 'on';
      autoplay = values[3] != 'off';
      language = const ["en", "fr"].contains(values[4]) ? values[4]! : "system";
      notifyListeners();
    } catch (_) {
      // The app can open even when device storage is unavailable.
    }
  }

  void chooseLanguage(String value) {
    if (!const ['system', 'en', 'fr'].contains(value) || value == language)
      return;
    language = value;
    _save(_languageKey, value);
  }

  void chooseTheme(ThemeMode value) {
    if (theme == value) return;
    theme = value;
    _save(_key, value.name);
  }

  void chooseDataSaver(bool value) {
    if (dataSaver == value) return;
    dataSaver = value;
    _save(_dataKey, value ? 'on' : 'off');
  }

  void chooseAutoplay(bool value) {
    if (autoplay == value) return;
    autoplay = value;
    _save(_autoplayKey, value ? 'on' : 'off');
  }

  void finishIntroduction() {
    if (introduced) return;
    introduced = true;
    _save(_introKey, 'done');
  }

  void _save(String key, String value) {
    notifyListeners();
    _writes = _writes.then((_) async {
      try {
        await store.write(key, value);
      } catch (_) {
        // Apply the choice for the current session.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
