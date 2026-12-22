import 'dart:math';
import 'dart:typed_data';

/// A quiet tone, [seconds] long (16-bit mono WAV).
Uint8List wav(int seconds) {
  const rate = 22050;
  final n = rate * seconds, d = ByteData(44 + n * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  d.setUint32(4, 36 + n * 2, Endian.little);
  text(8, 'WAVEfmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 1, Endian.little);
  d.setUint32(24, rate, Endian.little);
  d.setUint32(28, rate * 2, Endian.little);
  d.setUint16(32, 2, Endian.little);
  d.setUint16(34, 16, Endian.little);
  text(36, 'data');
  d.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    d.setInt16(44 + i * 2, (sin(i * 2 * pi * 440 / rate) * 800).round(), Endian.little);
  }
  return d.buffer.asUint8List();
}
