import 'package:flutter_test/flutter_test.dart';
import 'package:urban_goodz_vendor/repositories/vendor_repository.dart';

void main() {
  test('the store is read whether the server sends a list or a single store', () {
    const store = {'name': 'A Store', 'active': true};
    for (final stores in [
      [store],
      store,
    ]) {
      expect(
        VendorRepository.withSingleStore({'id': 1, 'stores': stores})['stores'],
        store,
      );
    }
    expect(VendorRepository.withSingleStore({'stores': []})['stores'], isEmpty);
    expect(VendorRepository.withSingleStore({'id': 1}), {'id': 1});
  });
}
