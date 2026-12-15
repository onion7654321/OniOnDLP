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

  Future<void> _checkForUpdates(BuildContext context) async {
    if (_checkingForUpdates) return;
    _update(() => _checkingForUpdates = true);
    try {
      final manifest = jsonDecode(await rootBundle.loadString('version.json'));
      final current = Version.parse((manifest as Map)['version'] as String);
      final available = await checkAppUpdate(current);
      if (!mounted || !context.mounted) return;
      if (available == null) {
        _queue.report('No newer published release found.');
        return;
      }
      final openRelease = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Update available'),
          content: Text(
            'OniOnDLP ${available.version} is available. You are running $current.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('View release'),
            ),
          ],
        ),
      );
      if (openRelease == true &&
          mounted &&
          !await launchUrl(
            available.url,
            mode: LaunchMode.externalApplication,
          )) {
        _queue.report('Could not open the release page.', error: true);
      }
    } catch (error) {
      if (mounted) _queue.report('Update check failed. $error', error: true);
    } finally {
      if (mounted) _update(() => _checkingForUpdates = false);
    }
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
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ask for a folder before downloading'),
                value: settings['ask_folder'] == true,
                onChanged: (value) => _save({'ask_folder': value}),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Video preview'),
                value: settings['video_preview'] == true,
                onChanged: (value) => _save({'video_preview': value}),
              ),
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
                    tooltip: 'Refresh tools',
                    onPressed: _loadTools,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              _pathSetting('Tools folder', 'tools_dir', refresh: true),
              const SizedBox(height: 8),
              _pathSetting('FFmpeg folder', 'ffmpeg_dir', refresh: true),
              const SizedBox(height: 8),
              _pathSetting('Deno folder', 'deno_dir', refresh: true),
              if (_tools != null) ...[
                const SizedBox(height: 12),
                for (final tool in _tools!.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          tool.value == null
                              ? Icons.info_outline
                              : Icons.check_circle_outline,
                          color: tool.value == null ? _muted : success,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        SizedBox(width: 75, child: Text(tool.key)),
                        Expanded(
                          child: SelectableText(
                            tool.value as String? ?? 'Not found',
                            style: TextStyle(color: _muted, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _box(
          Row(
            children: [
              _label('APP UPDATES'),
              const Spacer(),
              TextButton.icon(
                onPressed: _checkingForUpdates
                    ? null
                    : () => _checkForUpdates(context),
                icon: const Icon(Icons.system_update_alt),
                label: Text(
                  _checkingForUpdates ? 'Checking…' : 'Check for updates',
                ),
              ),
            ],
          ),
          padding: 12,
        ),
        const SizedBox(height: 12),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('COOKIES'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use browser cookies'),
                value: settings['use_browser_cookies'] == true,
                onChanged: (value) => _save({'use_browser_cookies': value}),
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
      if (refresh && mounted) await _loadTools();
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
