import 'package:flutter/foundation.dart';

/// 描述一次搜索请求。
@immutable
class SearchRequest {
  final String keywords;

  const SearchRequest({this.keywords = ''});

  /// 直接把用户输入的内容作为 search_query 发给服务端。
  String get effectiveQuery => keywords.trim();

  bool get hasSearchTerms => effectiveQuery.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is SearchRequest && other.effectiveQuery == effectiveQuery;

  @override
  int get hashCode => effectiveQuery.hashCode;
}
