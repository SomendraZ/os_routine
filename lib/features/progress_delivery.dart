import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';

Future<String?> deliverProgress(Uint8List bytes, String filename) async {
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'application/json')],
      fileNameOverrides: [filename],
    ),
  );
  return switch (result.status) {
    ShareResultStatus.success => 'Progress export shared.',
    ShareResultStatus.dismissed => null,
    ShareResultStatus.unavailable =>
      'JSON prepared. Saving or sharing could not be confirmed.',
  };
}
