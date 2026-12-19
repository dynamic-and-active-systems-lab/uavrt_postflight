// A minimal PNG writer for the signal map's overlay: 8-bit RGBA, no
// filtering, zlib "stored" blocks (no compression). The images are a few
// hundred cells a side, so the size does not matter, and this needs no
// package.
import 'dart:typed_data';

final _crcTable = () {
  final t = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    t[n] = c;
  }
  return t;
}();

int _crc(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

int _adler(List<int> bytes) {
  var a = 1, b = 0;
  for (final x in bytes) {
    a = (a + x) % 65521;
    b = (b + a) % 65521;
  }
  return (b << 16) | a;
}

void _u32(BytesBuilder out, int v) =>
    out.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);

void _chunk(BytesBuilder out, String type, List<int> data) {
  _u32(out, data.length);
  final body = [...type.codeUnits, ...data];
  out.add(body);
  _u32(out, _crc(body));
}

/// A PNG of [rgba] (width x height x 4 bytes, rows top to bottom).
Uint8List encodePngRgba(int width, int height, Uint8List rgba) {
  assert(rgba.length == width * height * 4);
  // Raw scanlines, each led by filter type 0.
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    raw.add(Uint8List.sublistView(rgba, y * width * 4, (y + 1) * width * 4));
  }
  final data = raw.toBytes();
  final z = BytesBuilder(copy: false)..add([0x78, 0x01]);
  const maxBlock = 65535;
  for (var i = 0; i < data.length || i == 0; i += maxBlock) {
    final end = i + maxBlock < data.length ? i + maxBlock : data.length;
    final len = end - i;
    z.addByte(end == data.length ? 1 : 0);
    z.add([len & 0xFF, len >> 8, (~len) & 0xFF, ((~len) >> 8) & 0xFF]);
    z.add(Uint8List.sublistView(data, i, end));
    if (data.isEmpty) break;
  }
  _u32(z, _adler(data));

  final out = BytesBuilder(copy: false)
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final ihdr = BytesBuilder()
    ..add([
      (width >> 24) & 0xFF, (width >> 16) & 0xFF, (width >> 8) & 0xFF, width & 0xFF,
      (height >> 24) & 0xFF, (height >> 16) & 0xFF, (height >> 8) & 0xFF, height & 0xFF,
      8, 6, 0, 0, 0, // 8-bit RGBA, deflate, no filter, no interlace
    ]);
  _chunk(out, 'IHDR', ihdr.toBytes());
  _chunk(out, 'IDAT', z.toBytes());
  _chunk(out, 'IEND', const []);
  return out.toBytes();
}
