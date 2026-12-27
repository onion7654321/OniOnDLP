part of 'main.dart';

extension _Preferences on _OniOnDlpState {
  void _showText(BuildContext context, String title, String text) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 650,
            height: 350,
            child: SingleChildScrollView(
              child: SelectableText(text, style: const TextStyle(fontSize: 12)),
            ),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: _foreground),
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _historyView(BuildContext context) {
    final history = _history;
    return ListView(
      key: const PageStorageKey('history'),
      children: [
        Row(
          children: [
            const Text(
              'History',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loadHistory,
              icon: const Icon(Icons.refresh),
            ),
            TextButton.icon(
              onPressed: history == null || history.isEmpty
                  ? null
                  : () => _deleteHistory(),
              label: const Text('Clear History'),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (history == null)
          const Center(child: CircularProgressIndicator())
        else if (history.isEmpty)
          _box(
            SizedBox(
              height: 90,
              child: Center(
                child: Text(
                  'No downloads yet.',
                  style: TextStyle(color: _muted),
                ),
              ),
            ),
          )
        else ...[
          for (final row in history.take(100))
            Padding(
              key: ValueKey(row['id']),
              padding: const EdgeInsets.only(bottom: 8),
              child: _historyRow(context, row),
            ),
          if (_historyPage > 0 || history.length > 100)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: 'Previous page',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _historyPage == 0
                      ? null
                      : () {
                          _update(() => _historyPage--);
                          unawaited(_loadHistory());
                        },
                ),
                Text('Page ${_historyPage + 1}'),
                IconButton(
                  tooltip: 'Next page',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: history.length <= 100
                      ? null
                      : () {
                          _update(() => _historyPage++);
                          unawaited(_loadHistory());
                        },
                ),
              ],
            ),
        ],
      ],
    );
  }

  Widget _historyRow(BuildContext context, Fields row) {
    final files = (row['files'] as List).cast<String>();
    final file = _existing(files);
    final kind = row['kind'] as String;
    final quality = int.tryParse(row['quality'] as String);
    final status = row['status'] as String;
    final log = (row['log'] as String).trim();
    final title = (row['title'] as String?)?.trim();
    return _box(
      Row(
        children: [
          Icon(
            status == 'Completed' ? Icons.check_circle_outline : Icons.history,
            color: status == 'Completed' ? success : _muted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title == null || title.isEmpty ? row['url'] as String : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  [
                    row['created_at'],
                    status,
                    kind.toUpperCase(),
                    if (quality != null) qualityLabel(kind, quality),
                    if (files.isNotEmpty && file == null) 'File missing',
                  ].join(' · '),
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
          if (log.isNotEmpty)
            IconButton(
              tooltip: 'Details',
              onPressed: () => _showText(context, 'Download details', log),
              icon: const Icon(Icons.info_outline),
            ),
          IconButton(
            tooltip: 'Copy link',
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: row['url'] as String),
              );
              if (mounted) _queue.report('Link copied');
            },
            icon: const Icon(Icons.link),
          ),
          IconButton(
            tooltip: 'Open folder',
            onPressed: file == null
                ? null
                : () => _openPath(p.dirname(file), directory: true),
            icon: const Icon(Icons.folder_open),
          ),
          IconButton(
            tooltip: 'Remove history entry',
            onPressed: () => _deleteHistory(row['id'] as String),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      padding: 12,
    );
  }

  Future<void> _deleteHistory([String? id]) async {
    try {
      await _core.request('remove_history', {'id': id});
      if (!mounted) return;
      if (id == null) _historyPage = 0;
      await _loadHistory();
    } catch (error) {
      if (mounted) _queue.report(error.toString(), error: true);
    }
  }

  Widget _settingSwitch(
    String label,
    bool value,
    ValueChanged<bool> change, {
    String? help,
  }) => MergeSemantics(
    child: Row(
      children: [
        Switch(value: value, onChanged: change),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 13)),
              if (help != null) ...[
                const SizedBox(height: 3),
                _settingHint(help),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _settingHint(String text) =>
      Text(text, style: TextStyle(fontSize: 11, color: _muted));

  Widget _settingsCard(String title, List<Widget> children) => _box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 18,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        ...children,
      ],
    ),
    padding: 23,
  );

  Widget _choiceButton(
    String label,
    bool selected,
    VoidCallback onPressed, {
    IconData? icon,
  }) {
    final style = selected
        ? FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 13),
          )
        : OutlinedButton.styleFrom(
            foregroundColor: _foreground,
            side: BorderSide(color: _border),
            textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 13),
          );
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 17), const SizedBox(width: 8)],
        Text(label),
      ],
    );
    return selected
        ? FilledButton(onPressed: onPressed, style: style, child: child)
        : OutlinedButton(onPressed: onPressed, style: style, child: child);
  }

  Widget _toolRow(String name) {
    final label = switch (name) {
      'ffmpeg' => 'FFmpeg',
      'ffprobe' => 'FFprobe',
      'deno' => 'Deno',
      _ => name,
    };
    final item = _tools?[name] as Map?;
    final path = item?['path'] as String?;
    final installed = _installedToolVersion(name);
    final latest = _latestTool(name);
    final update = _toolHasUpdate(name);
    final group = name == 'ffprobe' ? 'ffmpeg' : name;
    final ready = _readyUpdates[group];
    final detail = _downloadingTool == group
        ? 'Downloading · ${(_downloadProgress * 100).round()}%'
        : ready != null
        ? '${ready.version} downloaded'
        : _toolDownloadErrors[group] ??
              switch ((path, installed, latest)) {
                (null, _, _) => 'Not found',
                (_, null, _) => 'Installed version unavailable',
                (_, _, null) =>
                  _checkingForUpdates
                      ? 'Checking…'
                      : 'Update check unavailable',
                (_, final local?, final online?) =>
                  update
                      ? '$local installed · ${online.version} available'
                      : '$local installed',
              };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            path == null ? Icons.error_outline : Icons.check_circle,
            size: 15,
            color: path == null ? _muted : success,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  '$label: ${path ?? 'Not found'}',
                  style: const TextStyle(fontSize: 11),
                ),
                if (_downloadingTool == group ||
                    ready != null ||
                    _toolDownloadErrors[group] != null ||
                    update)
                  Text(detail, style: TextStyle(fontSize: 11, color: _muted)),
              ],
            ),
          ),
          if (latest != null &&
              latest.asset == null &&
              (update || path == null))
            TextButton(
              onPressed: () => _openRelease(latest.url),
              child: Text(update ? 'View update' : 'Get tool'),
            ),
        ],
      ),
    );
  }

  Widget _settingsView(BuildContext context) {
    final settings = _queue.settings;
    if (settings.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final browser =
        const [
          'none',
          'chrome',
          'edge',
          'firefox',
          'brave',
        ].contains(settings['cookies_browser'])
        ? settings['cookies_browser'] as String
        : 'none';
    return ListView(
      key: const PageStorageKey('settings'),
      children: [
        _settingsCard('Downloads', [
          _pathSetting('Default folder', 'download_dir'),
          _settingSwitch(
            'Ask where to save',
            settings['ask_folder'] == true,
            (value) => _save({'ask_folder': value}),
            help: 'Choose once per batch.',
          ),
          Wrap(
            spacing: 20,
            runSpacing: 19,
            children: [
              _numberSetting('Max file size (MB)', 'max_size_mb'),
              _numberSetting(
                'Concurrent downloads',
                'parallel_jobs',
                min: 1,
                max: 5,
              ),
              _numberSetting('Playlist video limit', 'playlist_max_videos'),
              _numberSetting(
                'Stream limit (minutes)',
                'stream_limit_minutes',
                min: 1,
              ),
            ],
          ),
        ]),
        const SizedBox(height: 18),
        _settingsCard('Appearance', [
          Wrap(
            spacing: 14,
            runSpacing: 8,
            children: [
              _choiceButton(
                'Dark',
                _dark,
                () => _save({'theme': 'dark'}),
                icon: Icons.dark_mode_outlined,
              ),
              _choiceButton(
                'Light',
                !_dark,
                () => _save({'theme': 'light'}),
                icon: Icons.light_mode_outlined,
              ),
            ],
          ),
        ]),
        const SizedBox(height: 18),
        _settingsCard('Video playback', [
          _settingSwitch(
            'Enable video preview',
            settings['video_preview'] == true,
            (value) => _save({'video_preview': value}),
            help:
                'Adds Play buttons. Playback requires a compatible video stream.',
          ),
        ]),
        const SizedBox(height: 18),
        _settingsCard('Tools & updates', [
          _settingSwitch(
            'Check for updates on startup',
            settings['check_updates'] != false,
            (value) => _save({'check_updates': value}),
          ),
          TextButton.icon(
            onPressed: _checkingForUpdates ? null : _checkForUpdates,
            icon: const Icon(Icons.refresh, size: 17),
            label: Text(_checkingForUpdates ? 'Checking…' : 'Check now'),
          ),
          _settingHint(
            'New versions download automatically. Click Update to install them.',
          ),
          _pathSetting('Tools folder', 'tools_dir', refresh: true),
          _pathSetting('FFmpeg folder', 'ffmpeg_dir', refresh: true),
          if (Platform.isMacOS) ...[
            _settingHint(
              'For all audio formats, run brew install ffmpeg-full in Terminal. '
              'OniOnDLP detects standard Homebrew installations automatically.',
            ),
            TextButton(
              onPressed: () => _openRelease(
                Uri.https('formulae.brew.sh', '/formula/ffmpeg-full'),
              ),
              child: const Text('Get FFmpeg for macOS'),
            ),
          ],
          _pathSetting('Deno folder', 'deno_dir', refresh: true),
          if (_tools != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final name in toolNames) _toolRow(name)],
            )
          else
            _settingHint('Checking tools…'),
          const Divider(height: 8),
          const Text(
            'Browser session (optional)',
            style: TextStyle(fontSize: 13),
          ),
          _settingHint(
            'Off by default. Public videos do not need browser cookies.',
          ),
          _settingSwitch(
            'Use browser cookies for restricted videos',
            settings['use_browser_cookies'] == true,
            (value) => _save({'use_browser_cookies': value}),
          ),
          SizedBox(
            width: 230,
            child: DropdownButtonFormField<String>(
              key: ValueKey('cookies-browser-$browser'),
              initialValue: browser,
              style: TextStyle(fontFamily: 'Inter', color: _foreground),
              dropdownColor: _card,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 15,
                ),
              ),
              items: [
                for (final (value, label) in [
                  ('none', 'Off'),
                  ('chrome', 'Chrome'),
                  ('edge', 'Edge'),
                  ('firefox', 'Firefox'),
                  ('brave', 'Brave'),
                ])
                  DropdownMenuItem(value: value, child: Text(label)),
              ],
              onChanged: (value) => _save({'cookies_browser': value}),
            ),
          ),
          _settingHint(
            'If your browser is open, it may lock its cookie database. Switch off, close the browser, or use a Netscape cookies.txt file.',
          ),
          _pathSetting(
            'Optional cookies.txt file',
            'cookies_file',
            chooseFile: true,
          ),
          const Divider(height: 8),
          SizedBox(
            width: 340,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _settingHint('App update feed (HTTPS)'),
                const SizedBox(height: 8),
                _SettingsTextField(
                  key: ValueKey(settings['app_update_manifest']),
                  initialValue:
                      settings['app_update_manifest'] as String? ?? '',
                  hintText: 'Default: GitHub Releases',
                  onSubmit: (text) async {
                    final value = text.trim();
                    final uri = Uri.tryParse(value);
                    if (value.isNotEmpty &&
                        (uri == null ||
                            uri.scheme != 'https' ||
                            !uri.hasAuthority ||
                            uri.userInfo.isNotEmpty)) {
                      _queue.report(
                        'App update feed must use HTTPS.',
                        error: true,
                      );
                      return;
                    }
                    await _save({'app_update_manifest': value});
                    if (mounted) await _checkForUpdates();
                  },
                ),
              ],
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  'OniOnDLP ${buildVersion.isEmpty ? 'development build' : buildVersion}',
                  style: TextStyle(fontSize: 11, color: _muted),
                ),
              ),
              if (_appUpdate case final update?)
                TextButton(
                  onPressed: () => _openRelease(update.url),
                  child: Text('View ${update.version} release'),
                )
              else if (buildVersion.isNotEmpty)
                Text(
                  _appCheckFailed
                      ? 'Update check unavailable'
                      : _checkingForUpdates
                      ? 'Checking…'
                      : _updateRevision == 0
                      ? 'Not checked'
                      : 'No newer release',
                  style: TextStyle(fontSize: 11, color: _muted),
                ),
            ],
          ),
        ]),
        const SizedBox(height: 18),
      ],
    );
  }

  Widget _pathSetting(
    String label,
    String key, {
    bool refresh = false,
    bool chooseFile = false,
  }) {
    final saved = _queue.settings[key] as String? ?? '';
    final tool = switch (key) {
      'tools_dir' => 'yt-dlp',
      'ffmpeg_dir' => 'ffmpeg',
      'deno_dir' => 'deno',
      _ => null,
    };
    final detected = (_tools?[tool] as Map?)?['path'] as String?;
    final detectedDir = detected == null ? null : p.dirname(detected);
    final value = saved;
    final browseInitial = value.isNotEmpty ? value : detectedDir;
    Future<void> save(String value) async {
      await _save({key: value.trim()});
      if (refresh && mounted) await _checkForUpdates();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!chooseFile) ...[_settingHint(label), const SizedBox(height: 8)],
        Row(
          children: [
            Expanded(
              child: _SettingsTextField(
                key: ValueKey('$key:$value'),
                initialValue: value,
                hintText: chooseFile
                    ? label
                    : tool != null
                    ? (detectedDir == null
                          ? 'Auto-detect'
                          : 'Auto-detect ($detectedDir)')
                    : null,
                onSubmit: save,
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: _foreground,
                side: BorderSide(color: _border),
                padding: const EdgeInsets.symmetric(horizontal: 24),
                textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 13),
              ),
              onPressed: () async {
                try {
                  final path = chooseFile
                      ? (await openFile(
                          acceptedTypeGroups: [
                            XTypeGroup(
                              label: 'Cookies',
                              extensions: const ['txt'],
                              uniformTypeIdentifiers: const [
                                'public.plain-text',
                              ],
                            ),
                          ],
                        ))?.path
                      : await getDirectoryPath(initialDirectory: browseInitial);
                  if (path != null && mounted) await save(path);
                } catch (error) {
                  if (mounted) _queue.report(error.toString(), error: true);
                }
              },
              child: Text(chooseFile ? 'Browse file' : 'Browse'),
            ),
            if (chooseFile) ...[
              const SizedBox(width: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _foreground,
                  side: BorderSide(color: _border),
                ),
                onPressed: value.isEmpty ? null : () => save(''),
                child: const Text('Clear'),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _numberSetting(String label, String key, {int min = 0, int? max}) {
    final value = _queue.settings[key] as int;
    return SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _settingHint(label),
          const SizedBox(height: 8),
          _SettingsTextField(
            key: ValueKey('$key:$value'),
            initialValue: value.toString(),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmit: (text) {
              final number = int.tryParse(text.trim());
              if (number != null &&
                  number >= min &&
                  (max == null || number <= max)) {
                unawaited(_save({key: number}));
              } else {
                _queue.report('Enter a valid value for $label.', error: true);
              }
            },
          ),
        ],
      ),
    );
  }
}

class _SettingsTextField extends StatefulWidget {
  const _SettingsTextField({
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
  State<_SettingsTextField> createState() => _SettingsTextFieldState();
}

class _SettingsTextFieldState extends State<_SettingsTextField> {
  late final _controller = TextEditingController(text: widget.initialValue);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (!_focus.hasFocus) _submit();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text != widget.initialValue.trim()) {
      widget.onSubmit(text);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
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
    onSubmitted: (_) => _submit(),
  );
}
