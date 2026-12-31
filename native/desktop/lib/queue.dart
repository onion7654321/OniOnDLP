import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'core.dart';

const videoFormats = ['mp4', 'mkv', 'webm', 'mov', 'avi'];
const audioFormats = ['mp3', 'm4a', 'aac', 'opus', 'ogg', 'wav', 'flac'];
const formats = [...videoFormats, ...audioFormats];
const supportedSites = 'YouTube, Niconico, Facebook, X (Twitter), SoundCloud';

List<int> qualities(String format, [List<int> resolutions = const []]) {
  if (format == 'wav' || format == 'flac') return [0];
  if (format == 'opus') return [256, 192, 128];
  if (audioFormats.contains(format)) return [320, 256, 192, 128];
  return resolutions.isEmpty ? [0] : resolutions;
}

String qualityLabel(String format, int quality) {
  if (format == 'wav' || format == 'flac') return 'Lossless';
  if (audioFormats.contains(format)) return '$quality kbps';
  return quality == 0 ? 'Best available' : '${quality}p';
}

String timestamp(int seconds) => [
  seconds ~/ 3600,
  seconds ~/ 60 % 60,
  seconds % 60,
].map((part) => part.toString().padLeft(2, '0')).join(':');

int? readTime(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final parts = text.split(':');
  if (parts.length > 3 ||
      parts.any((part) => !RegExp(r'^\d+$').hasMatch(part))) {
    throw const FormatException('Enter seconds, MM:SS or HH:MM:SS.');
  }
  final values = parts.map(int.parse).toList();
  if (values.skip(1).any((part) => part >= 60)) {
    throw const FormatException('Minutes and seconds must be less than 60.');
  }
  return values.fold<int>(0, (total, part) => total * 60 + part);
}

// Keep this in sync with Rust's safe_name (including its UTF-8 byte limit).
String normalizeFilename(String raw, String format) {
  String sanitize(String input) {
    final buffer = StringBuffer();
    var bytes = 0;
    // Rust trims Unicode White_Space, not the byte order mark.
    final trimmed = input.replaceAll(
      RegExp(r'^[\u0009-\u000d\u0020\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+|[\u0009-\u000d\u0020\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+$'),
      '',
    );
    for (final rune in trimmed.runes) {
      final char = rune < 0x20 ||
              (rune >= 0x7f && rune <= 0x9f) ||
              '<>:"/\\|?*'.runes.contains(rune)
          ? '_'
          : String.fromCharCode(rune);
      final charBytes = utf8.encode(char).length;
      if (bytes + charBytes > 150) break;
      buffer.write(char);
      bytes += charBytes;
    }
    var value = buffer.toString().replaceFirst(RegExp(r'[ .]+$'), '');
    if (value.isEmpty) return '';
    final first = value.split('.').first.toUpperCase();
    final reserved = const {'CON', 'PRN', 'AUX', 'NUL'}.contains(first) ||
        RegExp(r'^(COM|LPT)[1-9]$').hasMatch(first);
    if (reserved) {
      final shortened = StringBuffer('_');
      var length = 1;
      for (final rune in value.runes) {
        final char = String.fromCharCode(rune);
        final charBytes = utf8.encode(char).length;
        if (length + charBytes > 150) break;
        shortened.write(char);
        length += charBytes;
      }
      value = shortened.toString().replaceFirst(RegExp(r'[ .]+$'), '');
    }
    return value;
  }

  final name = sanitize(raw);
  if (name.isEmpty) return '';
  final extension = '.${format.toLowerCase()}';
  final base = name.toLowerCase().endsWith(extension)
      ? sanitize(name.substring(0, name.length - extension.length))
      : name;
  // Use a conservative case-insensitive key, even on case-sensitive volumes.
  return base.toLowerCase();
}

String _id() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();
final _random = Random.secure();

class MediaItem {
  MediaItem(Fields link, this.collapsed)
    : url = link['url'] as String,
      source = link['source'] as String,
      mode = link['mode'] as String,
      status = link['enabled'] == true ? 'Loading...' : 'Unavailable',
      enabled = link['enabled'] == true,
      format = link['source'] == 'SoundCloud' ? 'mp3' : 'mp4';

  final String url;
  final String source;
  final bool enabled;
  String? get youtubeId {
    if (source != 'YouTube') return null;
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final parts = uri.pathSegments;
    final id = switch (parts) {
      [final id] when uri.host == 'youtu.be' => id,
      [final kind, final id]
          when ['shorts', 'live', 'embed', 'v'].contains(kind) =>
        id,
      ['watch'] => uri.queryParameters['v'],
      _ => null,
    };
    return id != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)
        ? id
        : null;
  }

  final id = _id();
  String mode;
  String status;
  String format;
  String title = '';
  String channel = '';
  String thumbnail = '';
  Fields? preview;
  String error = '';
  String diagnostic = '';
  Duration? previewPosition;
  String filename = '';
  String start = '';
  String end = '';
  String outputFolder = '';
  bool collapsed;
  int? duration;
  double progress = 0;
  List<int> resolutions = [];
  List<String> files = [];
  Fields? job;
  CoreCall? call;
  String? control;

  bool get running => [
    'Starting...',
    'Downloading',
    'Processing...',
    'Stopping...',
    'Cancelling...',
  ].contains(status);
  bool get pending => status == 'Queued';
  bool get stopped => status == 'Stopped';
  bool get editable => !running && !pending && !stopped;
  bool get downloadable => enabled && editable && status != 'Loading...';
  String get displayName => filename.isNotEmpty
      ? filename
      : title.isEmpty
      ? url
      : title;
  List<String> get availableFormats =>
      source == 'SoundCloud' ? audioFormats : formats;

  void metadata(Fields data) {
    title = data['title'] as String;
    channel = data['channel'] as String;
    thumbnail = data['thumbnail'] as String? ?? '';
    final source = data['preview'];
    preview = source is Map ? fields(source) : null;
    mode = data['mode'] as String;
    duration = (data['duration'] as num?)?.toInt();
    resolutions = (data['resolutions'] as List).cast<int>();
    status = 'Ready';
  }
}

class DownloadQueue extends ChangeNotifier {
  DownloadQueue(this.core);
  final Core core;
  final items = <MediaItem>[];
  final _probes = <MediaItem, CoreCall>{};
  final _previewQueue = <MediaItem>[];
  final _running = <MediaItem>{};
  final _queued = <MediaItem>[];
  final _activePaths = <String>{};
  final linkUrls = <String, String>{};
  bool compact = false;
  bool _disposed = false;
  int _checking = 0;
  int _edit = 0;
  Fields settings = {};
  String notice = 'Ready';
  bool hasError = false;

  bool get hasWork => items.any((item) => item.running || item.pending);
  bool get hasStopped => items.any((item) => item.stopped);
  int get parallel => ((settings['parallel_jobs'] as int?) ?? 1).clamp(1, 5);

  void report(String value, {bool error = false}) {
    notice = value;
    hasError = error;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> updateLinks(String text) async {
    final revision = ++_edit;
    try {
      final rows = await core.request('links', {'text': text}) as List;
      if (_disposed || revision != _edit) return;
      final links = rows.map(fields).toList();
      linkUrls
        ..clear()
        ..addEntries(
          links.map(
            (row) => MapEntry(
              row['original'] as String? ?? row['url'] as String,
              row['url'] as String,
            ),
          ),
        );
      final enabled = {
        for (final row in links)
          if (row['enabled'] == true) row['url']: row,
      }.values.toList();
      final disabled = links
          .where((row) => row['enabled'] != true)
          .map((row) => row['source'])
          .toSet();
      final shown = enabled.take(80);
      final current = shown.map((row) => row['url'] as String).toSet();
      for (final item in items.toList()) {
        if (!current.contains(item.url) && item.editable) _remove(item);
      }
      final known = items.map((item) => item.url).toSet();
      for (final link in shown) {
        if (known.add(link['url'] as String)) {
          final item = MediaItem(link, compact);
          items.add(item);
          _previewQueue.add(item);
        }
      }
      if (disabled.isNotEmpty) {
        notice = "Unavailable: ${disabled.join(', ')}.";
        hasError = true;
      } else if (enabled.length > 80) {
        notice = 'Showing the first 80 links.';
        hasError = true;
      } else if (text.trim().isNotEmpty && enabled.isEmpty) {
        notice = 'No downloadable links. Supported: $supportedSites.';
        hasError = true;
      } else if (!hasWork) {
        notice = 'Ready';
        hasError = false;
      }
      _pumpPreviews();
      _changed();
    } catch (error) {
      report(error.toString(), error: true);
    }
  }

  void _pumpPreviews() {
    while (!_disposed && _checking < 2 && _previewQueue.isNotEmpty) {
      final item = _previewQueue.removeAt(0);
      _checking++;
      unawaited(_probe(item));
    }
  }

  Future<void> _probe(MediaItem item) async {
    try {
      final call = await core.start('probe', arguments: {'url': item.url});
      if (_disposed || !items.contains(item)) {
        unawaited(call.send('cancel'));
      } else {
        _probes[item] = call;
      }
      final data = await call.result;
      if (items.contains(item)) item.metadata(fields(data));
    } catch (error) {
      if (items.contains(item)) {
        item.status = 'Metadata unavailable';
        item.error = error.toString();
      }
    } finally {
      _probes.remove(item);
      _checking--;
      _pumpPreviews();
      _changed();
    }
  }

  void reprobe(MediaItem item) {
    if (item.enabled && item.editable && item.status != 'Loading...') {
      item.status = 'Loading...';
      item.error = '';
      _previewQueue.add(item);
      _pumpPreviews();
      _changed();
    }
  }

  void enqueue(
    MediaItem item,
    String folder,
    String format,
    int quality, {
    bool replace = false,
  }) {
    if (!item.downloadable && !(replace && item.status == 'Exists')) return;
    try {
      final start = item.mode == 'video' ? readTime(item.start) : null;
      final end = item.mode == 'video' ? readTime(item.end) : null;
      if (end != null && end <= (start ?? 0)) {
        throw const FormatException('End must be after start.');
      }
      if (item.duration != null &&
          ((start ?? 0) >= item.duration! || (end ?? 0) > item.duration!) &&
          (start != null || end != null)) {
        throw const FormatException('Cut range exceeds media duration.');
      }
      item.format = format;
      item.job = {
        'id': _id(),
        'url': item.url,
        'title': item.title,
        'kind': format,
        'quality': quality,
        'folder': folder,
        'mode': item.mode,
        'start': start,
        'end': end,
        'filename': item.filename,
        'replace': replace,
      };
      item.outputFolder = folder;
      item.files = [];
      item.progress = 0;
      _schedule(item);
    } on FormatException catch (error) {
      report(error.message, error: true);
    }
  }

  void _schedule(MediaItem item) {
    item.status = 'Queued';
    item.error = '';
    item.control = null;
    _queued.add(item);
    _pumpDownloads();
    _changed();
  }

  void _pumpDownloads() {
    while (!_disposed && _running.length < parallel && _queued.isNotEmpty) {
      final index = _queued.indexWhere(
        (item) =>
            !_activePaths.contains(_pathKey(item)) &&
            (item.mode != 'stream' ||
                !_running.any((other) => other.mode == 'stream')),
      );
      if (index < 0) break;
      final item = _queued.removeAt(index);
      _running.add(item);
      _activePaths.add(_pathKey(item));
      item.status = 'Starting...';
      unawaited(_download(item));
    }
  }

  String _pathKey(MediaItem item) {
    final job = item.job!;
    final format = job['kind'] as String;
    final name = normalizeFilename(job['filename'] as String, format);
    return name.isEmpty || job['mode'] == 'playlist'
        ? '${job['folder']}|${job['mode']}|${job['url']}'
        : '${job['folder']}|$name|$format';
  }

  Future<void> _download(MediaItem item) async {
    final key = _pathKey(item);
    try {
      item.call = await core.start(
        'download',
        arguments: {'job': item.job},
        onEvent: (event) {
          switch (event['event']) {
            case 'progress':
              final previousPercent = (item.progress * 100).round();
              final previousStatus = item.status;
              item.progress = (event['progress'] as num).toDouble();
              if (item.control == null) {
                item.status = (event['status'] as String?) ?? 'Downloading';
              }
              if (previousStatus == item.status &&
                  previousPercent == (item.progress * 100).round()) {
                return;
              }
            case 'folder':
              item.outputFolder = event['folder'] as String;
            case 'warning':
              report(event['message'] as String, error: true);
          }
          _changed();
        },
      );
      final pendingControl = item.control ?? (_disposed ? 'stop' : null);
      if (pendingControl != null) unawaited(item.call!.send(pendingControl));
      final result = fields(await item.call!.result);
      item.status = result['status'] as String;
      item.error = result['error'] as String;
      item.diagnostic = result['log'] as String;
      item.files = (result['files'] as List).cast<String>();
      if (item.status == 'Completed') item.progress = 1;
      if (item.error.isNotEmpty) {
        report(item.error, error: item.status != 'Exists');
      } else {
        report(item.status);
      }
    } catch (error) {
      item.status = 'Failed';
      item.error = error.toString();
      report(item.error, error: true);
    } finally {
      item.call = null;
      item.control = null;
      _running.remove(item);
      _activePaths.remove(key);
      _pumpDownloads();
      _changed();
    }
  }

  void resume(MediaItem item) {
    if (item.stopped && item.job != null) _schedule(item);
  }

  void stop(MediaItem item) {
    if (item.pending) {
      _queued.remove(item);
      item.status = 'Stopped';
      _changed();
    } else if (item.running && item.control == null) {
      item.control = 'stop';
      item.status = 'Stopping...';
      unawaited(item.call?.send('stop'));
      _changed();
    }
  }

  void stopAll() {
    for (final item in [..._queued, ..._running]) {
      stop(item);
    }
  }

  Future<void> cancel(MediaItem item) async {
    if (item.running) {
      if (item.control == null) {
        item.control = 'cancel';
        item.status = 'Cancelling...';
        unawaited(item.call?.send('cancel'));
      }
    } else if (item.pending || item.stopped) {
      _queued.remove(item);
      item.status = 'Cancelling...';
      _changed();
      try {
        if (item.outputFolder.isNotEmpty && item.job != null) {
          await core.request('discard', {
            'folder': item.outputFolder,
            'id': item.job!['id'],
            'cancelled': true,
            'files': item.files,
          });
        }
        item.status = 'Cancelled';
        item.progress = 0;
      } catch (error) {
        item.status = 'Stopped';
        report(error.toString(), error: true);
      }
    }
    _changed();
  }

  Future<void> cancelAll() async {
    await Future.wait([
      for (final item in [
        ..._queued,
        ..._running,
        ...items.where((item) => item.stopped),
      ])
        cancel(item),
    ]);
  }

  Future<bool> remove(MediaItem item, VoidCallback markDeleted) async {
    if (!items.contains(item) ||
        item.control != null ||
        item.status == 'Cancelling...') {
      return false;
    }
    if (item.running || item.pending || item.stopped) {
      await cancel(item);
      if (item.stopped) return false;
    }
    if (_disposed || !items.contains(item)) return false;
    markDeleted();
    _remove(item);
    _changed();
    return true;
  }

  void _remove(MediaItem item) {
    items.remove(item);
    _previewQueue.remove(item);
    unawaited(_probes.remove(item)?.send('cancel'));
  }

  void toggleCompact() {
    compact = !compact;
    for (final item in items) {
      item.collapsed = compact;
    }
    _changed();
  }

  void setSettings(Fields value) {
    settings = value;
    _pumpDownloads();
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final call in _probes.values) {
      unawaited(call.send('cancel'));
    }
    for (final item in _running) {
      unawaited(item.call?.send('stop'));
    }
    super.dispose();
  }
}
