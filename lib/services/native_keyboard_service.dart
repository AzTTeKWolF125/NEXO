import 'package:flutter/services.dart';

class NativeKeyboardService {
  static const MethodChannel _channel = MethodChannel('nexo/keyboard');

  static void show() {
    SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    _channel.invokeMethod<void>('show').catchError((_) {});
  }

  static void hide() {
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _channel.invokeMethod<void>('hide').catchError((_) {});
  }

  static Future<String?> editText({
    required String title,
    required String initialValue,
    required String hint,
    required String keyboardType,
    required bool obscureText,
    bool preserveWhitespace = false,
    String imeAction = 'done',
  }) async {
    final result = await _channel.invokeMethod<String?>('editText', {
      'title': title,
      'initialValue': initialValue,
      'hint': hint,
      'keyboardType': keyboardType,
      'obscureText': obscureText,
      'preserveWhitespace':
          preserveWhitespace || obscureText || keyboardType == 'password',
      'imeAction': imeAction,
    });
    return result;
  }
}
