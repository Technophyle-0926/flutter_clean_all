import 'dart:io';

import 'package:flutter_clean_all/flutter_clean_all.dart';

Future<void> main(List<String> args) async {
  final code = await run(args, Context.system());
  await Future.wait([stdout.flush(), stderr.flush()]);
  exit(code);
}
