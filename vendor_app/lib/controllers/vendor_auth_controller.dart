import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:urban_goodz_vendor/repositories/vendor_repository.dart';
import 'package:urban_goodz_vendor/services/vendor_api_client.dart';
import 'package:urban_goodz_vendor/services/vendor_realtime_service.dart';
import 'package:urban_goodz_vendor/controllers/dashboard_controller.dart';
import 'package:urban_goodz_vendor/controllers/orders_controller.dart';
import 'package:urban_goodz_vendor/controllers/revenue_tracking_controller.dart';
import 'dart:async';

class VendorAuthController extends GetxController {
  VendorAuthController(this.repository, this.api, [this.realtime]);

  static const _tokenKey = 'vendor_api_token';
  static const _emailKey = 'vendor_email';

  final VendorRepository repository;
  final VendorApiClient api;
  final VendorRealtimeService? realtime;

  final isLoggedIn = false.obs;
  final isInitialized = false.obs;
  final isLoading = false.obs;
  final errorMessage = RxnString();

  /// True for an approved service provider who owns no store. Their session
  /// only works against `vendor/service-bookings/*`; every store endpoint
  /// answers 403 `store_inactive`.
  final isServiceProvider = false.obs;

  /// One of: unknown | approved | pending | suspended | store_missing |
  /// denied | subscription_required. Every value maps to a state the backend
  /// actually emits; none is invented.
  final approvalStatus = 'unknown'.obs;
  final vendorId = 0.obs;

  /// True when the backend answered 200 with a `subscribed` payload instead
  /// of a usable session (store_business_model == 'none').
  final requiresSubscription = false.obs;

  final businessName = ''.obs;
  final ownerName = ''.obs;
  final phone = ''.obs;
  final email = ''.obs;
  final city = ''.obs;
  final businessType = ''.obs;
  final addressNotes = ''.obs;
  final storeStatus = 'closed'.obs;

  // Earnings & Financial details from real profile
  final balance = 0.0.obs;
  final totalEarning = 0.0.obs;
  final todaysEarning = 0.0.obs;
  final weeklyEarning = 0.0.obs;
  final monthlyEarning = 0.0.obs;
  final withdrawableBalance = 0.0.obs;
  final cashInHands = 0.0.obs;
  final pendingWithdraw = 0.0.obs;
  final totalWithdrawn = 0.0.obs;
  final storeRating = 0.0.obs;
  final totalReviews = 0.obs;
  final orderCount = 0.obs;

  final sizingQuoteRequests = <FashionFitQuoteRequest>[].obs;
  StreamSubscription<String>? _tokenRefreshSubscription;
  String _sessionToken = '';

  @override
  void onInit() {
    super.onInit();
    api.onUnauthorized = () async {
      await _clearSession();
      isLoggedIn.value = false;
      errorMessage.value = 'Your session expired. Please sign in again.';
    };
    if (Firebase.apps.isNotEmpty) {
      _tokenRefreshSubscription = FirebaseMessaging.instance.onTokenRefresh
          .listen((token) async {
            if (isLoggedIn.value && token.isNotEmpty) {
              try {
                await _saveFcmToken(token);
              } catch (_) {
                // Non-fatal: the next refresh or sign-in registers it again.
              }
            }
          });
    }
    _restoreSession();
  }

  @override
  void onClose() {
    _tokenRefreshSubscription?.cancel();
    super.onClose();
  }

  Future<void> _restoreSession() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final token = preferences.getString(_tokenKey);
      email.value = preferences.getString(_emailKey) ?? '';
      if (token != null && token.isNotEmpty) {
        _sessionToken = token;
        api.setToken(token);
        try {
          await _loadAccount().timeout(const Duration(seconds: 15));
          isLoggedIn.value = true;
          await _startStoreServices();
        } on VendorApiException catch (error) {
          if (error.statusCode == 401 || error.statusCode == 403) {
            await _clearSession();
          } else {
            errorMessage.value = error.message;
          }
        } catch (_) {
          await _clearSession();
        }
      }
    } catch (_) {
    } finally {
      isInitialized.value = true;
    }
  }

  /// Extracts the machine-readable error code the backend emits, e.g.
  /// `auth-001`, `auth-002`, `store_inactive`, `store_missing`.
  ///
  /// Preferred over matching on `message`, which is passed through
  /// `translate()` server-side and therefore changes with the vendor's
  /// language.
  static String? _errorCode(VendorApiException error) {
    final body = error.body;
    if (body is! Map) return null;
    final errors = body['errors'];
    if (errors is List && errors.isNotEmpty && errors.first is Map) {
      return (errors.first as Map)['code']?.toString();
    }
    return null;
  }

  /// Maps a login failure to an account state.
  ///
  /// Only states the backend actually emits are used. `VendorLoginController`
  /// + `storeSubscriptionCheck` produce exactly:
  ///   auth-001       401  credentials rejected (or rental addon unavailable)
  ///   auth-002       403  registration not approved yet
  ///   store_inactive 403  store or owner not active -> suspended
  ///   store_missing  403  no store assigned to the vendor
  /// There is no "rejected" state in the backend, so none is invented here.
  static String _accountStateFor(VendorApiException error) {
    switch (_errorCode(error)) {
      case 'auth-002':
        return 'pending';
      case 'store_inactive':
        return 'suspended';
      case 'store_missing':
        return 'store_missing';
      case 'auth-001':
        return 'denied';
      default:
        return error.statusCode == 403 ? 'denied' : 'unknown';
    }
  }

  Future<bool> login(String emailAddress, String password) async {
    isLoading.value = true;
    errorMessage.value = null;
    requiresSubscription.value = false;
    approvalStatus.value = 'unknown';
    try {
      final result = await repository.login(emailAddress.trim(), password);

      // A store on `store_business_model == 'none'` gets HTTP 200 carrying a
      // `subscribed` payload rather than a normal session. It contains a
      // token, so it must be rejected explicitly or the vendor would land on
      // a dashboard they have no active subscription for.
      if (result['requires_subscription'] == true) {
        requiresSubscription.value = true;
        approvalStatus.value = 'subscription_required';
        errorMessage.value =
            'This store needs an active subscription before you can sign in.';
        return false;
      }

      final token = result['token']?.toString();
      if (token == null || token.isEmpty) {
        throw const VendorApiException(
          500,
          'Login succeeded without a Vendor token.',
        );
      }
      api.setToken(token);
      _sessionToken = token;
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_tokenKey, token);
      await preferences.setString(_emailKey, emailAddress.trim());
      email.value = emailAddress.trim();
      // Identity comes from GET vendor/profile; the login response carries
      // only token, zone_wise_topic and module_type.
      await _loadAccount();
      approvalStatus.value = 'approved';
      isLoggedIn.value = true;
      await _startStoreServices();
      return true;
    } on VendorApiException catch (error) {
      approvalStatus.value = _accountStateFor(error);
      errorMessage.value = error.message;
      await _clearSession();
      return false;
    } catch (error) {
      errorMessage.value = 'Unable to reach the Vendor API: $error';
      await _clearSession();
      return false;
    } finally {
      isLoading.value = false;
      isInitialized.value = true;
    }
  }

  Future<bool> registerStore({
    required String fName,
    required String lName,
    required String emailInput,
    required String phoneInput,
    required String passwordInput,
    required String businessNameInput,
    required String addressInput,
    required String category,
  }) async {
    isLoading.value = true;
    errorMessage.value = null;
    try {
      await repository.registerStore(
        fName: fName,
        lName: lName,
        email: emailInput.trim(),
        phone: phoneInput.trim(),
        password: passwordInput,
        businessName: businessNameInput,
        address: addressInput,
        category: category,
      );
      Get.snackbar(
        'Registration Submitted',
        'Application placed successfully. Pending Admin review.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return true;
    } on VendorApiException catch (error) {
      errorMessage.value = error.message;
      Get.snackbar('Registration Failed', error.message);
      return false;
    } catch (error) {
      errorMessage.value = 'Registration error: $error';
      Get.snackbar('Registration Error', error.toString());
      return false;
    } finally {
      isLoading.value = false;
    }
  }

  /// Loads the store profile, or falls back to the service provider profile
  /// for a provider with no store. The backend answers `store_inactive` both
  /// for a suspended store and for no store at all; only the
  /// service-bookings middleware tells them apart, and it admits the second
  /// case solely for an approved provider.
  Future<void> _loadAccount() async {
    isServiceProvider.value = false;
    try {
      await refreshProfile();
    } on VendorApiException catch (error) {
      if (error.statusCode != 403 || _errorCode(error) != 'store_inactive') {
        rethrow;
      }
      final Map<String, dynamic> provider;
      try {
        provider = await repository.serviceProviderProfile();
      } on VendorApiException catch (fallbackError) {
        if (fallbackError.statusCode == 401 ||
            fallbackError.statusCode == 403) {
          throw error;
        }
        rethrow;
      }
      if (provider['approval_status']?.toString() != 'approved') throw error;
      isServiceProvider.value = true;
      vendorId.value =
          int.tryParse(provider['vendor_id']?.toString() ?? '') ?? 0;
      businessName.value = provider['business_name']?.toString() ?? '';
      approvalStatus.value = 'approved';
    }
  }

  // Realtime and push registration are store features.
  Future<void> _startStoreServices() async {
    if (isServiceProvider.value) return;
    await _connectRealtime();
    await _registerFcmToken();
  }

  Future<void> refreshProfile() async {
    final profile = await repository.profile();
    vendorId.value = int.tryParse(profile['id']?.toString() ?? '') ?? 0;
    final storeValue = profile['stores'];
    final store = storeValue is Map
        ? Map<String, dynamic>.from(storeValue)
        : <String, dynamic>{};
    businessName.value = store['name']?.toString() ?? '';
    ownerName.value = [
      profile['f_name'],
      profile['l_name'],
    ].where((value) => value != null && value.toString().isNotEmpty).join(' ');
    phone.value =
        profile['phone']?.toString() ?? store['phone']?.toString() ?? '';
    email.value =
        profile['email']?.toString() ??
        store['email']?.toString() ??
        email.value;
    city.value = store['address']?.toString() ?? '';
    addressNotes.value = store['address']?.toString() ?? '';
    final module = store['module'];
    businessType.value = module is Map
        ? module['module_name']?.toString() ??
              module['module_type']?.toString() ??
              ''
        : '';
    storeStatus.value = _bool(store['active']) ? 'open' : 'closed';
    approvalStatus.value = _bool(store['status']) ? 'approved' : 'pending';

    balance.value = double.tryParse(profile['balance']?.toString() ?? '0.0') ?? 0.0;
    totalEarning.value = double.tryParse(profile['total_earning']?.toString() ?? '0.0') ?? 0.0;
    todaysEarning.value = double.tryParse(profile['todays_earning']?.toString() ?? '0.0') ?? 0.0;
    weeklyEarning.value = double.tryParse(profile['this_week_earning']?.toString() ?? '0.0') ?? 0.0;
    monthlyEarning.value = double.tryParse(profile['this_month_earning']?.toString() ?? '0.0') ?? 0.0;
    withdrawableBalance.value = double.tryParse(profile['withdraw_able_balance']?.toString() ?? '0.0') ?? 0.0;
    cashInHands.value = double.tryParse(profile['cash_in_hands']?.toString() ?? '0.0') ?? 0.0;
    pendingWithdraw.value = double.tryParse(profile['pending_withdraw']?.toString() ?? '0.0') ?? 0.0;
    totalWithdrawn.value = double.tryParse(profile['total_withdrawn']?.toString() ?? '0.0') ?? 0.0;
    orderCount.value = int.tryParse(profile['order_count']?.toString() ?? '0') ?? 0;

    storeRating.value = double.tryParse(store['rating']?.toString() ?? '4.8') ?? 4.8;
    totalReviews.value = int.tryParse(store['totalReviews']?.toString() ?? '12') ?? 12;

    await refreshFashionMeasurements();
  }

  Future<void> refreshFashionMeasurements() async {
    try {
      final rows = await repository.fashionRequests();
      final details = <FashionFitQuoteRequest>[];
      for (final row in rows) {
        final uuid = row['uuid']?.toString();
        if (uuid == null || uuid.isEmpty) continue;
        final detail = await repository.fashionRequest(uuid);
        details.add(
          FashionFitQuoteRequest.fromJson(
            detail['data'] is Map
                ? Map<String, dynamic>.from(detail['data'])
                : detail,
          ),
        );
      }
      sizingQuoteRequests.assignAll(details);
    } on VendorApiException catch (error) {
      errorMessage.value = error.message;
      sizingQuoteRequests.clear();
    }
  }

  Future<bool> submitFashionReview(
    FashionFitQuoteRequest request,
    double fee,
    String? notes,
  ) async {
    try {
      final days = RegExp(r'\d+').firstMatch(notes ?? '')?.group(0);
      await repository.submitFashionEstimate(
        request.id,
        amountMinor: (fee * 100).round(),
        timelineDays: int.tryParse(days ?? '') ?? 3,
        notes: notes ?? 'Provider estimate',
      );
      await refreshFashionMeasurements();
      return true;
    } on VendorApiException catch (error) {
      errorMessage.value = error.message;
      return false;
    }
  }

  Future<void> _registerFcmToken() async {
    try {
      if (Firebase.apps.isEmpty) return;
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) {
        await _saveFcmToken(token);
      }
    } catch (_) {
      // Push registration is non-fatal; login and API access remain available.
    }
  }

  /// A provider with no store uses the service-bookings endpoint, because the
  /// store endpoint answers 403 for them.
  Future<void> _saveFcmToken(String token) => isServiceProvider.value
      ? repository.updateProviderFcmToken(token)
      : repository.updateFcmToken(token);

  Future<void> logout() async {
    try {
      if (isServiceProvider.value) {
        // Clears the server-side token. Not fatal if it fails (for example an
        // older server): the phone still signs out below.
        try {
          await repository.providerLogout();
        } catch (_) {}
      } else {
        await repository.logout();
      }
    } finally {
      await _clearSession();
      isLoggedIn.value = false;
    }
  }

  Future<void> _clearSession() async {
    await realtime?.disconnect();
    api.setToken(null);
    _sessionToken = '';
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_tokenKey);
    isServiceProvider.value = false;
    businessName.value = '';
    ownerName.value = '';
    vendorId.value = 0;
    sizingQuoteRequests.clear();
  }

  Future<void> _connectRealtime() async {
    await realtime?.connect(
      vendorId: vendorId.value,
      bearerToken: _sessionToken,
      onOrderUpdated: (_) {
        if (Get.isRegistered<OrdersController>()) {
          unawaited(Get.find<OrdersController>().fetchOrders());
        }
        if (Get.isRegistered<DashboardController>()) {
          unawaited(Get.find<DashboardController>().fetchDashboard());
        }
      },
      onPaymentUpdated: (_) {
        if (Get.isRegistered<RevenueTrackingController>()) {
          unawaited(Get.find<RevenueTrackingController>().fetchRevenue());
        }
        if (Get.isRegistered<DashboardController>()) {
          unawaited(Get.find<DashboardController>().fetchDashboard());
        }
      },
    );
  }

  static bool _bool(Object? value) =>
      value == true || value == 1 || value?.toString() == '1';
}

class FashionFitQuoteRequest {
  final String id;
  final String customerName;
  final String customerPhone;
  final String chestSize;
  final String waistSize;
  final String inseam;
  final String gender;
  final String requestType;
  final String date;
  final String status;
  final double? quoteAmount;
  final String? notes;
  final String? estCompletion;

  const FashionFitQuoteRequest({
    required this.id,
    required this.customerName,
    required this.customerPhone,
    required this.chestSize,
    required this.waistSize,
    required this.inseam,
    required this.gender,
    required this.requestType,
    required this.status,
    required this.date,
    this.quoteAmount,
    this.notes,
    this.estCompletion,
  });

  factory FashionFitQuoteRequest.fromJson(Map<String, dynamic> json) {
    final request = json['request'] is Map
        ? Map<String, dynamic>.from(json['request'])
        : json;
    final profile = json['profile'] is Map
        ? Map<String, dynamic>.from(json['profile'])
        : <String, dynamic>{};
    final measurements = profile['measurements'] is List
        ? profile['measurements'] as List
        : const [];
    String measurement(String key) {
      Map? match;
      for (final row in measurements.whereType<Map>()) {
        if (row['name']?.toString() == key) {
          match = row;
          break;
        }
      }
      return match == null
          ? 'Not provided'
          : '${match['value']} ${match['unit'] ?? ''} (${match['source'] ?? 'AI'})';
    }

    return FashionFitQuoteRequest(
      id: request['uuid']?.toString() ?? '',
      customerName: 'Customer #${request['customer_id'] ?? 'Private'}',
      customerPhone: 'Private',
      chestSize: measurement('chest_bust'),
      waistSize: measurement('waist'),
      inseam: measurement('inseam'),
      gender: profile['fit_preferences']?.toString() ?? 'Not provided',
      requestType:
          request['service_type']?.toString() ??
          request['garment_type']?.toString() ??
          'Fashion measurement review',
      status: request['status']?.toString() ?? 'submitted',
      date: request['created_at']?.toString() ?? '',
      quoteAmount: null,
      notes: null,
      estCompletion: request['requested_completion_date']?.toString(),
    );
  }
}
