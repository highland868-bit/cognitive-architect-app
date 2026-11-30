import 'dart:js_interop';

/// Defined in web/save_file.js.
@JS('cognitiveSaveTextFile')
external JSPromise<JSString> _cognitiveSaveTextFile(JSString fileName, JSString text);

/// Saves [text] as a file: the share sheet on iPhone and iPad, a normal
/// download elsewhere. Returns 'downloaded', 'shared', 'cancelled',
/// 'unsupported', or a message starting with 'error:'.
Future<String> saveTextFile(String fileName, String text) async =>
    (await _cognitiveSaveTextFile(fileName.toJS, text.toJS).toDart).toDart;
