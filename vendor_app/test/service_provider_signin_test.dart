import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:urban_goodz_vendor/controllers/vendor_auth_controller.dart';
import 'package:urban_goodz_vendor/repositories/vendor_repository.dart';
import 'package:urban_goodz_vendor/screens/service_provider_tools_screen.dart';
import 'package:urban_goodz_vendor/services/vendor_api_client.dart';

VendorApiException _error(int status, String code) =>
    VendorApiException(status, code, {
      'errors': [
        {'code': code, 'message': code},
      ],
    });

class _Repo extends VendorRepository {
  _Repo() : super(VendorApiClient());

  Object? profileError;
  Object? providerError;
  Map<String, dynamic> provider = {};
  int providerCalls = 0;
  int logoutCalls = 0;
  int providerLogoutCalls = 0;
  Object? providerLogoutError;
  Map<String, Object?>? saved;

  @override
  Future<Map<String, dynamic>> login(String email, String password) async =>
      {'token': 'test-token'};

  @override
  Future<Map<String, dynamic>> profile() async {
    if (profileError != null) throw profileError!;
    return {
      'id': 7,
      'stores': {'name': 'A Store', 'status': 1},
    };
  }

  @override
  Future<List<Map<String, dynamic>>> fashionRequests({String? status}) async =>
      [];

  @override
  Future<Map<String, dynamic>> serviceProviderProfile() async {
    providerCalls++;
    if (providerError != null) throw providerError!;
    return provider;
  }

  @override
  Future<List<Map<String, dynamic>>> providerServices() async => [];

  @override
  Future<Map<String, dynamic>> serviceProviderEarnings() async =>
      throw _error(403, 'forbidden');

  @override
  Future<void> updateServiceProviderProfile(Map<String, Object?> data) async {
    saved = data;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
  }

  @override
  Future<void> providerLogout() async {
    providerLogoutCalls++;
    if (providerLogoutError != null) throw providerLogoutError!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sign-in', () {
    late _Repo repo;
    late VendorAuthController auth;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      repo = _Repo();
      auth = VendorAuthController(repo, repo.api);
    });

    test('a store owner signs in as before', () async {
      expect(await auth.login('a@b.test', 'pw'), isTrue);
      expect(auth.isServiceProvider.value, isFalse);
      expect(auth.businessName.value, 'A Store');
      expect(repo.providerCalls, 0);
    });

    test('an approved provider with no store signs in', () async {
      repo.profileError = _error(403, 'store_inactive');
      repo.provider = {
        'approval_status': 'approved',
        'business_name': 'Fades',
        'vendor_id': 9,
      };

      expect(await auth.login('a@b.test', 'pw'), isTrue);
      expect(auth.isLoggedIn.value, isTrue);
      expect(auth.isServiceProvider.value, isTrue);
      expect(auth.businessName.value, 'Fades');
    });

    test('a suspended store stays out', () async {
      repo.profileError = _error(403, 'store_inactive');
      repo.providerError = _error(403, 'store_inactive');

      expect(await auth.login('a@b.test', 'pw'), isFalse);
      expect(auth.isLoggedIn.value, isFalse);
      expect(auth.isServiceProvider.value, isFalse);
      expect(auth.approvalStatus.value, 'suspended');
    });

    test('a provider who is not approved stays out', () async {
      repo.profileError = _error(403, 'store_inactive');
      repo.provider = {'approval_status': 'pending'};

      expect(await auth.login('a@b.test', 'pw'), isFalse);
      expect(auth.isLoggedIn.value, isFalse);
    });

    test('other profile errors do not try the provider path', () async {
      repo.profileError = _error(403, 'auth-002');

      expect(await auth.login('a@b.test', 'pw'), isFalse);
      expect(repo.providerCalls, 0);
    });

    test('a saved provider session is restored on app start', () async {
      SharedPreferences.setMockInitialValues({'vendor_api_token': 'saved'});
      repo.profileError = _error(403, 'store_inactive');
      repo.provider = {'approval_status': 'approved'};

      auth.onInit();
      for (var i = 0; i < 100 && !auth.isInitialized.value; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(auth.isLoggedIn.value, isTrue);
      expect(auth.isServiceProvider.value, isTrue);
    });

    test('a provider can sign out without the store logout endpoint',
        () async {
      repo.profileError = _error(403, 'store_inactive');
      repo.provider = {'approval_status': 'approved'};
      await auth.login('a@b.test', 'pw');

      await auth.logout();

      expect(repo.logoutCalls, 0);
      expect(repo.providerLogoutCalls, 1);
      expect(auth.isLoggedIn.value, isFalse);
      expect(auth.isServiceProvider.value, isFalse);
    });

    test('a provider still signs out on the phone if the server call fails',
        () async {
      repo.profileError = _error(403, 'store_inactive');
      repo.provider = {'approval_status': 'approved'};
      repo.providerLogoutError = _error(404, 'not_found');
      await auth.login('a@b.test', 'pw');

      await auth.logout();

      expect(repo.providerLogoutCalls, 1);
      expect(auth.isLoggedIn.value, isFalse);
    });
  });

  group('editing the provider profile', () {
    Future<Map<String, Object?>?> save(
      WidgetTester tester,
      Map<String, dynamic> profile,
    ) async {
      final repo = _Repo()..provider = profile;
      Get.testMode = true;
      Get.put<VendorRepository>(repo);
      addTearDown(Get.reset);

      await tester.pumpWidget(
        const GetMaterialApp(home: ServiceProviderToolsScreen()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      return repo.saved;
    }

    testWidgets('leaves saved service areas alone', (tester) async {
      final body = await save(tester, {
        'business_name': 'Fades',
        'service_areas': ['Dallas', 'Plano'],
        'location_modes': ['remote'],
      });

      expect(body, isNotNull);
      expect(body!.containsKey('service_areas'), isFalse);
      expect(body['location_modes'], ['remote']);
      expect(body['business_name'], 'Fades');
    });

    testWidgets('uses the default location modes when none are saved',
        (tester) async {
      final body = await save(tester, {'business_name': 'Fades'});

      expect(body!['location_modes'], ['mobile', 'in_person']);
    });
  });
}
