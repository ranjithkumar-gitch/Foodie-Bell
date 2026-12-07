import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException, PlatformException;
import 'package:in_app_update/in_app_update.dart';

import 'app_build.dart';

/// Asking Google Play itself whether a newer version is out (2026-12-07,
/// owner decision): every new release must be installed before the app can
/// be used, without anyone raising `app_config/app_version`'s minimum by
/// hand. The minimum stays as the safety net (iPhone, copies not from Play,
/// Play unreachable, and builds older than this check).
///
/// Android only, and only in release builds: Play answers only for a copy it
/// installed, and debug or test builds must never be blocked by it.
abstract class PlayUpdateChecker {
  /// Whether Play has a newer version than this build. False whenever Play
  /// can't tell (not installed from Play, offline, an error): this check
  /// fails open, like the minimum-build policy.
  Future<bool> updateAvailable();

  /// Opens Google Play's own full-screen update. True when it was accepted
  /// (Play then installs it and restarts the app); false when it was
  /// cancelled or failed.
  Future<bool> startUpdate();
}

class GooglePlayUpdateChecker implements PlayUpdateChecker {
  const GooglePlayUpdateChecker({this.buildNumber = appBuildNumber});

  final int buildNumber;

  @override
  Future<bool> updateAvailable() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      return switch (info.updateAvailability) {
        // An update this app started and the person left half-way.
        UpdateAvailability.developerTriggeredUpdateInProgress => true,
        UpdateAvailability.updateAvailable => (info.availableVersionCode ?? buildNumber + 1) > buildNumber,
        _ => false,
      };
    } on PlatformException catch (e) {
      debugPrint('play_update: check failed ${e.code}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> startUpdate() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateNotAvailable) return false;
      return await InAppUpdate.performImmediateUpdate() == AppUpdateResult.success;
    } on PlatformException catch (e) {
      debugPrint('play_update: update failed ${e.code}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Used when Play can't be asked: iPhone, web, debug and test builds.
class NoPlayUpdateChecker implements PlayUpdateChecker {
  const NoPlayUpdateChecker();

  @override
  Future<bool> updateAvailable() async => false;

  @override
  Future<bool> startUpdate() async => false;
}

PlayUpdateChecker defaultPlayUpdateChecker() =>
    kReleaseMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? const GooglePlayUpdateChecker()
        : const NoPlayUpdateChecker();
