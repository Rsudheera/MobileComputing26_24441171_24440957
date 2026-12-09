import 'package:flutter/foundation.dart';
import '../../data/institute_context_repository.dart';
import '../../data/models/institute_context.dart';

enum InstituteLoadState { idle, loading, ready, failed }

class InstituteProvider extends ChangeNotifier {
  InstituteProvider(this.source);
  final InstituteContextSource source;
  String? _userId;
  String? _selectedId;
  int _generation = 0;
  bool _disposed = false;
  List<InstituteContext> _items = [];
  InstituteLoadState _state = InstituteLoadState.idle;

  InstituteLoadState get state => _state;
  List<InstituteContext> get institutes => List.unmodifiable(_items);
  InstituteContext? get active {
    if (_state != InstituteLoadState.ready) return null;
    for (final item in _items) {
      if (item.id == _selectedId) return item;
    }
    return null;
  }

  void bindUser(String? userId) {
    if (_userId == userId) return;
    _generation++;
    _userId = userId;
    _selectedId = null;
    _items = [];
    _state = InstituteLoadState.idle;
    if (userId == null) {
      notifyListeners();
    } else {
      refresh();
    }
  }

  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null || _disposed) return;
    final generation = ++_generation;
    _items = [];
    _state = InstituteLoadState.loading;
    notifyListeners();
    try {
      final items = await source.load(userId);
      if (_disposed || generation != _generation) return;
      _items = items;
      if (!items.any((i) => i.id == _selectedId)) {
        _selectedId = items.length == 1 ? items.single.id : null;
      }
      _state = InstituteLoadState.ready;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _selectedId = null;
      _state = InstituteLoadState.failed;
    }
    notifyListeners();
  }

  void select(String id) {
    if (_state != InstituteLoadState.ready ||
        !_items.any((i) => i.id == id)) {
      return;
    }
    _selectedId = id;
    notifyListeners();
  }

  void clearSelection() {
    _selectedId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
