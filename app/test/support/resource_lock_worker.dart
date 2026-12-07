import 'dart:io';

Future<void> main(List<String> args) async {
  final file = await File(args.single).open(mode: FileMode.append);
  try {
    await file.lock(FileLock.exclusive);
    stdout.writeln('locked');
    await stdout.flush();
    await stdin.drain<void>();
  } finally {
    await file.close();
  }
}
