import 'package:flutter/services.dart';

bool isModifierOnlyKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.control ||
      key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight ||
      key == LogicalKeyboardKey.shift ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight ||
      key == LogicalKeyboardKey.alt ||
      key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight ||
      key == LogicalKeyboardKey.meta ||
      key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight ||
      key == LogicalKeyboardKey.superKey ||
      key == LogicalKeyboardKey.capsLock ||
      key == LogicalKeyboardKey.numLock ||
      key == LogicalKeyboardKey.scrollLock;
}

String? canonicalBaseKeyName(LogicalKeyboardKey key) {
  if (key.keyId >= LogicalKeyboardKey.keyA.keyId &&
      key.keyId <= LogicalKeyboardKey.keyZ.keyId) {
    final letter = String.fromCharCode(key.keyId).toUpperCase();
    return 'Key$letter';
  }
  if (key.keyId >= LogicalKeyboardKey.digit0.keyId &&
      key.keyId <= LogicalKeyboardKey.digit9.keyId) {
    final digit = String.fromCharCode(key.keyId);
    return 'Digit$digit';
  }

  return _specialKeyMap[key];
}

final Map<LogicalKeyboardKey, String> _specialKeyMap = {
  LogicalKeyboardKey.space: 'Space',
  LogicalKeyboardKey.arrowRight: 'ArrowRight',
  LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
  LogicalKeyboardKey.arrowUp: 'ArrowUp',
  LogicalKeyboardKey.arrowDown: 'ArrowDown',
  LogicalKeyboardKey.period: 'Period',
  LogicalKeyboardKey.comma: 'Comma',
  LogicalKeyboardKey.bracketRight: 'BracketRight',
  LogicalKeyboardKey.bracketLeft: 'BracketLeft',
  LogicalKeyboardKey.slash: 'Slash',
  LogicalKeyboardKey.backslash: 'Backslash',
  LogicalKeyboardKey.minus: 'Minus',
  LogicalKeyboardKey.equal: 'Equal',
  LogicalKeyboardKey.semicolon: 'Semicolon',
  LogicalKeyboardKey.quote: 'Quote',
  LogicalKeyboardKey.backquote: 'Backquote',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.numpadEnter: 'Enter',
  LogicalKeyboardKey.tab: 'Tab',
  LogicalKeyboardKey.backspace: 'Backspace',
  LogicalKeyboardKey.delete: 'Delete',
  LogicalKeyboardKey.home: 'Home',
  LogicalKeyboardKey.end: 'End',
  LogicalKeyboardKey.pageUp: 'PageUp',
  LogicalKeyboardKey.pageDown: 'PageDown',
  LogicalKeyboardKey.f1: 'F1',
  LogicalKeyboardKey.f2: 'F2',
  LogicalKeyboardKey.f3: 'F3',
  LogicalKeyboardKey.f4: 'F4',
  LogicalKeyboardKey.f5: 'F5',
  LogicalKeyboardKey.f6: 'F6',
  LogicalKeyboardKey.f7: 'F7',
  LogicalKeyboardKey.f8: 'F8',
  LogicalKeyboardKey.f9: 'F9',
  LogicalKeyboardKey.f10: 'F10',
  LogicalKeyboardKey.f11: 'F11',
  LogicalKeyboardKey.f12: 'F12',
};

String? canonicalizeKeyCombo(LogicalKeyboardKey key) {
  if (isModifierOnlyKey(key)) return null;
  final base = canonicalBaseKeyName(key);
  if (base == null) return null;

  final hw = HardwareKeyboard.instance;
  final parts = <String>[];
  if (hw.isControlPressed) parts.add('Ctrl');
  if (hw.isAltPressed) parts.add('Alt');
  if (hw.isShiftPressed) parts.add('Shift');
  if (hw.isMetaPressed) parts.add('Meta');
  parts.add(base);
  return parts.join('+');
}
