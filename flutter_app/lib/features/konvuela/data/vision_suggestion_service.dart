import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class VisionSuggestion {
  const VisionSuggestion({
    required this.templateCode,
    required this.title,
    required this.attributes,
  });

  final String templateCode;
  final String title;
  final Map<String, dynamic> attributes;
}

/// Optional online AI inference. Photos are not written to the app database.
/// User must explicitly select a photo and later accept/save the suggestion.
class VisionSuggestionService {
  VisionSuggestionService(this._client, {ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  final SupabaseClient _client;
  final ImagePicker _picker;

  Future<VisionSuggestion?> suggest({
    required List<Map<String, dynamic>> templates,
  }) async {
    final selected = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 45,
    );
    if (selected == null) return null;

    final bytes = await selected.readAsBytes();
    final jpeg = bytes.length >= 3 &&
        bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff;
    final png = bytes.length >= 8 &&
        bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4e &&
        bytes[3] == 0x47;
    if (!jpeg && !png) {
      throw const FormatException('Nur JPEG- oder PNG-Bilder sind erlaubt.');
    }
    final encoded = base64Encode(bytes);
    if (encoded.length > 950000) {
      throw const FormatException('Das Foto ist für die KI-Analyse zu groß.');
    }
    final payloadTemplates = templates.map((row) => {
      'code': row['code'],
      'fields': row['field_schema'],
    }).toList();

    final response = await _client.functions.invoke(
      'kovunela-vision-analyze',
      body: {
        'image_data_url':
            'data:image/${jpeg ? 'jpeg' : 'png'};base64,$encoded',
        'templates': payloadTemplates,
      },
    );
    if (response.status < 200 || response.status >= 300) {
      throw StateError('KI-Bildanalyse derzeit nicht verfügbar (${response.status})');
    }
    final value = response.data;
    if (value is! Map ||
        value['template_code'] is! String ||
        value['title'] is! String ||
        value['attributes'] is! Map) {
      throw const FormatException('Unerwartete KI-Antwort.');
    }
    return VisionSuggestion(
      templateCode: value['template_code'] as String,
      title: value['title'] as String,
      attributes: Map<String, dynamic>.from(value['attributes'] as Map),
    );
  }
}
