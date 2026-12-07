import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/brand_backdrop.dart';
import 'app_build.dart';
import 'play_update.dart';

/// The minimum-supported-build policy, `app_config/app_version`, written
/// only by the server (Super Admin callable `updateAppVersionPolicy`):
///
///   { minimumBuild: { android: 2, ios: 2 }, storeUrl: { android: …, ios: … }, message: … }
class AppVersionPolicy {
  const AppVersionPolicy({this.minimumBuild = const {}, this.storeUrl = const {}, this.message});

  factory AppVersionPolicy.fromMap(Map<String, dynamic>? d) {
    if (d == null) return const AppVersionPolicy();
    Map<String, T> typed<T>(Object? v) => {
          if (v is Map)
            for (final e in v.entries)
              if (e.key is String && e.value is T) e.key as String: e.value as T,
        };
    return AppVersionPolicy(
      minimumBuild: typed<int>(d['minimumBuild']),
      storeUrl: typed<String>(d['storeUrl']),
      message: d['message'] is String ? d['message'] as String : null,
    );
  }

  final Map<String, int> minimumBuild;
  final Map<String, String> storeUrl;
  final String? message;

  /// Whether [build] on [platform] is below the minimum. A platform with no
  /// minimum is supported.
  bool blocks(String platform, int build) => build < (minimumBuild[platform] ?? 0);
}

String currentPlatformKey() => kIsWeb
    ? 'web'
    : switch (defaultTargetPlatform) {
        TargetPlatform.android => 'android',
        TargetPlatform.iOS => 'ios',
        _ => 'other',
      };

/// The live policy. Errors and a missing document are NOT treated as
/// "blocked": the gate fails open, because the server's rules — not this
/// screen — are what stop an unsupported build from writing.
final appVersionPolicyProvider = StreamProvider<AppVersionPolicy>((ref) {
  return FirebaseFirestore.instance.doc('app_config/app_version').snapshots().map((d) => AppVersionPolicy.fromMap(d.data()));
});

/// Where "Update now" goes when the policy has no link for this platform.
const playStoreUrl = 'https://play.google.com/store/apps/details?id=com.codeharbor.quickmandi';

/// Shows [child], or a blocking update screen when this build must be
/// updated: it is below the server's minimum, or (2026-12-07) Google Play
/// has a newer version. Play is asked when the app opens and every time it
/// comes back to the front; the first time it finds an update it opens
/// Play's own update screen, which installs and restarts the app — the
/// person stays signed in. Cancelling it leaves this blocking screen.
///
/// While the policy loads, or if it can't be read, and whenever Play can't
/// tell, the app runs normally (fail open).
class AppVersionGate extends ConsumerStatefulWidget {
  const AppVersionGate({super.key, required this.child, this.buildNumber = appBuildNumber, this.platform, this.playUpdates});

  final Widget child;
  final int buildNumber;

  /// For tests; defaults to the running platform.
  final String? platform;

  /// For tests; defaults to Google Play on Android release builds.
  final PlayUpdateChecker? playUpdates;

  @override
  ConsumerState<AppVersionGate> createState() => _AppVersionGateState();
}

class _AppVersionGateState extends ConsumerState<AppVersionGate> with WidgetsBindingObserver {
  late final PlayUpdateChecker _play = widget.playUpdates ?? defaultPlayUpdateChecker();
  bool _playUpdateAvailable = false;
  bool _openedPlayUpdate = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPlay();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkPlay();
  }

  Future<void> _checkPlay() async {
    if (_checking) return;
    _checking = true;
    try {
      final available = await _play.updateAvailable();
      if (!mounted) return;
      if (available != _playUpdateAvailable) setState(() => _playUpdateAvailable = available);
      // Opened by itself once; after a cancel the button opens it again.
      if (available && !_openedPlayUpdate) {
        _openedPlayUpdate = true;
        await _play.startUpdate();
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> _update(String? storeUrl) async {
    if (await _play.startUpdate()) return;
    if (storeUrl != null) await launchUrl(Uri.parse(storeUrl), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final policy = ref.watch(appVersionPolicyProvider).valueOrNull;
    final p = widget.platform ?? currentPlatformKey();
    final belowMinimum = policy != null && policy.blocks(p, widget.buildNumber);
    if (!belowMinimum && !_playUpdateAvailable) return widget.child;
    final storeUrl = policy?.storeUrl[p] ?? (p == 'android' ? playStoreUrl : null);
    return UpdateRequiredScreen(
      storeUrl: storeUrl,
      message: belowMinimum
          ? policy.message
          : 'A new version of QuickMandi is available. Please update to keep using the app. You will stay signed in.',
      onUpdate: () => _update(storeUrl),
    );
  }
}

class UpdateRequiredScreen extends StatelessWidget {
  const UpdateRequiredScreen({super.key, this.storeUrl, this.message, this.onUpdate});

  final String? storeUrl;
  final String? message;

  /// What "Update now" does; defaults to opening [storeUrl].
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        // Shown outside the page routes, so it brings its own backdrop.
        child: BrandBackdrop(child: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.system_update_rounded, size: 56),
                    const SizedBox(height: 16),
                    Text('Update required', style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    Text(
                      message ?? 'This version of QuickMandi is no longer supported. Please update to keep ordering and delivering.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    if (storeUrl != null || onUpdate != null)
                      FilledButton(
                        key: const Key('updateNow'),
                        onPressed: onUpdate ?? () => launchUrl(Uri.parse(storeUrl!), mode: LaunchMode.externalApplication),
                        child: const Text('Update now'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
      );
}
