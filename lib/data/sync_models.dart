import 'dart:convert';

/// A sealed plan: callers receive copies, so a changed dialog cannot alter an
/// already approved remote operation or a database transaction.
class SyncPreview {
  SyncPreview(Map<String, dynamic> plan) : _plan = jsonEncode(plan);
  final String _plan;
  Map<String, dynamic> get plan =>
      Map<String, dynamic>.from(jsonDecode(_plan) as Map);
  List<Map<String, dynamic>> get operations => (plan['operations'] as List)
      .map((v) => Map<String, dynamic>.from(v as Map))
      .toList();
  List<Map<String, dynamic>> get conflicts => (plan['conflicts'] as List)
      .map((v) => Map<String, dynamic>.from(v as Map))
      .toList();
  List<String> get warnings => (plan['warnings'] as List).cast<String>();
  bool get canCommit => conflicts.isEmpty;
  int get localAdds => (plan['imports'] as List).length;
  int get localRemoves => (plan['removeMembers'] as List).length;
  int get preservedMembers => (plan['detachedMembers'] as List).length;
}

class SyncResult {
  const SyncResult(
    this.state,
    this.message, {
    this.remoteWrites = 0,
    this.localAdds = 0,
    this.localRemoves = 0,
  });
  final String state, message;
  final int remoteWrites, localAdds, localRemoves;
}

class FavoriteWritePreview {
  FavoriteWritePreview(Map<String, dynamic> plan) : _plan = jsonEncode(plan);
  final String _plan;
  Map<String, dynamic> get plan =>
      Map<String, dynamic>.from(jsonDecode(_plan) as Map);
  List<Map<String, dynamic>> get operations => (plan['operations'] as List)
      .map((value) => Map<String, dynamic>.from(value as Map))
      .toList();
}
