import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'core/api.dart';
import 'ui.dart';

typedef Doc = ({String name, Uint8List bytes});

/// Zgjedhja e skedarit; provat e zëvendësojnë.
Future<Doc?> Function(List<String> types) pickDoc = _pickDoc;
Future<Doc?> _pickDoc(List<String> types) async {
  final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: types);
  return f == null ? null : (name: f.name, bytes: await f.readAsBytes());
}

/// Fatura: në telefon me kamerë ose nga skedarët, në kompjuter nga skedarët.
Future<Doc?> pickInvoice(BuildContext context) async {
  const types = ['jpg', 'jpeg', 'png', 'webp', 'pdf'];
  if (!isPhoneOs) return pickDoc(types);
  final how = await modal<String>(context, 'Fatura', (m) => Gap([Btn('Fotografo faturën', () => Navigator.pop(m, 'cam'), icon: LucideIcons.camera, kind: K.primary), Btn('Zgjidh nga telefoni', () => Navigator.pop(m, 'file'), icon: LucideIcons.paperclip)]));
  if (how == 'file') return pickDoc(types);
  if (how == null) return null;
  final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2000, maxHeight: 2600, imageQuality: 82);
  return x == null ? null : (name: 'fatura.jpg', bytes: await x.readAsBytes());
}

Future<Directory> _docs() async => Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}marketetos');

/// Faturat e hapura më parë nuk mbeten në pajisje.
Future<void> clearDocs() async {
  final d = await _docs();
  if (await d.exists()) await d.delete(recursive: true);
}

Future<void> openDoc(Doc d) async {
  final dir = await _docs();
  await dir.create(recursive: true);
  // Emri vjen nga serveri: hiqen shenjat që mund të dalin nga dosja.
  final name = d.name.replaceAll(RegExp(r'[^\w. \-ëçËÇ]'), '_').replaceFirst(RegExp(r'^\.+'), '');
  if (!const {'jpg', 'jpeg', 'png', 'webp', 'pdf'}.contains(name.split('.').last.toLowerCase())) throw const Fail('Lloji i skedarit nuk hapet.');
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(d.bytes);
  final r = await OpenFilex.open(f.path);
  if (r.type != ResultType.done) throw const Fail('Kjo pajisje nuk ka program për ta hapur skedarin.');
}

/// Ruajtja e një skedari; provat e zëvendësojnë.
Future<void> Function(String name, Uint8List bytes) saveDoc = _saveDoc;
Future<void> _saveDoc(String name, Uint8List bytes) async {
  if (await FilePicker.saveFile(fileName: name, bytes: bytes) != null) toast('Skedari u ruajt.');
}
