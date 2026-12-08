import 'package:flutter/material.dart';
import '../utils/constants.dart';

class AppLockScreen extends StatelessWidget {
  const AppLockScreen({
    super.key,
    required this.isAuthenticating,
    required this.onUnlock,
    this.message,
  });

  final bool isAuthenticating;
  final VoidCallback onUnlock;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: AppConstants.bgColor,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: BorderSide(
                    color: theme.colorScheme.outlineVariant,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.lock_outline,
                        size: 56,
                        color: AppConstants.primaryColor,
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'प्रमाणीकरण आवश्यक है',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'कोर्ट पैरवी रजिस्टर की जानकारी देखने के लिए डिवाइस PIN, Pattern, Password या biometric से पुष्टि करें।',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (message != null) ...[
                        const SizedBox(height: 18),
                        Text(
                          message!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: isAuthenticating ? null : onUnlock,
                          icon: isAuthenticating
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.lock_open),
                          label: Text(
                            isAuthenticating
                                ? 'प्रमाणीकरण जारी है...'
                                : 'पुनः प्रयास करें',
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'प्रमाणीकरण रद्द या असफल होने पर ऐप लॉक रहेगा।',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
