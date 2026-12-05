import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Memotong foto jadi persegi (tengah) 512x512 PNG, disimpan di folder privat aplikasi.
Future<String?> normalizeIcon(String src) async {
  try {
    final bytes = await File(src).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    final side = math.min(img.width, img.height).toDouble();
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH((img.width - side) / 2, (img.height - side) / 2, side, side),
      const ui.Rect.fromLTWH(0, 0, 512, 512),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final out = await rec.endRecording().toImage(512, 512);
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    final dir = await getApplicationSupportDirectory();
    final f = File(p.join(dir.path, 'icon_${DateTime.now().millisecondsSinceEpoch}.png'));
    await f.writeAsBytes(data.buffer.asUint8List());
    return f.path;
  } catch (_) {
    return null;
  }
}
