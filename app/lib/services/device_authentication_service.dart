import 'package:local_auth/local_auth.dart';

/// Single on-device authentication entry point for app unlock and future
/// sensitive actions. The operating system handles biometric/device-credential
/// verification; this service never stores or handles the credential itself.
class DeviceAuthenticationService {
  DeviceAuthenticationService._() : _auth = LocalAuthentication();

  static final DeviceAuthenticationService instance =
      DeviceAuthenticationService._();

  final LocalAuthentication _auth;

  Future<bool> authenticateToUnlock() {
    return _auth.authenticate(
      localizedReason:
          'कोर्ट पैरवी रजिस्टर खोलने के लिए डिवाइस PIN, Pattern, Password या biometric से पुष्टि करें।',
      options: const AuthenticationOptions(
        biometricOnly: false,
        stickyAuth: true,
        sensitiveTransaction: true,
        useErrorDialogs: false,
      ),
    );
  }
}
