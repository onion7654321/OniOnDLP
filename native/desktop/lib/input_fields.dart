import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SettingsTextField extends StatefulWidget {
  const SettingsTextField({
    required this.initialValue,
    required this.onSubmit,
    this.hintText,
    this.keyboardType,
    this.inputFormatters,
    super.key,
  });

  final String initialValue;
  final ValueChanged<String> onSubmit;
  final String? hintText;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<SettingsTextField> createState() => _SettingsTextFieldState();
}

class _SettingsTextFieldState extends State<SettingsTextField> {
  late final TextEditingController _controller;
  late String _lastSubmitted;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _lastSubmitted = widget.initialValue.trim();
    _focus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant SettingsTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue == widget.initialValue) return;
    // Don't overwrite a draft or a more recent submission while saving.
    if (_controller.text == oldWidget.initialValue ||
        _controller.text.trim() == widget.initialValue.trim()) {
      _controller.text = widget.initialValue;
      _lastSubmitted = widget.initialValue.trim();
    } else if (!_focus.hasFocus &&
        _controller.text.trim() == _lastSubmitted &&
        _lastSubmitted == oldWidget.initialValue.trim()) {
      _controller.text = widget.initialValue;
      _lastSubmitted = widget.initialValue.trim();
    }
  }

  void _onFocusChange() {
    if (!_focus.hasFocus) _submit();
  }

  void _submit({bool deferred = false}) {
    final text = _controller.text.trim();
    if (text == _lastSubmitted) return;
    _lastSubmitted = text;
    final callback = widget.onSubmit;
    if (deferred) {
      // A tab switch or list recycle can dispose the field before blur.
      unawaited(Future<void>.microtask(() => callback(text)));
    } else {
      callback(text);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _submit(deferred: true);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    keyboardType: widget.keyboardType,
    inputFormatters: widget.inputFormatters,
    style: const TextStyle(fontSize: 14),
    decoration: InputDecoration(
      hintText: widget.hintText,
      contentPadding: const EdgeInsets.all(15),
    ),
    onTapOutside: (_) => _focus.unfocus(),
    onSubmitted: (_) => _submit(),
  );
}

class CutTextField extends StatefulWidget {
  const CutTextField({
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.hintText,
    super.key,
  });

  final String value;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final String hintText;

  @override
  State<CutTextField> createState() => _CutTextFieldState();
}

class _CutTextFieldState extends State<CutTextField> {
  late final _controller = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(covariant CutTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _controller.text != widget.value) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    enabled: widget.enabled,
    onChanged: widget.onChanged,
    decoration: InputDecoration(hintText: widget.hintText),
  );
}
