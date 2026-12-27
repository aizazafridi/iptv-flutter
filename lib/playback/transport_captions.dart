import 'dart:typed_data';
import 'broadcast_text.dart';

/// Inspects complete PES payloads from the original MPEG transport stream.
/// The player still receives every input byte, including audio and timing.
class TransportCaptions {
  final CaptionSink emit;
  late final _cea = BroadcastText(emit);
  late final _teletext = _Teletext(emit);
  final void Function()? onDvb;
  bool _dvbSeen = false;
  TransportCaptions(this.emit, {this.onDvb});
  final _streams = <int, _Payload>{};
  final _pending = <({int time, Uint8List data})>[];
  Uint8List _tail = Uint8List(0);
  int? _base;
  int _origin = 0;
  int? _videoPid;
  int _last = 0;

  void add(List<int> chunk) {
    final bytes = _tail.isEmpty && chunk is Uint8List
        ? chunk
        : (Uint8List(_tail.length + chunk.length)
            ..setAll(0, _tail)
            ..setAll(_tail.length, chunk));
    int start = 0;
    while (start + 188 <= bytes.length) {
      if (bytes[start] != 0x47) {
        start++;
        continue;
      }
      _packet(bytes, start);
      start += 188;
    }
    _tail = Uint8List.fromList(bytes.sublist(start));
  }

  void _packet(Uint8List b, int i) {
    final h = b[i + 1], flags = b[i + 3];
    if (h & 128 != 0 || flags & 0xd0 != 0x10) return;
    final pid = ((h & 31) << 8) | b[i + 2];
    final end = i + 188;
    var p = i + 4;
    if (flags & 32 != 0) p += b[p] + 1;
    if (p >= end) return;
    var stream = _streams[pid];
    if (h & 64 != 0) {
      if (stream != null) {
        _finish(stream);
        stream.reset();
      }
      if (p + 9 > end || b[p] != 0 || b[p + 1] != 0 || b[p + 2] != 1) return;
      final id = b[p + 3];
      final video = id >= 224 && id <= 239;
      if (!video && id != 189) return;
      if (video && (_videoPid ??= pid) != pid) return;
      final payload = p + 9 + b[p + 8];
      if (payload >= end || !video && (b[payload] < 16 || b[payload] > 32)) {
        return;
      }
      if (stream == null && _streams.length >= 12) return;
      stream = _streams.putIfAbsent(pid, _Payload.new);
      stream.video = video;
      final length = (b[p + 4] << 8) | b[p + 5];
      stream.expected = length == 0 ? 0 : length - 3 - b[p + 8];
      stream.time = _last;
      if (b[p + 7] & 128 != 0 && b[p + 8] >= 5) {
        final pts =
            ((b[p + 9] & 14) << 29) |
            (b[p + 10] << 22) |
            ((b[p + 11] & 254) << 14) |
            (b[p + 12] << 7) |
            (b[p + 13] >> 1);
        if (video) _base ??= pts;
        if (_base != null) {
          final delta = (pts - _base! + (1 << 32)) % (1 << 33) - (1 << 32);
          stream.time = delta ~/ 90;
          stream.time += _origin;
          if (video) {
            // PTS can restart at an encoder or ad break. Keep following the
            // continuous player position instead of queuing hours of stale cues.
            if ((stream.time - _last).abs() > 15000) {
              _pending.clear();
              _base = pts;
              stream.time = _origin = _last;
            }
            _last = stream.time;
            while (_pending.isNotEmpty &&
                stream.time - _pending.first.time > 350) {
              _drain();
            }
          }
        }
      }
      p = payload;
      stream.active = true;
    } else if (stream != null &&
        stream.active &&
        ((stream.cc + 1) & 15) != flags & 15) {
      if (stream.cc == flags & 15) return;
      stream.reset();
    }
    if (stream == null || !stream.active) return;
    stream.cc = flags & 15;
    final count = (end - p).clamp(0, stream.bytes.length - stream.used);
    stream.bytes.setRange(stream.used, stream.used + count, b, p);
    stream.used += count;
    if (stream.expected > 0 && stream.used >= stream.expected) {
      stream.used = stream.expected;
      _finish(stream);
      stream.reset();
    }
  }

  void _finish(_Payload s) {
    if (!s.active || s.used == 0) return;
    final bytes = Uint8List.sublistView(s.bytes, 0, s.used);
    if (!s.video) {
      if (bytes.first == 0x20) {
        // DVB subtitling data identifier, stream id and segment sync byte.
        if (!_dvbSeen &&
            bytes.length >= 8 &&
            bytes[2] == 0x0f &&
            bytes[3] >= 0x10 &&
            bytes[3] <= 0x16) {
          _dvbSeen = true;
          onDvb?.call();
        }
      } else {
        _teletext.pes(bytes, s.time);
      }
      return;
    }
    // SEI in AVC/HEVC, or MPEG-2 user_data. Only accept registered GA94
    // type 3 with process_cc_data and valid triplet marker bits.
    for (
      int i = bytes.indexOf(0x47);
      i >= 0 && i + 10 <= bytes.length;
      i = bytes.indexOf(0x47, i + 1)
    ) {
      if (bytes[i + 1] != 65 ||
          bytes[i + 2] != 57 ||
          bytes[i + 3] != 52 ||
          bytes[i + 4] != 3 ||
          bytes[i + 5] & 64 == 0) {
        continue;
      }
      final count = bytes[i + 5] & 31;
      final start = i + 7, end = start + 3 * count;
      if (count == 0 || end > bytes.length || bytes[start] & 248 != 248) {
        continue;
      }
      _pending.add((time: s.time, data: bytes.sublist(start, end)));
      if (_pending.length > 10) _drain();
    }
  }

  // Restore display order across B frames before applying caption commands.
  void _drain() {
    int j = 0;
    for (int i = 1; i < _pending.length; i++) {
      if (_pending[i].time < _pending[j].time) j = i;
    }
    final packet = _pending.removeAt(j);
    final d = packet.data;
    for (int i = 0; i < d.length; i += 3) {
      if (d[i] & 248 == 248) {
        _cea.triplet(d[i], d[i + 1], d[i + 2], packet.time);
      }
    }
  }

  void finish() {
    for (final stream in _streams.values) {
      _finish(stream);
      stream.reset();
    }
    while (_pending.isNotEmpty) {
      _drain();
    }
    _teletext.finish();
  }
}

class _Payload {
  // SEI precedes the picture slices. Never buffer whole HD frames.
  final bytes = Uint8List(16384);
  int used = 0, time = 0, cc = 0, expected = 0;
  bool active = false, video = false;
  void reset() {
    used = 0;
    active = false;
  }
}

/// ETSI EN 300 472 subtitle data units and EN 300 706 Level 1 Latin text.
/// Ignore ordinary news/index pages, graphics and corrupted packet addresses.
class _Teletext {
  final CaptionSink emit;
  _Teletext(this.emit);
  final pages = <int, _Page>{};
  static const hamming = [
    0x15,
    0x02,
    0x49,
    0x5e,
    0x64,
    0x73,
    0x38,
    0x2f,
    0xd0,
    0xc7,
    0x8c,
    0x9b,
    0xa1,
    0xb6,
    0xfd,
    0xea,
  ];
  static int reverse(int n) {
    n = ((n & 85) << 1) | ((n >> 1) & 85);
    n = ((n & 51) << 2) | ((n >> 2) & 51);
    return ((n & 15) << 4) | (n >> 4);
  }

  int nibble(int x) {
    final n = reverse(x);
    for (int i = 0; i < 16; i++) {
      final bits = hamming[i] ^ n;
      if (bits & (bits - 1) == 0) return i;
    }
    return -1;
  }

  void pes(Uint8List b, int ms) {
    for (int p = 1; p + 2 <= b.length;) {
      final type = b[p++], len = b[p++];
      if (p + len > b.length) return;
      if (type == 3 && len == 44 && b[p + 1] == 0xe4) _row(b, p + 2, ms);
      p += len;
    }
    finish();
  }

  void _row(Uint8List b, int p, int ms) {
    final lo = nibble(b[p]), hi = nibble(b[p + 1]);
    if (lo < 0 || hi < 0) return;
    final magazine = lo & 7 == 0 ? 8 : lo & 7;
    final row = (lo >> 3) | (hi << 1);
    if (row == 0) {
      final units = nibble(b[p + 2]), tens = nibble(b[p + 3]);
      if (units < 0 || units > 9 || tens < 0 || tens > 9) {
        pages.remove(magazine);
        return;
      }
      final page = magazine * 100 + tens * 10 + units;
      pages[magazine] = _Page(page, ms);
    } else if (row <= 24 && pages.containsKey(magazine)) {
      final page = pages[magazine]!;
      final text = StringBuffer();
      bool graphics = false;
      for (int i = p + 2; i < p + 42; i++) {
        final c = reverse(b[i]) & 127;
        if (c < 8) graphics = false;
        if (c >= 16 && c < 24) graphics = true;
        text.writeCharCode(graphics || c < 32 || c == 127 ? 32 : c);
      }
      page.rows[row] = text.toString().trim();
      page.time = ms;
    }
  }

  void finish() {
    for (final page in pages.values) {
      final text = page.rows.where((l) => l.isNotEmpty).join('\n');
      if (text != page.last) {
        emit('Teletext ${page.id}', page.time, text);
        page.last = text;
      }
    }
  }
}

class _Page {
  final int id;
  int time;
  String? last;
  final rows = List.filled(25, '');
  _Page(this.id, this.time);
}
