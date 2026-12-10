import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

class PickedDocument {
  const PickedDocument({required this.bytes, required this.contentType});

  final Uint8List bytes;

  /// One of the types the API accepts (image/jpeg, image/png, image/heic).
  final String contentType;
}

enum PickSource { camera, gallery, pdf }

/// The API refuses larger documents (10 MB).
const maxDocumentBytes = 10 * 1024 * 1024;

const pdfContentType = 'application/pdf';

/// The picked file cannot be sent; [message] is ready to show to the driver (Polish).
class InvalidDocumentException implements Exception {
  const InvalidDocumentException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Checks a picked file before any request is made. Null = fine.
String? validatePickedDocument(PickedDocument file) {
  if (file.bytes.isEmpty) return 'Plik jest pusty.';
  if (file.bytes.length > maxDocumentBytes)
    return 'Plik jest za duży. Maksymalny rozmiar to 10 MB.';
  if (file.contentType == pdfContentType && !hasPdfHeader(file.bytes)) {
    return 'To nie jest prawidłowy plik PDF.';
  }
  return null;
}

/// Every PDF starts with `%PDF`.
bool hasPdfHeader(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x25 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x44 &&
    bytes[3] == 0x46;

/// Photo of a document — behind an interface so tests need no plugin.
abstract interface class DocumentPicker {
  /// Null when the user backed out. Throws [InvalidDocumentException] for a file that is
  /// obviously unusable (too large).
  Future<PickedDocument?> pick(PickSource source);
}

class ImagePickerDocumentPicker implements DocumentPicker {
  ImagePickerDocumentPicker({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PickedDocument?> pick(PickSource source) async {
    final file = await _picker.pickImage(
      source: source == PickSource.camera ? ImageSource.camera : ImageSource.gallery,
      // Readable for the reviewer, well under the 10 MB limit, fast to upload on 3G.
      maxWidth: 2000,
      maxHeight: 2000,
      imageQuality: 85,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    return PickedDocument(
      bytes: await file.readAsBytes(),
      contentType: contentTypeFor(file.mimeType, file.name),
    );
  }
}

/// PDF through the system file chooser (no storage permission needed).
class FileSelectorDocumentPicker implements DocumentPicker {
  const FileSelectorDocumentPicker();

  static const _pdfGroup = XTypeGroup(
    label: 'PDF',
    extensions: ['pdf'],
    mimeTypes: [pdfContentType],
    uniformTypeIdentifiers: ['com.adobe.pdf'],
  );

  @override
  Future<PickedDocument?> pick(PickSource source) async {
    final file = await openFile(acceptedTypeGroups: const [_pdfGroup]);
    if (file == null) return null;
    // Do not read a huge file into memory just to refuse it.
    if (await file.length() > maxDocumentBytes) {
      throw const InvalidDocumentException('Plik jest za duży. Maksymalny rozmiar to 10 MB.');
    }
    return PickedDocument(bytes: await file.readAsBytes(), contentType: pdfContentType);
  }
}

/// Photos from the camera / gallery, PDFs from the file chooser.
class PlatformDocumentPicker implements DocumentPicker {
  PlatformDocumentPicker({DocumentPicker? images, DocumentPicker? files})
    : _images = images ?? ImagePickerDocumentPicker(),
      _files = files ?? const FileSelectorDocumentPicker();

  final DocumentPicker _images;
  final DocumentPicker _files;

  @override
  Future<PickedDocument?> pick(PickSource source) =>
      (source == PickSource.pdf ? _files : _images).pick(source);
}

/// Resized picks are re-encoded as JPEG on Android/iOS; fall back on the file name.
String contentTypeFor(String? mimeType, String name) {
  const allowed = {'image/jpeg', 'image/png', 'image/heic'};
  if (mimeType != null && allowed.contains(mimeType)) return mimeType;
  final lower = name.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.heic')) return 'image/heic';
  return 'image/jpeg';
}

final documentPickerProvider = Provider<DocumentPicker>((ref) => PlatformDocumentPicker());
