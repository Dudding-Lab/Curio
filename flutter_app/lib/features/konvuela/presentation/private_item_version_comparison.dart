import 'dart:convert';

import 'package:collection/collection.dart';

/// One changed private field between a locally verified edit and the last
/// authenticated cloud replica. This is read-only comparison, NOT merging.
class PrivateItemFieldDifference {
  const PrivateItemFieldDifference({
    required this.label,
    required this.localValue,
    required this.cloudValue,
  });

  final String label;
  final String localValue;
  final String cloudValue;
}

/// Display titles, descriptions and ALL typed attributes that differ.
/// A missing cloud field is distinct from an explicit null or blank string.
/// Never copy these private values into the global Konvuela catalog.
List<PrivateItemFieldDifference> comparePrivateItemVersions(
  Map? local,
  Map? cloud,
) {
  const equality = DeepCollectionEquality();
  final result = <PrivateItemFieldDifference>[];

  void compare(String label, Map? a, Map? b, String field) {
    final inA = a?.containsKey(field) ?? false;
    final inB = b?.containsKey(field) ?? false;
    final valueA = a?[field];
    final valueB = b?[field];
    if (inA == inB && equality.equals(valueA, valueB)) return;
    result.add(PrivateItemFieldDifference(
      label: label,
      localValue: _displayPrivateValue(valueA, present: inA),
      cloudValue: _displayPrivateValue(valueB, present: inB),
    ));
  }

  compare('Titel', local, cloud, 'title');
  compare('Beschreibung', local, cloud, 'description');

  final localAttributes = local?['attributes'];
  final cloudAttributes = cloud?['attributes'];
  final a = localAttributes is Map ? localAttributes : const <String, Object?>{};
  final b = cloudAttributes is Map ? cloudAttributes : const <String, Object?>{};
  final keys = <String>{
    ...a.keys.map((key) => key.toString()),
    ...b.keys.map((key) => key.toString()),
  }.toList()..sort();
  for (final key in keys) {
    compare('Attribut: $key', a, b, key);
  }
  return result;
}

String _displayPrivateValue(Object? value, {required bool present}) {
  if (!present) return '(nicht vorhanden)';
  if (value == null) return '(null)';
  if (value is String) return value.isEmpty ? '(leer)' : value;
  if (value is num || value is bool) return value.toString();
  try {
    return jsonEncode(value);
  } catch (_) {
    return '(nicht darstellbar)';
  }
}
