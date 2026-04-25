import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipzy_short_videos_converter/app/clipzy_app.dart';

void main() {
  testWidgets('Clipzy welcome then home renders core actions', (
    WidgetTester tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({'clipzy.loggedIn.v1': true});

    await tester.pumpWidget(const ClipzyApp());
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Clipzy'), findsOneWidget);
    expect(find.text('Create Unified Reel'), findsOneWidget);
    expect(find.text('Make 3 Viral Clips'), findsOneWidget);
    expect(find.text('Open History'), findsOneWidget);
  });
}
