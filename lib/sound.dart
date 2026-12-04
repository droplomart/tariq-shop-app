import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

final AudioPlayer _player = AudioPlayer();
Uint8List? _beep;

/// Builds a short "ting-tong" alert sound (WAV) in memory
Uint8List _makeBeep() {
  const rate = 22050;
  const tones = [880.0, 0.0, 1175.0, 0.0, 880.0, 0.0, 1175.0]; // Hz, 0 = pause
  const toneMs = 160;
  final perTone = rate * toneMs ~/ 1000;
  final total = perTone * tones.length;
  final data = ByteData(44 + total * 2);

  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  data.setUint32(4, 36 + total * 2, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  str(36, 'data');
  data.setUint32(40, total * 2, Endian.little);

  var o = 44;
  for (final f in tones) {
    for (var i = 0; i < perTone; i++) {
      var v = 0.0;
      if (f > 0) {
        final fade = min(1.0, min(i, perTone - i) / 200.0);
        v = sin(2 * pi * f * i / rate) * 0.9 * fade;
      }
      data.setInt16(o, (v * 32767).round(), Endian.little);
      o += 2;
    }
  }
  return data.buffer.asUint8List();
}

Future<void> playBeep() async {
  try {
    _beep ??= _makeBeep();
    await _player.stop();
    await _player.play(BytesSource(_beep!), volume: 1.0);
  } catch (_) {}
}
