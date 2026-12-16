import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:urban_goodz_vendor/controllers/vendor_auth_controller.dart';
import 'package:urban_goodz_vendor/repositories/vendor_repository.dart';
import 'package:urban_goodz_vendor/screens/vendor_onboarding_screen.dart';
import 'package:urban_goodz_vendor/services/vendor_api_client.dart';
import 'package:urban_goodz_vendor/theme/app_theme.dart';

/// Never reaches the network: under TestWidgetsFlutterBinding a real
/// HttpClient answers 400 to every request, so the API client is built over a
/// stub.
class _OfflineClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({}))),
        200,
        request: request,
      );
}

void main() {
  setUp(() {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({});
    final api = VendorApiClient(client: _OfflineClient());
    final repo = VendorRepository(api);
    Get.put(api);
    Get.put(repo);
    Get.put(VendorAuthController(repo, api));
  });

  tearDown(Get.reset);

  Future<void> tapCreateAccount(
    WidgetTester tester,
    Future<bool> Function(Uri) openUrl,
  ) async {
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.lightTheme,
        home: VendorOnboardingScreen(openUrl: openUrl),
      ),
    );
    await tester.pumpAndSettle();
    final createAccount = find.byKey(const Key('vendor_create_account'));
    await tester.ensureVisible(createAccount);
    await tester.tap(createAccount);
    await tester.pumpAndSettle();
  }

  testWidgets('Create Account opens the web sign-up page', (tester) async {
    final opened = <Uri>[];
    await tapCreateAccount(tester, (url) async {
      opened.add(url);
      return true;
    });

    expect(opened, [
      Uri.parse('https://admin.urbangoodzdelivery.com/vendor/apply'),
    ]);
    expect(find.byKey(const Key('vendor_login_screen')), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('shows the address when no browser can be opened', (
    tester,
  ) async {
    await tapCreateAccount(tester, (_) async => false);

    expect(
      find.text(
        'Create your account at https://admin.urbangoodzdelivery.com/vendor/apply',
      ),
      findsOneWidget,
    );
  });
}
