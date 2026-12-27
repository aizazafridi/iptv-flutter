/// Plain-text output only. Layout, color and font are applied by the player.
typedef CaptionSink =
    void Function(String service, int milliseconds, String text);

/// Decodes ATSC A/53 user data in presentation order, independently of the
/// video decoder. A service is announced only after it produces visible text.
class BroadcastText {
  final CaptionSink emit;
  BroadcastText(this.emit);
  final _channels = [0, 2];
  final _analog = <int, _Line21>{};
  final _digital = <int, _Digital>{};
  final _packet = <int>[];
  int _expected = 0;
  int? _sequence;

  void triplet(int header, int a, int b, int time) {
    if (header & 4 == 0) return;
    final type = header & 3;
    if (type < 2) {
      if (!_odd(a) || !_odd(b)) return;
      a &= 127;
      b &= 127;
      if (a == 0 && b == 0) return;
      if (a >= 16 && a <= 31) _channels[type] = type * 2 + ((a >> 3) & 1);
      final channel = _channels[type];
      final decoder = _analog.putIfAbsent(channel, _Line21.new);
      decoder.pair(a, b);
      decoder.flush('CC${channel + 1}', time, emit);
      return;
    }
    if (type == 3) {
      final seq = a >> 6;
      if (_sequence != null && seq != (_sequence! + 1) % 4) _digital.clear();
      _sequence = seq;
      final size = a & 63;
      _expected = (size == 0 ? 64 : size) * 2 - 1;
      _packet
        ..clear()
        ..add(b);
    } else if (_expected > 0) {
      _packet
        ..add(a)
        ..add(b);
    }
    if (_expected == 0 || _packet.length != _expected) return;
    _expected = 0;
    for (int i = 0; i < _packet.length;) {
      final h = _packet[i++];
      int service = h >> 5;
      final length = h & 31;
      if (service == 7 && i < _packet.length) service = _packet[i++] & 63;
      if (i + length > _packet.length) return;
      if (service > 0 && length > 0) {
        final decoder = _digital.putIfAbsent(service, _Digital.new);
        decoder.block(_packet.sublist(i, i + length));
        decoder.flush('Service $service', time, emit);
      }
      i += length;
    }
  }
}

bool _odd(int x) {
  x ^= x >> 4;
  x ^= x >> 2;
  x ^= x >> 1;
  return x & 1 == 1;
}

abstract class _Text {
  String last = '';
  String get display;
  void flush(String id, int ms, CaptionSink sink) {
    final next = display.trim();
    if (next == last) return;
    last = next;
    sink(id, ms, next);
  }
}

class _Line21 extends _Text {
  bool pop = true, ignore = false;
  int roll = 0, row = 14;
  List<String> visible = List.filled(15, ''), hidden = List.filled(15, '');
  int? repeat;
  List<String> get lines => pop ? hidden : visible;
  @override
  String get display => visible.where((x) => x.trim().isNotEmpty).join('\n');
  void add(String s) {
    if (!ignore && lines[row].length < 32) lines[row] += s;
  }

  void back() {
    final l = lines[row];
    if (l.isNotEmpty) lines[row] = l.substring(0, l.length - 1);
  }

  void pair(int a, int b) {
    if (a >= 32) {
      repeat = null;
      add(_basic(a));
      if (b >= 32) add(_basic(b));
      return;
    }
    if (a < 16 || b < 32) return;
    final code = a * 256 + b;
    if (repeat == code) {
      repeat = null;
      return;
    }
    repeat = code;
    a &= 7;
    if (b >= 64) {
      final r = const [10, 0, 2, 11, 13, 4, 6, 8][a] + ((b >> 5) & 1);
      if (roll == 0 && r < 15) row = r;
    } else if (a == 1 && b >= 48) {
      add('®°½¿™¢£♪à èâêîôû'[b - 48]);
    } else if ((a == 2 || a == 3) && b < 64) {
      back();
      add(
        (a == 2
            ? 'ÁÉÓÚÜü‘¡*\'—©℠•“”ÀÂÇÈÊËëÎÏïÔÙùÛ«»'
            : 'ÃãÍÌìÒòÕõ{}\\^_|~ÄäÖöß¥¤│ÅåØø┌┐└┘')[b - 32],
      );
    } else if (a == 1 && b < 48) {
      add(' ');
    } else if ((a == 4 || a == 5) && b < 48) {
      switch (b) {
        case 0x20:
          pop = true;
          ignore = false;
          roll = 0;
        case 0x21:
          back();
        case 0x25:
        case 0x26:
        case 0x27:
          if (roll == 0) visible.fillRange(0, 15, '');
          ignore = false;
          roll = b - 0x23;
          pop = false;
          row = 14;
        case 0x29:
          pop = false;
          ignore = false;
          roll = 0;
        case 0x2a:
        case 0x2b:
          ignore = true;
        case 0x2c:
          visible.fillRange(0, 15, '');
        case 0x2d:
          if (roll != 0) {
            for (int j = 15 - roll; j < 14; j++) {
              visible[j] = visible[j + 1];
            }
            visible[14] = '';
          } else if (row < 14) {
            row++;
          }
        case 0x2e:
          hidden.fillRange(0, 15, '');
        case 0x2f:
          final swap = visible;
          visible = hidden;
          hidden = swap;
          ignore = false;
          pop = true;
          roll = 0;
      }
    }
  }

  String _basic(int c) =>
      const {
        42: 'á',
        92: 'é',
        94: 'í',
        95: 'ó',
        96: 'ú',
        123: 'ç',
        124: '÷',
        125: 'Ñ',
        126: 'ñ',
        127: '█',
      }[c] ??
      String.fromCharCode(c);
}

/// CEA-708 service blocks. Keep separate windows, discard styling commands
/// with their operands and never treat control parameters as dialogue.
class _Digital extends _Text {
  final windows = List.filled(8, '');
  int current = 0, visible = 0;
  @override
  String get display => [
    for (int j = 0; j < 8; j++)
      if (visible & (1 << j) != 0 && windows[j].isNotEmpty) windows[j],
  ].join('\n');
  void write(String s) {
    final lines = (windows[current] + s).split('\n');
    if (lines.length > 4) lines.removeAt(0);
    if (lines.last.length > 64) lines.last = lines.last.substring(0, 64);
    windows[current] = lines.join('\n');
  }

  void block(List<int> data) {
    int i = 0;
    while (i < data.length) {
      final c = data[i++];
      if (c == 8) {
        final s = windows[current];
        if (s.isNotEmpty) windows[current] = s.substring(0, s.length - 1);
      } else if (c == 12 || c == 0x8f) {
        visible = 0;
        windows.fillRange(0, 8, '');
        current = 0;
      } else if (c == 13) {
        write('\n');
      } else if (c == 14) {
        windows[current] = '';
      } else if (c == 16 && i < data.length) {
        final ext = data[i++];
        if (ext < 32) {
          i += ext >> 3;
        } else if (ext < 128) {
          write(
            const {
                  0x20: ' ',
                  0x21: ' ',
                  0x25: '…',
                  0x2a: 'Š',
                  0x30: '█',
                  0x31: '‘',
                  0x32: '’',
                  0x33: '“',
                  0x34: '”',
                  0x35: '•',
                  0x39: '™',
                }[ext] ??
                ' ',
          );
        } else if (ext < 0x90) {
          i += ext < 0x88 ? 4 : 5;
        } else if (ext < 0xa0 && i < data.length) {
          final n = data[i++] & 63;
          i += n;
        }
      } else if (c >= 17 && c < 32) {
        i += c < 24 ? 1 : 2;
      } else if (c >= 32 && c < 128 || c >= 160) {
        write(c == 127 ? '♪' : String.fromCharCode(c));
      } else if (c >= 128 && c < 136) {
        current = c - 128;
      } else if (c >= 136 && c <= 140 && i < data.length) {
        final mask = data[i++];
        if (c == 136 || c == 140) {
          for (int j = 0; j < 8; j++) {
            if (mask & (1 << j) != 0) windows[j] = '';
          }
        }
        if (c == 137) visible |= mask;
        if (c == 138 || c == 140) visible &= ~mask;
        if (c == 139) visible ^= mask;
      } else if (c >= 152 && c <= 159) {
        if (i + 6 > data.length) return;
        current = c - 152;
        if (data[i] & 32 != 0) {
          visible |= 1 << current;
        } else {
          visible &= ~(1 << current);
        }
        i += 6;
      } else {
        i += const {141: 1, 144: 2, 145: 3, 146: 2, 151: 4}[c] ?? 0;
      }
    }
  }
}
