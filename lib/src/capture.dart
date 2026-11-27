import 'dart:convert';

enum CaptureMode {
  label('Label', 'Fit the nutrition label inside the frame'),
  barcode('Barcode', 'Fit one product barcode inside the frame'),
  mealPhoto('Meal photo', 'Fit the meal inside the frame');

  const CaptureMode(this.title, this.guide);
  final String title, guide;
}

enum CaptureStatus {
  framing,
  captured,
  needsReview,
  matched,
  unreadable,
  unknownBarcode,
  multipleMatches,
  permissionDenied,
  unavailable,
}

enum PhotoRole { primary, ingredients }

class CaptureInfo {
  const CaptureInfo(
    this.mode, {
    this.status = CaptureStatus.framing,
    this.image,
    this.ingredientsImage,
    this.barcode,
    this.fixture = false,
  });

  final CaptureMode mode;
  final CaptureStatus status;
  final String? image, ingredientsImage, barcode;
  final bool fixture;
  Iterable<String> get files => [?image, ?ingredientsImage];

  CaptureInfo copyWith({
    CaptureMode? mode,
    CaptureStatus? status,
    String? image,
    String? ingredientsImage,
    String? barcode,
    bool? fixture,
  }) => CaptureInfo(
    mode ?? this.mode,
    status: status ?? this.status,
    image: image ?? this.image,
    ingredientsImage: ingredientsImage ?? this.ingredientsImage,
    barcode: barcode ?? this.barcode,
    fixture: fixture ?? this.fixture,
  );

  String toStorage() => jsonEncode({
    'mode': mode.name,
    'status': status.name,
    'image': image,
    'ingredientsImage': ingredientsImage,
    'barcode': barcode,
    'fixture': fixture,
  });

  static CaptureInfo? fromStorage(String? raw) {
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    return CaptureInfo(
      CaptureMode.values.byName(data['mode'] as String),
      status: CaptureStatus.values.byName(data['status'] as String),
      image: data['image'] as String?,
      ingredientsImage: data['ingredientsImage'] as String?,
      barcode: data['barcode'] as String?,
      fixture: data['fixture'] == true,
    );
  }
}

String? normalizedBarcode(String value) {
  final code = value.trim();
  if (!{8, 12, 13, 14}.contains(code.length) ||
      !RegExp(r'^[0-9]+$').hasMatch(code)) {
    return null;
  }
  var total = 0;
  for (var offset = 0; offset < code.length; offset++) {
    final digit = code.codeUnitAt(code.length - 1 - offset) - 48;
    total += digit * (offset.isEven ? 1 : 3);
  }
  return total % 10 == 0 && total > 0 ? code.padLeft(14, '0') : null;
}
