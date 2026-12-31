import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
// Keep the SDK Material widgets until the preview moves to the standalone package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:url_launcher/url_launcher.dart';

import 'core.dart';
import 'input_fields.dart';
import 'preview.dart';
import 'queue.dart';
import 'tool_download.dart';
import 'updates.dart';
import 'youtube_preview.dart';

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
  late final _links = _LinkEditorController(_queue);
  Widget? _preview;
  String? _previewKey;
  bool _previewVisible = false;
  final _previewFocus = FocusNode();
  final _linkFocus = FocusNode();
  final _batchTypes = {'video', 'playlist', 'stream'};
  Timer? _linkTimer;
  Timer? _clipboardTimer;
  Timer? _startupUpdates;
  String? _lastClipboard;
  int _tab = 0;
  bool _linksCollapsed = false;
  bool _options = true;
  bool _batchAll = false;
  String _batchFormat = 'mp3';
  int _batchQuality = 320;
  List<Fields>? _history;
  Fields? _tools;
  int _historyPage = 0;
  int _historyRevision = 0;
  Future<void> _settingsWrite = Future.value();
  bool _hadWork = false;
  bool _checkingForUpdates = false;
  bool _refreshUpdatesPending = false;
  bool _appCheckFailed = false;
  String? _appCheckError;
  int _updateRevision = 0;
  Release? _appUpdate;
  Map<String, ToolRelease?> _toolUpdates = const {};
  final _readyUpdates = <String, PreparedTool>{};
  final _toolDownloadErrors = <String, String>{};
  String? _downloadingTool;
  double _downloadProgress = 0;
  bool _applyingUpdates = false;

  ToolRelease? _latestTool(String name) =>
      _toolUpdates[name == 'ffprobe' ? 'ffmpeg' : name];

  Version? _installedToolVersion(String name) {
    final item = _tools?[name] as Map?;
    return parseToolVersion(name, item?['version'] as String?);
  }

  bool _toolHasUpdate(String name) {
    final installed = _installedToolVersion(name);
    final latest = _latestTool(name);
    return installed != null && latest != null && installed < latest.version;
  }

  bool _needsToolPackage(String tool, Version version) {
    // Don't offer the old, cached macOS FFmpeg packages again.
    if (Platform.isMacOS && tool == 'ffmpeg') return false;
    final inventory = _tools;
    if (inventory == null) return false;
    final names = tool == 'ffmpeg' ? ['ffmpeg', 'ffprobe'] : [tool];
    var needsUpdate = false;
    for (final name in names) {
      final info = inventory[name] as Map?;
      if (info?['path'] == null) {
        needsUpdate = true;
        continue;
      }
      final installed = _installedToolVersion(name);
      if (installed == null || installed > version) return false;
      needsUpdate |= installed < version;
    }
    return needsUpdate;
  }

  bool get _dark => _queue.settings['theme'] == 'dark';
  Color get _foreground => _dark ? Colors.white : const Color(0xff242424);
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
      if (mounted) {
        _queue.setSettings(settings);
        _startupUpdates = Timer(const Duration(seconds: 2), () {
          if (_updateRevision != 0) return;
          if (_queue.settings['check_updates'] != false) {
            unawaited(_checkForUpdates());
          } else {
            unawaited(_loadToolInventory());
          }
        });
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  void _update(VoidCallback update) => setState(update);

  void _queueChanged() {
    if (!mounted) return;
    final work = _queue.hasWork;
    if (_hadWork && !work && _tab == 1) {
      unawaited(_loadHistory());
    }
    _hadWork = work;
    _links.refreshDecorations();
    setState(() {});
  }

  Future<void> _save(Fields patch) {
    _settingsWrite = _settingsWrite.then((_) async {
      if (!mounted) return;
      try {
        final value = await _core.request('save_settings', {'settings': patch});
        if (mounted) {
          final updated = fields(value);
          if (updated['video_preview'] != true && _preview != null) {
            _previewFocus.unfocus();
            _previewKey = null;
            _preview = null;
            _previewVisible = false;
          }
          _queue.setSettings(updated);
        }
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
            .toSet()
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

  void _removeDownload(MediaItem item) {
    unawaited(
      _queue.remove(item, () {
        final previous = _links.selection;
        final insertions = <int>[];
        const deleted = ' (deleted)';
        final text = _links.text.replaceAllMapped(_LinkEditorController.url, (
          match,
        ) {
          final raw = _LinkEditorController.rawLink(match);
          if (_queue.linkUrls[raw.replaceAll('&amp;', '&')] != item.url) {
            return match[0]!;
          }
          insertions.add(match.start + raw.length);
          return '$raw$deleted${match[0]!.substring(raw.length)}';
        });
        if (_previewKey?.startsWith('${item.id}|') == true) {
          _previewKey = null;
          _preview = null;
          _previewVisible = false;
        }
        if (text == _links.text) return;
        int shifted(int offset) {
          final added = insertions.where((position) => position <= offset).length;
          return (offset + added * deleted.length).clamp(0, text.length);
        }
        _links.value = TextEditingValue(
          text: text,
          selection: previous.isValid
              ? TextSelection(
                  baseOffset: shifted(previous.baseOffset),
                  extentOffset: shifted(previous.extentOffset),
                  affinity: previous.affinity,
                  isDirectional: previous.isDirectional,
                )
              : TextSelection.collapsed(offset: text.length),
        );
        _linksChanged(text);
      }),
    );
  }

  void _hidePreview() {
    _previewFocus.unfocus();
    _update(() => _previewVisible = false);
  }

  void _focusPreview() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _previewVisible) _previewFocus.requestFocus();
    });
  }

  void _openPreview(
    BuildContext context,
    MediaItem item, {
    bool direct = false,
  }) {
    final file = _existing(item.files);
    final source = item.preview;
    final youtubeId = item.youtubeId;
    final isYouTube = youtubeId != null && !direct;
    final key = '${item.id}|${isYouTube ? 'youtube' : file ?? 'direct'}';
    if (_previewKey == key) {
      _update(() => _previewVisible = true);
      _focusPreview();
      return;
    }
    final initial = file == null
        ? PreviewSource.fromMetadata(source)
        : PreviewSource(Uri.file(file));
    if (!isYouTube && initial == null) {
      _queue.report('A playable preview is unavailable.', error: true);
      return;
    }
    final previewKey = ValueKey(key);
    final alternatives = source?['qualities'];
    final preview = isYouTube
        ? YouTubePreviewDialog(
            key: previewKey,
            title: item.displayName,
            videoId: youtubeId,
            canUseDirectPreview: file != null || source != null,
            position: item.previewPosition,
            onPosition: (value) => item.previewPosition = value,
            onClose: _hidePreview,
            onDirectPreview: () => _openPreview(context, item, direct: true),
          )
        : PreviewDialog(
            key: previewKey,
            title: item.displayName,
            sources: [
              initial!,
              if (file == null && alternatives is List)
                ...alternatives.map(PreviewSource.fromMetadata).nonNulls,
            ],
            live: file == null && item.mode == 'stream',
            position: item.previewPosition,
            onPosition: (value) => item.previewPosition = value,
            onClose: _hidePreview,
          );
    _update(() {
      _previewKey = key;
      _preview = preview;
      _previewVisible = true;
    });
    _focusPreview();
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
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                ),
                onPressed: () => Navigator.pop(context, false),
                child: const Text('No'),
              ),
              TextButton(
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
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _tab = index);
    if (index == 1) unawaited(_loadHistory());
    if (index == 2 && _updateRevision == 0) {
      if (_queue.settings['check_updates'] != false) {
        unawaited(_checkForUpdates());
      } else if (_tools == null) {
        unawaited(_loadToolInventory());
      }
    }
  }

  Future<void> _loadToolInventory() async {
    try {
      final tools = fields(await _core.request('tool_versions'));
      if (mounted) _update(() => _tools = tools);
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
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

  Future<void> _checkForUpdates({bool refresh = false}) async {
    if (_checkingForUpdates || _applyingUpdates) {
      if (refresh) {
        _refreshUpdatesPending = true;
        _updateRevision++;
        _update(() {
          _readyUpdates.clear();
          _downloadingTool = null;
          _appUpdate = null;
          _appCheckFailed = false;
          _appCheckError = null;
        });
      }
      return;
    }
    final revision = ++_updateRevision;
    _update(() => _checkingForUpdates = true);

    Future<void> checkTools() async {
      final failures = <String, String>{};
      final catalog = checkToolUpdates(
        onError: (tool, error) =>
            failures[tool] = 'Update check failed. $error',
      );
      Fields? installed;
      try {
        installed = fields(await _core.request('tool_versions'));
      } catch (_) {
        // Keep the previous local inventory if the worker is unavailable.
      }
      final latest = await catalog;
      if (!mounted || revision != _updateRevision) return;
      _update(() {
        _tools = installed ?? _tools;
        _toolUpdates = latest;
        _toolDownloadErrors
          ..clear()
          ..addAll(failures);
      });
      if (installed == null) return;
      await _prepareToolUpdates(latest, revision);
    }

    Future<void> checkApp() async {
      if (buildVersion.isEmpty) return;
      try {
        final available = await checkAppUpdate(
          Version.parse(buildVersion),
          manifestUrl: _queue.settings['app_update_manifest'] as String? ?? '',
        );
        if (!mounted || revision != _updateRevision) return;
        _update(() {
          _appUpdate = available;
          _appCheckFailed = false;
          _appCheckError = null;
        });
      } catch (error) {
        if (mounted && revision == _updateRevision) {
          _update(() {
            _appUpdate = null;
            _appCheckFailed = true;
            _appCheckError = error.toString();
          });
        }
      }
    }

    try {
      await Future.wait([checkTools(), checkApp()]);
    } finally {
      if (mounted) {
        _update(() => _checkingForUpdates = false);
        if (_refreshUpdatesPending) {
          _refreshUpdatesPending = false;
          unawaited(_checkForUpdates());
        }
      }
    }
  }

  Future<void> _prepareToolUpdates(
    Map<String, ToolRelease?> latest,
    int revision,
  ) async {
    try {
      final root = await _core.request('tool_update_root') as String;
      if (!mounted || revision != _updateRevision) return;
      final cached = await findReadyToolDownloads(root);
      if (!mounted || revision != _updateRevision) return;
      _update(() {
        _readyUpdates.removeWhere(
          (tool, prepared) => !_needsToolPackage(tool, prepared.version),
        );
        for (final prepared in cached) {
          final previous = _readyUpdates[prepared.tool];
          if (_needsToolPackage(prepared.tool, prepared.version) &&
              (previous == null || prepared.version > previous.version)) {
            _readyUpdates[prepared.tool] = prepared;
          }
        }
      });
      for (final entry in latest.entries) {
        if (!mounted || revision != _updateRevision) return;
        final tool = entry.key;
        final release = entry.value;
        if (release == null ||
            release.asset == null ||
            !_needsToolPackage(tool, release.version) ||
            (_readyUpdates[tool]?.version ?? Version(0, 0, 0)) >=
                release.version) {
          continue;
        }
        _update(() {
          _downloadingTool = tool;
          _downloadProgress = 0;
        });
        try {
          final prepared = await downloadTool(
            root,
            tool,
            release,
            onProgress: (progress) {
              if (mounted && revision == _updateRevision) {
                _update(() => _downloadProgress = progress);
              }
            },
          );
          if (!mounted || revision != _updateRevision) return;
          _update(() => _readyUpdates[tool] = prepared);
        } catch (error) {
          if (!mounted || revision != _updateRevision) return;
          _update(() => _toolDownloadErrors[tool] = 'Download failed. $error');
        } finally {
          if (mounted && revision == _updateRevision) {
            _update(() => _downloadingTool = null);
          }
        }
      }
    } catch (error) {
      if (mounted && revision == _updateRevision) {
        _queue.report('Tool updates unavailable. $error', error: true);
      }
    }
  }

  Future<void> _applyToolUpdates() async {
    if (_checkingForUpdates || _applyingUpdates || _readyUpdates.isEmpty) return;
    final pending = Map<String, PreparedTool>.of(_readyUpdates);
    _update(() => _applyingUpdates = true);
    try {
      final applied =
          await _core.request('activate_tools', {
                'ids': [for (final update in pending.values) update.id],
              })
              as List;
      if (!mounted) return;
      _update(() {
        for (final tool in applied.cast<String>()) {
          if (_readyUpdates[tool]?.id == pending[tool]?.id) {
            _readyUpdates.remove(tool);
          }
        }
      });
      _queue.report('Updated ${applied.join(', ')}.');
      final tools = fields(await _core.request('tool_versions'));
      if (mounted) _update(() => _tools = tools);
    } catch (error) {
      if (mounted) {
        _queue.report('Could not apply tool updates. $error', error: true);
      }
    } finally {
      if (mounted) {
        _update(() => _applyingUpdates = false);
        if (_refreshUpdatesPending) {
          _refreshUpdatesPending = false;
          unawaited(_checkForUpdates());
        }
      }
    }
  }

  Future<void> _openRelease(Uri url) async {
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw const CoreError('Could not open the release page.');
      }
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  @override
  void dispose() {
    _linkTimer?.cancel();
    _clipboardTimer?.cancel();
    _startupUpdates?.cancel();
    _queue.removeListener(_queueChanged);
    _queue.dispose();
    _linkFocus.dispose();
    _links.dispose();
    _previewFocus.dispose();
    super.dispose();
  }

  ThemeData _theme() {
    final brightness = _dark ? Brightness.dark : Brightness.light;
    return ThemeData(
      brightness: brightness,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: Colors.grey,
            dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
            brightness: brightness,
          ).copyWith(
            primary: accent,
            onPrimary: Colors.white,
            surface: _card,
            onSurface: _foreground,
            onSurfaceVariant: _muted,
          ),
      dialogTheme: DialogThemeData(
        backgroundColor: _dark ? const Color(0xff242424) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed) ||
                states.contains(WidgetState.focused)) {
              return _dark ? Colors.white12 : Colors.black12;
            }
            if (states.contains(WidgetState.hovered)) {
              return _dark ? Colors.white10 : const Color(0xfff3f3f3);
            }
            return null;
          }),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: _dark ? Colors.white : Colors.black,
      ),
      fontFamily: 'Inter',
      scaffoldBackgroundColor: _dark ? darkBackground : lightBackground,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: _dark ? Colors.white70 : Colors.black87,
          ),
        ),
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

  Widget _withPreview(Widget child) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeFocus(
        excluding: _previewVisible,
        child: ExcludeSemantics(excluding: _previewVisible, child: child),
      ),
      if (_preview != null)
        Visibility(
          visible: _previewVisible,
          maintainState: true,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _hidePreview,
            },
            child: Focus(
              focusNode: _previewFocus,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ModalBarrier(
                    color: Colors.black54,
                    dismissible: true,
                    onDismiss: _hidePreview,
                    semanticsLabel: 'Close preview',
                  ),
                  PreviewVisibility(visible: _previewVisible, child: _preview!),
                ],
              ),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'OniOnDLP',
    debugShowCheckedModeBanner: false,
    theme: _theme(),
    home: Builder(
      builder: (context) => Scaffold(
        body: _withPreview(
          Column(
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
                    if ((_readyUpdates.isNotEmpty && !_checkingForUpdates) ||
                        _applyingUpdates)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: FilledButton.icon(
                          onPressed: _applyingUpdates
                              ? null
                              : _applyToolUpdates,
                          icon: const Icon(Icons.system_update_alt, size: 18),
                          label: Text(
                            _applyingUpdates ? 'Updating…' : 'Update',
                          ),
                        ),
                      ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 25,
                  vertical: 9,
                ),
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
                        _downloadingTool == null
                            ? _queue.notice
                            : 'Downloading $_downloadingTool · ${(_downloadProgress * 100).round()}%',

                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    if (_appUpdate != null && _tab != 2)
                      TextButton(
                        onPressed: () => _selectTab(2),
                        child: const Text('App update available'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _LinkEditorController extends TextEditingController {
  _LinkEditorController(this.queue);

  final DownloadQueue queue;

  void refreshDecorations() => notifyListeners();

  static final url = RegExp(
    r"""(?:https?://|www\.)(?:(?![,，](?:https?://|www\.))[^\s<>"'`])+""",
    caseSensitive: false,
  );
  static final _trailing = RegExp(r"""[.,;:!?)\]}。，\\]+$""");

  static String rawLink(Match match) => match[0]!.replaceFirst(_trailing, '');

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final complete = {
      for (final item in queue.items)
        if (item.status == 'Completed') item.url,
    };
    final completedLinks = url
        .allMatches(text)
        .where(
          (match) => complete.contains(
            queue.linkUrls[rawLink(match).replaceAll('&amp;', '&')],
          ),
        );
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final completed = [
      for (final match in completedLinks)
        TextRange(start: match.start, end: match.start + rawLink(match).length),
    ];
    if (completed.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final boundaries = {
      0,
      text.length,
      for (final range in completed) ...[range.start, range.end],
      if (composing.isValid) ...[composing.start, composing.end],
    }.toList()..sort();
    return TextSpan(
      style: style,
      children: [
        for (var index = 0; index < boundaries.length - 1; index++)
          TextSpan(
            text: text.substring(boundaries[index], boundaries[index + 1]),
            style: TextStyle(
              decoration: TextDecoration.combine([
                if (completed.any(
                  (range) =>
                      boundaries[index] >= range.start &&
                      boundaries[index] < range.end,
                ))
                  TextDecoration.lineThrough,
                if (boundaries[index] >= composing.start &&
                    boundaries[index] < composing.end)
                  TextDecoration.underline,
              ]),
            ),
          ),
      ],
    );
  }
}
