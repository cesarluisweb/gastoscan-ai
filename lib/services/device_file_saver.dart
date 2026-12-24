import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Guarda archivos directamente en una carpeta elegida por el usuario en Android
/// mediante Storage Access Framework (`Intent.ACTION_CREATE_DOCUMENT`), sin pedir
/// permisos amplios de almacenamiento.
class DeviceFileSaver {
  static const MethodChannel _channel = MethodChannel('com.cesarluis.rindemas/file_saver');

  /// Abre el selector nativo de destino en Android y copia [sourcePath] por flujo.
  /// Retorna `true` si el usuario guardó el archivo, `false` si canceló,
  /// o `null` si el canal nativo no está disponible en la plataforma actual.
  static Future<bool?> saveFileToDevice({
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'saveFileToDevice',
        <String, dynamic>{
          'sourcePath': sourcePath,
          'fileName': fileName,
          'mimeType': mimeType,
        },
      );
      return result ?? false;
    } on MissingPluginException {
      debugPrint('DeviceFileSaver: Canal nativo no disponible en esta plataforma.');
      return null;
    } on PlatformException catch (e) {
      debugPrint('DeviceFileSaver: Error nativo guardando archivo (${e.code}): ${e.message}');
      rethrow;
    }
  }
}
