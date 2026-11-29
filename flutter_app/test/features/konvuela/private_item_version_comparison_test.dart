import 'package:flutter_test/flutter_test.dart';
import 'package:curio/features/konvuela/presentation/private_item_version_comparison.dart';

void main() {
  test('compares all typed attributes with title and description',
      () {
    final differences = comparePrivateItemVersions(
      {
        'title': 'Mein Buch',
        'description': 'Meine private Notiz',
        'attributes': {
          'isbn': '9783161484100',
          'pages': 320,
          'tags': ['A', 'B'],
          'is_complete': true,
          'private_field': null,
        },
      },
      {
        'title': 'Buch vom anderen Gerät',
        'description': 'Andere private Notiz',
        'attributes': {
          'isbn': '9783161484100',
          'pages': 300,
          'tags': ['A', 'B'],
          'is_complete': false,
          'additional': 'Remote-Feld',
        },
      },
    );

    expect(
      differences.map((entry) => entry.label),
      [
        'Titel',
        'Beschreibung',
        'Attribut: additional',
        'Attribut: is_complete',
        'Attribut: pages',
        'Attribut: private_field',
      ],
    );
    expect(differences.first.localValue, 'Mein Buch');
    expect(differences.first.cloudValue, 'Buch vom anderen Gerät');
    expect(differences[2].localValue, '(nicht vorhanden)');
    expect(differences[2].cloudValue, 'Remote-Feld');
    expect(differences[3].localValue, 'true');
    expect(differences[3].cloudValue, 'false');
    expect(differences.last.localValue, '(null)');
    expect(differences.last.cloudValue, '(nicht vorhanden)');
  });

  test('equivalent nested JSON does not generate false differences', () {
    final differences = comparePrivateItemVersions(
      {
        'title': 'Gleich',
        'description': '',
        'attributes': {
          'nested': {'a': 1, 'b': [true, {'x': 'text'}]},
        },
      },
      {
        'title': 'Gleich',
        'description': '',
        'attributes': {
          'nested': {'b': [true, {'x': 'text'}], 'a': 1},
        },
      },
    );
    expect(differences, isEmpty);
  });

  test('missing or deleted cloud version does not hide private data', () {
    final differences = comparePrivateItemVersions(
      {
        'title': 'Gesicherte lokale Fassung',
        'description': 'Wichtige private Informationen',
        'attributes': {'serial_number': 'nicht in den Katalog'},
      },
      {
        'entity': 'item',
        'deleted_at': '2026-11-29T00:00:00Z',
      },
    );
    expect(differences.map((d) => d.label), [
      'Titel',
      'Beschreibung',
      'Attribut: serial_number',
    ]);
    expect(differences.last.localValue, 'nicht in den Katalog');
    expect(differences.last.cloudValue, '(nicht vorhanden)');
  });
}
