import '../data/app_storage.dart';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/radio_repository.dart';

class RadioLibrary {
  final String scope;
  final FlutterSecureStorage storage;
  RadioLibrary(this.scope, {this.storage = const AppStorage()});
  List<RadioStation> favorites = [], recent = [];
  String preferredCategory = 'All Radio';

  String get key => 'radio:$scope';
  Future<void> load() async {
    final raw = await storage.read(key: key);
    if (raw == null) return;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    List<RadioStation> stations(String name) => (data[name] as List? ?? [])
        .whereType<Map>()
        .map((v) => RadioStation.fromJson(Map<String, dynamic>.from(v)))
        .where((v) => v.id.isNotEmpty && v.streamUrl.isNotEmpty)
        .toList();
    favorites = stations('favorites');
    recent = stations('recent');
    preferredCategory = data['category'] as String? ?? 'All Radio';
  }

  Future<void> save() => storage.write(
    key: key,
    value: jsonEncode({
      'favorites': favorites.map((v) => v.toJson()).toList(),
      'recent': recent.take(50).map((v) => v.toJson()).toList(),
      'category': preferredCategory,
    }),
  );

  bool liked(RadioStation station) => favorites.any((v) => v.id == station.id);
  Future<void> toggleFavorite(RadioStation station) async {
    if (liked(station)) {
      favorites.removeWhere((v) => v.id == station.id);
    } else {
      favorites.insert(0, station);
    }
    await save();
  }

  Future<void> played(RadioStation station) async {
    recent.removeWhere((v) => v.id == station.id);
    recent.insert(0, station);
    recent = recent.take(50).toList();
    await save();
  }

  Future<void> clearRecent() async {
    recent.clear();
    await save();
  }
}
