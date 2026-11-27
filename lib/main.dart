import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/domain.dart';
import 'src/store.dart';
import 'src/ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final mode = appFlavor == 'fixtures'
      ? StoreMode.fixtures
      : StoreMode.personal;
  runApp(
    TransformationApp(
      openStore: () async {
        final path = await const MethodChannel(
          'transformation/local',
        ).invokeMethod<String>('storagePath');
        if (path == null) {
          throw const RuleViolation('Private storage is unavailable.');
        }
        return LocalStore.open(Directory(path), mode);
      },
    ),
  );
}
