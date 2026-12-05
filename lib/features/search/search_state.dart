import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/doc_store.dart';

/// 搜索页在路由切换（/search → /doc）时会随 ShellPage 重建；
/// 查询词和结果放在 ProviderScope 里，切回搜索页不会再丢。
class SearchMemory extends ChangeNotifier {
  String query = '';
  List<SearchHit> hits = const [];
  bool searching = false;
  bool fts = true;

  void setQuery(String value) {
    if (query == value) return;
    query = value;
    if (value.trim().isEmpty) hits = const [];
    notifyListeners();
  }

  void startSearch() {
    searching = true;
    notifyListeners();
  }

  void finishSearch(List<SearchHit> results, {required bool ftsReady}) {
    hits = results;
    searching = false;
    fts = ftsReady;
    notifyListeners();
  }

  void clear() {
    query = '';
    hits = const [];
    searching = false;
    notifyListeners();
  }
}

final searchMemoryProvider = ChangeNotifierProvider<SearchMemory>((ref) => SearchMemory());
