// Прямое подключение к машине по Bluetooth LE (сервис «Мастер BLE» на ГУ).
// Команда подписывается ключом телефона: key = sha256(token) (hex), тот же ключ
// знает машина (получает с сервера). mac = HMAC-SHA256(key, nonce|type|value).
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

final Guid kSvc = Guid('6e4a0001-6b1c-4d6a-9a3e-6a1f0c5e9a01');
final Guid kNonce = Guid('6e4a0002-6b1c-4d6a-9a3e-6a1f0c5e9a01');
final Guid kCmd = Guid('6e4a0003-6b1c-4d6a-9a3e-6a1f0c5e9a01');
final Guid kResp = Guid('6e4a0004-6b1c-4d6a-9a3e-6a1f0c5e9a01');

class BleLink {
  BleLink(String token) : key = sha256.convert(utf8.encode(token)).toString();
  final String key;

  BluetoothDevice? _dev;
  BluetoothCharacteristic? _nonce, _cmd, _resp;
  StreamSubscription<List<int>>? _sub;
  Completer<String>? _wait;
  final List<String> _parts = [];
  bool _busy = false;

  bool get connected => _dev != null && _dev!.isConnected && _cmd != null;

  /// ищет машину рядом (до [seconds] с) и подключается; true, если получилось
  Future<bool> connect({int seconds = 5}) async {
    if (connected) return true;
    if (_busy) return false;
    _busy = true;
    try {
      if (await FlutterBluePlus.isSupported == false) return false;
      if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
        final s = await FlutterBluePlus.adapterState
            .where((s) => s != BluetoothAdapterState.unknown)
            .first
            .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.off);
        if (s != BluetoothAdapterState.on) return false;
      }
      final found = Completer<BluetoothDevice?>();
      final sub = FlutterBluePlus.onScanResults.listen((rs) {
        if (rs.isNotEmpty && !found.isCompleted) found.complete(rs.first.device);
      });
      await FlutterBluePlus.startScan(withServices: [kSvc], timeout: Duration(seconds: seconds));
      final dev = await found.future.timeout(Duration(seconds: seconds + 1), onTimeout: () => null);
      await sub.cancel();
      await FlutterBluePlus.stopScan();
      if (dev == null) return false;
      await dev.connect(license: License.free, timeout: const Duration(seconds: 10), autoConnect: false);
      try {
        await dev.requestMtu(247);
      } catch (_) {}
      final svcs = await dev.discoverServices();
      final s = svcs.firstWhere((s) => s.uuid == kSvc);
      for (final c in s.characteristics) {
        if (c.uuid == kNonce) _nonce = c;
        if (c.uuid == kCmd) _cmd = c;
        if (c.uuid == kResp) _resp = c;
      }
      if (_nonce == null || _cmd == null || _resp == null) {
        await dev.disconnect();
        return false;
      }
      await _resp!.setNotifyValue(true);
      _sub = _resp!.onValueReceived.listen(_onChunk);
      dev.connectionState.listen((st) {
        if (st == BluetoothConnectionState.disconnected) _reset();
      });
      _dev = dev;
      return true;
    } catch (_) {
      _reset();
      return false;
    } finally {
      _busy = false;
    }
  }

  void _reset() {
    _sub?.cancel();
    _sub = null;
    _dev = null;
    _nonce = _cmd = _resp = null;
    if (_wait != null && !_wait!.isCompleted) _wait!.completeError('связь Bluetooth прервалась');
  }

  /// "n/total|часть"
  void _onChunk(List<int> v) {
    final s = utf8.decode(v, allowMalformed: true);
    final bar = s.indexOf('|');
    if (bar < 0) return;
    final head = s.substring(0, bar).split('/');
    final n = int.tryParse(head[0]) ?? 1, total = int.tryParse(head.length > 1 ? head[1] : '1') ?? 1;
    if (n == 1) _parts.clear();
    _parts.add(s.substring(bar + 1));
    if (n >= total && _wait != null && !_wait!.isCompleted) _wait!.complete(_parts.join());
  }

  /// выполняет команду; возвращает ответ машины или бросает текст ошибки
  Future<String> run(String type, [String value = '']) async {
    if (!connected) throw 'нет связи Bluetooth';
    final nonce = utf8.decode(await _nonce!.read());
    final mac = Hmac(sha256, utf8.encode(key)).convert(utf8.encode('$nonce|$type|$value')).toString();
    _wait = Completer<String>();
    await _cmd!.write(utf8.encode('${key.substring(0, 8)}|$type|$value|$mac'), withoutResponse: false);
    final r = await _wait!.future.timeout(const Duration(seconds: 35), onTimeout: () => '0|машина не ответила');
    final bar = r.indexOf('|');
    final ok = bar > 0 && r.substring(0, bar) == '1';
    final msg = bar >= 0 ? r.substring(bar + 1) : r;
    if (!ok) throw msg;
    return msg;
  }

  /// привязка по коду с экрана машины (без сервера)
  Future<void> pair(String code, String name) async {
    if (!connected) throw 'машина не найдена рядом (Bluetooth)';
    final nonce = utf8.decode(await _nonce!.read());
    final mac = Hmac(sha256, utf8.encode(code)).convert(utf8.encode('$nonce|$key|$name')).toString();
    _wait = Completer<String>();
    await _cmd!.write(utf8.encode('pair|$key|$name|$mac'), withoutResponse: false);
    final r = await _wait!.future.timeout(const Duration(seconds: 15), onTimeout: () => '0|машина не ответила');
    if (!r.startsWith('1|')) throw r.substring(r.indexOf('|') + 1);
  }

  Future<Map<String, dynamic>> state() async => jsonDecode(await run('state')) as Map<String, dynamic>;

  Future<void> disconnect() async {
    try {
      await _dev?.disconnect();
    } catch (_) {}
    _reset();
  }
}
