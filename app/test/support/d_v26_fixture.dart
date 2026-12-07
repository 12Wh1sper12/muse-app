import 'dart:io';

/// A closed file written by the D baseline before the v27 implementation.
Future<File> writeDPhysicalV26(File file) async => file.writeAsBytes(
    gzip.decode(await File('test/support/fixtures/d-v26-schema-batch.db.gz')
        .readAsBytes()),
    flush: true);
