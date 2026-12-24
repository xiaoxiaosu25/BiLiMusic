import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class CredentialVault {
  Future<String?> readBilibili();
  Future<void> saveBilibili(String value);
  Future<void> clearBilibili();
}

class SystemCredentialVault implements CredentialVault {
  const SystemCredentialVault({this.reviewScope});
  final String? reviewScope;
  // Allow background/CarPlay cold starts on iOS while the device is locked
  // (after the first unlock since boot) to read saved Bilibili credentials.
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  String get _key => reviewScope == null
      ? 'bilimusic.bilibili.cookie'
      : 'bilimusic.bilibili.cookie.$reviewScope';
  @override
  Future<String?> readBilibili() => _storage.read(key: _key);
  @override
  Future<void> saveBilibili(String value) =>
      _storage.write(key: _key, value: value);
  @override
  Future<void> clearBilibili() => _storage.delete(key: _key);
}

class IsolatedCredentialVault implements CredentialVault {
  String? _value;
  @override
  Future<String?> readBilibili() async => _value;
  @override
  Future<void> saveBilibili(String value) async {
    _value = value;
  }

  @override
  Future<void> clearBilibili() async {
    _value = null;
  }
}
