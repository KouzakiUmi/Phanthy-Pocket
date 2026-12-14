part of 'terminal_page.dart';

enum _EnterSource { action, edit, hardware, button }

/// Android IMEs can submit with an action, a committed line break or a key.
/// Use a single editor for software input and keep xterm in charge of the
/// hardware key map, selection and rendering.
final class _TerminalInput with TextInputClient {
  _TerminalInput(this.terminal, this.clearModifier, this.status) {
    focus.addListener(_focusChanged);
  }

  final Terminal terminal;
  final VoidCallback clearModifier;
  final ValueChanged<String> status;
  final focus = FocusNode(debugLabel: 'PTY');
  final selection = TerminalController();
  final scroll = ScrollController();
  final composing = ValueNotifier('');
  TextInputConnection? _connection;
  bool _enabled = false, _requested = false;
  Brightness appearance = Brightness.light;
  // A guard gives deleteSurroundingText something to remove without mirroring
  // command history or terminal passwords back to the keyboard.
  static const _guard = TextEditingValue(
    text: ' ',
    selection: TextSelection.collapsed(offset: 1),
  );
  TextEditingValue _value = _guard;
  _EnterSource? _lastEnter;
  Timer? _echo;

  void configure(bool active, Brightness brightness) {
    appearance = brightness;
    if (_enabled == active) return;
    _enabled = active;
    if (!active) _detach();
  }

  void dispose() {
    _enabled = false;
    focus.removeListener(_focusChanged);
    _detach();
    focus.dispose();
    selection.dispose();
    composing.dispose();
    scroll.dispose();
  }

  void _focusChanged() {
    if (!focus.hasFocus) {
      _detach();
    } else if (_requested) {
      show();
    }
  }

  void show() {
    if (!_enabled) return;
    _requested = true;
    if (!focus.hasFocus) {
      focus.requestFocus();
      return;
    }
    if (_connection?.attached != true) {
      _connection = TextInput.attach(
        this,
        TextInputConfiguration(
          inputAction: TextInputAction.newline,
          inputType: TextInputType.multiline,
          keyboardAppearance: appearance,
          autocorrect: false,
          enableIMEPersonalizedLearning: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
        ),
      );
      _reset();
    }
    _connection!.show();
  }

  void _detach() {
    _echo?.cancel();
    if (_connection?.attached == true) _connection!.close();
    connectionClosed();
  }

  @override
  void connectionClosed() {
    _connection = null;
    _requested = false;
    composing.value = '';
    _value = _guard;
  }

  void _reset() {
    _value = _guard;
    composing.value = '';
    if (_connection?.attached == true) _connection!.setEditingState(_guard);
  }

  void _bottom() {
    if (scroll.hasClients &&
        scroll.position.hasContentDimensions &&
        scroll.offset < scroll.position.maxScrollExtent) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
    }
  }

  // A few keyboards report the same enter via two different Android paths.
  // Accept repeated presses from one path and always honor the explicit key.
  void enter(_EnterSource source) {
    if (!_enabled) return;
    if (source != _EnterSource.button &&
        _echo?.isActive == true &&
        _lastEnter != source &&
        composing.value.isEmpty)
      return;
    flush();
    clearModifier();
    terminal.textInput('\r');
    _bottom();
    _lastEnter = source;
    _echo?.cancel();
    _echo = Timer(const Duration(milliseconds: 85), () => _lastEnter = null);
  }

  void flush() {
    _echo?.cancel();
    if (composing.value.isEmpty) return;
    final text = _value.text;
    _reset();
    _commit(text, allowEnter: false);
  }

  void _commit(String value, {bool allowEnter = true}) {
    final text = value.startsWith(_guard.text) ? value.substring(1) : value;
    if (text == '\n' || text == '\r' || text == '\r\n') {
      if (allowEnter) enter(_EnterSource.edit);
    } else if (text.isNotEmpty) {
      _echo?.cancel();
      if (_controls.hasMatch(text)) {
        _pasteText(text);
      } else {
        terminal.textInput(text);
      }
      _bottom();
    }
  }

  @override
  void updateEditingValue(TextEditingValue value) {
    if (!_enabled || _connection?.attached != true) return;
    _value = value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) {
      composing.value = value.composing.textInside(value.text);
      return;
    }
    _reset();
    if (value.text.isEmpty) {
      _echo?.cancel();
      terminal.keyInput(TerminalKey.backspace);
      _bottom();
    } else {
      _commit(value.text);
    }
  }

  @override
  void performAction(TextInputAction action) {
    if (_connection?.attached != true) return;
    if (const {
      TextInputAction.newline,
      TextInputAction.done,
      TextInputAction.send,
      TextInputAction.go,
    }.contains(action)) {
      enter(_EnterSource.action);
    }
  }

  KeyEventResult hardware(FocusNode node, KeyEvent event) {
    if (!_enabled || composing.value.isNotEmpty) {
      // The IME must resolve the candidate before a physical key goes to PTY.
      return KeyEventResult.skipRemainingHandlers;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) enter(_EnterSource.hardware);
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    if ((key == LogicalKeyboardKey.keyV &&
            (keys.isControlPressed || keys.isMetaPressed)) ||
        (key == LogicalKeyboardKey.insert && keys.isShiftPressed)) {
      if (event is KeyDownEvent) unawaited(paste());
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) _echo?.cancel();
    return KeyEventResult.ignored;
  }

  void interrupt() {
    if (!_enabled) return;
    _reset();
    clearModifier();
    terminal.textInput('\x03');
    _bottom();
  }

  Future<void> copy() async {
    final range = selection.selection;
    if (range == null) return status('先长按终端文字并拖动选择');
    try {
      await Clipboard.setData(
        ClipboardData(text: terminal.buffer.getText(range)),
      );
      if (!_enabled) return;
      selection.clearSelection();
      status('已复制所选文字');
    } on PlatformException {
      if (_enabled) status('无法复制，请重试');
    }
  }

  // A paste must not inject Enter, a control shortcut, or a bracket terminator.
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]+');
  void _pasteText(String raw) {
    final safe = raw.replaceAll(_controls, ' ');
    if (raw != safe) status('换行和控制字符已替换为空格，请检查后再回车');
    if (safe.trim().isEmpty) return;
    _echo?.cancel();
    clearModifier();
    terminal.paste(safe);
    _bottom();
  }

  Future<void> paste() async {
    if (!_enabled) return;
    try {
      final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!_enabled) return;
      if (value == null || value.isEmpty) return status('剪贴板里没有文字');
      flush();
      _pasteText(value);
    } on PlatformException {
      if (_enabled) status('暂时无法读取剪贴板');
    }
  }

  @override
  TextEditingValue get currentTextEditingValue => _value;
  @override
  AutofillScope? get currentAutofillScope => null;
  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}
  @override
  void showAutocorrectionPromptRect(int start, int end) {}
  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}
}
