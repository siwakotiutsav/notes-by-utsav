import 'package:flutter/material.dart';
import '../../core/branding/app_branding.dart';
import '../../firebase_options.dart';
import 'auth_service.dart';

/// First-launch welcome experience: "Welcome to Notes by Utsav"
/// Offers optional Google Sign-In or immediate full Offline mode.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.auth,
    required this.onContinueOffline,
    required this.onSignedInWithGoogle,
  });

  final AuthController auth;
  final VoidCallback onContinueOffline;
  final VoidCallback onSignedInWithGoogle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(36),
                  child: AnimatedBuilder(
                    animation: auth,
                    builder: (context, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const UtsavBrandLogo(size: 84, borderRadius: 22),
                        const SizedBox(height: 22),
                        Text(
                          'Welcome to Notes by Utsav',
                          textAlign: TextAlign.center,
                          style: Theme.of(context)
                              .textTheme
                              .headlineMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Your personal Android tablet studio for S Pen handwriting, '
                          'PDF annotation, academic planners, infinite whiteboards, '
                          'and private cross-device sync.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                        ),
                        const SizedBox(height: 22),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: const [
                            Chip(label: Text('S Pen Optimized')),
                            Chip(label: Text('40+ Free Templates')),
                            Chip(label: Text('Offline First')),
                            Chip(label: Text('Zero Ads or Subscriptions')),
                          ],
                        ),
                        const SizedBox(height: 28),
                        if (auth.lastError != null)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              auth.lastError!,
                              style: TextStyle(
                                color: scheme.onErrorContainer,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            icon: auth.isBusy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.account_circle_outlined),
                            label: const Text('Continue with Google'),
                            onPressed: auth.isBusy
                                ? null
                                : () async {
                                    final ok = await auth.signInWithGoogle();
                                    if (ok) onSignedInWithGoogle();
                                  },
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.offline_pin_outlined),
                            label: const Text('Continue Offline'),
                            onPressed: auth.isBusy ? null : onContinueOffline,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          FirebaseBootstrap.isConfigured
                              ? 'Notes are stored locally first and sync only when you sign in and approve cloud backup.'
                              : 'You can start writing immediately offline. Bind your Firebase project (docs/firebase-setup.md) anytime to activate Google cloud sync.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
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
      ),
    );
  }
}
