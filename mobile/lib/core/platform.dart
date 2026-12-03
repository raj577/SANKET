import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import 'api.dart';

Future<void> shareCsv(
  BuildContext context,
  String filename,
  Uint8List bytes,
) async {
  final safeName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
  final render = context.findRenderObject();
  final origin = render is RenderBox && render.hasSize
      ? render.localToGlobal(Offset.zero) & render.size
      : const Rect.fromLTWH(0, 0, 1, 1);
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'text/csv')],
      fileNameOverrides: [safeName],
      sharePositionOrigin: origin,
    ),
  );
}

Future<void> shareArchive(
  BuildContext context,
  ApiClient api,
  String id,
  Object? filename,
) async {
  final csv = await api.download('/admin/archives/$id/download');
  if (context.mounted) {
    await shareCsv(context, text(filename, 'scan-$id.csv'), csv);
  }
}

String csvCell(Object? value) =>
    '"${(value ?? '').toString().replaceAll('"', '""')}"';

Uint8List csvBytes(List<List<Object?>> rows) => Uint8List.fromList(
  utf8.encode(
    '\ufeff${rows.map((row) => row.map(csvCell).join(',')).join('\r\n')}',
  ),
);
