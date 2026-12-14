// Своя 3D-машина без WebView: модель (assets/3d/car.json) рисуется на Canvas,
// поворачивается пальцем и медленно крутится сама.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Vertices, VertexMode;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class CarModel {
  CarModel(this.v, this.t, this.c);
  final Float32List v; // x,y,z
  final Int32List t; // треугольники
  final Int32List c; // цвет треугольника 0xRRGGBB

  static CarModel? _cache;
  static Future<CarModel> load() async {
    if (_cache != null) return _cache!;
    final j = jsonDecode(await rootBundle.loadString('assets/3d/car.json')) as Map<String, dynamic>;
    return _cache = CarModel(
      Float32List.fromList((j['v'] as List).map((e) => (e as num).toDouble()).toList()),
      Int32List.fromList((j['t'] as List).cast<int>()),
      Int32List.fromList((j['c'] as List).cast<int>()),
    );
  }
}

class Car3DView extends StatefulWidget {
  const Car3DView({super.key});
  @override
  State<Car3DView> createState() => _Car3DViewState();
}

class _Car3DViewState extends State<Car3DView> with SingleTickerProviderStateMixin {
  CarModel? model;
  double yaw = 0.7, pitch = 0.32;
  late final Ticker ticker;
  Duration last = Duration.zero;
  DateTime touched = DateTime.fromMillisecondsSinceEpoch(0);
  double spin = 0; // инерция после свайпа

  @override
  void initState() {
    super.initState();
    CarModel.load().then((m) {
      if (mounted) setState(() => model = m);
    });
    ticker = createTicker((now) {
      final dt = (now - last).inMicroseconds / 1e6;
      last = now;
      if (dt <= 0 || dt > 0.1) return;
      setState(() {
        if (spin.abs() > 0.01) {
          yaw += spin * dt;
          spin *= math.pow(0.05, dt).toDouble();
        } else if (DateTime.now().difference(touched).inSeconds > 3) {
          yaw += 0.35 * dt; // медленный автоповорот
        }
      });
    })
      ..start();
  }

  @override
  void dispose() {
    ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onPanStart: (_) {
          touched = DateTime.now();
          spin = 0;
        },
        onPanUpdate: (d) => setState(() {
          touched = DateTime.now();
          yaw += d.delta.dx * 0.012;
          pitch = (pitch + d.delta.dy * 0.006).clamp(0.05, 0.9);
        }),
        onPanEnd: (d) {
          touched = DateTime.now();
          spin = d.velocity.pixelsPerSecond.dx * 0.004;
        },
        child: CustomPaint(painter: _CarPainter(model, yaw, pitch), size: Size.infinite),
      );
}

class _CarPainter extends CustomPainter {
  _CarPainter(this.m, this.yaw, this.pitch);
  final CarModel? m;
  final double yaw, pitch;

  @override
  void paint(Canvas canvas, Size size) {
    final model = m;
    if (model == null) return;
    final n = model.v.length ~/ 3;
    final cy = math.cos(yaw), sy = math.sin(yaw), cp = math.cos(pitch), sp = math.sin(pitch);
    final px = Float32List(n), py = Float32List(n), pz = Float32List(n);
    final sx = Float32List(n), syy = Float32List(n);
    final scale = math.min(size.width, size.height * 1.9) * 0.46;
    final ox = size.width / 2, oy = size.height * 0.52;
    for (var i = 0; i < n; i++) {
      final x = model.v[i * 3], y = model.v[i * 3 + 1], z = model.v[i * 3 + 2];
      // поворот вокруг вертикали, затем наклон камеры
      final x1 = x * cy + z * sy, z1 = -x * sy + z * cy;
      final y2 = y * cp - z1 * sp, z2 = y * sp + z1 * cp;
      px[i] = x1;
      py[i] = y2;
      pz[i] = z2;
      final k = 3.2 / (3.2 - z2); // перспектива
      sx[i] = ox + x1 * scale * k;
      syy[i] = oy - y2 * scale * k;
    }
    // тень под машиной
    canvas.drawOval(
      Rect.fromCenter(center: Offset(ox, oy + scale * 0.36), width: scale * 2.0, height: scale * 0.32),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
    final tc = model.t.length ~/ 3;
    final order = <int>[];
    final depth = Float32List(tc);
    final shade = Float32List(tc);
    // свет сверху-спереди-слева (в координатах камеры)
    const lx = -0.35, ly = 0.75, lz = 0.55;
    for (var f = 0; f < tc; f++) {
      final a = model.t[f * 3], b = model.t[f * 3 + 1], c = model.t[f * 3 + 2];
      // отбрасываем грани, повёрнутые от зрителя (по экранной площади)
      final area = (sx[b] - sx[a]) * (syy[c] - syy[a]) - (sx[c] - sx[a]) * (syy[b] - syy[a]);
      if (area.abs() < 1e-6) continue; // вырожденные (ребром к зрителю)
      final ux = px[b] - px[a], uy = py[b] - py[a], uz = pz[b] - pz[a];
      final vx = px[c] - px[a], vy = py[c] - py[a], vz = pz[c] - pz[a];
      var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len == 0) continue;
      nx /= len;
      ny /= len;
      nz /= len;
      final d = (nx * lx + ny * ly + nz * lz).abs();
      shade[f] = 0.45 + 0.65 * d;
      depth[f] = pz[a] + pz[b] + pz[c];
      order.add(f);
    }
    order.sort((p, q) => depth[p].compareTo(depth[q])); // дальние сначала
    final pos = Float32List(order.length * 6);
    final col = Int32List(order.length * 3);
    var i = 0;
    for (final f in order) {
      final rgb = model.c[f];
      final s = shade[f];
      final r = (((rgb >> 16) & 255) * s).clamp(0, 255).toInt();
      final g = (((rgb >> 8) & 255) * s).clamp(0, 255).toInt();
      final bl = ((rgb & 255) * s).clamp(0, 255).toInt();
      final argb = 0xFF000000 | (r << 16) | (g << 8) | bl;
      for (var k = 0; k < 3; k++) {
        final vi = model.t[f * 3 + k];
        pos[i * 6 + k * 2] = sx[vi];
        pos[i * 6 + k * 2 + 1] = syy[vi];
        col[i * 3 + k] = argb;
      }
      i++;
    }
    canvas.drawVertices(Vertices.raw(VertexMode.triangles, pos, colors: col), BlendMode.dst, Paint());
  }

  @override
  bool shouldRepaint(_CarPainter o) => o.yaw != yaw || o.pitch != pitch || o.m != m;
}
