import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
// Keep the SDK Material widgets until the preview moves to the standalone package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'core.dart';
import 'queue.dart';

part 'downloads.dart';
part 'preferences.dart';

const accent = Color(0xff079355);
const success = Color(0xff24b58d);
const danger = Color(0xfffa646f);
const darkBackground = Color(0xff171a1f);
const lightBackground = Color(0xfff4f6fb);

void main() => runApp(const OniOnDlp());

class OniOnDlp extends StatefulWidget {
  const OniOnDlp({super.key});

  @override
  State<OniOnDlp> createState() => _OniOnDlpState();
}

class _OniOnDlpState extends State<OniOnDlp> {
  final _core = Core();
  late final _queue = DownloadQueue(_core);
  final _links = TextEditingController();
  final _linkFocus = FocusNode();
  final _batchTypes = {'video', 'playlist', 'stream'};
  Timer? _linkTimer;
  Timer? _clipboardTimer;
  String? _lastClipboard;
  int _tab = 0;
  bool _linksCollapsed = false;
  bool _options = false;
  bool _batchAll = false;
  bool _openOnFinish = false;
  String _batchFormat = 'mp3';
  int _batchQuality = 320;
  List<Fields>? _history;
  Fields? _tools;
  int _historyPage = 0;
  int _historyRevision = 0;
  Future<void> _settingsWrite = Future.value();
  bool _hadWork = false;
  final _finishedFolders = <String>{};
  final _seenCompletions = <String>{};

  bool get _dark => _queue.settings['theme'] == 'dark';
  Color get _card => _dark ? const Color(0xff22262d) : Colors.white;
  Color get _border =>
      _dark ? const Color(0xff353c46) : const Color(0xffdbe2ef);
  Color get _muted => _dark ? const Color(0xffb9b9b9) : const Color(0xff68768d);
  Color get _editor =>
      _dark ? const Color(0xff2b3038) : const Color(0xfff3f3f3);

  @override
  void initState() {
    super.initState();
    _queue.addListener(_queueChanged);
    _linkFocus.addListener(_watchClipboard);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_loadSettings()),
    );
  }

  Future<void> _loadSettings() async {
    try {
      final settings = fields(await _core.request('settings'));
      if (mounted) _queue.setSettings(settings);
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  void _update(VoidCallback update) => setState(update);

  void _queueChanged() {
    if (!mounted) return;
    final work = _queue.hasWork;
    for (final item in _queue.items) {
      if (item.status == 'Completed' &&
          _seenCompletions.add(item.job!['id'] as String)) {
        _finishedFolders.add(item.outputFolder);
      }
    }
    if (_hadWork && !work) {
      if (_tab == 1) unawaited(_loadHistory());
      if (_openOnFinish && _finishedFolders.isNotEmpty) {
        unawaited(_openPath(_finishedFolders.last, directory: true));
      }
      _finishedFolders.clear();
    }
    _hadWork = work;
    setState(() {});
  }

  Future<void> _save(Fields patch) {
    _settingsWrite = _settingsWrite.then((_) async {
      if (!mounted) return;
      try {
        final value = await _core.request('save_settings', {'settings': patch});
        if (mounted) _queue.setSettings(fields(value));
      } catch (error) {
        if (mounted) _queue.report(error.toString(), error: true);
      }
    });
    return _settingsWrite;
  }

  void _watchClipboard() {
    _clipboardTimer?.cancel();
    if (!_linkFocus.hasFocus || _tab != 0) return;
    unawaited(_recordClipboard());
    _clipboardTimer = Timer.periodic(const Duration(milliseconds: 600), (
      _,
    ) async {
      try {
        final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (!mounted ||
            !_linkFocus.hasFocus ||
            _lastClipboard == null ||
            value == null ||
            value == _lastClipboard) {
          return;
        }
        _lastClipboard = value;
        final links = await _core.request('links', {'text': value}) as List;
        if (!mounted || !_linkFocus.hasFocus || _lastClipboard != value) return;
        final existing =
            await _core.request('links', {'text': _links.text}) as List;
        if (!mounted || !_linkFocus.hasFocus || _lastClipboard != value) return;
        final known = existing.map((row) => fields(row)['url']).toSet();
        final added = links
            .map((row) => fields(row)['url'] as String)
            .where((url) => !known.contains(url))
            .join('\n');
        if (added.isNotEmpty) _appendLinks(added);
      } catch (_) {
        // Manual paste works when the clipboard is temporarily unavailable.
      }
    });
  }

  Future<void> _recordClipboard() async {
    try {
      _lastClipboard =
          (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } on PlatformException {
      _lastClipboard = '';
    }
  }

  void _linksChanged(String text) {
    _linkTimer?.cancel();
    _linkTimer = Timer(const Duration(milliseconds: 320), () {
      unawaited(_queue.updateLinks(text));
    });
  }

  void _appendLinks(String text) {
    if (text.trim().isEmpty) return;
    _links.text = [
      if (_links.text.trim().isNotEmpty) _links.text.trimRight(),
      text.trim(),
    ].join('\n');
    _links.selection = TextSelection.collapsed(offset: _links.text.length);
    _linksChanged(_links.text);
  }

  Future<void> _importTxt() async {
    try {
      final selected = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: 'Text files',
            extensions: const ['txt'],
            uniformTypeIdentifiers: const ['public.plain-text'],
          ),
        ],
      );
      if (selected != null) {
        final text = await selected.readAsString();
        if (mounted) _appendLinks(text);
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  Future<void> _openPath(String path, {required bool directory}) async {
    try {
      if (path.isEmpty ||
          (directory
              ? !await Directory(path).exists()
              : !await File(path).exists())) {
        throw const CoreError('The download no longer exists.');
      }
      if (!await launchUrl(
        Uri.file(path),
        mode: LaunchMode.externalApplication,
      )) {
        throw const CoreError('Could not open the download.');
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  Future<void> _openPreview(MediaItem item) async {
    final file = _existing(item.files);
    if (file != null) {
      await _openPath(file, directory: false);
      return;
    }
    final url = Uri.tryParse(item.playback);
    if (url == null || !['http', 'https'].contains(url.scheme)) return;
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw const CoreError('Could not open preview.');
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  String? _existing(List<String> files) {
    for (final file in files) {
      if (File(file).existsSync()) return file;
    }
    return null;
  }

  Future<String?> _folder() async {
    final current = _queue.settings['download_dir'] as String? ?? '';
    if (current.isEmpty || _queue.settings['ask_folder'] == true) {
      return getDirectoryPath(
        initialDirectory: current.isEmpty ? null : current,
      );
    }
    return current;
  }

  Future<void> _start(
    MediaItem item,
    int quality, {
    bool replace = false,
  }) async {
    try {
      final folder = replace
          ? (item.job?['folder'] as String?)
          : await _folder();
      if (folder != null && mounted) {
        _queue.enqueue(item, folder, item.format, quality, replace: replace);
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  Future<void> _startBatch() async {
    final selected = _queue.items
        .where(
          (item) =>
              item.downloadable &&
              _batchTypes.contains(item.mode) &&
              item.availableFormats.contains(_batchFormat),
        )
        .toList();
    if (selected.isEmpty) {
      _queue.report('No matching items can use this format.', error: true);
      return;
    }
    try {
      final folder = await _folder();
      if (!mounted || folder == null) return;
      final format = _batchFormat;
      final quality = _batchQuality;
      for (final item in selected) {
        _queue.enqueue(item, folder, format, quality);
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  Future<bool> _confirm(
    BuildContext context,
    String title,
    String message,
    String action,
  ) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('No'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _selectTab(int index) {
    if (index == _tab) return;
    _linkFocus.unfocus();
    setState(() => _tab = index);
    if (index == 1) unawaited(_loadHistory());
    if (index == 2) unawaited(_loadTools());
  }

  Future<void> _loadHistory() async {
    final revision = ++_historyRevision;
    try {
      final rows =
          await _core.request('history', {'offset': _historyPage * 100})
              as List;
      if (!mounted || revision != _historyRevision) return;
      if (rows.isEmpty && _historyPage > 0) {
        setState(() => _historyPage--);
        await _loadHistory();
        return;
      }
      setState(() => _history = rows.map(fields).toList());
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  Future<void> _loadTools() async {
    try {
      final tools = fields(await _core.request('tools'));
      if (mounted) setState(() => _tools = tools);
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  @override
  void dispose() {
    _linkTimer?.cancel();
    _clipboardTimer?.cancel();
    _queue.removeListener(_queueChanged);
    _queue.dispose();
    _linkFocus.dispose();
    _links.dispose();
    super.dispose();
  }

  ThemeData _theme() {
    final brightness = _dark ? Brightness.dark : Brightness.light;
    return ThemeData(
      brightness: brightness,
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: brightness,
      ).copyWith(primary: accent, onPrimary: Colors.white, surface: _card),
      fontFamily: 'Inter',
      scaffoldBackgroundColor: _dark ? darkBackground : lightBackground,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _box(Widget child, {double padding = 16}) => Container(
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: _border),
    ),
    padding: EdgeInsets.all(padding),
    child: child,
  );

  Widget _label(String label) => Text(
    label,
    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'OniOnDLP',
    debugShowCheckedModeBanner: false,
    theme: _theme(),
    home: Builder(
      builder: (context) => Scaffold(
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 14, 28, 14),
              child: Row(
                children: [
                  Image.asset(
                    _dark
                        ? 'assets/header-dark.png'
                        : 'assets/header-light.png',
                    width: 211,
                    height: 52,
                    fit: BoxFit.contain,
                  ),
                  const Spacer(),
                  for (final (index, name) in [
                    'Downloads',
                    'History',
                    'Settings',
                  ].indexed)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: FilledButton(
                        onPressed: () => _selectTab(index),
                        style: FilledButton.styleFrom(
                          backgroundColor: index == _tab ? accent : _card,
                          foregroundColor: index == _tab
                              ? Colors.white
                              : Theme.of(context).colorScheme.onSurface,
                          minimumSize: Size(index == 0 ? 130 : 112, 40),
                        ),
                        child: Text(name),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: switch (_tab) {
                  1 => _historyView(context),
                  2 => _settingsView(context),
                  _ => _downloadsView(context),
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 25, vertical: 9),
              child: Row(
                children: [
                  Icon(
                    _queue.hasError
                        ? Icons.error_outline
                        : Icons.check_circle_outline,
                    color: _queue.hasError ? danger : success,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _queue.notice,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
