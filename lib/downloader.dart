import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _downloadChannel = MethodChannel('aplayer/downloader');

class AplayerDownloaderSheet extends StatefulWidget {
  const AplayerDownloaderSheet({super.key});

  @override
  State<AplayerDownloaderSheet> createState() => _AplayerDownloaderSheetState();
}

class _AplayerDownloaderSheetState extends State<AplayerDownloaderSheet> {
  final _url = TextEditingController();
  final _server = TextEditingController();
  final _apiKey = TextEditingController();
  final Map<int, Map<String, dynamic>> _tasks = {};
  Timer? _poll;
  bool _starting = false;
  bool _lookingUp = false;
  bool _refreshing = false;
  bool _showServerSettings = false;
  String? _message;
  Map<String, dynamic>? _video;
  String _format = 'mp3';
  String _quality = '192';

  static const _extensions = {
    'mp3','m4a','aac','wav','ogg','opus','flac','wma',
    'mp4','m4v','webm','mkv','mov','3gp'
  };

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  Future<void> _loadSettings() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    _server.text = p.getString('aplayer_ytdlp_server') ?? '';
    _apiKey.text = p.getString('aplayer_ytdlp_key') ?? '';
    setState(() {});
  }

  Future<void> _saveSettings() async {
    final base = _server.text.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(base);
    if (uri == null || !uri.hasScheme || !['https', 'http'].contains(uri.scheme) || uri.host.isEmpty) {
      setState(() => _message = 'أدخل عنوان الخادم الصحيح، مثال: https://your-server.example');
      return;
    }
    final p = await SharedPreferences.getInstance();
    await p.setString('aplayer_ytdlp_server', base);
    await p.setString('aplayer_ytdlp_key', _apiKey.text.trim());
    if (!mounted) return;
    setState(() {
      _server.text = base;
      _showServerSettings = false;
      _message = 'تم حفظ إعدادات الخادم على هذا الجهاز.';
      _video = null;
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _url.dispose();
    _server.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  String? _validateDirect(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      return 'أدخل رابطاً صحيحاً يبدأ بـ https:// أو http://';
    }
    final ext = uri.path.split('.').last.toLowerCase();
    if (!_extensions.contains(ext)) return 'هذا ليس رابط ملف مباشر معروفاً.';
    return null;
  }

  bool get _isYoutube {
    final uri = Uri.tryParse(_url.text.trim());
    final host = uri?.host.toLowerCase() ?? '';
    return host == 'youtu.be' || host == 'youtube.com' || host.endsWith('.youtube.com') || host == 'youtube-nocookie.com' || host.endsWith('.youtube-nocookie.com');
  }

  Map<String, String> _headers() => {
    if (_apiKey.text.trim().isNotEmpty) 'Authorization': 'Bearer ${_apiKey.text.trim()}',
  };

  Future<Map<String, dynamic>> _requestJson(String path, Map<String, String> query) async {
    final base = _server.text.trim().replaceFirst(RegExp(r'/+$'), '');
    final root = Uri.tryParse(base);
    if (root == null || !root.hasScheme || root.host.isEmpty) throw Exception('اضبط عنوان خادم YouTube أولاً.');
    final uri = root.replace(path: '${root.path.replaceFirst(RegExp(r'/+$'), '')}$path', queryParameters: query);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(uri);
      _headers().forEach((name, value) => req.headers.add(name, value));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 45));
      final body = await utf8.decoder.bind(res).join();
      final data = jsonDecode(body);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception(data is Map ? (data['error'] ?? 'خطأ من الخادم') : 'خطأ من الخادم (${res.statusCode})');
      }
      if (data is! Map<String, dynamic>) throw Exception('استجابة الخادم غير صالحة.');
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _lookupYoutube() async {
    final value = _url.text.trim();
    if (!_isYoutube) {
      setState(() => _message = 'ألصق رابط فيديو YouTube صالحاً.');
      return;
    }
    setState(() { _lookingUp = true; _message = null; _video = null; });
    try {
      final data = await _requestJson('/api/info', {'url': value});
      if (!mounted) return;
      setState(() {
        _video = data;
        _message = 'تم العثور على الفيديو. اختر الصيغة والجودة ثم ابدأ التنزيل.';
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'تعذر جلب معلومات الفيديو: $e');
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  Future<void> _start() async {
    final value = _url.text.trim();
    setState(() { _starting = true; _message = null; });
    try {
      String downloadUrl;
      String? title;
      String? filename;
      if (_isYoutube) {
        if (_server.text.trim().isEmpty) throw Exception('افتح إعدادات الخادم وأدخل عنوان خادم YouTube.');
        final info = _video ?? await _requestJson('/api/info', {'url': value});
        title = (info['title'] as String?)?.trim();
        final base = _server.text.trim().replaceFirst(RegExp(r'/+$'), '');
        final root = Uri.parse(base);
        final uri = root.replace(
          path: '${root.path.replaceFirst(RegExp(r'/+$'), '')}/api/download',
          queryParameters: {'url': value, 'format': _format, 'quality': _quality},
        );
        downloadUrl = uri.toString();
        final safeTitle = (title ?? 'youtube_media').replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
        filename = '${safeTitle.isEmpty ? 'youtube_media' : safeTitle}.${_format == 'mp3' ? 'mp3' : 'mp4'}';
      } else {
        final error = _validateDirect(value);
        if (error != null) throw Exception(error);
        downloadUrl = value;
      }
      final id = await _downloadChannel.invokeMethod<int>('enqueue', {
        'url': downloadUrl,
        if (title != null && title.isNotEmpty) 'title': title,
        if (filename != null) 'fileName': filename,
        if (_isYoutube) 'headers': _headers(),
      });
      if (id == null) throw Exception('لم يُرجع النظام رقم مهمة التنزيل.');
      _url.clear();
      if (mounted) setState(() => _video = null);
      await _refresh();
      if (mounted) setState(() => _message = 'بدأ التنزيل. ستجد الملف في مجلد Music/Aplayer.');
    } on PlatformException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'تعذر بدء التنزيل.');
    } catch (e) {
      if (mounted) setState(() => _message = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final rows = await _downloadChannel.invokeMethod<List<dynamic>>('list') ?? [];
      if (!mounted) return;
      final next = <int, Map<String, dynamic>>{};
      for (final row in rows) {
        final m = Map<String, dynamic>.from(row as Map);
        next[(m['id'] as num).toInt()] = m;
      }
      if (next.toString() != _tasks.toString()) setState(() { _tasks
        ..clear()
        ..addAll(next);
      });
    } catch (_) {
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _cancel(int id) async {
    try {
      await _downloadChannel.invokeMethod('cancel', {'id': id});
      await _refresh();
    } catch (_) {}
  }

  String _size(dynamic n) {
    final v = (n as num?)?.toInt() ?? -1;
    if (v < 0) return '—';
    if (v < 1024) return '$v B';
    if (v < 1024 * 1024) return '${(v / 1024).toStringAsFixed(1)} KB';
    return '${(v / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _status(Map<String, dynamic> m) {
    switch (m['status']) {
      case 'running': return 'جارٍ التنزيل';
      case 'pending': return 'في الانتظار';
      case 'paused': return 'متوقف مؤقتاً';
      case 'success': return 'اكتمل';
      case 'failed': return 'فشل التنزيل';
      default: return 'غير معروف';
    }
  }

  Widget _serverSettings(ColorScheme cs) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: cs.surfaceContainerHighest.withOpacity(.45), borderRadius: BorderRadius.circular(16)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('إعداد خادم YouTube', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      TextField(controller: _server, keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'عنوان الخادم', hintText: 'https://your-server.example', prefixIcon: Icon(Icons.dns_outlined))),
      const SizedBox(height: 8),
      TextField(controller: _apiKey, obscureText: true,
        decoration: const InputDecoration(labelText: 'مفتاح API (اختياري)', prefixIcon: Icon(Icons.key_rounded))),
      const SizedBox(height: 8),
      Row(children: [
        TextButton(onPressed: () => setState(() => _showServerSettings = false), child: const Text('إلغاء')),
        const Spacer(),
        FilledButton(onPressed: _saveSettings, child: const Text('حفظ الإعدادات')),
      ]),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Container(width: 38, height: 4,
              decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(8)))),
            const SizedBox(height: 18),
            Row(children: [
              Container(width: 46, height: 46,
                decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFFFF3355), Color(0xFF8F0E24)]), borderRadius: BorderRadius.circular(15)),
                child: const Icon(Icons.downloading_rounded, color: Colors.white, size: 26)),
              const SizedBox(width: 12),
              const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Aplayer Downloader', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                SizedBox(height: 2),
                Text('ملفات مباشرة وYouTube عبر خادمك الخاص', style: TextStyle(fontSize: 12)),
              ])),
              IconButton(onPressed: () => setState(() => _showServerSettings = !_showServerSettings),
                tooltip: 'إعداد الخادم', icon: const Icon(Icons.settings_ethernet_rounded)),
            ]),
            if (_showServerSettings) ...[const SizedBox(height: 14), _serverSettings(cs)],
            const SizedBox(height: 16),
            TextField(
              controller: _url, keyboardType: TextInputType.url,
              decoration: InputDecoration(
                hintText: 'ألصق رابط YouTube أو رابط ملف مباشر',
                prefixIcon: const Icon(Icons.link_rounded),
                suffixIcon: IconButton(icon: const Icon(Icons.content_paste_rounded), tooltip: 'لصق', onPressed: () async {
                  final d = await Clipboard.getData(Clipboard.kTextPlain);
                  if (d?.text != null) setState(() { _url.text = d!.text!.trim(); _video = null; });
                }),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onChanged: (_) => setState(() { _message = null; _video = null; }),
            ),
            if (_isYoutube) ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: SegmentedButton<String>(segments: const [
                  ButtonSegment(value: 'mp3', label: Text('MP3'), icon: Icon(Icons.music_note_rounded)),
                  ButtonSegment(value: 'mp4', label: Text('MP4'), icon: Icon(Icons.video_file_rounded)),
                ], selected: {_format}, onSelectionChanged: (v) => setState(() { _format = v.first; _quality = v.first == 'mp3' ? '192' : '720'; _video = null; }))),
                const SizedBox(width: 8),
                SizedBox(width: 112, child: DropdownButtonFormField<String>(
                  value: _quality,
                  decoration: const InputDecoration(labelText: 'الجودة', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                  items: (_format == 'mp3' ? const ['128', '192', '256', '320'] : const ['360', '480', '720', '1080']).map((v) => DropdownMenuItem(value: v, child: Text(_format == 'mp3' ? '$v kbps' : '$v p'))).toList(),
                  onChanged: (v) => setState(() { _quality = v ?? _quality; _video = null; }),
                )),
              ]),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: _lookingUp ? null : _lookupYoutube,
                icon: _lookingUp ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.search_rounded),
                label: Text(_lookingUp ? 'جارٍ فحص الفيديو...' : 'فحص الفيديو')),
              if (_video != null) ...[
                const SizedBox(height: 8),
                Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withOpacity(.45), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    const Icon(Icons.ondemand_video_rounded, color: Color(0xFFE0233C), size: 28),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text((_video!['title'] as String?) ?? 'فيديو YouTube', maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (_video!['duration_string'] != null) Text('المدة: ${_video!['duration_string']}', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                    ])),
                    const Icon(Icons.check_circle_rounded, color: Color(0xFF4B9B70)),
                  ]),
                ),
              ],
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _starting ? null : _start,
              icon: _starting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.download_rounded),
              label: Text(_starting ? 'جارٍ بدء التنزيل...' : 'تنزيل'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD81F36), minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15))),
            ),
            if (_message != null) ...[const SizedBox(height: 10), Text(_message!, style: TextStyle(fontSize: 12, color: cs.secondary))],
            const SizedBox(height: 14),
            Row(children: [
              const Text('مهام التنزيل', style: TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh_rounded), visualDensity: VisualDensity.compact),
            ]),
            if (_tasks.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('لا توجد تنزيلات بعد', textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)))
            else
              ConstrainedBox(constraints: const BoxConstraints(maxHeight: 220), child: ListView(
                shrinkWrap: true, children: _tasks.entries.toList().reversed.map((entry) {
                  final id = entry.key; final m = entry.value;
                  final total = (m['total'] as num?)?.toInt() ?? -1;
                  final done = (m['downloaded'] as num?)?.toInt() ?? 0;
                  final progress = total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : null;
                  final active = m['status'] == 'running' || m['status'] == 'pending';
                  return Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [const Icon(Icons.insert_drive_file_outlined, size: 18), const SizedBox(width: 8),
                      Expanded(child: Text((m['title'] as String?) ?? 'ملف وسائط', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text(_status(m), style: TextStyle(fontSize: 11, color: cs.secondary)),
                      if (active) IconButton(visualDensity: VisualDensity.compact, onPressed: () => _cancel(id), icon: const Icon(Icons.close_rounded, size: 18)),
                    ]),
                    LinearProgressIndicator(value: progress, minHeight: 4, borderRadius: BorderRadius.circular(8)),
                    const SizedBox(height: 4),
                    Text('${_size(done)} / ${_size(total)}', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  ]));
                }).toList(),
              )),
            const SizedBox(height: 6),
            Text('يتطلب تنزيل YouTube تشغيل خادمك الخاص وإدخال عنوانه في إعدادات الخادم. استخدمه للمحتوى الذي تملك حق تنزيله.',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ],
        )),
      ),
    );
  }
}
