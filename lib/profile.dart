// 3D-машина, список привязанных телефонов и «О приложении».
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'main.dart';

const kDevName = 'AVTOMAX';
const kDevPhone = '+996 709 245 555';
const kAppVersion = '1.3';

/// фото машины (assets/i60.webp) в скруглённой карточке с подсветкой состояния замков
class Car3D extends StatelessWidget {
  const Car3D({super.key, required this.locked});
  final bool locked;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [BoxShadow(color: (locked ? kAccent : kWarm).withValues(alpha: 0.35), blurRadius: 24)],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Image.asset('assets/i60.webp', fit: BoxFit.cover, width: double.infinity),
        ),
      );
}
/// привязанные телефоны (до 5)
class DevicesCard extends StatefulWidget {
  const DevicesCard({super.key, required this.api});
  final Api api;
  @override
  State<DevicesCard> createState() => _DevicesCardState();
}

class _DevicesCardState extends State<DevicesCard> {
  List<Map<String, dynamic>> devices = [];
  int max = 5;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await widget.api.devices();
      if (!mounted) return;
      setState(() {
        devices = ((r['devices'] as List?) ?? []).cast<Map>().map((m) => m.cast<String, dynamic>()).toList();
        max = (r['max'] ?? 5) as int;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = 'Не удалось загрузить список');
    }
  }

  Future<void> remove(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: kCard,
        title: Text('Отвязать ${d['name'] ?? 'устройство'}?'),
        content: const Text('Этот телефон больше не сможет управлять машиной.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Отвязать')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.api.unpairDevice(d['id']);
    load();
  }

  static String _date(dynamic t) {
    if (t is! num) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(t.toInt() * 1000).toLocal();
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('Устройства: ${devices.length} из $max',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            if (error != null) Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
            for (final d in devices)
              ListTile(
                leading: Icon(d['name'] == 'iPhone' ? Icons.phone_iphone : Icons.phone_android,
                    color: d['me'] == true ? kAccent : kMuted),
                title: Text('${d['name'] ?? 'Телефон'}${d['me'] == true ? ' (этот)' : ''}'),
                subtitle: Text('Привязан ${_date(d['added'])}'),
                trailing: d['me'] == true
                    ? null
                    : IconButton(icon: const Icon(Icons.link_off), tooltip: 'Отвязать', onPressed: () => remove(d)),
              ),
          ]),
        ),
      );
}

/// «О приложении» — данные разработчика
class AboutCard extends StatelessWidget {
  const AboutCard({super.key});

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('О приложении', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Text('Мастер аккаунт $kAppVersion — управление GAC AION I60', style: TextStyle(color: kMuted)),
            const SizedBox(height: 12),
            const Text('Разработчик: $kDevName', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 4),
            InkWell(
              onTap: () => launchUrl(Uri.parse('tel:+996709245555')),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [Icon(Icons.phone, size: 18, color: kAccent), SizedBox(width: 8), Text(kDevPhone)]),
              ),
            ),
            InkWell(
              onTap: () => launchUrl(Uri.parse('https://instagram.com/auto.maxkg'), mode: LaunchMode.externalApplication),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [Icon(Icons.camera_alt_outlined, size: 18, color: kAccent), SizedBox(width: 8), Text('Instagram: @auto.maxkg')]),
              ),
            ),
            const SizedBox(height: 8),
          ]),
        ),
      );
}
