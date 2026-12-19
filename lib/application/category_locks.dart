import '../data/app_storage.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../domain/models.dart';
import '../domain/iptv_provider.dart';
import 'watch_history.dart';

class CategoryLocks extends ChangeNotifier {
  static Category recordingsCategory(ContentType type) =>
      Category('__streamora_recordings__', 'Recordings', type);

  static final _instances = Expando<CategoryLocks>();
  static CategoryLocks forProvider(IptvProvider provider) =>
      _instances[provider] ??= CategoryLocks(
        WatchHistory.forProvider(provider).scope,
      );
  static void attach(IptvProvider provider, CategoryLocks locks) {
    _instances[provider] = locks;
  }

  final String scope;
  final FlutterSecureStorage storage;
  CategoryLocks(this.scope, {this.storage = const AppStorage()});
  String _password = '';
  bool kidsProfile = false, profilePinRequired = false;
  Set<String> allowedKidsCategories = {};
  bool allowsCategory(Category category) =>
      !kidsProfile || allowedKidsCategories.contains(key(category));
  bool allowsItem(ContentItem item) =>
      !kidsProfile ||
      (item.categoryId != null &&
          allowsCategory(Category(item.categoryId!, '', item.type)));
  Future<void> setProfilePolicy({
    required bool kids,
    required bool requirePin,
    required Set<String> allowed,
    String pin = '',
  }) async {
    await load();
    if ((kids || requirePin) &&
        (!hasPassword || needsPinUpgrade) &&
        !RegExp(r'^[0-9]{6}$').hasMatch(pin)) {
      throw const ProviderException(
        'Set a six-digit PIN to protect this profile.',
      );
    }
    if (pin.isNotEmpty && !RegExp(r'^[0-9]{6}$').hasMatch(pin)) {
      throw const ProviderException('Use exactly six digits for the PIN.');
    }
    final oldKids = kidsProfile, oldRequired = profilePinRequired;
    final oldAllowed = allowedKidsCategories;
    kidsProfile = kids;
    profilePinRequired = requirePin;
    allowedKidsCategories = Set.of(allowed);
    try {
      await _save(pin.isEmpty ? _password : pin, _locked);
      if (pin.isNotEmpty) _password = pin;
    } catch (_) {
      kidsProfile = oldKids;
      profilePinRequired = oldRequired;
      allowedKidsCategories = oldAllowed;
      rethrow;
    }
    notifyListeners();
  }

  Set<String> _locked = {};
  Set<String> _titles = {}, _hidden = {}, _hiddenTitles = {};
  final Set<String> _unlockedTitles = {};
  String titleKey(ContentItem item) => '${item.type.name}:${item.id}';
  bool titleHidden(ContentItem item) => _hiddenTitles.contains(titleKey(item));
  bool get needsPinUpgrade =>
      hasPassword && !RegExp(r'^[0-9]{6}$').hasMatch(_password);
  bool hasProtectedTitles(ContentType type) =>
      _titles.any((key) => key.startsWith('${type.name}:'));
  bool titleConfigured(ContentItem item) => _titles.contains(titleKey(item));
  bool titleLocked(ContentItem item) =>
      titleConfigured(item) && !_unlockedTitles.contains(titleKey(item));
  bool isRecordings(Category category) =>
      category.id == '__streamora_recordings__';
  bool hidden(Category category) => isRecordings(category)
      ? _hidden.any((value) => value.endsWith(':__streamora_recordings__'))
      : _hidden.contains(key(category));
  final Set<String> _unlocked = {};

  // Visit grants are only for provider calls. They never change the lock
  // indicators or the visibility of restricted items in shared catalogues.
  final _visits = <Object, String>{};
  bool visitingCategory(Category category) =>
      _visits.containsValue('category:${key(category)}');
  bool visitingItem(ContentItem item) =>
      _visits.containsValue('item:${titleKey(item)}');

  void Function()? beginVisit(
    String pin, {
    Category? category,
    ContentItem? item,
  }) {
    if (!check(pin) || (category == null) == (item == null)) return null;
    final token = Object();
    _visits[token] = category != null
        ? 'category:${key(category)}'
        : 'item:${titleKey(item!)}';
    return () => _visits.remove(token);
  }

  Future<void> reload() async {
    await _loading;
    _password = '';
    kidsProfile = false;
    profilePinRequired = false;
    allowedKidsCategories = {};
    _locked = {};
    _titles = {};
    _hidden = {};
    _hiddenTitles = {};
    _visits.clear();
    _unlocked.clear();
    _unlockedTitles.clear();
    _loading = null;
    await load();
    notifyListeners();
  }

  Future<void>? _loading;
  bool get hasPassword => _password.isNotEmpty;
  String key(Category category) =>
      '${isRecordings(category) ? 'live' : category.type.name}:${category.id}';
  bool configured(Category category) => isRecordings(category)
      ? _locked.any((value) => value.endsWith(':__streamora_recordings__'))
      : _locked.contains(key(category));
  bool isLocked(Category category) =>
      configured(category) && !_unlocked.contains(key(category));
  // Recordings is a local screen. Its lock never requires looking up a
  // saved channel's category in the provider's full catalogue.
  bool _hasProviderCategory(Set<String> keys, ContentType type) {
    if (keys.isEmpty) return false;
    final prefix = '${type.name}:';
    final recordings = '$prefix${recordingsCategory(type).id}';
    return keys.any((key) => key.startsWith(prefix) && key != recordings);
  }

  bool hasLocks(ContentType type) => _hasProviderCategory(_locked, type);
  bool hasHidden(ContentType type) => _hasProviderCategory(_hidden, type);
  bool check(String password) => _password.isNotEmpty && password == _password;
  Future<void> load() => _loading ??= () async {
    final saved = await storage.read(key: 'category_locks:$scope');
    if (saved != null) {
      final value = jsonDecode(saved) as Map<String, dynamic>;
      _password = value['password'] as String? ?? '';
      kidsProfile = value['kidsProfile'] == true;
      profilePinRequired = value['profilePinRequired'] == true;
      allowedKidsCategories = (value['allowedKidsCategories'] as List? ?? [])
          .cast<String>()
          .toSet();
      _locked = (value['categories'] as List? ?? []).cast<String>().toSet();
      _titles = (value['titles'] as List? ?? []).cast<String>().toSet();
      _hidden = (value['hidden'] as List? ?? []).cast<String>().toSet();
      _hiddenTitles = (value['hiddenTitles'] as List? ?? [])
          .cast<String>()
          .toSet();
    }
  }();
  Future<void> _save(String password, Set<String> locked) => storage.write(
    key: 'category_locks:$scope',
    value: jsonEncode({
      'password': password,
      'kidsProfile': kidsProfile,
      'profilePinRequired': profilePinRequired,
      'allowedKidsCategories': allowedKidsCategories.toList(),
      'categories': locked.toList(),
      'titles': _titles.toList(),
      'hidden': _hidden.toList(),
      'hiddenTitles': _hiddenTitles.toList(),
    }),
  );
  Future<void> setPassword(String password, {String current = ''}) async {
    await load();
    if (hasPassword && !check(current)) {
      throw const ProviderException('Current lock password is incorrect.');
    }
    if (!RegExp(r'^[0-9]{6}$').hasMatch(password)) {
      throw const ProviderException(
        'Use exactly six digits (0?9) for the parental PIN.',
      );
    }
    await _save(password, _locked);
    _password = password;
    _visits.clear();
    _unlocked.clear();
    _unlockedTitles.clear();
    notifyListeners();
  }

  Future<void> setLocked(
    Category category,
    bool locked, {
    String password = '',
  }) async {
    await load();
    if (!hasPassword) {
      throw const ProviderException(
        'Set a category lock password in Settings first.',
      );
    }
    if (!locked && !check(password)) {
      throw const ProviderException('Incorrect lock password.');
    }
    final updated = Set<String>.from(_locked);
    if (isRecordings(category)) {
      updated.removeWhere(
        (value) => value.endsWith(':__streamora_recordings__'),
      );
    }
    if (locked) {
      updated.add(key(category));
    } else {
      updated.remove(key(category));
    }
    await _save(_password, updated);
    _locked = updated;
    _visits.removeWhere((_, value) => value == 'category:${key(category)}');
    _unlocked.remove(key(category));
    notifyListeners();
  }

  // Settings reuse the profile's existing PIN instead of requesting another one.
  Future<void> configureCategory(Category category, bool value) async {
    await load();
    await setLocked(category, value, password: _password);
  }

  Future<void> configureTitle(ContentItem item, bool value) async {
    await load();
    await setTitleLocked(item, value, password: _password);
  }

  bool unlock(Category category, String password) {
    if (!check(password)) return false;
    _unlocked.add(key(category));
    notifyListeners();
    return true;
  }

  Future<void> setTitleLocked(
    ContentItem item,
    bool locked, {
    String password = '',
  }) async {
    await load();
    if (!hasPassword) {
      throw const ProviderException('Set a parental PIN first.');
    }
    if (!locked && !check(password)) {
      throw const ProviderException('Incorrect PIN.');
    }
    final previous = Set<String>.of(_titles);
    if (locked) {
      _titles.add(titleKey(item));
    } else {
      _titles.remove(titleKey(item));
    }
    try {
      await _save(_password, _locked);
    } catch (_) {
      _titles = previous;
      rethrow;
    }
    _visits.removeWhere((_, value) => value == 'item:${titleKey(item)}');
    _unlockedTitles.remove(titleKey(item));
    notifyListeners();
  }

  bool unlockTitle(ContentItem item, String password) {
    if (!check(password)) return false;
    _unlockedTitles.add(titleKey(item));
    notifyListeners();
    return true;
  }

  Future<void> setTitleHidden(ContentItem item, bool value) async {
    await load();
    final previous = Set<String>.of(_hiddenTitles);
    if (value) {
      _hiddenTitles.add(titleKey(item));
    } else {
      _hiddenTitles.remove(titleKey(item));
    }
    try {
      await _save(_password, _locked);
    } catch (_) {
      _hiddenTitles = previous;
      rethrow;
    }
    notifyListeners();
  }

  Future<void> setHidden(Category category, bool value) async {
    await load();
    final previous = Set<String>.of(_hidden);
    if (isRecordings(category)) {
      _hidden.removeWhere(
        (entry) => entry.endsWith(':__streamora_recordings__'),
      );
    }
    if (value) {
      _hidden.add(key(category));
    } else {
      _hidden.remove(key(category));
    }
    try {
      await _save(_password, _locked);
    } catch (_) {
      _hidden = previous;
      rethrow;
    }
    notifyListeners();
  }

  RecentVisibility recentVisibility(ContentType type) {
    final prefix = '${type.name}:';
    Set<String> ids(Iterable<String> keys) => {
      for (final key in keys)
        if (key.startsWith(prefix)) key.substring(prefix.length),
    };
    return (
      excludedTitles: ids(_hiddenTitles.followedBy(_titles)),
      excludedCategories: ids(_hidden.followedBy(_locked)),
      allowedCategories: kidsProfile ? ids(allowedKidsCategories) : null,
      requireCategory: kidsProfile || hasLocks(type),
    );
  }

  Future<List<ContentItem>> visibleItems(
    List<ContentItem> items, {
    bool excludeConfiguredLocks = false,
  }) async {
    await load();
    bool visible(ContentItem item) {
      if (!allowsItem(item) || titleHidden(item)) return false;
      if (excludeConfiguredLocks &&
          (titleConfigured(item) ||
              (item.categoryId != null &&
                  configured(Category(item.categoryId!, '', item.type))))) {
        return false;
      }
      if (item.categoryId != null &&
          hidden(Category(item.categoryId!, '', item.type))) {
        return false;
      }
      if (item.categoryId == null) return !hasLocks(item.type);
      if (_locked.isEmpty) return true;
      return !isLocked(Category(item.categoryId!, '', item.type));
    }

    if (!kidsProfile &&
        _hiddenTitles.isEmpty &&
        _hidden.isEmpty &&
        _locked.isEmpty &&
        (!excludeConfiguredLocks || _titles.isEmpty)) {
      return items;
    }
    final result = <ContentItem>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0 && i % 256 == 0) await Future<void>.delayed(Duration.zero);
      if (visible(items[i])) result.add(items[i]);
    }
    return result;
  }
}
