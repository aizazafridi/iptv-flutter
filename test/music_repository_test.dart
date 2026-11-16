import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_flutter/data/music_repository.dart';
import 'package:iptv_flutter/application/music_library.dart';
void main() {
  test('search batches metadata and reuses cached pages', () async {
    var calls=0;
    final repo=MusicRepository(key:'test',client:MockClient((request) async {
      calls++;
      if(request.url.path.endsWith('search')) return http.Response(jsonEncode({'items':[{'id':{'videoId':'abcdefghijk'}}],'nextPageToken':'page2'}),200);
      expect(request.url.queryParameters['id'],'abcdefghijk');
      return http.Response(jsonEncode({'items':[{'id':'abcdefghijk','snippet':{'title':'Song','channelId':'channel'},'status':{'embeddable':true}}]}),200);
    }));
    final page=await repo.browse(query:'song');
    expect(page.videos.single.title,'Song');expect(page.next,'page2');
    await repo.browse(query:'song');expect(calls,2);
  });
  test('favorites and history persist without crossing profiles', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final a=MusicLibrary('a');final v=MusicVideo({'id':'abcdefghijk','snippet':{'title':'Song'}});
    await a.favorite(v);await a.played(v);await a.played(v);
    final restored=MusicLibrary('a');await restored.load();
    expect(restored.favorites.length,1);expect(restored.recent.length,1);
    final b=MusicLibrary('b');await b.load();expect(b.favorites,isEmpty);
    await restored.favorite(v);expect(restored.favorites,isEmpty);
  });
}
