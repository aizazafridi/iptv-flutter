import 'dart:io' hide ContentType;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/playback/transport_captions.dart';
import 'package:iptv_flutter/playback/broadcast_text.dart';
import 'package:iptv_flutter/playback/caption_relay.dart';
import 'package:iptv_flutter/playback/caption_timeline.dart';

int parity(int x) => x.toRadixString(2).split('1').length.isOdd ? 128 | x : x;
List<int> pair(int a, int b) => [252, parity(a), parity(b)];
Uint8List packet(
  List<int> data, {
  int pts = 0,
  int cc = 0,
  bool start = true,
  bool video = true,
}) {
  final body = [
    if (start) ...[
      0,
      0,
      1,
      video ? 224 : 189,
      0,
      0,
      128,
      128,
      5,
      33 | ((pts >> 29) & 14),
      (pts >> 22) & 255,
      ((pts >> 14) & 254) | 1,
      (pts >> 7) & 255,
      ((pts << 1) & 254) | 1,
    ],
    ...data,
  ];
  return Uint8List.fromList([
    71,
    start ? 64 : 0,
    video ? 33 : 34,
    48 | cc,
    183 - body.length,
    ...List.filled(183 - body.length, 0),
    ...body,
  ]);
}

final caption = [
  71,
  65,
  57,
  52,
  3,
  67,
  255,
  ...pair(20, 32),
  ...pair(72, 73),
  ...pair(20, 47),
  255,
];

void main() {
  test('DVB packet evidence appears once and is separate from text tracks', () {
    int seen = 0;
    final parser = TransportCaptions(
      (_, _, _) => fail('DVB is native'),
      onDvb: () => seen++,
    );
    parser.add(packet([32, 0, 0, 0], video: false));
    parser.finish();
    expect(seen, 0);
    for (int n = 0; n < 2; n++) {
      parser.add(packet([32, 0, 15, 16, 0, 1, 0, 2, 30, 0, 255], video: false));
      parser.finish();
    }
    expect(seen, 1);
  });
  test('Roll-up, duplicate controls and erasure', () {
    final timeline = CaptionTimeline();
    final decoder = BroadcastText(timeline.add);
    void send(int a, int b) => decoder.triplet(252, parity(a), parity(b), 0);
    send(20, 37);
    send(72, 73);
    send(20, 45);
    send(20, 45);
    send(79, 75);
    expect(timeline.text('ts:CC1'), 'HI\nOK');
    send(20, 44);
    expect(timeline.text('ts:CC1'), '');
  });
  test(
    'GA94 across TS packets, chunks, timestamp wrap and delayed presentation',
    () {
      final timeline = CaptionTimeline();
      final parser = TransportCaptions(timeline.add);
      final bytes = [
        ...packet([0], pts: (1 << 33) - 90000),
        ...packet(caption.take(9).toList(), cc: 1),
        ...packet(caption.skip(9).toList(), cc: 2, start: false),
      ];
      for (final b in bytes) {
        parser.add([b]);
      }
      parser.finish();
      expect(timeline.tracks.single.id, 'ts:CC1');
      expect(timeline.text('ts:CC1'), '');
      timeline.advance(const Duration(seconds: 1));
      expect(timeline.text('ts:CC1'), 'HI');
      timeline.advance(const Duration(seconds: 12));
      expect(timeline.text('ts:CC1'), '');
    },
  );
  test(
    'padding, false CC headers, lost packets and invalid parity produce no tracks',
    () {
      final timeline = CaptionTimeline();
      final parser = TransportCaptions(timeline.add);
      parser.add(packet([71, 65, 57, 52, 3, 65, 255, 252, 128, 128, 255]));
      parser.add(packet(caption.take(9).toList(), cc: 1));
      parser.add(packet(caption.skip(9).toList(), cc: 4, start: false));
      parser.add(
        packet([
          71,
          65,
          57,
          52,
          3,
          66,
          255,
          252,
          0,
          0,
          ...pair(20, 47),
          255,
        ], cc: 5),
      );
      parser.finish();
      expect(timeline.tracks, isEmpty);
    },
  );
  test(
    'digital service blocks decode without an analog compatibility track',
    () {
      final timeline = CaptionTimeline();
      final decoder = BroadcastText(timeline.add);
      decoder.triplet(255, 3, 0x24, 0);
      decoder.triplet(254, 137, 1, 0);
      expect(timeline.tracks, isEmpty);
      decoder.triplet(254, 79, 75, 0);
      expect(timeline.text('ts:Service 1'), 'OK');
      decoder.triplet(255, 0x42, 0x22, 1);
      decoder.triplet(254, 138, 1, 1);
      timeline.advance(const Duration(milliseconds: 1));
      expect(timeline.text('ts:Service 1'), '');
    },
  );
  test(
    'Teletext data units accept Latin subtitles and ignore ordinary pages',
    () {
      final timeline = CaptionTimeline();
      final parser = TransportCaptions(timeline.add);
      int reverse(int b) => int.parse(
        b.toRadixString(2).padLeft(8, '0').split('').reversed.join(),
        radix: 2,
      );
      List<int> unit(int type, List<int> bytes) => [
        type,
        44,
        0,
        228,
        ...bytes.map(reverse),
        ...List.filled(42 - bytes.length, reverse(32)),
      ];
      parser.add(
        packet([
          16,
          ...unit(3, [0x15, 0x15, 0xc7, 0xc7]),
          ...unit(2, [0xd0, 0x15, ...'News'.codeUnits]),
          ...unit(3, [0xd0, 0x15, ...'Hello'.codeUnits]),
        ], video: false),
      );
      parser.finish();
      expect(timeline.text('ts:Teletext 899'), 'Hello');
    },
  );
  test(
    'live relay forwards exactly one byte-identical request, headers and CC',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final data = packet(caption);
      int opens = 0;
      server.listen((req) async {
        opens++;
        expect(req.headers.value('x-test'), 'ok');
        req.response.add(data);
        await req.response.close();
      });
      final timeline = CaptionTimeline();
      final relay = (await CaptionRelay.start(
        PlaybackSource(
          uri: Uri.parse('http://127.0.0.1:${server.port}/abc.ts'),
          title: 'Test',
          isLive: true,
          headers: const {'x-test': 'ok'},
        ),
        timeline.add,
      ))!;
      addTearDown(relay.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      expect(
        (await (await client.getUrl(
          relay.uri.replace(path: '/bad'),
        )).close()).statusCode,
        404,
      );
      final response = await (await client.getUrl(relay.uri)).close();
      expect(await response.expand((chunk) => chunk).toList(), data);
      expect(opens, 1);
      for (int i = 0; i < 20 && timeline.tracks.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(timeline.text('ts:CC1'), 'HI');
    },
  );
  test('HLS, recordings and non-live content keep direct playback', () {
    for (final uri in ['https://example.org/live.m3u8', 'file:///live.ts']) {
      expect(
        CaptionRelay.accepts(
          PlaybackSource(uri: Uri.parse(uri), title: '', isLive: true),
        ),
        isFalse,
      );
    }
    expect(
      CaptionRelay.accepts(
        PlaybackSource(
          uri: Uri.parse('https://example.org/show.ts'),
          title: '',
        ),
      ),
      isFalse,
    );
  });
}
