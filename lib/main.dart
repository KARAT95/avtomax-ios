// «Мастер аккаунт» — приложение владельца GAC T51 (Android и iOS, Flutter).
// Сервер: /api/v1/app/* на сервере лицензий (Master.java), агент на машине.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:crypto/crypto.dart' show sha256;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'ble.dart';
import 'patrol.dart';
import 'profile.dart';

/// адрес сервера; пусто = только Bluetooth (задаётся в «Профиле»)
String kServer = '';
const storage = FlutterSecureStorage();

const kBg = Color(0xFF071A3D);
const kCard = Color(0xFF0E2A5C);
const kCard2 = Color(0xFF163A78);
const kAccent = Color(0xFF4FA8FF);
const kWarm = Color(0xFFFF7A45);
const kCool = Color(0xFF4FC3F7);
const kOk = Color(0xFF34C77B);
const kMuted = Color(0xFFA3B8DC);

void main() => runApp(const MasterApp());

class MasterApp extends StatelessWidget {
  const MasterApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Мастер аккаунт',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kBg,
        colorScheme: const ColorScheme.dark(primary: kAccent, surface: kCard),
        useMaterial3: true,
        cardTheme: CardThemeData(
            color: kCard, elevation: 0, margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
      ),
      home: const Root(),
    );
  }
}

// ------------------------------------------------------------------ API
class Unauthorized implements Exception {
  const Unauthorized();
}

class Api {
  Api(this.token);
  final String token;
  Map<String, String> get _h => {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};

  static bool get enabled => kServer.isNotEmpty;

  static Future<Map<String, dynamic>> pair(String code) async {
    final r = await http
        .post(Uri.parse('$kServer/api/v1/app/pair'),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode({'code': code, 'name': Platform.isIOS ? 'iPhone' : 'Android'}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode == 429) throw 'Слишком много попыток, попробуйте через час';
    if (r.statusCode == 409) throw 'К машине уже привязано 5 устройств. Отвяжите одно в «Профиле» на другом телефоне.';
    if (r.statusCode != 200) throw 'Неверный или устаревший код';
    return jsonDecode(r.body);
  }

  Future<Map<String, dynamic>> state() async {
    if (!enabled) throw 'сервер не задан';
    final r = await http.get(Uri.parse('$kServer/api/v1/app/state'), headers: _h).timeout(const Duration(seconds: 15));
    if (r.statusCode == 401) throw const Unauthorized();
    if (r.statusCode != 200) throw 'Сервер: ${r.statusCode}';
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  /// sends a command and waits until the car has done it (up to ~90 s)
  Future<String> run(String type, [String value = '']) async {
    if (!enabled) throw 'Машина не рядом: подойдите ближе и включите Bluetooth';
    final r = await http.post(Uri.parse('$kServer/api/v1/app/cmd'),
        headers: _h, body: jsonEncode({'type': type, 'value': value}));
    if (r.statusCode == 401) throw const Unauthorized();
    if (r.statusCode != 200) throw 'Команда не принята (${r.statusCode})';
    final id = jsonDecode(r.body)['id'];
    for (var i = 0; i < 60; i++) {
      await Future.delayed(const Duration(milliseconds: 1500));
      final s = await http.get(Uri.parse('$kServer/api/v1/app/cmd?id=$id'), headers: _h);
      if (s.statusCode != 200) continue;
      final m = jsonDecode(utf8.decode(s.bodyBytes));
      if (m['status'] == 'done') return (m['msg'] ?? 'готово').toString();
      if (m['status'] == 'failed') throw (m['msg'] ?? 'ошибка').toString();
    }
    throw 'Машина не ответила';
  }

  Future<void> unpair() => http.post(Uri.parse('$kServer/api/v1/app/unpair'), headers: _h);

  /// привязанные к машине телефоны: {devices: [{id, name, added, me}], max}
  Future<Map<String, dynamic>> devices() async {
    final r = await http.get(Uri.parse('$kServer/api/v1/app/devices'), headers: _h);
    if (r.statusCode == 401) throw const Unauthorized();
    if (r.statusCode != 200) throw 'Сервер: ${r.statusCode}';
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<void> unpairDevice(String id) =>
      http.post(Uri.parse('$kServer/api/v1/app/unpair'), headers: _h, body: jsonEncode({'id': id}));
}

// ------------------------------------------------------------------ root
class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  String? token;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    () async {
      kServer = (await storage.read(key: 'server')) ?? '';
      final t = await storage.read(key: 'token');
      setState(() {
        token = t;
        loading = false;
      });
    }();
  }

  Future<void> setToken(String? t) async {
    if (t == null) {
      await storage.delete(key: 'token');
    } else {
      await storage.write(key: 'token', value: t);
    }
    setState(() => token = t);
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (token == null) return PairScreen(onPaired: setToken);
    return Home(api: Api(token!), onLogout: () => setToken(null));
  }
}

// ------------------------------------------------------------------ pairing
class PairScreen extends StatefulWidget {
  const PairScreen({super.key, required this.onPaired});
  final Future<void> Function(String) onPaired;
  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  final code = TextEditingController();
  String? error;
  bool busy = false;

  Future<void> submit() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (Api.enabled) {
        final r = await Api.pair(code.text.trim());
        await widget.onPaired(r['token']);
      } else {
        final rnd = math.Random.secure();
        final token = sha256.convert(List<int>.generate(32, (_) => rnd.nextInt(256))).toString();
        final ble = BleLink(token);
        if (!await ble.connect(seconds: 8)) throw 'Машина не найдена. Включите Bluetooth и зажигание, будьте рядом.';
        try {
          await ble.pair(code.text.trim(), Platform.isIOS ? 'iPhone' : 'Android');
        } finally {
          await ble.disconnect();
        }
        await widget.onPaired(token);
      }
    } catch (e) {
      setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(28), children: [
          const SizedBox(height: 24),
          const Text('Мастер аккаунт', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Ваш автомобиль — в телефоне', style: TextStyle(color: kMuted, fontSize: 16)),
          const SizedBox(height: 24),
          const SizedBox(height: 190, child: Car3D(locked: true)),
          const SizedBox(height: 24),
          const Text(
            'Включите зажигание и Bluetooth на телефоне, будьте рядом с машиной. На экране машины откройте «Мастер аккаунт» — там код из 6 цифр. '
            'Код действует 10 минут.',
            style: TextStyle(color: kMuted, height: 1.4),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 34, letterSpacing: 10, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              filled: true,
              fillColor: kCard,
              counterText: '',
              errorText: error,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
            onSubmitted: (_) => submit(),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 54,
            child: FilledButton(
              style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: busy ? null : submit,
              child: Text(busy ? 'Проверяю…' : 'Привязать автомобиль', style: const TextStyle(fontSize: 16)),
            ),
          ),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ home shell
class Home extends StatefulWidget {
  const Home({super.key, required this.api, required this.onLogout});
  final Api api;
  final VoidCallback onLogout;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Map<String, dynamic>? data;
  String? error;
  Timer? timer;
  String? busy; // action in progress
  int tab = 0;
  late final BleLink ble = BleLink(widget.api.token);
  bool bleOn = true; // искать машину по Bluetooth
  int _tick = 0;

  Map<String, dynamic> get st => ((data?['state'] as Map?) ?? {}).cast<String, dynamic>();
  bool get viaBle => ble.connected;
  bool get online => viaBle || data?['online'] == true;
  num n(String k) => (st[k] ?? 0) as num;

  @override
  void initState() {
    super.initState();
    storage.read(key: 'ble').then((v) => setState(() => bleOn = v != '0'));
    refresh();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    ble.disconnect();
    super.dispose();
  }

  Future<void> setBle(bool v) async {
    await storage.write(key: 'ble', value: v ? '1' : '0');
    setState(() => bleOn = v);
    if (!v) await ble.disconnect();
    refresh();
  }

  /// рядом с машиной — Bluetooth, иначе сервер
  Future<void> refresh() async {
    _tick++;
    if (bleOn && !ble.connected && busy == null && (_tick % 3 == 1)) {
      await ble.connect(seconds: 4);
    }
    if (ble.connected) {
      try {
        final s = await ble.state();
        if (mounted) {
          setState(() {
            data = {
              ...?data,
              'state': s,
              'online': true,
              'license': data?['license'] ?? 'active',
              'serial': data?['serial'] ?? '',
              'lastSeen': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            };
            error = null;
          });
        }
        if (!Api.enabled || _tick % 6 != 0) return; // иногда сверяемся с сервером (лицензия, привязка)
      } catch (_) {}
    }
    if (!Api.enabled) {
      if (mounted && !viaBle) {
        setState(() {
          data ??= {'state': <String, dynamic>{}};
          error = 'Машина не найдена рядом (Bluetooth)';
        });
      }
      return;
    }
    try {
      final d = await widget.api.state();
      if (mounted) {
        setState(() {
          data = viaBle ? {...d, 'state': data?['state'] ?? d['state'], 'online': true} : d;
          error = null;
        });
      }
    } on Unauthorized {
      timer?.cancel();
      widget.onLogout();
    } catch (_) {
      if (mounted && !viaBle) setState(() => error = 'Нет связи с сервером');
    }
  }

  Future<void> send(String key, String type, [String value = '']) async {
    if (busy != null) return;
    setState(() => busy = key);
    final m = ScaffoldMessenger.of(context);
    try {
      String msg;
      if (ble.connected && type != 'pair_code') {
        msg = await ble.run(type, value);
        msg = '$msg · Bluetooth';
      } else {
        msg = await widget.api.run(type, value);
      }
      m.showSnackBar(SnackBar(content: Text(_cap(msg)), behavior: SnackBarBehavior.floating));
      refresh();
    } on Unauthorized {
      widget.onLogout();
    } catch (e) {
      m.showSnackBar(SnackBar(
          content: Text('$e'), behavior: SnackBarBehavior.floating, backgroundColor: Colors.red.shade900));
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }
  void act(String key, [String v = '']) => send(key, 'act', v.isEmpty ? key : '$key:$v');

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  @override
  Widget build(BuildContext context) {
    final pages = [
      _mainPage(),
      ClimatePage(state: st, busy: busy, act: act, setTemp: (t) => send('temp', 'hvac_temp', '$t')),
      _carPage(),
      _profilePage(),
    ];
    return Scaffold(
      body: SafeArea(
        child: data == null
            ? Center(child: error == null ? const CircularProgressIndicator() : Text(error!))
            : RefreshIndicator(onRefresh: refresh, child: pages[tab]),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: kCard,
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.directions_car_outlined), selectedIcon: Icon(Icons.directions_car), label: 'Главная'),
          NavigationDestination(icon: Icon(Icons.ac_unit_outlined), selectedIcon: Icon(Icons.ac_unit), label: 'Климат'),
          NavigationDestination(icon: Icon(Icons.speed_outlined), selectedIcon: Icon(Icons.speed), label: 'Машина'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Профиль'),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- main
  Widget _mainPage() {
    final locked = st['locked'] == true;
    final last = (data?['lastSeen'] ?? 0) as num;
    return ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 24), children: [
      Row(children: [
        const Expanded(child: Text('GAC AION I60', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
        _Pill(
          text: viaBle ? 'Bluetooth' : online ? 'Интернет' : (last == 0 ? 'Не в сети' : 'Был ${_ago(last)}'),
          color: viaBle ? kCool : online ? kOk : kMuted,
        ),
      ]),
      const SizedBox(height: 4),
      Text(locked ? 'Автомобиль закрыт' : 'Автомобиль открыт',
          style: TextStyle(color: locked ? kOk : kWarm, fontSize: 15)),
      const SizedBox(height: 8),
      SizedBox(height: 200, child: Car3D(locked: locked)),
      const SizedBox(height: 8),
      _Battery(pct: st['battery'] as num?, rangeFuel: st['rangeFuel'] as num?),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _Metric('Салон', st['hvacTemp'] == null ? '—' : '${st['hvacTemp']}°', Icons.thermostat)),
        const SizedBox(width: 10),
        Expanded(child: _Metric('Пробег ДВС', _km(st['odoIce']), Icons.local_gas_station)),
        const SizedBox(width: 10),
        Expanded(child: _Metric('Пробег ЭД', _km(st['odoEv']), Icons.bolt)),
      ]),
      const SizedBox(height: 16),
      _BigLock(
        locked: locked,
        busy: busy == 'lock' || busy == 'unlock',
        onTap: () => send(locked ? 'unlock' : 'lock', locked ? 'unlock' : 'lock'),
      ),
      const SizedBox(height: 12),
      if (Api.enabled) Card(
        color: kCard,
        child: ListTile(
          leading: const Icon(Icons.videocam, color: kAccent),
          title: const Text('Дозор'),
          subtitle: const Text('Камеры машины онлайн'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => PatrolPage(server: kServer, token: widget.api.token))),
        ),
      ),
      const SizedBox(height: 20),
      const _Section('Быстрые команды'),
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.05,
        children: [
          _Tile('Климат', Icons.power_settings_new, busy == 'hvac_power', () => act('hvac_power')),
          _Tile('Быстрый\nобогрев', Icons.local_fire_department, busy == 'max_heat', () => act('max_heat'),
              on: n('maxHeat') == 1, color: kWarm),
          _Tile('Быстрое\nохлаждение', Icons.ac_unit, busy == 'max_cool', () => act('max_cool'),
              on: n('maxCool') == 1, color: kCool),
          _Tile('Проветрить', Icons.air, busy == 'windows_vent', () => act('windows_vent')),
          _Tile('Закрыть окна', Icons.sensor_window_outlined, busy == 'windows_close', () => act('windows_close')),
          _Tile('Обогрев\nстёкол', Icons.waves, busy == 'defrost_front', () => act('defrost_front')),
          _Tile('Подогрев\nсиденья', Icons.event_seat, busy == 'heat_l',
              () => act('heat_l', n('heatL') == 0 ? '3' : '0'),
              on: n('heatL') > 0, color: kWarm),
          _Tile('Где машина', Icons.place, false, _openMap),
          _Tile('Запуск', Icons.power, false, _startInfo),
        ],
      ),
      const SizedBox(height: 20),
      const _Section('Кузов'),
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.05,
        children: [
          _Tile('Открыть\nбагажник', Icons.unarchive_outlined, busy == 'trunk_open', () => _confirm('Открыть багажник?', () => act('trunk_open'))),
          _Tile('Закрыть\nбагажник', Icons.archive_outlined, busy == 'trunk_close', () => act('trunk_close')),
          _Tile('Лючок\nбака', Icons.local_gas_station, busy == 'fuel_open', () => act('fuel_open')),
          _Tile('Открыть\nокна', Icons.open_in_full, busy == 'windows_open', () => _confirm('Открыть все окна?', () => act('windows_open'))),
          _Tile('Шторка\nоткрыть', Icons.wb_sunny_outlined, busy == 'curtain_open', () => act('curtain_open')),
          _Tile('Шторка\nзакрыть', Icons.nights_stay_outlined, busy == 'curtain_close', () => act('curtain_close')),
        ],
      ),
      if (error != null)
        Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: kMuted))),
    ]);
  }

  Future<void> _confirm(String q, VoidCallback go) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: kCard,
        title: Text(q),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Да')),
        ],
      ),
    );
    if (ok == true) go();
  }

  void _startInfo() {
    showModalBottomSheet(
      context: context,
      backgroundColor: kCard,
      builder: (_) => const Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'Удалённый запуск пока недоступен: агент работает в головном устройстве, '
          'а у заглушённой машины оно выключено. Для запуска нужен доступ к T-Box автомобиля.\n\n'
          'Когда машина включена, климат, подогревы, окна и замки управляются отсюда.',
          style: TextStyle(height: 1.4),
        ),
      ),
    );
  }

  void _openMap() {
    final loc = st['loc']?.toString();
    if (loc == null) return;
    final p = loc.split(',');
    launchUrl(Uri.parse('https://yandex.ru/maps/?pt=${p[1]},${p[0]}&z=16&l=map'),
        mode: LaunchMode.externalApplication);
  }

  // ---------------------------------------------------------------- car
  Widget _carPage() {
    final speed = n('speed') * 3.6;
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Автомобиль', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Общий пробег', style: TextStyle(color: kMuted)),
            Text(_km(n('odoIce') + n('odoEv')), style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            _Bar(ice: n('odoIce').toDouble(), ev: n('odoEv').toDouble()),
            const SizedBox(height: 10),
            Row(children: [
              const _Dot(kWarm),
              Text('  ДВС ${_km(st['odoIce'])}'),
              const Spacer(),
              const _Dot(kOk),
              Text('  Электро ${_km(st['odoEv'])}'),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _Metric('Скорость', '${speed.round()} км/ч', Icons.speed)),
        const SizedBox(width: 10),
        Expanded(
            child: _Metric(
                'Связь', viaBle ? 'Bluetooth' : (Api.enabled ? 'сервер' : 'нет'), Icons.bluetooth)),
      ]),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          leading: const Icon(Icons.place, color: kAccent),
          title: const Text('Местоположение'),
          subtitle: Text(st['loc']?.toString() ?? 'нет данных GPS'),
          trailing: const Icon(Icons.open_in_new),
          onTap: _openMap,
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          leading: const Icon(Icons.memory, color: kMuted),
          title: const Text('Серийный номер ГУ'),
          subtitle: Text('${data?['serial']}'),
        ),
      ),
    ]);
  }

  // ---------------------------------------------------------------- profile
  Widget _profilePage() {
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Профиль', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 16),
      Card(
        child: Column(children: [
          SwitchListTile(
            secondary: Icon(Icons.bluetooth, color: viaBle ? kCool : kMuted),
            title: const Text('Bluetooth рядом с машиной'),
            subtitle: Text(viaBle ? 'Подключено напрямую' : 'Работает без интернета, когда ГУ включено'),
            value: bleOn,
            onChanged: setBle,
          ),
          const Divider(height: 1, color: kCard2),
          ListTile(
            leading: const Icon(Icons.qr_code_2, color: kAccent),
            title: const Text('Добавить телефон'),
            subtitle: Text(Api.enabled ? 'Код появится на экране машины' : 'На машине откройте «Мастер аккаунт» — там код'),
            onTap: Api.enabled ? () => send('pair_code', 'pair_code') : null,
          ),
          const Divider(height: 1, color: kCard2),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.redAccent),
            title: const Text('Отвязать этот телефон'),
            onTap: () async {
              if (Api.enabled) await widget.api.unpair();
              widget.onLogout();
            },
          ),
          const Divider(height: 1, color: kCard2),
          ListTile(
            leading: const Icon(Icons.dns_outlined, color: kMuted),
            title: const Text('Сервер'),
            subtitle: Text(Api.enabled ? kServer : 'не задан — только Bluetooth'),
            onTap: _editServer,
          ),
        ]),
      ),
      const SizedBox(height: 12),
      if (Api.enabled) ...[DevicesCard(api: widget.api), const SizedBox(height: 12)],
      const AboutCard(),
    ]);
  }

  Future<void> _editServer() async {
    final c = TextEditingController(text: kServer);
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Адрес сервера'),
        content: TextField(controller: c, decoration: const InputDecoration(hintText: 'https://… (пусто = только Bluetooth)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Сохранить')),
        ],
      ),
    );
    if (v == null) return;
    final u = v.replaceAll(RegExp(r'/+$'), '');
    if (u.isNotEmpty && !RegExp(r'^https?://\S+$').hasMatch(u)) return;
    await storage.write(key: 'server', value: u);
    setState(() => kServer = u);
  }

  static String _km(dynamic v) => v == null ? '—' : '${(v as num).round()} км';
  static String _ago(num t) {
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(t.toInt() * 1000));
    if (d.inMinutes < 60) return '${d.inMinutes} мин назад';
    if (d.inHours < 24) return '${d.inHours} ч назад';
    return '${d.inDays} дн назад';
  }
}

// ------------------------------------------------------------------ climate
class ClimatePage extends StatefulWidget {
  const ClimatePage({super.key, required this.state, required this.busy, required this.act, required this.setTemp});
  final Map<String, dynamic> state;
  final String? busy;
  final void Function(String key, [String v]) act;
  final void Function(double) setTemp;
  @override
  State<ClimatePage> createState() => _ClimatePageState();
}

class _ClimatePageState extends State<ClimatePage> {
  double? temp, fan;

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    num n(String k) => (st[k] ?? 0) as num;
    final t = temp ?? ((st['hvacTemp'] ?? 22) as num).toDouble().clamp(16.0, 32.0);
    final f = fan ?? ((st['fan'] ?? 1) as num).toDouble().clamp(1.0, 9.0);
    final busy = widget.busy;
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Климат', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            SizedBox(
              height: 170,
              child: CustomPaint(
                painter: _Dial((t - 16) / 16),
                child: Align(
                  alignment: const Alignment(0, 0.6),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('${t.toStringAsFixed(1)}°', style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w300)),
                    const Text('в салоне', style: TextStyle(color: kMuted)),
                  ]),
                ),
              ),
            ),
            Row(children: [
              _Round(Icons.remove, () => setState(() => temp = (t - 0.5).clamp(16.0, 32.0))),
              Expanded(
                child: Slider(min: 16, max: 32, divisions: 32, value: t, onChanged: (v) => setState(() => temp = v)),
              ),
              _Round(Icons.add, () => setState(() => temp = (t + 0.5).clamp(16.0, 32.0))),
            ]),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy != null
                    ? null
                    : () {
                        widget.setTemp(t);
                        temp = null;
                      },
                child: Text(busy == 'temp' ? 'Отправляю…' : 'Установить ${t.toStringAsFixed(1)}°'),
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Column(children: [
            Row(children: [
              const Icon(Icons.wind_power, color: kCool),
              const SizedBox(width: 10),
              const Text('Обдув'),
              const Spacer(),
              Text('${f.round()}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            ]),
            Slider(
              min: 1,
              max: 9,
              divisions: 8,
              value: f,
              onChanged: (v) => setState(() => fan = v),
              onChangeEnd: (v) {
                widget.act('fan', '${v.round()}');
                fan = null;
              },
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      GridView.count(
        crossAxisCount: 4,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        children: [
          _Tile('Питание', Icons.power_settings_new, busy == 'hvac_power', () => widget.act('hvac_power'), small: true),
          _Tile('A/C', Icons.ac_unit, busy == 'ac', () => widget.act('ac'), small: true),
          _Tile('Авто', Icons.hdr_auto, busy == 'auto', () => widget.act('auto'), small: true),
          _Tile('Рецирк.', Icons.loop, busy == 'recirc', () => widget.act('recirc'), small: true),
          _Tile('Лобовое', Icons.waves, busy == 'defrost_front', () => widget.act('defrost_front'), small: true),
          _Tile('Заднее', Icons.view_stream, busy == 'defrost_rear', () => widget.act('defrost_rear'), small: true),
          _Tile('MAX холод', Icons.ac_unit, busy == 'max_cool', () => widget.act('max_cool'),
              small: true, on: n('maxCool') == 1, color: kCool),
          _Tile('MAX тепло', Icons.local_fire_department, busy == 'max_heat', () => widget.act('max_heat'),
              small: true, on: n('maxHeat') == 1, color: kWarm),
          _Tile('Sync', Icons.sync, busy == 'sync', () => widget.act('sync'), small: true),
          _Tile('ECO', Icons.eco, busy == 'eco', () => widget.act('eco'), small: true),
        ],
      ),
      const SizedBox(height: 20),
      const _Section('Сиденья'),
      Row(children: [
        Expanded(child: _Seat('Левое', n('heatL'), n('ventL'), 'l', widget.act, busy)),
        const SizedBox(width: 10),
        Expanded(child: _Seat('Правое', n('heatR'), n('ventR'), 'r', widget.act, busy)),
      ]),
    ]);
  }
}

class _Seat extends StatelessWidget {
  const _Seat(this.title, this.heat, this.vent, this.side, this.act, this.busy);
  final String title, side;
  final num heat, vent;
  final void Function(String, [String]) act;
  final String? busy;

  Widget _levels(String key, num cur, Color c, IconData icon) {
    return Row(children: [
      Icon(icon, color: cur > 0 ? c : kMuted, size: 20),
      const SizedBox(width: 6),
      for (var i = 0; i <= 3; i++)
        Expanded(
          child: GestureDetector(
            onTap: busy != null ? null : () => act(key, '$i'),
            child: Container(
              height: 30,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == cur && i > 0 ? c.withValues(alpha: 0.85) : kCard2,
                border: i == cur && i == 0 ? Border.all(color: kMuted) : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(i == 0 ? 'выкл' : '$i', style: const TextStyle(fontSize: 12)),
            ),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            _levels('heat_$side', heat, kWarm, Icons.local_fire_department),
            const SizedBox(height: 8),
            _levels('vent_$side', vent, kCool, Icons.air),
          ]),
        ),
      );
}

// ------------------------------------------------------------------ widgets
class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: const TextStyle(color: kMuted, fontSize: 14, fontWeight: FontWeight.w600)),
      );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(color: color, fontSize: 13)),
        ]),
      );
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, this.icon);
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: kMuted),
            const SizedBox(height: 8),
            FittedBox(child: Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
            Text(label, style: const TextStyle(color: kMuted, fontSize: 12)),
          ]),
        ),
      );
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.icon, this.busy, this.onTap,
      {this.on = false, this.color = kAccent, this.small = false});
  final String label;
  final IconData icon;
  final bool busy, on, small;
  final VoidCallback onTap;
  final Color color;
  @override
  Widget build(BuildContext context) => Material(
        color: on ? color.withValues(alpha: 0.22) : kCard,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: EdgeInsets.all(small ? 6 : 12),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              busy
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(icon, color: on ? color : Colors.white, size: small ? 22 : 28),
              SizedBox(height: small ? 4 : 8),
              Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(fontSize: small ? 11 : 12.5, color: on ? color : Colors.white70)),
            ]),
          ),
        ),
      );
}

class _BigLock extends StatelessWidget {
  const _BigLock({required this.locked, required this.busy, required this.onTap});
  final bool locked, busy;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: locked ? kCard : kWarm.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Row(children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                    color: (locked ? kOk : kWarm).withValues(alpha: 0.2), shape: BoxShape.circle),
                child: busy
                    ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(locked ? Icons.lock : Icons.lock_open, color: locked ? kOk : kWarm),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(locked ? 'Двери закрыты' : 'Двери открыты',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  Text(locked ? 'Нажмите, чтобы открыть' : 'Нажмите, чтобы закрыть',
                      style: const TextStyle(color: kMuted, fontSize: 13)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: kMuted),
            ]),
          ),
        ),
      );
}

class _Battery extends StatelessWidget {
  const _Battery({required this.pct, required this.rangeFuel});
  final num? pct, rangeFuel;
  @override
  Widget build(BuildContext context) {
    final p = (pct ?? 0).toDouble().clamp(0, 100) / 100;
    final c = p < 0.2 ? Colors.redAccent : (p < 0.4 ? kWarm : kOk);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(Icons.battery_charging_full, color: c, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(pct == null ? '—' : '${pct!.round()}%',
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                const Text('батарея', style: TextStyle(color: kMuted)),
                const Spacer(),
                if (rangeFuel != null)
                  Text('⛽ ${rangeFuel!.round()} км', style: const TextStyle(color: kMuted)),
              ]),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: p, minHeight: 8, color: c, backgroundColor: kCard2),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round(this.icon, this.onTap);
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: kCard2,
        shape: const CircleBorder(),
        child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(padding: const EdgeInsets.all(10), child: Icon(icon))),
      );
}

class _Dot extends StatelessWidget {
  const _Dot(this.c);
  final Color c;
  @override
  Widget build(BuildContext context) =>
      Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle));
}

class _Bar extends StatelessWidget {
  const _Bar({required this.ice, required this.ev});
  final double ice, ev;
  @override
  Widget build(BuildContext context) {
    final total = ice + ev;
    final k = total == 0 ? 0.5 : ice / total;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 10,
        child: Row(children: [
          Expanded(flex: (k * 1000).round().clamp(1, 999), child: Container(color: kWarm)),
          Expanded(flex: ((1 - k) * 1000).round().clamp(1, 999), child: Container(color: kOk)),
        ]),
      ),
    );
  }
}

/// temperature arc
class _Dial extends CustomPainter {
  _Dial(this.k);
  final double k;
  @override
  void paint(Canvas c, Size s) {
    final r = math.min(s.width / 2, s.height) - 12;
    final center = Offset(s.width / 2, s.height - 4);
    final rect = Rect.fromCircle(center: center, radius: r);
    c.drawArc(
        rect,
        math.pi,
        math.pi,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round
          ..color = kCard2);
    c.drawArc(
        rect,
        math.pi,
        math.pi * k.clamp(0.02, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round
          ..shader = const SweepGradient(
            startAngle: math.pi,
            endAngle: 2 * math.pi,
            colors: [kCool, kAccent, kWarm],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_Dial o) => o.k != k;
}

/// side view of an SUV drawn in code (no third-party artwork)
class CarHero extends StatelessWidget {
  const CarHero({super.key, required this.locked});
  final bool locked;
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => const RadialGradient(
            radius: 0.75,
            colors: [Colors.black, Colors.black, Colors.transparent],
            stops: [0, 0.55, 1],
          ).createShader(r),
          child: Image.asset('assets/car.png', fit: BoxFit.contain),
        ),
        if (!locked)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, 0.7),
                  radius: 0.8,
                  colors: [kWarm.withValues(alpha: 0.18), Colors.transparent],
                ),
              ),
            ),
          ),
      ]);
}

class _CarPainter extends CustomPainter {
  _CarPainter(this.locked);
  final bool locked;
  @override
  void paint(Canvas c, Size s) {
    final sx = s.width / 400, sy = s.height / 160;
    Offset p(double x, double y) => Offset(x * sx, y * sy);
    c.drawOval(
        Rect.fromCenter(center: p(200, 142), width: 340 * sx, height: 24 * sy),
        Paint()
          ..color = (locked ? kAccent : kWarm).withValues(alpha: 0.3)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
    final body = Path()
      ..moveTo(p(30, 118).dx, p(30, 118).dy)
      ..lineTo(p(30, 92).dx, p(30, 92).dy)
      ..quadraticBezierTo(p(34, 78).dx, p(34, 78).dy, p(70, 72).dx, p(70, 72).dy)
      ..lineTo(p(120, 64).dx, p(120, 64).dy)
      ..quadraticBezierTo(p(150, 34).dx, p(150, 34).dy, p(190, 30).dx, p(190, 30).dy)
      ..lineTo(p(320, 30).dx, p(320, 30).dy)
      ..quadraticBezierTo(p(355, 32).dx, p(355, 32).dy, p(368, 62).dx, p(368, 62).dy)
      ..lineTo(p(372, 96).dx, p(372, 96).dy)
      ..quadraticBezierTo(p(372, 116).dx, p(372, 116).dy, p(356, 118).dx, p(356, 118).dy)
      ..close();
    c.drawPath(
        body,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF6A7787), Color(0xFF262D37)],
          ).createShader(Offset.zero & s));
    final win = Path()
      ..moveTo(p(132, 64).dx, p(132, 64).dy)
      ..quadraticBezierTo(p(156, 40).dx, p(156, 40).dy, p(192, 38).dx, p(192, 38).dy)
      ..lineTo(p(318, 38).dx, p(318, 38).dy)
      ..quadraticBezierTo(p(342, 40).dx, p(342, 40).dy, p(352, 62).dx, p(352, 62).dy)
      ..close();
    c.drawPath(win, Paint()..color = const Color(0xFF0E141B));
    final pillar = Paint()
      ..color = const Color(0xFF3B4552)
      ..strokeWidth = 4 * sx;
    c.drawLine(p(236, 38), p(232, 64), pillar);
    c.drawLine(p(300, 38), p(300, 64), pillar);
    c.drawLine(
        p(34, 86),
        p(64, 80),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 3 * sy
          ..strokeCap = StrokeCap.round);
    c.drawLine(
        p(362, 70),
        p(370, 72),
        Paint()
          ..color = Colors.redAccent
          ..strokeWidth = 4 * sy
          ..strokeCap = StrokeCap.round);
    for (final x in [98.0, 300.0]) {
      c.drawCircle(p(x, 118), 26 * sy, Paint()..color = kBg);
      c.drawCircle(p(x, 118), 22 * sy, Paint()..color = const Color(0xFF20262E));
      c.drawCircle(p(x, 118), 10 * sy, Paint()..color = kMuted);
    }
  }

  @override
  bool shouldRepaint(_CarPainter o) => o.locked != locked;
}
