import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter/widgets.dart' show WidgetsBinding;

const _fontFiles = {
  'Noto Sans': 'NotoSans',
  'Noto Sans Arabic': 'NotoSansArabic',
  'Noto Sans Hebrew': 'NotoSansHebrew',
  'Noto Sans Devanagari': 'NotoSansDevanagari',
  'Noto Sans Bengali': 'NotoSansBengali',
  'Noto Sans Tamil': 'NotoSansTamil',
  'Noto Sans Thai': 'NotoSansThai',
  'Noto Sans Georgian': 'NotoSansGeorgian',
  'Noto Sans Armenian': 'NotoSansArmenian',
  'Noto Sans Ethiopic': 'NotoSansEthiopic',
  'Noto Sans Gujarati': 'NotoSansGujarati',
  'Noto Sans Kannada': 'NotoSansKannada',
  'Noto Sans Malayalam': 'NotoSansMalayalam',
  'Noto Sans Telugu': 'NotoSansTelugu',
  'Noto Sans Myanmar': 'NotoSansMyanmar',
  'Noto Sans Khmer': 'NotoSansKhmer',
  'Noto Sans Sinhala': 'NotoSansSinhala',
  'Noto Sans Lao': 'NotoSansLao',
  'Easy CJK Fallback': 'EasyCjkFallback',
  'Easy Color Emoji': 'EasyColorEmoji',
  'Noto Sans Symbols 2': 'NotoSansSymbols2',
};

final webFallbackFontFamilies = List<String>.unmodifiable(_fontFiles.keys);

void scheduleWebFallbackFonts() {
  if (!kIsWeb) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Timer.run(() => unawaited(_loadFonts()));
  });
}

Future<void> _loadFonts() async {
  final pending = Queue.of(_fontFiles.entries);

  Future<void> loadPending() async {
    while (pending.isNotEmpty) {
      final font = pending.removeFirst();
      try {
        final loader = FontLoader(font.key)
          ..addFont(
            rootBundle.load('assets/fonts/fallback/${font.value}.woff2'),
          );
        // FontLoader tells Flutter to re-layout text when a family registers.
        await loader.load();
      } on Object {
        // An unavailable asset must leave other fonts and editing usable.
      }
    }
  }

  // Keep fallback downloads bounded while the rest of the app starts.
  await Future.wait([loadPending(), loadPending(), loadPending()]);
}
