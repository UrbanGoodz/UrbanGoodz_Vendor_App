import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:urban_goodz_vendor/controllers/service_bookings_controller.dart';
import 'package:urban_goodz_vendor/repositories/vendor_repository.dart';
import 'package:urban_goodz_vendor/services/vendor_api_client.dart';

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  tearDown(Get.reset);

  test(
    'cancelBooking requests the canceled status, not declined',
    () async {
      // The backend's ServiceBookingWorkflow state machine allows
      // confirmed -> canceled but NOT confirmed -> declined (it 409s
      // "Illegal service booking transition"). cancelBooking() used to
      // hardcode 'declined', which meant a provider could never cancel an
      // already-confirmed (and possibly already-paid) booking from the app.
      final captured = <http.Request>[];
      final repository = VendorRepository(
        VendorApiClient(
          client: MockClient((request) async {
            captured.add(request);
            return http.Response(jsonEncode({'data': []}), 200);
          }),
        )..setToken('fixture'),
      );
      Get.put<VendorRepository>(repository);

      final controller = ServiceBookingsController();
      await controller.cancelBooking('42', 'Declined by provider');

      final statusRequest = captured.firstWhere(
        (r) => r.url.path.endsWith('/bookings/42/status'),
      );
      final body = jsonDecode(statusRequest.body) as Map<String, dynamic>;
      expect(body['status'], 'canceled');
      expect(body['notes'], 'Declined by provider');
    },
  );

  test('confirmBooking requests the accepted status', () async {
    final captured = <http.Request>[];
    final repository = VendorRepository(
      VendorApiClient(
        client: MockClient((request) async {
          captured.add(request);
          return http.Response(jsonEncode({'data': []}), 200);
        }),
      )..setToken('fixture'),
    );
    Get.put<VendorRepository>(repository);

    final controller = ServiceBookingsController();
    await controller.confirmBooking('17');

    final statusRequest = captured.firstWhere(
      (r) => r.url.path.endsWith('/bookings/17/status'),
    );
    final body = jsonDecode(statusRequest.body) as Map<String, dynamic>;
    expect(body['status'], 'accepted');
  });

  test('completeBooking requests the completed status', () async {
    final captured = <http.Request>[];
    final repository = VendorRepository(
      VendorApiClient(
        client: MockClient((request) async {
          captured.add(request);
          return http.Response(jsonEncode({'data': []}), 200);
        }),
      )..setToken('fixture'),
    );
    Get.put<VendorRepository>(repository);

    final controller = ServiceBookingsController();
    await controller.completeBooking('99');

    final statusRequest = captured.firstWhere(
      (r) => r.url.path.endsWith('/bookings/99/status'),
    );
    final body = jsonDecode(statusRequest.body) as Map<String, dynamic>;
    expect(body['status'], 'completed');
  });

  test(
    'serviceProviderEarnings unwraps the summary and paginated records',
    () async {
      final repository = VendorRepository(
        VendorApiClient(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'summary': [
                  {'status': 'pending', 'amount_minor': 4500},
                ],
                'records': {
                  'data': [
                    {'id': 1, 'status': 'pending', 'provider_amount_minor': 4500},
                  ],
                  'total': 1,
                },
              }),
              200,
            ),
          ),
        )..setToken('fixture'),
      );

      final result = await repository.serviceProviderEarnings();

      expect(result['summary'], hasLength(1));
      expect(result['summary'][0]['status'], 'pending');
      expect(result['records'], hasLength(1));
      expect(result['records'][0]['provider_amount_minor'], 4500);
    },
  );
}
