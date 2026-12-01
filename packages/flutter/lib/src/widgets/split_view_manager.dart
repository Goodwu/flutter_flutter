// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

// ignore_for_file: use_setters_to_change_properties

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../services/orientation_change_notifier.dart';
import 'split_view_config.dart';

/// Builder callback for the split-view placeholder page.
/// Set by the app layer (WidgetsApp) so that navigator.dart (a foundational
/// component) does not need to depend on Text, Image, or other UI widgets.
@internal
typedef SplitViewPlaceholderBuilder = Widget Function(BuildContext context);

/// Holds the shared split-view state (active, fullscreen, landscape) and
/// notifies listeners on change.
@internal
class SplitViewManager extends ChangeNotifier {
  /// Returns the singleton [SplitViewManager] instance.
  factory SplitViewManager() {
    return _instance;
  }

  SplitViewManager._internal() {
    // Listen to orientation changes from SystemChrome
    OrientationChangeNotifier().addListener(_onOrientationChange);
  }
  static final SplitViewManager _instance = SplitViewManager._internal();

  /// Handle orientation change notifications from OrientationChangeNotifier.
  void _onOrientationChange() {
    final bool isForcedLandscape = OrientationChangeNotifier().isForcedLandscape;
    final config = SplitViewConfig();
    if (config.supportLandscapeFullscreen) {
      setLandscapeFullscreen(isForcedLandscape);
    }
  }

  /// Final determined home page route name.
  String? _realHomePage;

  /// The final determined home page route name.
  String? get realHomePage => _realHomePage;

  /// Sets the home page route name.
  void setRealHomePage(String? homePage) {
    _realHomePage = homePage;
  }

  /// Whether split-view is enabled in `split_config.json`.
  ///
  /// False when the file is missing or both `enableWideWindowSplit` and
  /// `enableSquareWindowSplit` are off. This is the config switch, not the
  /// current two-pane layout.
  bool get isSplitViewEnabled => SplitViewConfig().isEnabled;

  /// Whether split screen is active on current page.
  bool _isSplitViewActive = false;

  /// Whether split screen is active on the current page.
  bool get isSplitViewActive => _isSplitViewActive;

  /// Updates whether split screen is active and notifies listeners.
  void setSplitViewActive(bool value) {
    if (_isSplitViewActive == value) {
      return;
    }
    _isSplitViewActive = value;
    notifyListeners();
  }

  /// Whether current page is forced fullscreen.
  bool _isForceFullscreen = false;

  /// Whether the current page is forced to fullscreen.
  bool get isForceFullscreen => _isForceFullscreen;

  /// Updates the forced fullscreen state and notifies listeners.
  void setForceFullscreen(bool value) {
    if (_isForceFullscreen == value) {
      return;
    }
    _isForceFullscreen = value;
    notifyListeners();
  }

  /// Whether app requested forced landscape mode (landscapeLeft/landscapeRight only).
  /// When true, split view should be disabled.
  bool _isForcedLandscape = false;

  /// Whether the app requested forced landscape orientation.
  bool get isForcedLandscape => _isForcedLandscape;

  /// Updates the forced landscape state and notifies listeners.
  void setLandscapeFullscreen(bool value) {
    if (_isForcedLandscape == value) {
      return;
    }
    _isForcedLandscape = value;
    notifyListeners();
  }

  bool _isSystemSplitScreen = false;

  /// Whether the system window is in split-screen, independent of the app's
  /// split-view layout.
  @internal
  bool get isSystemSplitScreen => _isSystemSplitScreen;

  /// Updates [isSystemSplitScreen] and notifies listeners if it changed.
  @internal
  void setWindowStatus(bool isSystemSplitScreen) {
    if (_isSystemSplitScreen == isSystemSplitScreen) {
      return;
    }
    _isSystemSplitScreen = isSystemSplitScreen;
    notifyListeners();
  }

  /// Placeholder builder for split-view right panel when no detail page is shown.
  /// Set by the app layer (WidgetsApp) so that navigator.dart does not need
  /// to depend on UI widgets like Text or Image.
  SplitViewPlaceholderBuilder? _placeholderBuilder;

  /// The placeholder builder for the split-view right panel.
  SplitViewPlaceholderBuilder? get placeholderBuilder => _placeholderBuilder;

  /// Initialize the default placeholder builder using SplitViewConfig.
  /// Creates a builder that renders an app icon (from placeholderIconBytes)
  /// centered on the placeholder background. When placeholderIconBytes is
  /// null (no icon configured), the placeholder shows an empty page with
  /// only the background color.
  /// Called from WidgetsApp after config is loaded.
  void initDefaultPlaceholderBuilder() {
    _placeholderBuilder = (BuildContext context) {
      final Uint8List? bytes = SplitViewConfig().placeholderIconBytes;
      if (bytes != null) {
        return ColoredBox(
          color: const Color(0xFFf1f3f5),
          child: Center(child: Image.memory(bytes, width: 48, height: 48, fit: BoxFit.contain)),
        );
      }
      return const ColoredBox(color: Color(0xFFf1f3f5));
    };
  }

  /// Resets Navigator-related state to default values.
  ///
  /// This is called by the split-view navigator policy when a new Navigator
  /// is created, to ensure the singleton doesn't hold stale state from a
  /// previous Navigator instance (e.g., after hot reload).
  ///
  /// Note: [_realHomePage] is NOT reset here because it is determined by
  /// the app layer (WidgetsApp) from the split-view configuration file,
  /// which persists across Navigator instances.
  void reset() {
    _isSplitViewActive = false;
    _isForceFullscreen = false;
    _isForcedLandscape = false;
    notifyListeners();
  }
}

typedef _SplitVisibleRoutes = ({Route<dynamic>? left, Route<dynamic>? right});

bool Function(Route<dynamic> route)? _routeIsShown;
ValueListenable<_SplitVisibleRoutes>? Function(NavigatorState navigator)? _visibleRoutesOf;
bool Function(NavigatorState navigator, Route<dynamic> route)? _suppressesTransition;
bool Function(NavigatorState navigator)? _popupCoversPanes;

/// Registers navigator-library implementations of the split-view route queries.
///
/// Not part of `package:flutter/widgets.dart`. Bound when a split-view policy
/// is created so `routes.dart` can query pane state.
@internal
void bindSplitViewQueries({
  required bool Function(Route<dynamic> route) routeIsShown,
  required ValueListenable<({Route<dynamic>? left, Route<dynamic>? right})>? Function(
    NavigatorState navigator,
  )
  visibleRoutesOf,
  required bool Function(NavigatorState navigator, Route<dynamic> route) suppressesTransition,
  required bool Function(NavigatorState navigator) popupCoversPanes,
}) {
  _routeIsShown = routeIsShown;
  _visibleRoutesOf = visibleRoutesOf;
  _suppressesTransition = suppressesTransition;
  _popupCoversPanes = popupCoversPanes;
}

/// Whether [route] is assigned to a visible pane or is the current popup.
@internal
bool splitViewRouteIsShown(Route<dynamic> route) {
  return _routeIsShown?.call(route) ?? route.isCurrent;
}

/// The routes assigned to the left and right panes, or null with no policy.
@internal
ValueListenable<({Route<dynamic>? left, Route<dynamic>? right})>? splitViewVisibleRoutesOf(
  NavigatorState navigator,
) {
  return _visibleRoutesOf?.call(navigator);
}

/// Whether [route] should skip the transition used for stacked routes.
@internal
bool navigatorSuppressesSplitTransition(NavigatorState navigator, Route<dynamic> route) {
  return _suppressesTransition?.call(navigator, route) ?? false;
}

/// Whether the top route is a [PopupRoute] while both panes are visible.
@internal
bool navigatorSplitViewPopupCoversPanes(NavigatorState navigator) {
  return _popupCoversPanes?.call(navigator) ?? false;
}
