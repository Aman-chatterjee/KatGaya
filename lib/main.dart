import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'core/session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The wordmark's font licence, shown with the other open-source licences.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        ['Poppins'], await rootBundle.loadString('assets/fonts/Poppins-OFL.txt'));
  });
  final dir = await getApplicationSupportDirectory();
  final session = Session(dbPath: '${dir.path}/katgaya.db');
  runApp(KatGayaApp(session: session));
}
