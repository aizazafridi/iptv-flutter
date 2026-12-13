import '../data/app_storage.dart';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/music_repository.dart';

class MusicLibrary {
  final String scope;
  final FlutterSecureStorage storage;
  MusicLibrary(this.scope, {this.storage = const AppStorage()});
  List<MusicVideo> favorites = [], recent = [];
  Map<String, String> channels = {};
  String region = 'CA';
  Future<void> load() async {
    final raw = await storage.read(key: 'music:$scope');
    if (raw == null) return;
    final data = jsonDecode(raw);
    favorites = (data['favorites'] as List? ?? [])
        .map((v) => MusicVideo(Map<String, dynamic>.from(v)))
        .toList();
    recent = (data['recent'] as List? ?? [])
        .map((v) => MusicVideo(Map<String, dynamic>.from(v)))
        .toList();
    channels = Map<String, String>.from(data['channels'] ?? {});
    region = data['region'] ?? 'CA';
  }

  Future<void> save() => storage.write(
    key: 'music:$scope',
    value: jsonEncode({
      'favorites': favorites.map((v) => v.data).toList(),
      'recent': recent.take(50).map((v) => v.data).toList(),
      'channels': channels,
      'region': region,
    }),
  );
  bool liked(MusicVideo v) => favorites.any((m) => m.id == v.id);
  Future<void> favorite(MusicVideo v) async {
    if (liked(v)) {
      favorites.removeWhere((m) => m.id == v.id);
    } else {
      favorites.add(v);
    }
    await save();
  }

  Future<void> played(MusicVideo v) async {
    recent.removeWhere((m) => m.id == v.id);
    recent.insert(0, v);
    recent = recent.take(50).toList();
    await save();
  }
}
