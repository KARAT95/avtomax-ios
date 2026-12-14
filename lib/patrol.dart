import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// «Дозор»: живая картинка с камер кругового обзора машины.
/// Пока экран открыт, телефон раз в 5 с говорит серверу, какую камеру
/// смотреть (/app/watch), и забирает новый кадр (/app/frame) ~3 раза в секунду.
/// Закрыли экран — машина перестаёт слать видео через 20 с.
class PatrolPage extends StatefulWidget {
  const PatrolPage({super.key, required this.server, required this.token});
  final String server, token;

  @override
  State<PatrolPage> createState() => _PatrolPageState();
}

class _PatrolPageState extends State<PatrolPage> {
  static const cams = [('10', 'Перед'), ('11', 'Зад'), ('12', 'Лево'), ('13', 'Право')];
  String cam = '10';
  Uint8List? img;
  int frameTime = 0, lastTime = 0;
  String status = 'Подключаемся к машине…';
  Timer? watchT, frameT;
  bool loading = false;

  Map<String, String> get _h => {'Authorization': 'Bearer ${widget.token}', 'Content-Type': 'application/json'};

  @override
  void initState() {
    super.initState();
    _watch();
    watchT = Timer.periodic(const Duration(seconds: 5), (_) => _watch());
    frameT = Timer.periodic(const Duration(milliseconds: 350), (_) => _frame());
  }

  @override
  void dispose() {
    watchT?.cancel();
    frameT?.cancel();
    http.post(Uri.parse('${widget.server}/api/v1/app/watch'), headers: _h, body: jsonEncode({'cam': ''}));
    super.dispose();
  }

  Future<void> _watch() async {
    try {
      await http
          .post(Uri.parse('${widget.server}/api/v1/app/watch'), headers: _h, body: jsonEncode({'cam': cam}))
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<void> _frame() async {
    if (loading) return;
    loading = true;
    try {
      final r = await http
          .get(Uri.parse('${widget.server}/api/v1/app/frame'), headers: _h)
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      final isJpeg = (r.headers['content-type'] ?? '').startsWith('image/');
      if (r.statusCode == 200 && isJpeg) {
        final t = int.tryParse(r.headers['x-time'] ?? '') ?? 0;
        if (r.headers['x-cam'] == cam && (t != frameTime || img == null)) {
          setState(() {
            img = r.bodyBytes;
            frameTime = t;
            status = '';
          });
        }
      } else if (r.statusCode == 200 && img == null) {
        final e = (jsonDecode(r.body) as Map)['err'];
        setState(() => status = e == 'busy'
            ? 'Камера занята штатным круговым обзором (360°) или регистратором. '
                'Закройте экран 360° на машине — картинка появится сама.'
            : e == 'gear'
                ? 'Дозор работает только на P. Машина не на парковке.'
                : e == 'nopic'
                ? 'Машина на связи, но камера не даёт картинку. Пробуем ещё…'
                : 'Ждём картинку… Машина включает камеру (до 30 с)');
      } else if (r.statusCode == 401) {
        setState(() => status = 'Телефон отвязан от машины');
      }
    } catch (e) {
      if (mounted && img == null) setState(() => status = 'Нет связи с сервером ($e)');
    } finally {
      loading = false;
    }
  }

  void _pick(String c) {
    if (c == cam) return;
    setState(() {
      cam = c;
      img = null;
      status = 'Переключаем камеру…';
    });
    _watch();
  }

  @override
  Widget build(BuildContext context) {
    final age = frameTime == 0 ? null : DateTime.now().millisecondsSinceEpoch ~/ 1000 - frameTime;
    return Scaffold(
      appBar: AppBar(title: const Text('Дозор'), backgroundColor: Colors.transparent),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: Stack(fit: StackFit.expand, children: [
                if (img != null)
                  InteractiveViewer(maxScale: 4, child: Image.memory(img!, gaplessPlayback: true, fit: BoxFit.contain)),
                if (img == null)
                  Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(status, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                      ),
                    ]),
                  ),
                if (img != null)
                  Positioned(
                    left: 12,
                    top: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                          color: (age ?? 99) < 5 ? Colors.red : Colors.grey, borderRadius: BorderRadius.circular(6)),
                      child: Text((age ?? 99) < 5 ? '● LIVE' : 'задержка ${age}с',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: SegmentedButton<String>(
              segments: [for (final c in cams) ButtonSegment(value: c.$1, label: Text(c.$2))],
              selected: {cam},
              onSelectionChanged: (s) => _pick(s.first),
              showSelectedIcon: false,
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text('Видео идёт через интернет машины, только пока открыт этот экран.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}
