part of 'main.dart';

const _pasteHint =
    'Paste links, one per line or separated by commas or spaces.\n'
    'Supported sites: $supportedSites.';

extension _Downloads on _OniOnDlpState {
  Widget _downloadsView(BuildContext context) {
    final counts = <String, int>{};
    for (final item in _queue.items) {
      counts.update(item.source, (value) => value + 1, ifAbsent: () => 1);
    }
    final summary = counts.entries
        .map((entry) => '${entry.key} (${entry.value})')
        .join('  ·  ');
    return ListView(
      key: const PageStorageKey('downloads'),
      children: [
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _label('LINKS'),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      summary,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                  ),
                  Text(
                    '${_queue.items.length} items',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                  IconButton(
                    tooltip: 'Import TXT',
                    onPressed: _importTxt,
                    icon: const Icon(Icons.upload_file_outlined),
                  ),
                  IconButton(
                    tooltip: 'Full editor',
                    onPressed: () => _fullEditor(context),
                    icon: const Icon(Icons.open_in_full),
                  ),
                  IconButton(
                    tooltip: _linksCollapsed
                        ? 'Expand links'
                        : 'Collapse links',
                    onPressed: () =>
                        _update(() => _linksCollapsed = !_linksCollapsed),
                    icon: Icon(
                      _linksCollapsed ? Icons.expand_more : Icons.expand_less,
                    ),
                  ),
                ],
              ),
              if (!_linksCollapsed)
                Container(
                  height: 220,
                  decoration: BoxDecoration(
                    color: _editor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: TextField(
                    controller: _links,
                    focusNode: _linkFocus,
                    expands: true,
                    minLines: null,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    onChanged: _linksChanged,
                    decoration: const InputDecoration(
                      hintText: _pasteHint,
                      hintMaxLines: 4,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.all(12),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _label('VIDEOS'),
            const Spacer(),
            if (_queue.hasWork || _queue.hasStopped) ...[
              TextButton.icon(
                onPressed: _queue.hasWork
                    ? _queue.stopAll
                    : () {
                        for (final item in _queue.items.where(
                          (item) => item.stopped,
                        )) {
                          _queue.resume(item);
                        }
                      },
                icon: Icon(_queue.hasWork ? Icons.stop : Icons.play_arrow),
                label: Text(_queue.hasWork ? 'Stop all' : 'Resume all'),
              ),
              TextButton.icon(
                onPressed: () async {
                  if (await _confirm(
                        context,
                        'Cancel downloads?',
                        'Remove unfinished download data?',
                        'Cancel all',
                      ) &&
                      mounted) {
                    await _queue.cancelAll();
                  }
                },
                icon: const Icon(Icons.cancel_outlined),
                label: const Text('Cancel all'),
              ),
            ],
            if (_queue.items.isNotEmpty) ...[
              IconButton(
                tooltip: 'Download options',
                color: accent,
                onPressed: () => _update(() => _options = !_options),
                icon: const Icon(Icons.settings_outlined),
              ),
              IconButton(
                tooltip: _queue.compact ? 'Detailed' : 'Compact',
                color: accent,
                onPressed: _queue.toggleCompact,
                icon: Icon(
                  _queue.compact ? Icons.unfold_more : Icons.unfold_less,
                ),
              ),
            ],
          ],
        ),
        if (_options && _queue.items.isNotEmpty) ...[
          _batchPanel(),
          const SizedBox(height: 12),
        ],
        if (_queue.items.isEmpty)
          _box(
            SizedBox(
              height: 90,
              child: Center(
                child: Text(
                  'Paste a link to get started.',
                  style: TextStyle(color: _muted),
                ),
              ),
            ),
          ),
        for (final item in _queue.items)
          Padding(
            key: ValueKey(item.id),
            padding: const EdgeInsets.only(bottom: 12),
            child: _mediaCard(context, item),
          ),
      ],
    );
  }

  Future<void> _fullEditor(BuildContext context) async {
    _linkFocus.unfocus();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Links'),
        content: SizedBox(
          width: 860,
          height: 480,
          child: TextField(
            controller: _links,
            autofocus: true,
            expands: true,
            minLines: null,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            onChanged: _linksChanged,
            decoration: const InputDecoration(
              hintText: _pasteHint,
              hintMaxLines: 4,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _batchPanel() {
    final videoHeights =
        _queue.items.expand((item) => item.resolutions).toSet().toList()
          ..sort((a, b) => b.compareTo(a));
    final available = qualities(_batchFormat, videoHeights.take(4).toList());
    final selected = available.contains(_batchQuality)
        ? _batchQuality
        : available.first;
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Batch mode',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              _choiceButton(
                'Individual',
                !_batchAll,
                () => _update(() => _batchAll = false),
              ),
              _choiceButton(
                'All',
                _batchAll,
                () => _update(() => _batchAll = true),
              ),
            ],
          ),
          if (!_batchAll) ...[
            const SizedBox(height: 12),
            Text(
              'Choose a format and download from each item.',
              style: TextStyle(fontSize: 11, color: _muted),
            ),
          ],
          if (_batchAll) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _formatField(
                  _batchFormat,
                  formats,
                  (value) => _update(() {
                    _batchFormat = value!;
                    _batchQuality = qualities(value, videoHeights).first;
                  }),
                ),
                Text('Quality', style: TextStyle(fontSize: 12, color: _muted)),
                for (final quality in available)
                  _choiceButton(
                    qualityLabel(_batchFormat, quality),
                    selected == quality,
                    () => _update(() => _batchQuality = quality),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Link types',
                  style: TextStyle(fontSize: 12, color: _muted),
                ),
                for (final (mode, label) in [
                  ('video', 'Videos / audio'),
                  ('playlist', 'Playlists'),
                  ('stream', 'Streams'),
                ])
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        visualDensity: VisualDensity.compact,
                        value: _batchTypes.contains(mode),
                        onChanged: (enabled) => _update(() {
                          if (enabled == true) {
                            _batchTypes.add(mode);
                          } else {
                            _batchTypes.remove(mode);
                          }
                        }),
                      ),
                      GestureDetector(
                        onTap: () => _update(() {
                          if (!_batchTypes.remove(mode)) _batchTypes.add(mode);
                        }),
                        child: Text(
                          label,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _batchTypes.isEmpty
                    ? null
                    : () {
                        _batchQuality = selected;
                        unawaited(_startBatch());
                      },
                icon: const Icon(Icons.download),
                label: const Text('Download'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _formatField(
    String format,
    List<String> available,
    ValueChanged<String?>? change,
  ) {
    return SizedBox(
      width: 114,
      child: DropdownButtonFormField<String>(
        key: ValueKey(format),
        initialValue: format,
        style: TextStyle(fontFamily: 'Inter', fontSize: 13, color: _foreground),
        dropdownColor: _card,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        items: [
          for (final value in available)
            DropdownMenuItem(value: value, child: Text(value.toUpperCase())),
        ],
        onChanged: change,
      ),
    );
  }

  Widget _mediaCard(BuildContext context, MediaItem item) {
    final existing = _existing(item.files);
    final label =
        '${item.source == 'SoundCloud' && item.mode == 'video' ? 'AUDIO' : item.mode.toUpperCase()} · ${item.source}';
    final state = Text(
      item.running && item.progress > 0
          ? '${item.status} ${(item.progress * 100).round()}%'
          : item.status,
      style: TextStyle(
        color: item.error.isEmpty ? _muted : danger,
        fontSize: 11,
      ),
      overflow: TextOverflow.ellipsis,
    );
    final corners = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: item.collapsed ? 'Expand item' : 'Collapse item',
          onPressed: () => _update(() => item.collapsed = !item.collapsed),
          icon: Icon(item.collapsed ? Icons.expand_more : Icons.expand_less),
        ),
        IconButton(
          tooltip: 'Remove item',
          onPressed: item.control != null || item.status == 'Cancelling...'
              ? null
              : () => _removeDownload(item),
          icon: const Icon(Icons.close, color: danger),
        ),
      ],
    );
    final tag = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xff293c6d),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        child: Text(
          label,
          style: const TextStyle(color: Color(0xffd8e4ff), fontSize: 10),
        ),
      ),
    );
    final actions = _itemActions(context, item, existing);
    if (item.collapsed) {
      return _box(
        Row(
          children: [
            tag,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [_itemTitle(context, item), state],
              ),
            ),
            ...actions,
            corners,
          ],
        ),
        padding: 10,
      );
    }
    final placeholder = ColoredBox(
      color: const Color(0xff24314c),
      child: const Center(
        child: Icon(
          Icons.play_circle_outline,
          size: 41,
          color: Color(0xff8ca9ff),
        ),
      ),
    );
    final thumbnail = ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: 170,
        height: 96,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item.thumbnail.isEmpty)
              placeholder
            else
              Image.network(
                item.thumbnail,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder,
              ),
            if (_queue.settings['video_preview'] == true &&
                (existing != null ||
                    item.preview != null ||
                    item.youtubeId != null))
              Center(
                child: IconButton.filled(
                  tooltip: 'Open preview',
                  onPressed: () => _openPreview(context, item),
                  icon: const Icon(Icons.play_arrow),
                ),
              ),
          ],
        ),
      ),
    );
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              thumbnail,
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _itemTitle(context, item),
                    const SizedBox(height: 5),
                    Text(
                      [
                        if (item.channel.isNotEmpty) item.channel,
                        if (item.duration != null) timestamp(item.duration!),
                      ].join(' · '),
                      style: TextStyle(color: _muted, fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        tag,
                        const SizedBox(width: 8),
                        Expanded(child: state),
                      ],
                    ),
                  ],
                ),
              ),
              corners,
            ],
          ),
          if (item.mode == 'video' && item.enabled) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _label('CUT'),
                _cutField(
                  ValueKey('${item.id}-start'),
                  item.start,
                  'Start · 00:00:00',
                  item.editable,
                  (value) => item.start = value,
                ),
                Text('to', style: TextStyle(color: _muted, fontSize: 12)),
                _cutField(
                  ValueKey('${item.id}-end'),
                  item.end,
                  'End · Full',
                  item.editable,
                  (value) => item.end = value,
                ),
                Text(
                  'Blank = full video',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ],
          if (item.mode == 'stream') ...[
            const SizedBox(height: 8),
            Text(
              'Live capture · max ${_queue.settings['stream_limit_minutes'] ?? 60} min',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ],
          if (item.running || item.progress > 0) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: item.progress,
              color: item.status == 'Completed' ? success : accent,
            ),
          ],
          if (item.error.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              item.error,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (item.enabled)
                _formatField(
                  item.format,
                  item.availableFormats,
                  item.editable
                      ? (value) => _update(() => item.format = value!)
                      : null,
                ),
              if (item.downloadable)
                for (final quality in qualities(item.format, item.resolutions))
                  OutlinedButton(
                    onPressed: () => _start(item, quality),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _foreground,
                      side: BorderSide(color: _border),
                      minimumSize: const Size(84, 36),
                      textStyle: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                      ),
                    ),
                    child: Text(qualityLabel(item.format, quality)),
                  ),
              ...actions,
            ],
          ),
        ],
      ),
      padding: 15,
    );
  }

  Widget _cutField(
    Key key,
    String value,
    String hint,
    bool enabled,
    ValueChanged<String> change,
  ) => SizedBox(
    width: 155,
    child: TextFormField(
      key: key,
      initialValue: value,
      enabled: enabled,
      onChanged: change,
      decoration: InputDecoration(hintText: hint),
    ),
  );

  Widget _itemTitle(BuildContext context, MediaItem item) => _InlineFilename(
    key: ValueKey(item.id),
    title: item.displayName,
    editable: item.enabled && item.editable,
    maxLines: item.collapsed ? 1 : 2,
    onSaved: (value) => _update(() => item.filename = value),
  );

  List<Widget> _itemActions(
    BuildContext context,
    MediaItem item,
    String? existing,
  ) => [
    if (item.stopped)
      FilledButton.icon(
        onPressed: () => _queue.resume(item),
        icon: const Icon(Icons.play_arrow),
        label: const Text('Resume'),
      )
    else if (item.running || item.pending)
      OutlinedButton.icon(
        onPressed: item.control == null && item.status != 'Cancelling...'
            ? () => _queue.stop(item)
            : null,
        icon: const Icon(Icons.stop),
        label: const Text('Stop'),
      )
    else if (item.status == 'Exists')
      FilledButton(
        onPressed: () async {
          if (await _confirm(
                context,
                'Replace file?',
                item.displayName,
                'Replace',
              ) &&
              mounted) {
            await _start(item, item.job!['quality'] as int, replace: true);
          }
        },
        child: const Text('Replace'),
      )
    else if (item.downloadable && item.collapsed)
      FilledButton.icon(
        onPressed: () => _update(() {
          item.collapsed = false;
        }),
        icon: const Icon(Icons.download),
        label: const Text('Download'),
      ),
    if (item.running || item.pending || item.stopped)
      IconButton(
        tooltip: 'Cancel',
        onPressed: item.control == null && item.status != 'Cancelling...'
            ? () async {
                if (await _confirm(
                      context,
                      'Cancel download?',
                      'Remove unfinished download data?',
                      'Cancel download',
                    ) &&
                    mounted) {
                  await _queue.cancel(item);
                }
              }
            : null,
        icon: const Icon(Icons.cancel_outlined),
      ),
    if (item.status == 'Metadata unavailable')
      IconButton(
        tooltip: 'Retry metadata',
        onPressed: () => _queue.reprobe(item),
        icon: const Icon(Icons.refresh),
      ),
    if (item.diagnostic.isNotEmpty && item.error.isNotEmpty)
      IconButton(
        tooltip: 'Details',
        onPressed: () =>
            _showText(context, 'Download details', item.diagnostic),
        icon: const Icon(Icons.info_outline),
      ),
    if (item.files.isNotEmpty)
      IconButton(
        tooltip: 'Open folder',
        onPressed: existing == null
            ? null
            : () => _openPath(p.dirname(existing), directory: true),
        icon: const Icon(Icons.folder_open),
      ),
  ];
}

class _InlineFilename extends StatefulWidget {
  const _InlineFilename({
    required this.title,
    required this.editable,
    required this.maxLines,
    required this.onSaved,
    super.key,
  });
  final String title;
  final bool editable;
  final int maxLines;
  final ValueChanged<String> onSaved;

  @override
  State<_InlineFilename> createState() => _InlineFilenameState();
}

class _InlineFilenameState extends State<_InlineFilename> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) _finish(save: true);
    });
  }

  void _finish({required bool save}) {
    if (!_editing) return;
    setState(() => _editing = false);
    final value = _controller.text.trim();
    if (save && widget.editable && value != widget.title) widget.onSaved(value);
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
    if (_editing && widget.editable) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _finish(save: false),
        },
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          style: style,
          decoration: const InputDecoration(isDense: true),
          onSubmitted: (_) => _finish(save: true),
        ),
      );
    }
    return Tooltip(
      message: widget.editable ? 'Rename' : widget.title,
      child: InkWell(
        mouseCursor: widget.editable
            ? SystemMouseCursors.text
            : SystemMouseCursors.basic,
        onTap: widget.editable
            ? () {
                _controller.value = TextEditingValue(
                  text: widget.title,
                  selection: TextSelection(
                    baseOffset: 0,
                    extentOffset: widget.title.length,
                  ),
                );
                setState(() => _editing = true);
              }
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                widget.title,
                maxLines: widget.maxLines,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (widget.editable) ...[
              const SizedBox(width: 8),
              const Icon(Icons.edit_outlined, size: 15),
            ],
          ],
        ),
      ),
    );
  }
}
