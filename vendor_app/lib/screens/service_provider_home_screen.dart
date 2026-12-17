import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:urban_goodz_vendor/controllers/vendor_auth_controller.dart';
import 'package:urban_goodz_vendor/screens/service_bookings_screen.dart';
import 'package:urban_goodz_vendor/screens/service_provider_tools_screen.dart';
import 'package:urban_goodz_vendor/screens/vendor_onboarding_screen.dart';

/// Home for a service provider who has no store. It only links to screens
/// backed by `vendor/service-bookings/*`; the dashboard needs a store.
class ServiceProviderHomeScreen extends StatelessWidget {
  const ServiceProviderHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Get.find<VendorAuthController>();
    return Scaffold(
      appBar: AppBar(title: const Text('Urban Goodz Services')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Obx(
            () => Text(
              auth.businessName.value.isEmpty
                  ? 'Service provider'
                  : auth.businessName.value,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          const SizedBox(height: 16),
          ListTile(
            leading: const Icon(Icons.event_note),
            title: const Text('Service bookings'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Get.to(() => const ServiceBookingsScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.handyman),
            title: const Text('Provider tools'),
            subtitle: const Text('Profile, services, availability, payouts'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Get.to(() => const ServiceProviderToolsScreen()),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red),
            title: const Text('Sign out'),
            onTap: () async {
              await auth.logout();
              Get.offAll(() => const VendorOnboardingScreen());
            },
          ),
        ],
      ),
    );
  }
}
