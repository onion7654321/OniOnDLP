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
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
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

  Widget _settingSwitch(String label, bool value, ValueChanged<bool> change) {
    return MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          const SizedBox(width: 12),
          Switch(value: value, onChanged: change),
        ],
      ),
    );
  }

  Widget _toolRow(String name) {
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
          SizedBox(width: 75, child: Text(name)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(detail, style: TextStyle(fontSize: 12, color: _muted)),
                if (path != null)
                  SelectableText(
                    path,
                    style: TextStyle(fontSize: 12, color: _muted),
                  ),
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
    return ListView(
      key: const PageStorageKey('settings'),
      children: [
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('APPEARANCE'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                children: [
                  ChoiceChip(
                    label: const Text('Light'),
                    avatar: const Icon(Icons.light_mode_outlined, size: 16),
                    selected: !_dark,
                    onSelected: (_) => _save({'theme': 'light'}),
                  ),
                  ChoiceChip(
                    label: const Text('Dark'),
                    avatar: const Icon(Icons.dark_mode_outlined, size: 16),
                    selected: _dark,
                    onSelected: (_) => _save({'theme': 'dark'}),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('DOWNLOADS'),
              const SizedBox(height: 12),
              _pathSetting('Download folder', 'download_dir'),
              const SizedBox(height: 12),
              _settingSwitch(
                'Ask for a folder before downloading',
                settings['ask_folder'] == true,
                (value) => _save({'ask_folder': value}),
              ),
              const SizedBox(height: 8),
              _settingSwitch(
                'Video preview',
                settings['video_preview'] == true,
                (value) => _save({'video_preview': value}),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _numberSetting(
                    'Parallel jobs',
                    'parallel_jobs',
                    min: 1,
                    max: 5,
                  ),
                  _numberSetting('Size limit (MB)', 'max_size_mb'),
                  _numberSetting('Playlist item limit', 'playlist_max_videos'),
                  _numberSetting(
                    'Stream limit (min)',
                    'stream_limit_minutes',
                    min: 1,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _label('TOOLS'),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Check for updates',
                    onPressed: _checkingForUpdates ? null : _checkForUpdates,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              _pathSetting('Tools folder', 'tools_dir', refresh: true),
              const SizedBox(height: 8),
              _pathSetting('FFmpeg folder', 'ffmpeg_dir', refresh: true),
              const SizedBox(height: 8),
              _pathSetting('Deno folder', 'deno_dir', refresh: true),
              const SizedBox(height: 12),
              if (_tools != null)
                for (final name in toolNames) _toolRow(name)
              else
                Text(
                  _checkingForUpdates
                      ? 'Checking tools…'
                      : 'Tool details unavailable.',
                  style: TextStyle(fontSize: 12, color: _muted),
                ),
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'OniOnDLP ${buildVersion.isEmpty ? 'development build' : buildVersion}',
                    ),
                  ),
                  if (_appUpdate case final update?)
                    TextButton(
                      onPressed: () => _openRelease(update.url),
                      child: Text('View ${update.version} release'),
                    )
                  else if (buildVersion.isNotEmpty)
                    Text(
                      _checkingForUpdates
                          ? 'Checking…'
                          : _appCheckFailed
                          ? 'Update check unavailable'
                          : 'No newer release',
                      style: TextStyle(fontSize: 12, color: _muted),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('COOKIES'),
              const SizedBox(height: 8),
              _settingSwitch(
                'Use browser cookies',
                settings['use_browser_cookies'] == true,
                (value) => _save({'use_browser_cookies': value}),
              ),
              if (settings['use_browser_cookies'] == true)
                SizedBox(
                  width: 230,
                  child: DropdownButtonFormField<String>(
                    initialValue:
                        const [
                          'none',
                          'chrome',
                          'edge',
                          'firefox',
                          'brave',
                        ].contains(settings['cookies_browser'])
                        ? settings['cookies_browser'] as String
                        : 'none',
                    decoration: const InputDecoration(labelText: 'Browser'),
                    items: [
                      for (final browser in [
                        'none',
                        'chrome',
                        'edge',
                        'firefox',
                        'brave',
                      ])
                        DropdownMenuItem(value: browser, child: Text(browser)),
                    ],
                    onChanged: (value) => _save({'cookies_browser': value}),
                  ),
                ),
              const SizedBox(height: 10),
              _pathSetting('Cookies file', 'cookies_file', chooseFile: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pathSetting(
    String label,
    String key, {
    bool refresh = false,
    bool chooseFile = false,
  }) {
    final value = _queue.settings[key] as String? ?? '';
    Future<void> save(String value) async {
      await _save({key: value.trim()});
      if (refresh && mounted) await _checkForUpdates();
    }

    return Row(
      children: [
        Expanded(
          child: TextFormField(
            key: ValueKey('$key:$value'),
            initialValue: value,
            decoration: InputDecoration(labelText: label),
            onFieldSubmitted: save,
          ),
        ),
        IconButton(
          tooltip: 'Browse $label',
          icon: const Icon(Icons.folder_open),
          onPressed: () async {
            try {
              final path = chooseFile
                  ? (await openFile(
                      acceptedTypeGroups: [
                        XTypeGroup(
                          label: 'Cookies',
                          extensions: const ['txt'],
                          uniformTypeIdentifiers: const ['public.plain-text'],
                        ),
                      ],
                    ))?.path
                  : await getDirectoryPath(
                      initialDirectory: value.isEmpty ? null : value,
                    );
              if (path != null && mounted) await save(path);
            } catch (error) {
              if (mounted) _queue.report(error.toString(), error: true);
            }
          },
        ),
      ],
    );
  }

  Widget _numberSetting(String label, String key, {int min = 0, int? max}) {
    final value = _queue.settings[key] as int;
    return SizedBox(
      width: 174,
      child: TextFormField(
        initialValue: value.toString(),
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label),
        onFieldSubmitted: (text) {
          final number = int.tryParse(text);
          if (number != null &&
              number >= min &&
              (max == null || number <= max)) {
            unawaited(_save({key: number}));
          } else {
            _queue.report('Enter a valid value for $label.', error: true);
          }
        },
      ),
    );
  }
}
