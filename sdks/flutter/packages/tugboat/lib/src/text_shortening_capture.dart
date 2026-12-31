import 'package:flutter/widgets.dart';

/// Whether one edit from [before] to [after] characters is recorded: it
/// emptied the field, or removed at least half of it and more than one
/// character.
bool tugboatIsTextShortening(int before, int after) {
  final removed = before - after;
  if (removed <= 0) return false;
  return after == 0 || (removed > 1 && removed * 2 >= before);
}

/// Reports edits that empty a text field or remove a large share of it.
///
/// A field is watched from the first time it holds primary focus until it is
/// unmounted, so a clear button that takes the focus is still seen. Only
/// lengths are reported. Password fields are not watched at all: the length of
/// a password is a hint to it.
class TextShorteningCapture {
  TextShorteningCapture({required this.onShortened});

  /// Lengths count characters as the user sees them (grapheme clusters).
  final void Function(
    EditableTextState field,
    int lengthBefore,
    int lengthAfter,
  )
  onShortened;

  final Map<EditableTextState, _WatchedField> _fields = {};
  bool _installed = false;

  void install() {
    if (_installed) return;
    _installed = true;
    FocusManager.instance.addListener(_handleFocusChange);
    _handleFocusChange();
  }

  void dispose() {
    if (_installed) FocusManager.instance.removeListener(_handleFocusChange);
    _installed = false;
    for (final field in _fields.values) {
      field.stop();
    }
    _fields.clear();
  }

  void _handleFocusChange() {
    try {
      _dropUnmounted();
      final field = _editableTextOf(FocusManager.instance.primaryFocus);
      if (field == null) return;
      final watched = _fields[field];
      // The host may have given the field another controller since.
      if (watched != null &&
          identical(watched.controller, field.widget.controller)) {
        return;
      }
      watched?.stop();
      _fields[field] = _WatchedField(field, onShortened);
    } catch (error, stackTrace) {
      // Capture must never interrupt the host's focus handling.
      debugPrint('[tugboat] text field capture failed: $error\n$stackTrace');
    }
  }

  void _dropUnmounted() => _fields.removeWhere((field, watched) {
    if (field.mounted) return false;
    watched.stop();
    return true;
  });

  static EditableTextState? _editableTextOf(FocusNode? node) {
    final context = node?.context;
    if (context == null || !context.mounted) return null;
    if (context is StatefulElement && context.state is EditableTextState) {
      return context.state as EditableTextState;
    }
    return context.findAncestorStateOfType<EditableTextState>();
  }
}

class _WatchedField {
  _WatchedField(this.field, this.onShortened)
    : controller = field.widget.controller,
      _last = field.widget.controller.value {
    controller.addListener(_onChange);
  }

  final EditableTextState field;
  final TextEditingController controller;
  final void Function(
    EditableTextState field,
    int lengthBefore,
    int lengthAfter,
  )
  onShortened;

  /// The controller's previous value, to compare lengths with. Never reported.
  TextEditingValue _last;
  bool _isPassword = false;

  void stop() => controller.removeListener(_onChange);

  void _onChange() {
    try {
      if (!field.mounted) {
        stop();
        return;
      }
      final before = _last;
      final after = _last = controller.value;
      // Sticky: "show password" turns obscureText off on the same field.
      _isPassword = _isPassword || _isPasswordField(field.widget);
      if (_isPassword || after.text.length >= before.text.length) return;
      if (_replacedComposingText(before, after.text)) return;
      final lengthBefore = before.text.characters.length;
      final lengthAfter = after.text.characters.length;
      if (tugboatIsTextShortening(lengthBefore, lengthAfter)) {
        onShortened(field, lengthBefore, lengthAfter);
      }
    } catch (error, stackTrace) {
      debugPrint('[tugboat] text field capture failed: $error\n$stackTrace');
    }
  }

  static bool _isPasswordField(EditableText widget) =>
      widget.obscureText ||
      widget.keyboardType == TextInputType.visiblePassword ||
      (widget.autofillHints?.any(
            (hint) =>
                hint == AutofillHints.password ||
                hint == AutofillHints.newPassword,
          ) ??
          false);

  /// The keyboard converted what was being composed into something shorter,
  /// such as `nihao` into two Chinese characters. Nothing was deleted.
  static bool _replacedComposingText(TextEditingValue before, String after) {
    if (!before.isComposingRangeValid || before.composing.isCollapsed) {
      return false;
    }
    final prefix = before.composing.textBefore(before.text);
    final suffix = before.composing.textAfter(before.text);
    return after.length > prefix.length + suffix.length &&
        after.startsWith(prefix) &&
        after.endsWith(suffix);
  }
}
