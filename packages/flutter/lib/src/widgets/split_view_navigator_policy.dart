// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

part of 'navigator.dart';

/// Stores information about a mirror barrier created for a [PopupRoute]
/// in split-view mode.
///
/// When a popup route is displayed on the right side of the split view,
/// a mirror barrier is created and added to the left overlay to prevent
/// user interaction with the home page while the popup is active.
class _MirrorBarrierInfo {
  /// Creates a [_MirrorBarrierInfo] with the given [mirrorBarrier].
  _MirrorBarrierInfo({required this.mirrorBarrier});

  /// The mirror barrier overlay entry.
  final OverlayEntry mirrorBarrier;
}

/// InheritedWidget used to mark that a [Navigator] is already inside a
/// split-view container.
///
/// This is the Navigator-level equivalent of the Router-level
/// `isInsideSplitViewContainer()` check in `split_view_container.dart`.
class _SplitViewScope extends InheritedWidget {
  const _SplitViewScope({required super.child});

  /// Returns `true` if the given [context] is inside a [_SplitViewScope].
  static bool isInsideSplitView(BuildContext context) {
    return context.getElementForInheritedWidgetOfExactType<_SplitViewScope>() != null;
  }

  @override
  bool updateShouldNotify(_SplitViewScope oldWidget) => false;
}

/// Whether [route] is assigned to a visible pane or is the current popup.
///
/// In split view, both pane routes can be shown even though a route in the
/// left pane may not be current. In a single pane, this is equivalent to
/// [Route.isCurrent]. An uninstalled route is never shown.
bool _splitViewRouteIsShown(Route<dynamic> route) {
  if (!route._installed) {
    return false;
  }
  final _SplitViewNavigatorPolicy? policy = route._splitViewPolicy;
  if (policy == null || !policy._splitViewVisible) {
    return route.isCurrent;
  }
  // Popups are layered over the panes rather than assigned to one.
  if (route is PopupRoute) {
    return route.isCurrent;
  }
  return identical(route, policy._visibleLeftRoute) || identical(route, policy._visibleRightRoute);
}

/// The routes assigned to the left and right panes.
///
/// The listenable is null when the navigator has no split-view policy. Its
/// value has null routes when split view is collapsed. A placeholder or
/// popup is not reported as a pane route.
///
/// Updates are published after the synchronous navigation operation so
/// listeners do not receive intermediate pane assignments.
ValueListenable<({Route<dynamic>? left, Route<dynamic>? right})>? _splitViewVisibleRoutesOf(
  NavigatorState navigator,
) {
  return navigator._splitViewPolicy?._visibleRoutes;
}

/// Whether [route] should skip the transition used for stacked routes.
///
/// An animation that moves a route between panes replaces its stacked
/// transition. The policy can also suppress transitions between routes
/// shown side by side.
bool _navigatorSuppressesSplitTransition(NavigatorState navigator, Route<dynamic> route) {
  return navigator._splitViewPolicy?.suppressesTransitionFor(route) ?? false;
}

/// Whether the top route is a [PopupRoute] while both panes are visible.
bool _navigatorSplitViewPopupCoversPanes(NavigatorState navigator) {
  final _SplitViewNavigatorPolicy? policy = navigator._splitViewPolicy;
  if (policy == null || !policy._splitViewVisible) {
    return false;
  }
  return navigator._lastRouteEntryWhereOrNull(_RouteEntry.isPresentPredicate)?.route is PopupRoute;
}

/// Hosts [SplitViewConfig.relatedPage] outside Navigator history.
///
/// The hosted [Route] is installed with [_RouteEntry.didAdd] and destroyed with
/// [NavigatorState._disposeRouteEntry]. It is never in [_History], so Flutter's
/// history-route contract does not apply. The conditions below replace it:
///
/// * Installed: [entry] is non-null. Overlay entries live in a pane overlay or
///   the keep-alive overlay.
/// * Visible: [isShownBesideHomePage] is true — split view is showing, the
///   hosted route exists, and the only present page is the home entry in the
///   left pane. Overlay entries then occupy the right pane.
/// * Retained: installed but not visible. Overlay entries stay in the
///   keep-alive overlay (or the right pane while split view is collapsed).
///   [State] is kept. A temporary collapse does not dispose.
/// * Active: [Route.isActive] is true for the whole hosted lifetime, including
///   while retained.
/// * Current: [isCurrent] is true only while visible and no [PopupRoute] covers
///   the panes. [Route.isFirst] is true for the whole lifetime.
/// * Neighbors: [Route.didChangeNext], [Route.didChangePrevious], and
///   [NavigatorObserver.didPush] / [NavigatorObserver.didPop] are never invoked
///   for this route. [RouteAware] subscribers still receive [RouteAware.didPush]
///   from [RouteObserver.subscribe], but not [RouteAware.didPushNext] or
///   [RouteAware.didPopNext].
/// * Restoration: the hosted [_RouteEntry] has no restoration id and is omitted
///   from navigator history serialization. After restore, [sync] creates a new
///   route if the visible/create conditions still hold.
/// * Focus: skip-traversal follows [splitViewRouteIsShown] and popup coverage.
///   A retained or collapsed host is skipped.
/// * Result: [dispose] completes [Route.popped] with null. The route is not
///   popped from history.
/// * Destroyed: [dispose] when the configured name is missing, home is not
///   ready or not present, the first present page is not home, the name or
///   home entry identity changes, or the navigator is torn down.
class _RelatedRouteHost {
  _RelatedRouteHost(this._policy);

  final _SplitViewNavigatorPolicy _policy;

  _RouteEntry? entry;

  /// The configured name, independent of the factory's [RouteSettings.name].
  String? _name;
  _RouteEntry? _homePageEntry;

  Route<dynamic>? get route => entry?.route;

  /// Whether [route] is the hosted related route.
  bool owns(Route<dynamic> route) => identical(route, this.route);

  /// Whether the related route can occupy the right pane beside the sole
  /// non-popup entry, the home route.
  bool isShownBesideHomePage(List<_RouteEntry> pages, _RouteEntry? leftEntry) {
    return _policy._splitViewVisible &&
        entry != null &&
        pages.length == 1 &&
        identical(pages.first, _policy._cachedHomePageEntry) &&
        identical(leftEntry, _policy._cachedHomePageEntry);
  }

  /// Whether the related route is selected for the visible right pane and
  /// no popup covers it.
  ///
  /// Reads the assignment published by navigation so [Route.isCurrent] stays
  /// a query.
  bool get isCurrent {
    return _policy._splitViewVisible &&
        identical(_policy._visibleRightRoute, route) &&
        _policy._navigator._lastRouteEntryWhereOrNull(_RouteEntry.isPresentPredicate)?.route
            is! PopupRoute;
  }

  /// Reconciles the related route with the configured name and home entry.
  ///
  /// Reuses the installed route if the name and home entry are unchanged.
  void sync() {
    final String? relatedName = SplitViewConfig().relatedPage;
    final _RouteEntry? home = _policy._cachedHomePageEntry;
    if (relatedName == null || !_policy._homePageReady || home == null || !home.isPresent) {
      dispose();
      return;
    }
    // A temporary collapse does not discard the related route's state.
    if (!_policy._splitViewVisible) {
      return;
    }
    final List<_RouteEntry> pages = _policy.presentPages();
    final String? homeName = SplitViewManager().realHomePage;
    if (pages.isEmpty || (homeName != null && pages.first.route.settings.name != homeName)) {
      dispose();
      return;
    }
    if (entry != null && _name == relatedName && identical(_homePageEntry, home)) {
      return;
    }
    dispose();
    // Create the route only when it can be shown. Existing destinations,
    // including deep links, take precedence over the related route.
    if (pages.length == 1 && pages.first.route.settings.name != relatedName) {
      _create(relatedName, home);
    }
  }

  void _create(String relatedName, _RouteEntry home) {
    final settings = RouteSettings(name: relatedName);
    Route<dynamic>? generated;
    try {
      // The related route is optional; a failed lookup does not open an
      // unknown route.
      generated = _policy._navigator.widget.onGenerateRoute?.call(settings);
    } catch (e) {
      debugPrint("SplitView: onGenerateRoute failed for related page '$relatedName': $e");
      return;
    }
    if (generated == null) {
      return;
    }
    final relatedEntry = _RouteEntry(
      generated,
      pageBased: false,
      initialState: _RouteLifecycle.add,
    );
    entry = relatedEntry;
    _homePageEntry = home;
    _name = relatedName;
    relatedEntry.didAdd(navigator: _policy._navigator, isNewFirst: false);
    generated.changedInternalState();
    assert(splitViewDebug(() => 'RelatedPage.Created route=$relatedName'));
  }

  /// Completes the related route's result and disposes its entry without
  /// popping the navigation history.
  void dispose({bool immediate = false}) {
    final _RouteEntry? relatedEntry = entry;
    if (relatedEntry == null) {
      return;
    }
    final label = 'RelatedPage.Disposed route=$_name immediate=$immediate';
    assert(splitViewDebug(() => label));
    entry = null;
    _homePageEntry = null;
    _name = null;
    if (!relatedEntry.route._popCompleter.isCompleted) {
      relatedEntry.route.didComplete(null);
    }
    NavigatorState._disposeRouteEntry(relatedEntry, graceful: !immediate);
  }
}

/// Assigns the routes of a [NavigatorState] to split-view panes on OpenHarmony.
///
/// Both routing modes share the pane layout and overlay lifecycle.
/// `mode` in `split_config.json` selects how the navigator retains a left-pane
/// route and replaces routes in the right pane.
abstract class _SplitViewNavigatorPolicy with WidgetsBindingObserver {
  /// Creates a [_SplitViewNavigatorPolicy] for the current `mode`.
  factory _SplitViewNavigatorPolicy(NavigatorState navigator) {
    bindSplitViewQueries(
      routeIsShown: _splitViewRouteIsShown,
      visibleRoutesOf: _splitViewVisibleRoutesOf,
      suppressesTransition: _navigatorSuppressesSplitTransition,
      popupCoversPanes: _navigatorSplitViewPopupCoversPanes,
    );
    return SplitViewConfig().isShoppingMode
        ? _ShoppingSplitViewPolicy(navigator)
        : _NavigationSplitViewPolicy(navigator);
  }

  _SplitViewNavigatorPolicy._(this._navigator);

  /// Returns whether split-view is enabled via [SplitViewConfig].
  ///
  /// This static getter allows [NavigatorState] to check split-view
  /// enablement before creating a [_SplitViewNavigatorPolicy] instance.
  static bool get isSplitViewEnabled => SplitViewConfig().isEnabled;

  final NavigatorState _navigator;

  late GlobalKey<OverlayState> _rightOverlayKey;
  OverlayState? get _rightOverlay => _rightOverlayKey.currentState;

  /// Fills the right pane when it has no route. Unlike the related route,
  /// this entry has no route lifecycle.
  late final OverlayEntry _rightPlaceholderEntry = OverlayEntry(
    builder: (BuildContext context) => Positioned.fill(child: _buildPlaceholder(context)),
  );

  /// The overlay for routes retained outside both pane overlays.
  ///
  /// This overlay does not paint, participate in hit testing, or contribute
  /// semantics. Routes can return to a visible pane without losing state.
  GlobalKey<OverlayState> _leftBaseOverlayKey = GlobalKey<OverlayState>();
  OverlayState? get _leftBaseOverlay => _leftBaseOverlayKey.currentState;

  final Map<Route<dynamic>, _MirrorBarrierInfo> _mirrorBarrierRoutes =
      <Route<dynamic>, _MirrorBarrierInfo>{};

  /// The [FocusScopeNode] that held primary focus when the outermost popup
  /// was pushed. Shared across all active barriers so that chained dialogs
  /// always restore focus to the original pre-popup location.
  FocusScopeNode? _popupPreviousFocusScope;

  bool _isSplitViewActive = false;
  bool _splitViewVisibleValue = false;
  bool _homePageReady = false;

  /// Whether both panes are currently on screen.
  ///
  /// Written through a setter so every transition records the three switch
  /// factors (`_isSplitViewActive`, force-fullscreen, forced landscape) in the
  /// `State.visibleChanged` trace. Those three inputs are not otherwise
  /// observable at the moment the layout collapses or expands.
  bool get _splitViewVisible => _splitViewVisibleValue;
  set _splitViewVisible(bool value) {
    if (_splitViewVisibleValue == value) {
      return;
    }
    final bool previous = _splitViewVisibleValue;
    _splitViewVisibleValue = value;
    final manager = SplitViewManager();
    final label =
        'State.visibleChanged $previous→$value '
        'active=$_isSplitViewActive '
        'forceFs=${manager.isForceFullscreen} '
        'forcedLand=${manager.isForcedLandscape}';
    assert(splitViewDebug(() => label));
    splitViewTrace(label);
  }

  /// The current window form, which selects its own saved divider position.
  _SplitViewForm _form = _SplitViewForm.none;
  final ValueNotifier<double> _wideDragLeftFraction = ValueNotifier<double>(
    _kSplitViewDefaultDragLeftFraction,
  );
  final ValueNotifier<double> _squareDragLeftFraction = ValueNotifier<double>(
    _kSplitViewDefaultDragLeftFraction,
  );

  ValueNotifier<double> get _dragLeftFraction =>
      _form == _SplitViewForm.square ? _squareDragLeftFraction : _wideDragLeftFraction;

  Route<dynamic>? _callerRoute;

  /// Whether [_callerRoute] was recorded in the current synchronous turn.
  ///
  /// [NavigatorState.maybePop] drops a leftover idle lookup so platform
  /// back is not treated as a pop from the home page. A lookup in this
  /// same turn — `Navigator.maybePop(homeContext)` — stays in effect.
  bool _callerIsFresh = false;

  late final _RelatedRouteHost _related = _RelatedRouteHost(this);

  Route<dynamic>? _visibleLeftRoute;

  Route<dynamic>? _visibleRightRoute;

  /// The pane assignment reported by the most recent `Routes.assigned`
  /// trace, used to suppress duplicate traces.
  Route<dynamic>? _tracedLeftRoute;

  Route<dynamic>? _tracedRightRoute;

  /// Returns a short label for [route], falling back to `runtimeType` when the
  /// route has no name.
  ///
  /// Deliberately excludes `hashCode` to match Flutter SDK practice (for
  /// example `RenderObject.layout` traces `'$runtimeType'`), since instance
  /// hashes would leak memory layout into the trace channel.
  static String _routeLabel(Route<dynamic>? route) {
    if (route == null) {
      return 'null';
    }
    final String? name = route.settings.name;
    if (name != null && name.isNotEmpty) {
      return name;
    }
    return route.runtimeType.toString();
  }

  /// Emits one `Routes.assigned` trace when the visible pane assignment
  /// differs from the last one reported.
  ///
  /// Called from [refreshVisibleRoutes], the single choke point where
  /// [_visibleLeftRoute] and [_visibleRightRoute] change. This method only
  /// compares the pane fields against the last reported assignment: two empty
  /// panes are the collapsed state, which `State.visibleChanged` already
  /// reports, so that pair is recorded silently. Clearing the record here also
  /// makes re-entering split view report the restored assignment.
  void _traceVisibleRoutesIfChanged() {
    final Route<dynamic>? left = _visibleLeftRoute;
    final Route<dynamic>? right = _visibleRightRoute;
    if (identical(left, _tracedLeftRoute) && identical(right, _tracedRightRoute)) {
      return;
    }
    _tracedLeftRoute = left;
    _tracedRightRoute = right;
    if (left == null && right == null) {
      return;
    }
    final label =
        'Routes.assigned leftTop=${_SplitViewNavigatorPolicy._routeLabel(left)} rightTop=${_SplitViewNavigatorPolicy._routeLabel(right)}';
    assert(splitViewDebug(() => label));
    splitViewTrace(label);
  }

  /// Whether overlay rearrangement waits until [_endHistoryFlush].
  bool _deferOverlay = false;

  /// Pane snapshot for the in-flight [_beginHistoryFlush] / [_endHistoryFlush].
  _SplitViewHistoryFlush? _historyFlush;

  /// The published pane assignments, which can lag a pending history update.
  final ValueNotifier<({Route<dynamic>? left, Route<dynamic>? right})> _visibleRoutes =
      ValueNotifier<({Route<dynamic>? left, Route<dynamic>? right})>((left: null, right: null));

  /// True only while a publish microtask is queued and has not run yet.
  bool _visibleRoutesPublishQueued = false;

  /// Copies the current pane fields into [_visibleRoutes] after this turn.
  ///
  /// [refreshVisibleRoutes] may run more than once during one synchronous
  /// history update. The first call queues a microtask; later calls in the
  /// same turn return here and only update [_visibleLeftRoute] /
  /// [_visibleRightRoute]. The microtask then publishes those latest fields
  /// once, and clears the latch so the next navigation can queue again.
  void _publishVisibleRoutesAfterNavigation() {
    if (_visibleRoutesPublishQueued) {
      return;
    }
    _visibleRoutesPublishQueued = true;
    scheduleMicrotask(() {
      _visibleRoutesPublishQueued = false;
      if (_navigator.mounted) {
        _visibleRoutes.value = (left: _visibleLeftRoute, right: _visibleRightRoute);
      }
    });
  }

  /// Panes keep independent widget identities so drag/resize need not rebuild
  /// history.
  final GlobalKey _leftPaneKey = GlobalKey();
  final GlobalKey _rightPaneKey = GlobalKey();

  /// The shared coordinate space for layout and cross-pane transitions.
  final GlobalKey _splitStackKey = GlobalKey();

  /// Owns the temporary overlays while routes transition between panes.
  final _SplitViewConveyor _conveyor = _SplitViewConveyor();

  /// Suppresses cross-pane transitions while a batch pop updates the history.
  bool _conveyorSuppressed = false;

  /// Marks overlay layout dirty without rebuilding the whole navigator on
  /// window resize or divider recolor.
  final GlobalKey _splitOverlayLayoutKey = GlobalKey();

  void _rebuildForSplitView() {
    (_splitOverlayLayoutKey.currentContext as Element?)?.markNeedsBuild();
  }

  _RouteEntry? _cachedHomePageEntry;

  /// Whether there is more than one present route entry whose name matches
  /// the home page name in [_history]. Updated by [updateHomePageCache].
  bool _hasOtherHomePage = false;

  /// Whether the home page is ready in split-view mode.
  bool get isHomePageReady => _homePageReady;

  /// Initializes the split-view policy.
  void init() {
    _rightOverlayKey = GlobalKey<OverlayState>();
    WidgetsBinding.instance.addObserver(this);

    SplitViewManager().reset();

    _isSplitViewActive = _checkScreenSizeAndSetSplitScreen();
    SplitViewManager().setSplitViewActive(_isSplitViewActive);
    final manager = SplitViewManager();
    _splitViewVisible =
        !manager.isForceFullscreen &&
        !(manager.isForcedLandscape && SplitViewConfig().supportLandscapeFullscreen) &&
        _isSplitViewActive;
    SplitViewManager().addListener(_onSplitViewManagerChanged);
  }

  /// Disposes the split-view policy.
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SplitViewManager().removeListener(_onSplitViewManagerChanged);
    for (final _MirrorBarrierInfo info in _mirrorBarrierRoutes.values) {
      if (info.mirrorBarrier.isInserted) {
        info.mirrorBarrier.remove();
      }
    }
    _mirrorBarrierRoutes.clear();
    _popupPreviousFocusScope = null;
    _related.dispose(immediate: true);
    if (_rightPlaceholderEntry.isInserted) {
      _rightPlaceholderEntry.remove();
    }
    _rightPlaceholderEntry.dispose();
    _conveyor.dispose();
    _wideDragLeftFraction.dispose();
    _squareDragLeftFraction.dispose();
    _visibleRoutes.dispose();
  }

  /// Resets the overlay keys.
  ///
  /// Detach the reusable placeholder first so it is not still bound to the
  /// old right overlay when empty panes are rebuilt.
  void resetOverlayKeys() {
    if (_rightPlaceholderEntry.isInserted) {
      _rightPlaceholderEntry.remove();
    }
    _rightOverlayKey = GlobalKey<OverlayState>();
    _leftBaseOverlayKey = GlobalKey<OverlayState>();
  }

  /// Records which route called [Navigator.of] or [Navigator.maybeOf].
  ///
  /// [SchedulerPhase.idle] recordings persist until the next recorded
  /// lookup or [clearCallerRoute], so click handlers and a [NavigatorState]
  /// cached across `await` still identify the caller. [NavigatorState.maybePop]
  /// still drops that leftover: platform back does not go through [Navigator.of].
  ///
  /// Post-frame and animation lookups are recorded for the current
  /// synchronous callback only, then cleared in a microtask so a
  /// [HeroController] [Navigator.of] cannot leak into a later key-based
  /// push. Widget builds ([SchedulerPhase.persistentCallbacks]) are ignored.
  void setCallerRoute(BuildContext context) {
    final SchedulerPhase phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      return;
    }
    if (phase != SchedulerPhase.idle && _callerRoute != null) {
      return;
    }
    _callerRoute = ModalRoute.of(context);
    _callerIsFresh = true;
    final Route<dynamic>? recorded = _callerRoute;
    final persist = phase == SchedulerPhase.idle;
    scheduleMicrotask(() {
      if (!identical(_callerRoute, recorded)) {
        return;
      }
      _callerIsFresh = false;
      if (!persist) {
        _callerRoute = null;
      }
    });
  }

  /// Clears the caller route after a push operation completes.
  void clearCallerRoute() {
    _callerRoute = null;
    _callerIsFresh = false;
  }

  /// Drops the right-pane placeholder when a real page occupies that pane.
  ///
  /// [OverlayState.rearrange] keeps unmentioned entries, so the placeholder
  /// would otherwise remain as a leftover.
  void _syncRightPlaceholder(_SplitPaneEntries split) {
    if (!split.right.contains(_rightPlaceholderEntry) && _rightPlaceholderEntry.isInserted) {
      _rightPlaceholderEntry.remove();
    }
  }

  /// Puts [entries] on [overlay], detaching any that are still in another overlay.
  ///
  /// [OverlayState.rearrange] cannot insert an entry that is still attached
  /// to a different overlay. If [overlay] is null, inserted entries are
  /// detached and not reinserted.
  static void _rearrangeMoving(OverlayState? overlay, List<OverlayEntry> entries) {
    for (final entry in entries) {
      if (entry.isInserted && (overlay == null || !overlay.containsEntry(entry))) {
        entry.remove();
      }
    }
    overlay?.rearrange(entries);
  }

  /// Rearranges the pane overlays to reflect the current split-view state.
  ///
  /// Detaches moving entries before inserting them at their destinations.
  /// [OverlayState.rearrange] cannot insert an entry that is still attached
  /// to a different overlay.
  ///
  /// Call this only when no cross-pane transition is running. The temporary
  /// overlays own their entries until [_SplitViewConveyor.complete].
  void rearrangeSplitOverlays() {
    assert(!_conveyor.running);
    final _SplitPaneEntries split = _splitOverlayEntries();
    _syncRightPlaceholder(split);
    _rearrangeMoving(_navigator.overlay, split.left);
    _rearrangeMoving(_rightOverlay, split.right);
    _rearrangeMoving(_leftBaseOverlay, split.leftBase);
    refreshVisibleRoutes();
  }

  /// Captures pane routes and installing entries, and may convert a stacked
  /// push into an add so a cross-pane transition can supply the motion.
  ///
  /// Sets [_deferOverlay] when overlay rearrangement should wait until
  /// [_endHistoryFlush].
  void _beginHistoryFlush() {
    final Route<dynamic>? oldLeft = _visibleLeftRoute;
    final Route<dynamic>? oldRight = _visibleRightRoute;
    // Pages this update installs. One of them can replace the visible right
    // page in place.
    Set<Route<dynamic>>? installingRoutes;
    if (oldRight != null) {
      for (final _RouteEntry entry in _navigator._history) {
        if (_installingRouteStates.contains(entry.currentState)) {
          (installingRoutes ??= <Route<dynamic>>{}).add(entry.route);
        }
      }
    }
    // Commit route state before assigning entries to their destination overlays.
    _deferOverlay = _splitViewVisible;
    final bool playConveyor = willPlayConveyor(oldLeft, oldRight);
    if (playConveyor) {
      // Install the pushed entry without its stacked animation. The cross-pane
      // transition supplies the incoming motion.
      for (final _RouteEntry entry in _navigator._history) {
        if (entry.currentState == _RouteLifecycle.push) {
          entry.currentState = _RouteLifecycle.add;
        }
      }
    }
    _historyFlush = (
      oldLeft: oldLeft,
      oldRight: oldRight,
      installingRoutes: installingRoutes,
      playConveyor: playConveyor,
      deferOverlay: _deferOverlay,
    );
  }

  /// Plays a cross-pane transition, or rearranges pane overlays in place.
  void _endHistoryFlush({required bool rearrangeOverlay}) {
    final _SplitViewHistoryFlush? flush = _historyFlush;
    _historyFlush = null;
    if (flush == null) {
      return;
    }
    // A route can absorb its own pop (Route.didPop returns false, e.g. a
    // persistent bottom sheet closing its LocalHistoryEntry). The prediction
    // above then assumed a departure that never happened, so confirm against
    // the committed history; both panes keep their routes and nothing flies.
    if (flush.playConveyor && willPlayConveyor(flush.oldLeft, flush.oldRight)) {
      playConveyor(
        oldLeft: flush.oldLeft,
        oldRight: flush.oldRight,
        isForward: !identical(flush.oldLeft, _targetVisibleRoutes().right),
      );
      return;
    }
    if (!_conveyor.running) {
      // The page replacing the right pane in place is not on stage in its
      // first frame. The page it replaces keeps covering the pane until removed.
      _retainRightRouteReplacedInPlace(flush.oldRight, flush.installingRoutes);
    }
    if ((flush.deferOverlay || !rearrangeOverlay) && !_conveyor.running) {
      rearrangeSplitOverlays();
    }
  }

  /// Removes the barrier mirrored into the pane opposite the popup, if any.
  void disposeMirrorBarrierFor(_RouteEntry entry) {
    if (entry.route is PopupRoute && _mirrorBarrierRoutes.containsKey(entry.route)) {
      final _MirrorBarrierInfo mirrorInfo = _mirrorBarrierRoutes.remove(entry.route)!;
      if (_mirrorBarrierRoutes.isEmpty) {
        _popupPreviousFocusScope = null;
      }
      // A detached mirror may still be mounted; do not call remove again.
      if (mirrorInfo.mirrorBarrier.isInserted) {
        mirrorInfo.mirrorBarrier.remove();
      }
      final label =
          'Popup.barrierDisposed route=${_SplitViewNavigatorPolicy._routeLabel(entry.route)} '
          'remaining=${_mirrorBarrierRoutes.length}';
      assert(splitViewDebug(() => label));
      splitViewTrace(label);
    }
  }

  /// Returns the shared pre-popup [FocusScopeNode], or null if no popup is
  /// active or the captured scope has been disposed (e.g. its route was
  /// removed from the navigation stack while the popup was still visible).
  FocusScopeNode? getPopupPreviousFocusScope() {
    final FocusScopeNode? scope = _popupPreviousFocusScope;
    if (scope == null || scope.parent == null || !scope.canRequestFocus) {
      return null;
    }
    return scope;
  }

  /// Returns the home page name if split-view is active and home page is ready.
  /// Returns null otherwise.
  String? getHomePageNameIfReady() {
    return _homePageReady ? SplitViewManager().realHomePage : null;
  }

  /// Whether the left-pane entry should skip next-route notifications because
  /// the next route is displayed beside it rather than covering it.
  bool shouldSkipEffectiveRoutesForEntry(_RouteEntry entry);

  /// Determines whether a pop operation should be blocked because it
  /// originates from the home page in split-view mode.
  ///
  /// This method handles two distinct scenarios:
  ///
  /// **Scenario A — Home page is at the top of the stack (e.g. after
  /// `deduplicateRouteStack` moved it up):**
  /// - If there is another home page entry deeper in the stack, the pop
  ///   is **not blocked** — the top home page is removed directly, and
  ///   the deeper home page naturally takes its place on the left side.
  /// - If the sole home page handles pop internally
  ///   ([Route.willHandlePopInternally] is true), the pop is **not
  ///   blocked** — the standard pop/maybePop flow already handles this
  ///   correctly (popDisposition=doNotPop, popGestureEnabled=false).
  /// - Otherwise (sole home page, willHandlePopInternally=false), the
  ///   pop is **blocked** and [onPopInvokedWithResult] is called to
  ///   notify the route, matching Flutter's official doNotPop behavior.
  ///
  /// **Scenario B — `_callerRoute` is the home page (pop originates from
  /// the home page, e.g. a back button on the left side):**
  /// - The pop is **blocked** because the home page on the left side
  ///   should not pop routes on the right side.
  /// - If the home page handles pop internally, [didPop] is called to
  ///   let it dismiss internal overlays (e.g. bottom sheets). When
  ///   [didPop] succeeds, no further notification is needed.
  /// - Otherwise, [onPopInvokedWithResult] is called to notify the route.
  ///
  /// **Scenario C — `_callerRoute` is a non-home page shown in the left
  /// pane while another route is on top (e.g. closing the bottom sheet of
  /// page A while page B occupies the right pane):**
  /// - A plain pop would dismiss B, which is still visible beside A, instead
  ///   of A's own overlay.
  /// - If the left-pane page handles pop internally, [didPop] is called to
  ///   dismiss one internal overlay and the pop is **blocked**.
  /// - Without local history, the pop is **not blocked**; the default pop of
  ///   the top route is kept.
  bool shouldBlockPopFromHomePageByRoute(Object? result) {
    if (!_homePageReady) {
      return false;
    }
    final _RouteEntry? homePageEntry = _cachedHomePageEntry;
    if (homePageEntry == null) {
      return false;
    }

    // Scenario: top entry is a popup → allow pop (popups should close normally).
    final _RouteEntry? topEntry = _navigator._lastRouteEntryWhereOrNull(
      _RouteEntry.isPresentPredicate,
    );
    if (topEntry != null && topEntry.route is PopupRoute) {
      return false;
    }

    // Scenario A: sole home page at top → block pop and notify route.
    if (topEntry != null && topEntry == homePageEntry) {
      if (_hasOtherHomePage || topEntry.route.willHandlePopInternally) {
        return false;
      }
      topEntry.route.onPopInvokedWithResult(false, result);
      return true;
    }

    // Scenario B: pop from home page → block and notify via didPop/onPopInvokedWithResult.
    final Route<dynamic>? callerRoute = _callerRoute;
    if (callerRoute != null && callerRoute == homePageEntry.route) {
      final bool didHandle = callerRoute.willHandlePopInternally && callerRoute.didPop(result);
      if (!didHandle) {
        callerRoute.onPopInvokedWithResult(false, result);
      }
      return true;
    }

    // Scenario C: pop from a non-home left-pane page that owns local history
    // (e.g. its bottom sheet) → dismiss that overlay instead of popping the
    // route shown in the right pane.
    if (callerRoute != null &&
        identical(callerRoute, _visibleLeftRoute) &&
        !identical(callerRoute, topEntry?.route) &&
        callerRoute.willHandlePopInternally) {
      callerRoute.didPop(result);
      return true;
    }

    return false;
  }

  /// Determines whether [NavigatorState.maybePop] should bubble up to the
  /// parent navigator instead of attempting a pop that would be blocked.
  ///
  /// Returns true only when:
  /// - Split view is active and the home page is ready.
  /// - The top of the stack is a home page entry.
  /// - There is no other home page entry deeper in the stack.
  /// - The top home page route does NOT handle pop internally
  ///   ([Route.willHandlePopInternally] is false).
  ///
  /// When the top home page handles pop internally (e.g. it has an open
  /// bottom sheet to dismiss first), we should NOT bubble up — instead,
  /// [maybePop] should proceed to [pop], which will be intercepted by
  /// [shouldBlockPopFromHomePageByRoute]. The interception calls
  /// [Route.didPop] so the route can dismiss its internal overlays
  /// (e.g. bottom sheets) before the next back gesture bubbles up.
  bool shouldBubbleUpFromHomePage() {
    if (!_homePageReady) {
      return false;
    }
    final _RouteEntry? topEntry = _navigator._lastRouteEntryWhereOrNull(
      _RouteEntry.isPresentPredicate,
    );
    if (topEntry != null &&
        topEntry == _cachedHomePageEntry &&
        !_hasOtherHomePage &&
        !topEntry.route.willHandlePopInternally) {
      return true;
    }
    return false;
  }

  /// Whether a push from the home route should clear the right-pane history.
  ///
  /// Applies when [shouldInterceptNavigationFromHomePage] is true. Popups
  /// cover the current layout without clearing its routes.
  bool shouldClearRightStackOnPushByRoute(_RouteEntry entry) {
    if (!shouldInterceptNavigationFromHomePage()) {
      return false;
    }
    // Popup routes should overlay the current layout without clearing
    // the right side. When a popup is pushed from home, it should appear
    // on the right with MirrorBarrier covering the left.
    if (entry.route is PopupRoute) {
      return false;
    }
    return true;
  }

  /// Whether a navigation operation (pushReplacement, pushAndRemoveUntil, etc.)
  /// originating from the home page should be converted to a plain push in
  /// split-view mode.
  ///
  /// Navigation mode intercepts these operations to keep the home route from
  /// being removed, even when the right pane has no route. In shopping mode,
  /// ordinary replacement semantics are preserved.
  bool shouldInterceptNavigationFromHomePage();

  /// Whether a push operation should clear all entries in the stack,
  /// including the home page itself. This happens when pushing a new home page
  /// (route name matches the home page name) from a detail page.
  ///
  /// The home page must be ready with a detail page above it, and the
  /// incoming non-popup route must have the home page name.
  bool shouldClearAllStackOnPushByRoute(_RouteEntry entry) {
    if (!_homePageReady || entry.route is PopupRoute) {
      return false;
    }
    final _RouteEntry? homePageEntry = _cachedHomePageEntry;
    if (homePageEntry == null) {
      return false;
    }
    return entry.route.settings.name == homePageEntry.route.settings.name &&
        _hasDetailEntriesAfterHomePage(homePageEntry);
  }

  /// Pops [entry] after draining [LocalHistoryEntry]s so [Route.didPop] cannot
  /// refuse the pop and leave the page in the stack.
  void _popRemovingLocalHistory(_RouteEntry entry) {
    var attempt = 0;
    while (entry.route.willHandlePopInternally) {
      assert(
        () {
          attempt += 1;
          return attempt < _RouteEntry.kDebugPopAttemptLimit;
        }(),
        'Attempted to pop ${entry.route} ${_RouteEntry.kDebugPopAttemptLimit} times, but still failed',
      );
      final bool popResult = entry.route.didPop(null);
      assert(!popResult);
    }
    entry.pop<dynamic>(null, imperativeRemoval: true);
  }

  /// Removes all detail entries on the right side of the split view by marking
  /// them for pop. Called before a new route is pushed from the home page so
  /// the right side is cleared and the new page can take over.
  ///
  /// Must be called while the navigator is not locked (i.e. outside of
  /// [_flushHistoryUpdates]). The marked entries will be processed together
  /// with the new push entry in a single [_flushHistoryUpdates] call inside
  /// [_pushEntry].
  void clearRightEntriesForPush() {
    assert(!_navigator._debugLocked);
    final _RouteEntry? homePageEntry = _cachedHomePageEntry;
    if (homePageEntry == null) {
      return;
    }
    var pastHomePage = false;
    for (final _RouteEntry entry in _navigator._history) {
      if (entry == homePageEntry) {
        pastHomePage = true;
        continue;
      }
      if (pastHomePage && _RouteEntry.isPresentPredicate(entry) && entry.route is! PopupRoute) {
        _popRemovingLocalHistory(entry);
      }
    }
  }

  /// Clears all present entries in the stack, including the home page.
  /// Called when pushing a new home page from a detail page, so the new home
  /// page becomes the sole entry displayed on the left side.
  ///
  /// Must be called while the navigator is not locked (i.e. outside of
  /// [_flushHistoryUpdates]). Uses `complete` instead of `pop` to skip
  /// exit animations for immediate transition.
  void clearAllEntriesForPush() {
    assert(!_navigator._debugLocked);
    // Clear ALL present entries (including old home page and detail pages).
    // When pushing a new home page, the old home page must be removed so
    // the new home page becomes the sole entry displayed on the left side.
    for (final _RouteEntry entry in _navigator._history) {
      if (_RouteEntry.isPresentPredicate(entry)) {
        entry.complete<dynamic>(null, isReplaced: false, imperativeRemoval: true);
      }
    }
  }

  /// Updates the force fullscreen state based on the given route settings.
  void updateForceFullscreen(RouteSettings? routeSettings) {
    final config = SplitViewConfig();
    final bool isForceFullscreen = config.isForceFullscreenRoute(routeSettings?.name);
    SplitViewManager().setForceFullscreen(isForceFullscreen);
    final bool isForcedLandscape =
        SplitViewManager().isForcedLandscape && config.supportLandscapeFullscreen;
    final bool newVisible = !isForceFullscreen && !isForcedLandscape && _isSplitViewActive;
    _splitViewVisible = newVisible;
  }

  /// Refreshes the home entry's availability, left-pane associations, and
  /// related route after a history update.
  ///
  /// Home is ready only after it has been the current route at least once,
  /// and stays ready while that entry remains in the history. An implicit
  /// `/` pushed under `/splash` by [Navigator.defaultGenerateInitialRoutes]
  /// does not count, so splash and login stay in the left pane until the
  /// user actually opens the home route.
  void updateHomePageReady() {
    final bool homePresent = _cachedHomePageEntry != null && _cachedHomePageEntry!.isPresent;
    if (!homePresent) {
      _homePageReady = false;
    } else if (!_homePageReady && _isHomePageTopOnLeft) {
      _homePageReady = true;
    }
    _pruneDeadFreezeRecords();
    clearSplitPinsOnSplitViewExit();
    _related.sync();
  }

  /// Updates the cached home page entry by traversing history.
  /// Called at the end of [_flushHistoryUpdates] to ensure the cache
  /// reflects the latest history state for subsequent navigation operations.
  void updateHomePageCache() {
    final String? homePageName = SplitViewManager().realHomePage;
    if (homePageName == null) {
      _cachedHomePageEntry = _navigator._firstRouteEntryWhereOrNull(
        (_RouteEntry entry) => entry.willBePresent && entry.route is! PopupRoute,
      );
      _hasOtherHomePage = false;
      return;
    }
    _RouteEntry? homePageEntry;
    var homePageCount = 0;
    for (final _RouteEntry entry in _navigator._history) {
      if (entry.willBePresent &&
          entry.route is! PopupRoute &&
          entry.route.settings.name == homePageName) {
        homePageEntry = entry;
        homePageCount++;
      }
    }
    _cachedHomePageEntry = homePageEntry;
    _hasOtherHomePage = homePageCount > 1;
  }

  /// Builds the overlay layout independently of the navigation history so
  /// divider changes do not require rebuilding the navigator.
  Widget buildOverlayLayout() {
    return Builder(
      key: _splitOverlayLayoutKey,
      builder: (BuildContext context) => _buildSplitViewOverlay(),
    );
  }

  @override
  void didChangeMetrics() {
    final _SplitViewForm previousForm = _form;
    _updateSplitViewActive();
    if (previousForm != _form) {
      assert(splitViewDebug(() => 'Form.Changed ${previousForm.name}→${_form.name}'));
    }
    // Rebuild when wide/square form changes, and when a collapsed pane
    // still needs View.of updates under drawableRectHook.
    if ((SplitViewConfig().drawableRectHook && !_splitViewVisible) || previousForm != _form) {
      _rebuildForSplitView();
    }
  }

  @override
  void didChangePlatformBrightness() {
    _rebuildForSplitView();
  }

  bool _checkScreenSizeAndSetSplitScreen() {
    _form = _SplitViewForm.none;
    if (defaultTargetPlatform != TargetPlatform.ohos) {
      return false;
    }

    // In-app split inside a system split-screen is opt-in; the window must
    // still meet the size checks below.
    if (SplitViewManager().isSystemSplitScreen && !SplitViewConfig().enableInSplitScreen) {
      return false;
    }

    final Size physicalSize = WidgetsBinding.instance.window.physicalSize;
    final double devicePixelRatio = WidgetsBinding.instance.window.devicePixelRatio;
    if (physicalSize == Size.zero || devicePixelRatio == 0.0) {
      return false;
    }

    final double logicalWidth = physicalSize.width / devicePixelRatio;
    final double logicalHeight = physicalSize.height / devicePixelRatio;
    const double splitScreenWidthThreshold = 600;

    if (logicalWidth < splitScreenWidthThreshold || logicalHeight < splitScreenWidthThreshold) {
      return false;
    }

    final double widthToHeightRatio = logicalWidth / logicalHeight;
    final double heightToWidthRatio = logicalHeight / logicalWidth;
    final config = SplitViewConfig();

    // Record this window form so later layout uses its own ratio and drag memory.
    if (widthToHeightRatio <= 1.2 && heightToWidthRatio <= 1.2) {
      if (config.enableSquareWindowSplit) {
        _form = _SplitViewForm.square;
      }
      return config.enableSquareWindowSplit;
    }

    if (!config.enableWideWindowSplit) {
      return false;
    }

    if (logicalWidth > logicalHeight) {
      _form = _SplitViewForm.wide;
    }
    return logicalWidth > logicalHeight;
  }

  void _updateSplitViewActive() {
    final bool newActive = _checkScreenSizeAndSetSplitScreen();
    SplitViewManager().setSplitViewActive(newActive);

    final manager = SplitViewManager();
    final bool isForceFullscreen = manager.isForceFullscreen;
    final bool isForcedLandscape =
        manager.isForcedLandscape && SplitViewConfig().supportLandscapeFullscreen;
    final bool newVisible = !isForceFullscreen && !isForcedLandscape && newActive;
    if (_isSplitViewActive == newActive && _splitViewVisible == newVisible) {
      return;
    }
    _isSplitViewActive = newActive;
    _splitViewVisible = newVisible;
    _rebuildForSplitView();
    if (_navigator._flushingHistory) {
      return;
    }
    if (newVisible) {
      _related.sync();
    } else {
      clearSplitPinsOnSplitViewExit();
    }
    if (_conveyor.running) {
      // A cross-pane transition animates pages towards a two-pane layout.
      // When fullscreen is requested while it flies (e.g. the pushed page
      // locks landscape in initState), that layout is covered: end the flight
      // now and apply the collapsed layout, instead of letting the pages
      // travel between panes first.
      if (!newVisible) {
        _onConveyorCompleted();
      }
      return;
    }
    if (_rightOverlay != null) {
      rearrangeSplitOverlays();
    } else {
      refreshVisibleRoutes();
    }
  }

  /// Recomputes split-view eligibility and visibility when shared state changes.
  ///
  /// A fullscreen route can change visibility without changing window metrics.
  /// Notifications during the rendering pipeline are applied after the frame.
  void _onSplitViewManagerChanged() {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _updateSplitViewActive();
      }, debugLabel: '_SplitViewNavigatorPolicy.updateSplitViewActive');
      return;
    }
    _updateSplitViewActive();
  }

  bool _isPushFromHomePage() {
    if (!_homePageReady) {
      return false;
    }
    final _RouteEntry? homePageEntry = _cachedHomePageEntry;
    if (_callerRoute == null || homePageEntry == null) {
      return false;
    }
    return _callerRoute == homePageEntry.route;
  }

  /// Whether the current [Navigator.of] caller is the detached related route.
  bool get _isCallerRelatedPage {
    final Route<dynamic>? related = _related.route;
    return related != null && identical(_callerRoute, related);
  }

  bool get _isHomePageTopOnLeft {
    if (_homePageReady) {
      return true;
    }
    return _cachedHomePageEntry != null &&
        _cachedHomePageEntry ==
            _navigator._lastRouteEntryWhereOrNull(_RouteEntry.isPresentPredicate);
  }

  bool _hasDetailEntriesAfterHomePage(_RouteEntry homePageEntry) {
    var pastHomePage = false;
    for (final _RouteEntry entry in _navigator._history) {
      if (entry == homePageEntry) {
        pastHomePage = true;
        continue;
      }
      if (pastHomePage && _RouteEntry.isPresentPredicate(entry) && entry.route is! PopupRoute) {
        return true;
      }
    }
    return false;
  }

  _SplitPaneEntries _splitOverlayEntries() {
    final _SplitPaneEntries entries = _splitModeOverlayEntries();
    // A related route or detail page occupies the right pane. A mirrored
    // popup barrier does not; keep the placeholder under it.
    final bool rightHasPage = entries.right.any(
      (OverlayEntry entry) => !_mirrorBarrierRoutes.values.any(
        (_MirrorBarrierInfo info) => identical(info.mirrorBarrier, entry),
      ),
    );
    if (_splitViewVisible &&
        !_conveyor.running &&
        !SplitViewConfig().disablePlaceholder &&
        !rightHasPage) {
      entries.right.insert(0, _rightPlaceholderEntry);
    }
    return entries;
  }

  void _assignPopupRouteEntries(
    PopupRoute<dynamic> popupRoute,
    List<OverlayEntry> left,
    List<OverlayEntry> right, {
    required bool popupOnLeft,
  }) {
    if (popupOnLeft) {
      left.addAll(popupRoute.overlayEntries);
    } else {
      right.addAll(popupRoute.overlayEntries);
    }

    if (!_mirrorBarrierRoutes.containsKey(popupRoute)) {
      final Color? barrierColor = popupRoute.barrierColor;
      final String? barrierLabel = popupRoute.barrierLabel;
      final mirrorBarrier = OverlayEntry(
        builder: (BuildContext context) {
          Widget barrier;
          if (barrierColor != null && barrierColor.alpha != 0) {
            final Animation<Color?> color = popupRoute.animation!.drive(
              ColorTween(
                begin: barrierColor.withOpacity(0.0),
                end: barrierColor,
              ).chain(CurveTween(curve: popupRoute.barrierCurve)),
            );
            barrier = AnimatedModalBarrier(
              color: color,
              dismissible: false,
              semanticsLabel: barrierLabel,
              barrierSemanticsDismissible: false,
            );
          } else {
            barrier = ModalBarrier(
              dismissible: false,
              semanticsLabel: barrierLabel,
              barrierSemanticsDismissible: false,
            );
          }
          return barrier;
        },
      );
      // Capture the current primary focus scope when the first barrier is
      // created. Shared by all subsequent barriers.
      //
      // nearestScope returns the FocusScopeNode itself when primaryFocus is
      // a scope, so the captured scope's focusedChildren only contains
      // healthy page subtrees and never the popup's scope.
      if (_mirrorBarrierRoutes.isEmpty) {
        _popupPreviousFocusScope = FocusManager.instance.primaryFocus?.nearestScope;
      }
      _mirrorBarrierRoutes[popupRoute] = _MirrorBarrierInfo(mirrorBarrier: mirrorBarrier);
      final label =
          'Popup.barrierPlaced route=${_SplitViewNavigatorPolicy._routeLabel(popupRoute)} '
          'side=${popupOnLeft ? 'LEFT' : 'RIGHT'} '
          'total=${_mirrorBarrierRoutes.length}';
      assert(splitViewDebug(() => label));
      splitViewTrace(label);
    }

    // Place the barrier in the pane opposite the popup. The side is derived
    // from the current popupOnLeft rather than a value captured at creation
    // time, since popupOnLeft may change dynamically (e.g., when rightHasDetail
    // changes during the popup's lifetime).
    final _MirrorBarrierInfo mirrorInfo = _mirrorBarrierRoutes[popupRoute]!;
    if (popupOnLeft) {
      right.add(mirrorInfo.mirrorBarrier);
    } else {
      left.add(mirrorInfo.mirrorBarrier);
    }
  }

  /// Assigns route entries to overlays for the current mode, without adding
  /// the empty-pane placeholder.
  _SplitPaneEntries _splitModeOverlayEntries();

  /// Applies the routing mode's rules before adding [entry] to the history.
  ///
  /// Navigation mode can retain the source of a page pair and clear routes
  /// above it. Shopping mode can retain the left pane across pushes involving
  /// routes configured in `transPages`.
  ///
  /// For a replacement, the current top stays present so the navigator can
  /// complete it.
  /// [NavigatorState.pushAndRemoveUntil] does not call this method: its
  /// predicate must see the full stack, including the pin.
  ///
  /// This method leaves the incoming entry's lifecycle unchanged.
  void _applySplitPushRules(_RouteEntry entry, {bool viaReplacement = false});

  /// Applies any left-pane retention and right-pane cleanup required by an
  /// update to [Navigator.pages].
  void _applyHitLeftForPageUpdate(List<_RouteEntry> newHistory) {}

  /// The page-pair source that must remain in history during a declarative
  /// update, if any. Only navigation mode can preserve a pair source.
  _RouteEntry? _pagePairAnchorForPageUpdate() => null;

  /// Whether the right pane has no route from the navigation history.
  bool get _rightShowsPlaceholder;

  /// Predicts the destination left pane from the committed stack, skipping
  /// routes that are exiting.
  _RouteEntry? _targetVisibleLeft({_NonPopupPages? snapshot});

  /// Whether the change in pane assignments requires a cross-pane transition.
  bool _shouldPlayConveyor({
    required Route<dynamic>? oldLeft,
    required Route<dynamic>? oldRight,
    required Route<dynamic>? newLeft,
    required Route<dynamic>? newRight,
  });

  /// Migrates split-view references from [oldEntry] to [newEntry] on an
  /// in-place replace.
  void _didReplaceEntry(_RouteEntry oldEntry, _RouteEntry newEntry);

  /// Clears mode-specific left-pane associations before they become stale.
  void _clearSplitPins();

  /// Removes left-pane associations for routes no longer in the history.
  void _pruneDeadFreezeRecords() {}

  /// Whether the mode suppresses stacked transitions for a route displayed
  /// beside another.
  bool _suppressesPaneStackedTransition(Route<dynamic> route) => false;

  /// Keeps a right-pane route in place when a page installed by the history
  /// update replaces it there without a cross-pane transition.
  ///
  /// [oldRight] was displayed in the right pane before the update and
  /// [installingRoutes] are the routes the update installs.
  void _retainRightRouteReplacedInPlace(
    Route<dynamic>? oldRight,
    Set<Route<dynamic>>? installingRoutes,
  ) {}
}

/// Keeps the home route on the left unless a `pagePairs` rule selects a
/// source route to display there beside its target.
class _NavigationSplitViewPolicy extends _SplitViewNavigatorPolicy {
  _NavigationSplitViewPolicy(super._navigator) : super._();

  /// The matched source route, or null to use the home route.
  _RouteEntry? _pagePairAnchor;

  /// The left-pane anchor in the current history, including exiting entries.
  _RouteEntry? get _currentLeftPin {
    final _RouteEntry? anchor = _pagePairAnchor;
    return (anchor != null && anchor.isPresent) ? anchor : _cachedHomePageEntry;
  }

  @override
  void _didReplaceEntry(_RouteEntry oldEntry, _RouteEntry newEntry) {
    // Preserve the left-pane assignment when its source entry is replaced.
    if (identical(_pagePairAnchor, oldEntry)) {
      _pagePairAnchor = newEntry;
    }
  }

  @override
  void _clearSplitPins() {
    _pagePairAnchor = null;
  }

  @override
  bool _suppressesPaneStackedTransition(Route<dynamic> route) {
    // A route displayed beside its partner is not being covered by it.
    // Only the pair itself is suppressed. A later page stacked on the
    // pair target still covers it and must keep its enter transition.
    if (_pagePairAnchor == null || !_splitViewVisible) {
      return false;
    }
    if (_replacedInRightPane.contains(route)) {
      return true;
    }
    if (identical(route, _pagePairAnchor!.route)) {
      return true;
    }
    return identical(route, _pagePairTarget?.route);
  }

  /// The first present non-popup above the pair source, i.e. the target
  /// shown beside it. Later routes stacked on that target are not the pair.
  _RouteEntry? get _pagePairTarget {
    final _RouteEntry? anchor = _pagePairAnchor;
    if (anchor == null) {
      return null;
    }
    var pastAnchor = false;
    for (final _RouteEntry entry in _navigator._history) {
      if (identical(entry, anchor)) {
        pastAnchor = true;
        continue;
      }
      if (pastAnchor && entry.isPresent && entry.route is! PopupRoute) {
        return entry;
      }
    }
    return null;
  }

  /// Right-pane routes that a newer page replaced in place.
  ///
  /// Their stacked transition was suppressed while displayed. Applying it as
  /// they leave would move them away in the first frame of the replacement,
  /// which is not on stage yet. They keep their in-place look until removed.
  final Set<Route<dynamic>> _replacedInRightPane = <Route<dynamic>>{};

  @override
  void _retainRightRouteReplacedInPlace(
    Route<dynamic>? oldRight,
    Set<Route<dynamic>>? installingRoutes,
  ) {
    if (oldRight == null || installingRoutes == null || _replacedInRightPane.contains(oldRight)) {
      return;
    }
    final _RouteEntry? leaving = _navigator._firstRouteEntryWhereOrNull(
      _RouteEntry.isRoutePredicate(oldRight),
    );
    if (leaving == null || leaving.isPresent) {
      return;
    }
    final Route<dynamic>? incoming = _targetVisibleRoutes().right;
    if (incoming == null || !installingRoutes.contains(incoming)) {
      return;
    }
    _replacedInRightPane.add(oldRight);
  }

  @override
  void updateHomePageReady() {
    super.updateHomePageReady();
    _replacedInRightPane.removeWhere(
      (Route<dynamic> route) =>
          _navigator._firstRouteEntryWhereOrNull(_RouteEntry.isRoutePredicate(route)) == null,
    );
  }

  @override
  void _applySplitPushRules(_RouteEntry entry, {bool viaReplacement = false}) {
    // Popups cover the current pair without replacing either pane route.
    if (entry.route is PopupRoute) {
      return;
    }
    final _RouteEntry? topEntry = _navigator._lastRouteEntryWhereOrNull(
      _RouteEntry.isPresentPredicate,
    );
    final Route<dynamic>? callerRoute = _callerRoute;
    final _RouteEntry? callerEntry = callerRoute == null
        ? null
        : _navigator._firstRouteEntryWhereOrNull(_RouteEntry.isRoutePredicate(callerRoute));
    final String? toName = entry.route.settings.name;
    // Prefer a matching caller in the left pane to the current top of the
    // history. The top is the fallback when the caller cannot be matched.
    final _RouteEntry? fromEntry;
    if (callerEntry != null &&
        identical(callerEntry, _currentLeftPin) &&
        matchesPagePair(callerEntry.route.settings.name, toName)) {
      fromEntry = callerEntry;
    } else if (topEntry != null &&
        topEntry.route is! PopupRoute &&
        matchesPagePair(topEntry.route.settings.name, toName)) {
      fromEntry = topEntry;
    } else {
      return;
    }
    if (fromEntry.route is PopupRoute) {
      return;
    }
    _clearStackAbovePin(fromEntry, replacing: viaReplacement);
    _pagePairAnchor = fromEntry;
    final _RouteEntry anchor = fromEntry;
    assert(
      splitViewDebug(
        () =>
            'Push.RulesApplied mode=navigation '
            'rule=pagePair from=${_SplitViewNavigatorPolicy._routeLabel(anchor.route)} '
            'to=${_SplitViewNavigatorPolicy._routeLabel(entry.route)} '
            'viaReplacement=$viaReplacement',
      ),
    );
  }

  @override
  bool shouldSkipEffectiveRoutesForEntry(_RouteEntry entry) {
    // The pinned left page sits beside the right pane; it is not covered by
    // the next route in the stack.
    return _isHomePageTopOnLeft && entry == _currentLeftPin;
  }

  @override
  _RouteEntry? _pagePairAnchorForPageUpdate() {
    _capturePagePairFromPagesUpdate();
    final _RouteEntry? anchor = _pagePairAnchor;
    return (anchor != null && anchor.willBePresent) ? anchor : null;
  }

  /// Retains the previous top on the left when [Navigator.pages] adds a
  /// matching target above it and still declares the source.
  void _capturePagePairFromPagesUpdate() {
    final List<_RouteEntry> oldPages = presentPages();
    final List<Page<dynamic>> newPages = _navigator.widget.pages;
    if (oldPages.isEmpty || newPages.isEmpty) {
      return;
    }

    final _RouteEntry fromEntry = oldPages.last;
    final Page<dynamic> toPage = newPages.last;
    // Same page updated in place, not a new top.
    if (!fromEntry.pageBased || fromEntry.canUpdateFrom(toPage)) {
      return;
    }
    final String? fromName = fromEntry.route.settings.name;
    if (!matchesPagePair(fromName, toPage.name)) {
      return;
    }
    // Removing the previous top is a replacement, not a new pair.
    if (!newPages.any((Page<dynamic> page) => page.name == fromName)) {
      return;
    }
    _pagePairAnchor = fromEntry;
  }

  @override
  bool get _rightShowsPlaceholder {
    // Collapsed layout shows the left overlay. Until home is ready every
    // route is on the left, so the empty right pane must not take the window.
    if (!_homePageReady) {
      return true;
    }
    // After returning to home, or when the pair source has no detail above
    // it, the right pane is no longer occupied by a normal page.
    if (!_isHomePageTopOnLeft && _pagePairAnchor == null) {
      return true;
    }
    final _RouteEntry? pin = _currentLeftPin;
    return pin == null || !_hasDetailEntriesAfterHomePage(pin);
  }

  @override
  _RouteEntry? _targetVisibleLeft({_NonPopupPages? snapshot}) {
    // Recompute only for navigation callers that pass the destination stack.
    // Overlay build omits [snapshot] so [Route.isCurrent] and layout stay
    // queries.
    if (snapshot != null) {
      _recomputePagePairAnchor(snapshot);
    }
    return _targetLeftPin;
  }

  /// Left pane after the transition, considering only sources that will
  /// remain after commit.
  _RouteEntry? get _targetLeftPin {
    final _RouteEntry? anchor = _pagePairAnchor;
    return (anchor != null && anchor.willBePresent) ? anchor : _cachedHomePageEntry;
  }

  /// Keeps the current source while it stays below the top route.
  ///
  /// Otherwise only the immediate predecessor of the top can form a pair.
  /// A buried source did not open the top page, so it is not promoted. Adjacent
  /// restore (deep link, nested pair after pop) still matches.
  void _recomputePagePairAnchor(_NonPopupPages snapshot) {
    if (!_homePageReady) {
      _pagePairAnchor = null;
      return;
    }
    final List<_RouteEntry> stack = snapshot.stack;
    final _RouteEntry? anchor = _pagePairAnchor;
    if (anchor != null &&
        anchor.willBePresent &&
        stack.contains(anchor) &&
        !identical(anchor, stack.last)) {
      return;
    }

    if (stack.length < 2) {
      _pagePairAnchor = null;
      return;
    }
    final _RouteEntry candidate = stack[stack.length - 2];
    _pagePairAnchor =
        !identical(candidate, _cachedHomePageEntry) &&
            matchesPagePair(candidate.route.settings.name, stack.last.route.settings.name)
        ? candidate
        : null;
  }

  @override
  bool _shouldPlayConveyor({
    required Route<dynamic>? oldLeft,
    required Route<dynamic>? oldRight,
    required Route<dynamic>? newLeft,
    required Route<dynamic>? newRight,
  }) {
    if (newLeft != null &&
        identical(newLeft, _pagePairAnchor?.route) &&
        !identical(oldLeft, newLeft)) {
      return true;
    }
    return oldLeft != null && identical(newRight, oldLeft) && !identical(oldLeft, newLeft);
  }

  @override
  _SplitPaneEntries _splitModeOverlayEntries() {
    // Build the pair from the destination stack so an exiting route cannot
    // become the left-pane anchor.
    _recomputePagePairAnchor(_nonPopupPages(future: true));
    return _splitOverlayEntriesNavigation(_pagePairAnchor);
  }

  @override
  bool shouldInterceptNavigationFromHomePage() => _isPushFromHomePage();
}

/// Implements shopping mode by selecting the left pane from the
/// pages below the stack top, excluding routes configured in `transPages`.
///
/// When a push enters or leaves a `transPages` route, the new right-pane
/// entry can retain the current left-pane route instead of advancing it.
class _ShoppingSplitViewPolicy extends _SplitViewNavigatorPolicy {
  _ShoppingSplitViewPolicy(super._navigator) : super._();

  /// Maps right-pane entries to the left-pane entries they retain.
  ///
  /// Entry identity prevents routes with the same name from sharing an
  /// association. Replacing a right-pane entry transfers that association to
  /// its replacement.
  final Map<_RouteEntry, _RouteEntry> _leftPaneByRightPane = <_RouteEntry, _RouteEntry>{};

  /// Uses the retained left entry if it is still in [snap], or selects one
  /// from the base pages.
  _RouteEntry? _shoppingLeftPane(_NonPopupPages snap) {
    if (snap.stack.isNotEmpty) {
      final _RouteEntry? frozen = _leftPaneByRightPane[snap.stack.last];
      if (frozen != null && snap.stack.contains(frozen) && !identical(frozen, snap.stack.last)) {
        return frozen;
      }
    }
    return _shoppingLeftFromStack(snap);
  }

  /// The left-pane entry before pending history changes are committed.
  _RouteEntry? get _presentShoppingLeft => _shoppingLeftPane(_nonPopupPages(future: false));

  @override
  void _pruneDeadFreezeRecords() {
    if (_leftPaneByRightPane.isEmpty) {
      return;
    }
    final alive = <_RouteEntry>{
      for (final _RouteEntry entry in _navigator._history)
        if (entry.isPresent || entry.willBePresent) entry,
    };
    _leftPaneByRightPane.removeWhere(
      (_RouteEntry rightPane, _RouteEntry leftPane) =>
          !alive.contains(rightPane) || !alive.contains(leftPane),
    );
  }

  @override
  void _didReplaceEntry(_RouteEntry oldEntry, _RouteEntry newEntry) {
    // A right-pane replacement must preserve its left-pane association.
    final _RouteEntry? leftPane = _leftPaneByRightPane.remove(oldEntry);
    if (leftPane != null) {
      _leftPaneByRightPane[newEntry] = leftPane;
    }
    // A left-pane replacement takes over the associations that retained it;
    // otherwise the dangling record is pruned and the left pane jumps to the
    // page below the replacement, leaving the replacement offstage.
    if (_leftPaneByRightPane.containsValue(oldEntry)) {
      _leftPaneByRightPane.updateAll(
        (_RouteEntry rightPane, _RouteEntry retainedLeft) =>
            identical(retainedLeft, oldEntry) ? newEntry : retainedLeft,
      );
    }
  }

  @override
  void _clearSplitPins() {
    _leftPaneByRightPane.clear();
  }

  /// Retains the current left pane for [entry] when either the previous or
  /// incoming top is configured in `transPages`.
  ///
  /// Both imperative pushes and declarative page updates use this rule.
  void _recordShoppingFreeze(_RouteEntry entry, _NonPopupPages snap) {
    if (entry.route is PopupRoute ||
        SplitViewConfig().isForceFullscreenRoute(entry.route.settings.name)) {
      return;
    }
    final _RouteEntry? rightTop = snap.stack.isEmpty ? null : snap.stack.last;
    if (!((rightTop != null && isTransPage(rightTop)) || isTransPage(entry))) {
      return;
    }
    // Use the stack snapshot so the same rule applies without a caller context.
    final _RouteEntry? visibleLeft = _shoppingLeftPane(snap);
    if (visibleLeft != null) {
      _leftPaneByRightPane[entry] = visibleLeft;
      assert(
        splitViewDebug(
          () =>
              'Shopping.FreezeRecorded '
              'right=${_SplitViewNavigatorPolicy._routeLabel(entry.route)} '
              'left=${_SplitViewNavigatorPolicy._routeLabel(visibleLeft.route)}',
        ),
      );
    }
  }

  @override
  void _applySplitPushRules(_RouteEntry entry, {bool viaReplacement = false}) {
    // A fullscreen route or popup covers the panes without changing their
    // route associations.
    if (entry.route is PopupRoute ||
        SplitViewConfig().isForceFullscreenRoute(entry.route.settings.name)) {
      return;
    }
    final Route<dynamic>? caller = _callerRoute;
    final _NonPopupPages snap = _nonPopupPages(future: false);
    final _RouteEntry? visibleLeft = _shoppingLeftPane(snap);
    final List<_RouteEntry> basePages = snap.basePages;
    final bool hitLeft =
        caller != null && visibleLeft != null && identical(caller, visibleLeft.route);
    if (hitLeft) {
      // A push from the left pane clears routes above its anchor.
      if (basePages.length >= 2) {
        _clearStackAbovePin(visibleLeft, replacing: viaReplacement);
        assert(
          splitViewDebug(
            () =>
                'Push.RulesApplied mode=shopping '
                'rule=hitLeft route=${_SplitViewNavigatorPolicy._routeLabel(entry.route)} '
                'left=${_SplitViewNavigatorPolicy._routeLabel(visibleLeft.route)} '
                'viaReplacement=$viaReplacement',
          ),
        );
      }
      return;
    }
    _recordShoppingFreeze(entry, snap);
  }

  @override
  void _applyHitLeftForPageUpdate(List<_RouteEntry> newHistory) {
    // Collapsed layout and pre-home stacks are a single column; leave
    // pageless routes to the navigator.
    if (!_splitViewVisible || !_homePageReady) {
      return;
    }
    // Treat new declarations as sequential pushes so each can retain the
    // left entry selected by the preceding page.
    if (!newHistory.any((_RouteEntry entry) => !_navigator._history.contains(entry))) {
      return;
    }
    if (SplitViewConfig().isForceFullscreenRoute(newHistory.last.route.settings.name)) {
      return;
    }
    final _NonPopupPages initial = _nonPopupPages(future: false);
    final stack = List<_RouteEntry>.of(initial.stack);
    final basePages = List<_RouteEntry>.of(initial.basePages);
    for (final entry in newHistory) {
      if (_navigator._history.contains(entry)) {
        continue;
      }
      _recordShoppingFreeze(entry, (stack: stack, basePages: basePages));
      if (entry.route is PopupRoute) {
        continue;
      }
      stack.add(entry);
      if (!isTransPage(entry)) {
        basePages.add(entry);
      }
    }
    final _RouteEntry? visibleLeft = _shoppingLeftPane(initial);
    if (visibleLeft == null || !newHistory.contains(visibleLeft)) {
      return;
    }
    // If the left pane is still in the new list, drop imperative details
    // above it. Popups are not cleared.
    var pastLeft = false;
    for (final _RouteEntry entry in _navigator._history) {
      if (identical(entry, visibleLeft)) {
        pastLeft = true;
        continue;
      }
      if (pastLeft && !entry.pageBased && entry.willBePresent && entry.route is! PopupRoute) {
        _popRemovingLocalHistory(entry);
      }
    }
  }

  @override
  bool shouldSkipEffectiveRoutesForEntry(_RouteEntry entry) {
    // The visible left route is not covered by its neighbor in history.
    return entry == _presentShoppingLeft;
  }

  @override
  bool get _rightShowsPlaceholder {
    // Same collapsed-visibility rule as navigation mode: all routes sit on
    // the left until home is ready.
    if (!_homePageReady) {
      return true;
    }
    final _NonPopupPages snap = _nonPopupPages(future: false);
    // A route in transPages occupies the right pane even with a single base
    // page in history.
    if (snap.stack.length != snap.basePages.length) {
      return false;
    }
    return snap.basePages.length < 2;
  }

  @override
  _RouteEntry? _targetVisibleLeft({_NonPopupPages? snapshot}) {
    // Resolve the left-pane association from the destination top, which can
    // differ from the current top during a pop.
    return _shoppingLeftPane(snapshot ?? _nonPopupPages(future: true));
  }

  @override
  bool _shouldPlayConveyor({
    required Route<dynamic>? oldLeft,
    required Route<dynamic>? oldRight,
    required Route<dynamic>? newLeft,
    required Route<dynamic>? newRight,
  }) {
    // Fly only when a page actually moves panes. A frozen left pane keeps
    // the right pane's own transition.
    if (oldRight != null && identical(newLeft, oldRight) && !identical(oldLeft, newLeft)) {
      return true;
    }
    if (oldLeft != null && identical(newRight, oldLeft) && !identical(oldLeft, newLeft)) {
      return true;
    }
    return false;
  }

  @override
  _SplitPaneEntries _splitModeOverlayEntries() {
    if (!isHomePageReady) {
      return _allEntriesOnLeft();
    }
    final _NonPopupPages snapshot = _nonPopupPages(future: false);
    return splitOverlayEntriesShopping(
      snapshot: snapshot,
      visibleLeft: _shoppingLeftPane(snapshot),
    );
  }

  @override
  bool shouldInterceptNavigationFromHomePage() => false;
}

/// A snapshot of non-popup history entries, ordered from oldest to newest.
///
/// The `basePages` list also excludes routes configured in `transPages`,
/// which can fill the right pane but are not candidates for the left.
typedef _NonPopupPages = ({List<_RouteEntry> stack, List<_RouteEntry> basePages});

/// Shared history snapshot, declarative page preservation, and right-pane
/// cleanup for both modes.
extension _SplitViewPolicyStack on _SplitViewNavigatorPolicy {
  /// Updates [newHistory] for split view before unmatched routes are marked
  /// for exit.
  ///
  /// Reinsert retained entries before applying mode-specific cleanup so a
  /// restored left-pane entry is not treated as removed. Record an undeclared
  /// home route separately so [NavigatorState.maybePop] can let a back
  /// request bubble when only one declared route remains.
  void _preparePageHistory({
    required List<_RouteEntry> newHistory,
    required Map<LocalKey, _RouteEntry> pageKeyToOldEntry,
    required int oldEntriesBottom,
    required int oldEntriesTop,
  }) {
    _reinsertPinnedEntries(
      _entriesToPinForPageUpdate(newHistory),
      newHistory: newHistory,
      pageKeyToOldEntry: pageKeyToOldEntry,
      oldEntriesBottom: oldEntriesBottom,
      oldEntriesTop: oldEntriesTop,
    );
    _applyHitLeftForPageUpdate(newHistory);

    final String? homeName = getHomePageNameIfReady();
    final _RouteEntry? home = homeName == null ? null : _cachedHomePageEntry;
    final bool homeKeptButNotDeclared =
        home != null &&
        newHistory.contains(home) &&
        !_navigator.widget.pages.any((Page<dynamic> page) => page.name == homeName);
    _navigator._preservedHomePageName = homeKeptButNotDeclared ? homeName : null;
  }

  /// Inserts [pins] into [newHistory] without changing their relative order
  /// in the old history, including when both home and a paired source remain.
  void _reinsertPinnedEntries(
    List<_RouteEntry> pins, {
    required List<_RouteEntry> newHistory,
    required Map<LocalKey, _RouteEntry> pageKeyToOldEntry,
    required int oldEntriesBottom,
    required int oldEntriesTop,
  }) {
    if (pins.isEmpty) {
      return;
    }
    // Entries below the current one in the old stack. Starts as the already
    // synced bottom prefix and grows as the scan walks upward.
    final Set<_RouteEntry> oldEntriesBelow = _navigator._history.take(oldEntriesBottom).toSet();
    for (var i = oldEntriesBottom; i <= oldEntriesTop && pins.isNotEmpty; i++) {
      final _RouteEntry entry = _navigator._history[i];
      if (pins.remove(entry)) {
        final RouteSettings settings = entry.route.settings;
        if (settings is Page<dynamic>) {
          // Claim this page so _updatePages does not schedule it for exit.
          pageKeyToOldEntry.remove(settings.key);
        }
        // Keep it as a present route; do not run an exit transition.
        entry.currentState = _RouteLifecycle.idle;
        entry._isWaitingForExitingDecision = false;
        // Use only entries that were below this one in the old history. A
        // matched entry above it must not move the retained route to the top.
        final int insertAt = newHistory.where(oldEntriesBelow.contains).length;
        newHistory.insert(insertAt, entry);
      }
      oldEntriesBelow.add(entry);
    }
    for (final leftover in pins) {
      debugPrint(
        'Warning: Split-view preserved page "${leftover.route.settings.name}" was identified '
        'but not found in the old history during _updatePages. '
        'This may indicate an unexpected state transition.',
      );
    }
  }

  /// Entries omitted from [Navigator.pages] that split view still needs and
  /// that are not already in [newHistory].
  ///
  /// This can include the home entry and, in navigation mode, the source of
  /// a page pair whose right-pane route is still declared.
  List<_RouteEntry> _entriesToPinForPageUpdate(List<_RouteEntry> newHistory) {
    final declaredNames = <String?>{
      for (final Page<dynamic> page in _navigator.widget.pages) page.name,
    };
    final String? homeName = getHomePageNameIfReady();
    final _RouteEntry? home = homeName == null ? null : _cachedHomePageEntry;
    final pins = <_RouteEntry>[];

    if (home != null && !declaredNames.contains(homeName) && !newHistory.contains(home)) {
      pins.add(home);
    }

    final _RouteEntry? anchor = _pagePairAnchorForPageUpdate();
    if (anchor == null || pins.contains(anchor) || newHistory.contains(anchor)) {
      return pins;
    }
    final String? anchorName = anchor.route.settings.name;
    if (anchorName != null && declaredNames.contains(anchorName)) {
      return pins;
    }

    // Keep the source only while a named page other than home or the source
    // remains declared for the right pane. Home is the left pane before it is
    // ready as well, so it is excluded regardless of readiness.
    final String? leftPaneName = homeName ?? SplitViewManager().realHomePage;
    final bool rightPaneStillDeclared = _navigator.widget.pages.any((Page<dynamic> page) {
      return page.name != null && page.name != leftPaneName && page.name != anchorName;
    });
    if (rightPaneStillDeclared) {
      pins.add(anchor);
    } else {
      _clearSplitPins();
    }
    return pins;
  }

  /// Captures the non-popup history. With [future], includes only entries
  /// that will remain after the pending update, excluding exiting routes.
  _NonPopupPages _nonPopupPages({required bool future}) {
    final stack = <_RouteEntry>[];
    final basePages = <_RouteEntry>[];
    for (final _RouteEntry e in _navigator._history) {
      if ((future ? e.willBePresent : e.isPresent) && e.route is! PopupRoute) {
        stack.add(e);
        if (!isTransPage(e)) {
          basePages.add(e);
        }
      }
    }
    return (stack: stack, basePages: basePages);
  }

  /// Present non-popup pages, oldest first.
  List<_RouteEntry> presentPages() => _nonPopupPages(future: false).stack;

  /// Whether [entry] is a right-pane-only route configured in `transPages`.
  bool isTransPage(_RouteEntry entry) {
    return SplitViewConfig().isTransPageName(entry.route.settings.name);
  }

  /// Whether a configured pair matches [fromName] and [toName].
  ///
  /// The source name must match exactly. The target name can match exactly
  /// or through `*`. Unnamed and fullscreen routes do not form a pair.
  bool matchesPagePair(String? fromName, String? toName) {
    return SplitViewConfig().matchesPagePair(fromName, toName);
  }

  /// Selects the left pane when there is no retained entry.
  ///
  /// If the top route is in `transPages`, uses the most recent base page.
  /// Otherwise uses the base page below the top, or the only base page.
  _RouteEntry? _shoppingLeftFromStack(_NonPopupPages snap) {
    final List<_RouteEntry> basePages = snap.basePages;
    if (basePages.isEmpty) {
      return null;
    }
    if (snap.stack.isNotEmpty && isTransPage(snap.stack.last)) {
      return basePages.last;
    }
    if (basePages.length == 1) {
      return basePages.first;
    }
    return basePages[basePages.length - 2];
  }

  /// Clears routes above [pin], leaving [pin] in the history.
  ///
  /// A regular push pops the old pages and leaves popups in place.
  /// A replacement completes entries above [pin] except the current top,
  /// which the navigator completes.
  void _clearStackAbovePin(_RouteEntry pin, {required bool replacing}) {
    assert(!_navigator._debugLocked);
    final List<_RouteEntry> stack = _navigator._history.toList();
    final int pinIndex = stack.indexOf(pin);
    if (pinIndex < 0) {
      return;
    }

    // Collect the current right pane from the top down. Replacement also
    // includes popups so they are not buried under the new page.
    final rightStack = <_RouteEntry>[];
    for (int i = stack.length - 1; i > pinIndex; i--) {
      final _RouteEntry entry = stack[i];
      if (!entry.isPresent) {
        continue;
      }
      if (!replacing && entry.route is PopupRoute) {
        continue;
      }
      rightStack.add(entry);
    }

    if (replacing) {
      // Leave the current top for Navigator's replacement complete.
      for (final _RouteEntry entry in rightStack.skip(1)) {
        entry.complete<dynamic>(null, isReplaced: false, imperativeRemoval: true);
      }
    } else {
      // Ordinary push pops the old right pane so the new page takes it in
      // the same history commit. Drain local history first: one pop would
      // only dismiss a bottom sheet and leave the page in the stack.
      rightStack.forEach(_popRemovingLocalHistory);
    }
  }

  /// Clears pins when the window no longer qualifies for split view.
  void clearSplitPinsOnSplitViewExit() {
    if (!_isSplitViewActive) {
      _clearSplitPins();
    }
  }
}

/// Overlay lists for one layout: visible left, visible right, and keep-alive
/// (unpainted) former left pages.
typedef _SplitPaneEntries = ({
  List<OverlayEntry> left,
  List<OverlayEntry> right,
  List<OverlayEntry> leftBase,
});

/// Assigns history entries to pane overlays for both routing modes.
extension _SplitViewPolicyPanes on _SplitViewNavigatorPolicy {
  /// Puts every entry on the left until home is ready, so the first frame
  /// and deep links do not drop pages.
  _SplitPaneEntries _allEntriesOnLeft() {
    final left = <OverlayEntry>[];
    final right = <OverlayEntry>[];
    final leftBase = <OverlayEntry>[];
    for (final _RouteEntry entry in _navigator._history) {
      if (entry.route is PopupRoute) {
        _assignPopupRouteEntries(entry.route as PopupRoute, left, right, popupOnLeft: true);
      } else {
        left.addAll(entry.route.overlayEntries);
      }
    }
    return (left: left, right: right, leftBase: leftBase);
  }

  /// Uses the home route or the source of a page pair as the left anchor.
  /// Entries above the anchor go in the right pane.
  _SplitPaneEntries _splitOverlayEntriesNavigation(_RouteEntry? pagePairAnchor) {
    if (!_homePageReady) {
      return _allEntriesOnLeft();
    }
    final _RouteEntry? homePageEntry = _cachedHomePageEntry;
    if (homePageEntry == null) {
      return _allEntriesOnLeft();
    }
    final _RouteEntry pin = (pagePairAnchor != null && pagePairAnchor.isPresent)
        ? pagePairAnchor
        : homePageEntry;
    final List<_RouteEntry> present = presentPages();
    final bool popupOnLeft =
        !_hasDetailEntriesAfterHomePage(pin) && !_related.isShownBesideHomePage(present, pin);
    return _assignPanes(
      pin: pin,
      present: present,
      popupOnLeft: popupOnLeft,
      keepExitingNamedPinOnLeft: true,
    );
  }

  /// Uses [pin] to divide the history between the pane overlays.
  ///
  /// Earlier entries retain their state in a hidden overlay unless assigned
  /// to the right by [transPagesOnRight].
  _SplitPaneEntries _assignPanes({
    required _RouteEntry? pin,
    required List<_RouteEntry> present,
    required bool popupOnLeft,
    bool transPagesOnRight = false,
    bool keepExitingNamedPinOnLeft = false,
  }) {
    final left = <OverlayEntry>[];
    final right = <OverlayEntry>[];
    final leftBase = <OverlayEntry>[];
    final _RouteEntry? related = _related.entry;
    if (related != null) {
      // Keep the related route mounted even when it cannot be shown beside home.
      (_related.isShownBesideHomePage(present, pin) ? right : leftBase).addAll(
        related.route.overlayEntries,
      );
    }
    var pastPin = pin == null;
    // In a collapsed single pane, popups follow the overlay that fills the
    // window instead of staying in a hidden pane.
    final bool placePopupOnLeft = _splitViewVisible ? popupOnLeft : _rightShowsPlaceholder;
    for (final _RouteEntry entry in _navigator._history) {
      if (entry.route is PopupRoute) {
        _assignPopupRouteEntries(
          entry.route as PopupRoute,
          left,
          right,
          popupOnLeft: placePopupOnLeft,
        );
        continue;
      }
      if (!pastPin) {
        if (entry == pin) {
          left.addAll(entry.route.overlayEntries);
          pastPin = true;
        } else if (transPagesOnRight && isTransPage(entry)) {
          // A route in transPages remains on the right regardless of the anchor.
          right.addAll(entry.route.overlayEntries);
        } else {
          leftBase.addAll(entry.route.overlayEntries);
        }
      } else if (entry.route.overlayEntries.isNotEmpty) {
        // Navigation mode keeps an exiting same-named left pin on the left
        // for its secondary transition. Nameless pages are not paired by name.
        if (keepExitingNamedPinOnLeft &&
            pin != null &&
            !_RouteEntry.isPresentPredicate(entry) &&
            pin.route.settings.name != null &&
            entry.route.settings.name == pin.route.settings.name) {
          left.addAll(entry.route.overlayEntries);
        } else {
          right.addAll(entry.route.overlayEntries);
        }
      }
    }
    return (left: left, right: right, leftBase: leftBase);
  }

  /// Assigns the panes in shopping mode, keeping routes listed in
  /// `transPages` in the right overlay.
  _SplitPaneEntries splitOverlayEntriesShopping({
    required _NonPopupPages snapshot,
    required _RouteEntry? visibleLeft,
  }) {
    final List<_RouteEntry> present = snapshot.stack;
    // A popup uses the right pane if that pane has any route to cover.
    final bool rightHasDetail =
        _related.isShownBesideHomePage(present, visibleLeft) ||
        present.length > 1 ||
        present.length != snapshot.basePages.length;
    return _assignPanes(
      pin: visibleLeft,
      present: present,
      popupOnLeft: !rightHasDetail,
      transPagesOnRight: true,
    );
  }
}

/// The window shape that selects a pane layout and its saved divider position.
enum _SplitViewForm { none, square, wide }

/// The background shared by the panes and their cross-pane transitions.
const Color _kSplitViewPaneChrome = Color(0xFFf1f3f5);

/// Supplies window metrics to stable, hidden, and transitioning panes.
///
/// When pane sizing is enabled, the pane's allocated width replaces the
/// window width in [MediaQuery] and, when requested, [View.of].
class _SplitPaneEnvironment {
  const _SplitPaneEnvironment({
    required this.mediaQueryData,
    required this.enableReducedContainerSize,
    required this.windowView,
  });

  final MediaQueryData mediaQueryData;
  final bool enableReducedContainerSize;
  final ui.FlutterView? windowView;

  Widget wrap(double paneWidth, Widget child) {
    // Snap to whole physical pixels before deriving MediaQuery size and the
    // pane view. Dragging and cross-pane transitions then reuse an equal
    // _SplitPaneFlutterView (and equal MediaQuery data) on sub-pixel changes,
    // so View.of and MediaQuery dependents only rebuild when a pane actually
    // crosses a device-pixel boundary.
    final double devicePixelRatio = mediaQueryData.devicePixelRatio;
    final double snappedPaneWidth = devicePixelRatio > 0
        ? (paneWidth * devicePixelRatio).round() / devicePixelRatio
        : paneWidth;
    final MediaQueryData data = mediaQueryData.copyWith(
      size: enableReducedContainerSize ? Size(snappedPaneWidth, mediaQueryData.size.height) : null,
    );
    Widget content = MediaQuery(data: data, child: child);
    if (windowView != null) {
      content = View.wrapScope(
        view: _SplitPaneFlutterView(windowView!, snappedPaneWidth),
        child: content,
      );
    }
    return content;
  }
}

/// The divider's logical width, reserved before allocating pane widths.
const double _kSplitViewDividerWidth = 1;

/// Dimensions of the visible handle and its center mark, in logical pixels.
const double _kSplitViewDragHandleWidth = 12;
const double _kSplitViewDragHandleHeight = 48;
const double _kSplitViewDragHandleItemWidth = 2;
const double _kSplitViewDragHandleItemHeight = 24;

/// The wider hit target makes the divider easier to drag without widening
/// the visible handle.
const double _kSplitViewDragHandleHotzoneWidth = 36;

typedef _SplitPaneGeometry = ({double leftWidth, double rightWidth, double dividerWidth});

/// The left-pane fraction before the divider is dragged in either window form.
const double _kSplitViewDefaultDragLeftFraction = 0.5;

/// Drag-handle background and center-tick colors while pressed.
const Color _kSplitViewDragHandleActiveColor = Color(0x330A59F7);
const Color _kSplitViewDragHandleItemActiveColor = Color(0xFF007DFF);

/// Unpressed handle background and tick, for dark and light brightness.
const Color _kSplitViewDragHandleColorDark = Color(0x3DFFFFFF);
const Color _kSplitViewDragHandleColorLight = Color(0x29000000);
const Color _kSplitViewDragHandleItemColorDark = Color(0x99FFFFFF);
const Color _kSplitViewDragHandleItemColorLight = Color(0x8A000000);

/// Selects the configured divider color for the platform brightness,
/// preserving the alpha channel.
Color _splitViewDividerColor() {
  final Brightness brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
  final int argb = brightness == Brightness.dark
      ? SplitViewConfig().splitDividerColorDark
      : SplitViewConfig().splitDividerColorLight;
  return Color(argb);
}

/// Dragging leaves at least one third of the available width for each pane.
const double _kSplitViewMinDragLeftFraction = 1 / 3;

const double _kSplitViewMaxDragLeftFraction = 2 / 3;

/// Builds and sizes the pane overlays independently of route assignment.
extension _SplitViewPolicyLayout on _SplitViewNavigatorPolicy {
  Widget _buildPlaceholder(BuildContext context) {
    if (!SplitViewConfig().disablePlaceholder) {
      final SplitViewPlaceholderBuilder? builder = SplitViewManager().placeholderBuilder;
      if (builder != null) {
        return builder(context);
      }
    }
    return const ColoredBox(color: _kSplitViewPaneChrome);
  }

  Widget _buildSplitViewOverlay() {
    // OverlayState needs initialEntries only on first create. Later pages
    // are rearranged by the policy.
    final bool needsInitialEntries =
        _navigator.overlay == null || _rightOverlay == null || _leftBaseOverlay == null;
    final _SplitPaneEntries? initialEntries = needsInitialEntries ? _splitOverlayEntries() : null;

    final bool rightShowsPlaceholder =
        _rightShowsPlaceholder &&
        !_related.isShownBesideHomePage(presentPages(), _targetVisibleLeft());
    // When collapsed, the overlay holding the active page fills the window.
    final bool leftVisible = _splitViewVisible || rightShowsPlaceholder;
    final bool rightVisible = _splitViewVisible || !rightShowsPlaceholder;

    final bool enableReducedContainerSize =
        _splitViewVisible && SplitViewConfig().enableReducedContainerSize;
    final MediaQueryData ambientMediaQueryData = MediaQuery.of(_navigator.context);
    // Keep the scoped metrics in single-pane mode so descendants also see
    // the restored window width when split view collapses.
    final ui.FlutterView? windowView =
        SplitViewConfig().enableReducedContainerSize && SplitViewConfig().drawableRectHook
        ? View.of(_navigator.context)
        : null;
    // Refresh MediaQuery from the live window width so a system resize does
    // not keep the previous size.
    final MediaQueryData mediaQueryData = windowView != null && windowView.devicePixelRatio > 0
        ? ambientMediaQueryData.copyWith(
            size: Size(
              windowView.physicalSize.width / windowView.devicePixelRatio,
              ambientMediaQueryData.size.height,
            ),
          )
        : ambientMediaQueryData;
    final environment = _SplitPaneEnvironment(
      mediaQueryData: mediaQueryData,
      enableReducedContainerSize: enableReducedContainerSize,
      windowView: windowView,
    );

    final bool showDivider = _splitViewVisible && !SplitViewConfig().disableDivider;
    // The transition uses the starting pane bounds. Prevent divider drags
    // from changing those bounds until it completes.
    final bool canDrag =
        showDivider &&
        SplitViewConfig().isDraggableFor(square: _form == _SplitViewForm.square) &&
        !_conveyor.running;

    return _SplitViewScope(
      child: ListenableBuilder(
        listenable: _dragLeftFraction,
        builder: (BuildContext context, Widget? child) {
          final double rightFraction = _rightPaneFraction();
          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              return _buildSplitViewLayers(
                constraints: constraints,
                rightFraction: rightFraction,
                initialEntries: initialEntries,
                environment: environment,
                leftVisible: leftVisible,
                rightVisible: rightVisible,
                showDivider: showDivider,
                canDrag: canDrag,
              );
            },
          );
        },
      ),
    );
  }

  _SplitPaneGeometry _paneGeometry(
    BoxConstraints constraints,
    double rightFraction,
    bool showDivider,
    double devicePixelRatio,
  ) {
    // The divider owns one slot; remaining width is split on physical pixels
    // so the panes do not leave a one-pixel gap.
    final double dividerWidth = showDivider ? _kSplitViewDividerWidth : 0.0;
    final double stackWidth = constraints.maxWidth;
    final ({double left, double right}) panes = stackWidth.isFinite && stackWidth > 0
        ? _panePixelWidths(stackWidth, rightFraction, dividerWidth, devicePixelRatio)
        : (left: 0.0, right: 0.0);
    // Pane sizes come from the navigator's constraints, not window width
    // times a ratio.
    return (leftWidth: panes.left, rightWidth: panes.right, dividerWidth: dividerWidth);
  }

  Widget _buildSplitViewLayers({
    required BoxConstraints constraints,
    required double rightFraction,
    required _SplitPaneEntries? initialEntries,
    required _SplitPaneEnvironment environment,
    required bool leftVisible,
    required bool rightVisible,
    required bool showDivider,
    required bool canDrag,
  }) {
    final _SplitPaneGeometry geometry = _paneGeometry(
      constraints,
      rightFraction,
      showDivider,
      environment.mediaQueryData.devicePixelRatio,
    );
    return Stack(
      key: _splitStackKey,
      children: <Widget>[
        const Positioned.fill(
          child: IgnorePointer(child: ColoredBox(color: _kSplitViewPaneChrome)),
        ),
        _buildSplitPaneRow(
          geometry: geometry,
          environment: environment,
          initialEntries: initialEntries,
          leftVisible: leftVisible,
          rightVisible: rightVisible,
          showDivider: showDivider,
        ),
        if (canDrag) _buildDividerHandle(geometry.leftWidth, geometry.dividerWidth),
        _buildLeftBaseOverlay(geometry.leftWidth, environment, initialEntries),
        // Block interaction while the transition owns the route overlays.
        if (_conveyor.flyingLayer case final Widget conveyor)
          Positioned.fill(child: AbsorbPointer(child: conveyor)),
      ],
    );
  }

  Widget _buildSplitPaneRow({
    required _SplitPaneGeometry geometry,
    required _SplitPaneEnvironment environment,
    required _SplitPaneEntries? initialEntries,
    required bool leftVisible,
    required bool rightVisible,
    required bool showDivider,
  }) {
    // Panes keep independent GlobalKeys; switching pages only replaces each overlay's content.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: geometry.leftWidth,
          child: environment.wrap(
            geometry.leftWidth,
            _buildOverlayPane(
              paneKey: _leftPaneKey,
              overlayKey: _navigator._overlayKey,
              visible: leftVisible,
              initialEntries: _navigator.overlay == null
                  ? initialEntries!.left
                  : const <OverlayEntry>[],
            ),
          ),
        ),
        if (showDivider) _buildDividerLine(),
        SizedBox(
          width: geometry.rightWidth,
          child: environment.wrap(
            geometry.rightWidth,
            _buildOverlayPane(
              paneKey: _rightPaneKey,
              overlayKey: _rightOverlayKey,
              visible: rightVisible,
              initialEntries: _rightOverlay == null
                  ? initialEntries!.right
                  : const <OverlayEntry>[],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOverlayPane({
    required Key paneKey,
    required GlobalKey<OverlayState> overlayKey,
    required bool visible,
    required List<OverlayEntry> initialEntries,
  }) {
    // Retain the hidden overlay's state across a temporary collapse.
    return KeyedSubtree(
      key: paneKey,
      child: ClipRect(
        child: Visibility(
          visible: visible,
          maintainState: true,
          child: SizedBox(
            width: visible ? null : 0,
            height: visible ? null : 0,
            child: Stack(
              children: <Widget>[
                const Positioned.fill(child: ColoredBox(color: _kSplitViewPaneChrome)),
                Offstage(
                  // Hide transient entries left in this overlay, such as
                  // selection handles, while the route paints in the transition.
                  offstage: _conveyor.running,
                  child: Overlay(
                    key: overlayKey,
                    clipBehavior: _navigator.widget.clipBehavior,
                    initialEntries: initialEntries,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeftBaseOverlay(
    double leftWidth,
    _SplitPaneEnvironment environment,
    _SplitPaneEntries? initialEntries,
  ) {
    // Keep inactive routes mounted without painting them or running their tickers.
    return environment.wrap(
      leftWidth,
      TickerMode(
        enabled: false,
        child: Offstage(
          child: Overlay(
            key: _leftBaseOverlayKey,
            clipBehavior: _navigator.widget.clipBehavior,
            initialEntries: _leftBaseOverlay == null
                ? initialEntries?.leftBase ?? const <OverlayEntry>[]
                : const <OverlayEntry>[],
          ),
        ),
      ),
    );
  }

  /// Converts a horizontal drag into a left-pane fraction and updates only
  /// this window form's drag memory.
  void _onDividerDragUpdate(DragUpdateDetails details) {
    final stackBox = _splitStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || stackBox.size.width <= 0) {
      return;
    }
    final double next = clampDouble(
      _dragLeftFraction.value + details.delta.dx / stackBox.size.width,
      _kSplitViewMinDragLeftFraction,
      _kSplitViewMaxDragLeftFraction,
    );
    _dragLeftFraction.value = next;
  }

  /// Snaps to the nearest `1:2`, `1:1`, or `2:1` on release so both panes
  /// stay usable.
  void _onDividerDragEnd(DragEndDetails details) {
    const snaps = <double>[
      _kSplitViewMinDragLeftFraction,
      _kSplitViewDefaultDragLeftFraction,
      _kSplitViewMaxDragLeftFraction,
    ];
    final double current = _dragLeftFraction.value;
    double best = snaps.first;
    double bestDist = (current - best).abs();
    for (final double snap in snaps.skip(1)) {
      final double dist = (current - snap).abs();
      if (dist < bestDist) {
        best = snap;
        bestDist = dist;
      }
    }
    _dragLeftFraction.value = best;
  }

  Widget _buildDividerLine() {
    // The divider itself is not tappable; the wider handle owns the drag.
    return SizedBox(
      key: const ValueKey<String>('flutter.split_view.divider_line'),
      width: _kSplitViewDividerWidth,
      child: IgnorePointer(child: ColoredBox(color: _splitViewDividerColor())),
    );
  }

  /// Left, right, and divider exactly fill [stackWidth] so separate rounding
  /// cannot drop a pixel column.
  ({double left, double right}) _panePixelWidths(
    double stackWidth,
    double rightFraction,
    double dividerWidth,
    double devicePixelRatio,
  ) {
    // Subtract the divider, floor the right pane to physical pixels, and
    // give the remainder to the left pane.
    final double avail = stackWidth - dividerWidth;
    if (avail <= 0) {
      return (left: 0.0, right: 0.0);
    }
    if (rightFraction <= 0) {
      return (left: avail, right: 0.0);
    }
    if (rightFraction >= 1) {
      return (left: 0.0, right: avail);
    }
    final double right = (avail * rightFraction * devicePixelRatio).floor() / devicePixelRatio;
    return (left: avail - right, right: right);
  }

  Widget _buildDividerHandle(double leftWidth, double dividerWidth) {
    // Center the hit target on the real divider. The bar is thin; the
    // touch area is not.
    return Positioned(
      left: leftWidth + dividerWidth / 2 - _kSplitViewDragHandleHotzoneWidth / 2,
      width: _kSplitViewDragHandleHotzoneWidth,
      top: 0,
      bottom: 0,
      child: _SplitViewDividerHandle(
        onDragUpdate: _onDividerDragUpdate,
        onDragEnd: _onDividerDragEnd,
      ),
    );
  }

  /// Fraction of remaining row width given to the right pane, excluding the
  /// divider.
  double _rightPaneFraction() {
    // In a single pane, 0/1 chooses which pane holds content. In two panes,
    // use the drag fraction or the configured ratio.
    if (!_splitViewVisible) {
      return _rightShowsPlaceholder ? 0.0 : 1.0;
    }
    final square = _form == _SplitViewForm.square;
    if (SplitViewConfig().isDraggableFor(square: square)) {
      final double leftFraction = clampDouble(
        _dragLeftFraction.value,
        _kSplitViewMinDragLeftFraction,
        _kSplitViewMaxDragLeftFraction,
      );
      return 1.0 - leftFraction;
    }
    return SplitViewConfig().rightPaneFractionFor(square: square);
  }
}

/// A divider handle that updates its pressed appearance without rebuilding
/// either pane.
class _SplitViewDividerHandle extends StatefulWidget {
  const _SplitViewDividerHandle({required this.onDragUpdate, required this.onDragEnd});

  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  State<_SplitViewDividerHandle> createState() => _SplitViewDividerHandleState();
}

class _SplitViewDividerHandleState extends State<_SplitViewDividerHandle> {
  bool _pressed = false;

  void _setPressed(bool pressed) {
    if (_pressed == pressed) {
      return;
    }
    setState(() {
      _pressed = pressed;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Paint the idle handle for platform brightness; pressed uses the
    // accent color.
    final dark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    return Center(
      child: Listener(
        onPointerDown: (_) => _setPressed(true),
        onPointerUp: (_) => _setPressed(false),
        onPointerCancel: (_) => _setPressed(false),
        child: GestureDetector(
          key: const ValueKey<String>('flutter.split_view.divider_handle'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: widget.onDragUpdate,
          onHorizontalDragEnd: widget.onDragEnd,
          child: SizedBox(
            width: _kSplitViewDragHandleHotzoneWidth,
            height: _kSplitViewDragHandleHeight,
            child: Center(
              child: SizedBox(
                key: const ValueKey<String>('flutter.split_view.divider_handle_visual'),
                width: _kSplitViewDragHandleWidth,
                height: _kSplitViewDragHandleHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(_kSplitViewDragHandleWidth / 2),
                  child: ColoredBox(
                    color: _pressed
                        ? _kSplitViewDragHandleActiveColor
                        : (dark ? _kSplitViewDragHandleColorDark : _kSplitViewDragHandleColorLight),
                    child: Center(
                      child: SizedBox(
                        key: const ValueKey<String>('flutter.split_view.divider_handle_item'),
                        width: _kSplitViewDragHandleItemWidth,
                        height: _kSplitViewDragHandleItemHeight,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(_kSplitViewDragHandleItemWidth / 2),
                          child: ColoredBox(
                            color: _pressed
                                ? _kSplitViewDragHandleItemActiveColor
                                : (dark
                                      ? _kSplitViewDragHandleItemColorDark
                                      : _kSplitViewDragHandleItemColorLight),
                          ),
                        ),
                      ),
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

/// A [ui.FlutterView] proxy that reports pane width when
/// [SplitViewConfig.drawableRectHook] is enabled.
///
/// Rendering still targets the underlying view. Safe-area and keyboard
/// insets remain in window coordinates.
@immutable
class _SplitPaneFlutterView implements ui.FlutterView {
  _SplitPaneFlutterView(this._view, this.paneWidth)
    : _physicalSize = _view.physicalSize,
      _physicalConstraints = _view.physicalConstraints,
      _devicePixelRatio = _view.devicePixelRatio;

  final ui.FlutterView _view;

  // Snapshot of window size. A window drag notifies width-dependent pages
  // even when the route does not change.
  final Size _physicalSize;
  final ui.ViewConstraints _physicalConstraints;
  final double _devicePixelRatio;

  /// Logical pane width, converted to physical pixels for View callers.
  final double paneWidth;

  @override
  int get viewId => _view.viewId;

  @override
  ui.PlatformDispatcher get platformDispatcher => _view.platformDispatcher;

  @override
  ui.Display get display => _view.display;

  @override
  double get devicePixelRatio => _devicePixelRatio;

  @override
  Size get physicalSize {
    // Change physical width only. Keep window height to match this pane's
    // MediaQuery height.
    return Size(paneWidth * _devicePixelRatio, _physicalSize.height);
  }

  @override
  ui.ViewConstraints get physicalConstraints {
    // Scale finite min/max width with physical width. Height and unbounded
    // constraints stay unchanged.
    final ui.ViewConstraints constraints = _physicalConstraints;
    final double factor = _physicalSize.width > 0
        ? paneWidth * _devicePixelRatio / _physicalSize.width
        : 1.0;
    return ui.ViewConstraints(
      minWidth: constraints.minWidth.isFinite
          ? constraints.minWidth * factor
          : constraints.minWidth,
      maxWidth: constraints.maxWidth.isFinite
          ? constraints.maxWidth * factor
          : constraints.maxWidth,
      minHeight: constraints.minHeight,
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  ui.ViewPadding get viewInsets => _view.viewInsets;

  @override
  ui.ViewPadding get viewPadding => _view.viewPadding;

  @override
  ui.ViewPadding get systemGestureInsets => _view.systemGestureInsets;

  @override
  ui.ViewPadding get padding => _view.padding;

  @override
  ui.GestureSettings get gestureSettings => _view.gestureSettings;

  @override
  List<ui.DisplayFeature> get displayFeatures => _view.displayFeatures;

  @override
  ui.DisplayCornerRadii? get displayCornerRadii => _view.displayCornerRadii;

  @override
  void render(ui.Scene scene, {Size? size}) => _view.render(scene, size: size);

  @override
  void updateSemantics(ui.SemanticsUpdate update) => _view.updateSemantics(update);

  @override
  bool operator ==(Object other) {
    return other is _SplitPaneFlutterView &&
        other._view == _view &&
        other.paneWidth == paneWidth &&
        other._physicalSize == _physicalSize &&
        other._physicalConstraints == _physicalConstraints &&
        other._devicePixelRatio == _devicePixelRatio;
  }

  @override
  int get hashCode =>
      Object.hash(_view, paneWidth, _physicalSize, _physicalConstraints, _devicePixelRatio);

  @override
  String toString() => 'FlutterView(id: $viewId, split pane ${paneWidth}vp)';
}

/// Default conveyor duration. Follows a page's own route transition when
/// it has one.
const Duration _kDefaultConveyorDuration = Duration(milliseconds: 300);

/// Copies a route's overlay entries for a temporary conveyor flight.
List<OverlayEntry> _copyOverlayEntries(Route<dynamic>? route) {
  return List<OverlayEntry>.from(route?.overlayEntries ?? const <OverlayEntry>[]);
}

/// Lifecycle states of entries that a history update is about to install.
const Set<_RouteLifecycle> _installingRouteStates = <_RouteLifecycle>{
  _RouteLifecycle.add,
  _RouteLifecycle.adding,
  _RouteLifecycle.push,
  _RouteLifecycle.pushReplace,
  _RouteLifecycle.replace,
};

/// Snapshot taken at the start of a split-view history flush.
typedef _SplitViewHistoryFlush = ({
  Route<dynamic>? oldLeft,
  Route<dynamic>? oldRight,
  Set<Route<dynamic>>? installingRoutes,
  bool playConveyor,
  bool deferOverlay,
});

/// Animates the two previous pane overlays and one incoming pane overlay.
///
/// Forward (right route moves left):
///
///     [ oldLeft | oldRight ]   newRight off-screen right
///                 ↓
///     oldLeft off-screen left  [ oldRight | newRight ]
///
/// Reverse (left route moves right):
///
///     newLeft off-screen left (under oldLeft)  [ oldLeft | oldRight ]
///                 ↓
///     [ newLeft | oldLeft ]  oldRight off-screen right
class _SplitViewConveyorLayer extends StatelessWidget {
  const _SplitViewConveyorLayer({
    required this.animation,
    required this.leftRect,
    required this.rightRect,
    required this.oldLeftEntries,
    required this.oldRightEntries,
    required this.incomingEntries,
    required this.isForward,
    required this.oldLeftOverlayKey,
    required this.oldRightOverlayKey,
    required this.incomingOverlayKey,
    required this.environment,
  });

  final Animation<double> animation;
  final Rect leftRect;
  final Rect rightRect;
  final List<OverlayEntry> oldLeftEntries;
  final List<OverlayEntry> oldRightEntries;
  final List<OverlayEntry> incomingEntries;

  /// Whether the incoming content enters from the right instead of the left.
  final bool isForward;
  final GlobalKey<OverlayState> oldLeftOverlayKey;
  final GlobalKey<OverlayState> oldRightOverlayKey;
  final GlobalKey<OverlayState> incomingOverlayKey;

  /// Supplies the interpolated pane width to descendants during the transition.
  final _SplitPaneEnvironment environment;

  /// Keeps the same overlay across animation frames while updating its bounds
  /// and the metrics seen by its descendants.
  Widget _flyingPane({
    required List<OverlayEntry> entries,
    required Rect begin,
    required Rect end,
    required GlobalKey<OverlayState> overlayKey,
  }) {
    if (entries.isEmpty) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: animation,
      builder: (BuildContext context, Widget? child) {
        final double t = Curves.easeOutCubic.transform(animation.value);
        final Rect rect = Rect.lerp(begin, end, t)!;
        return Positioned.fromRect(
          rect: rect,
          child: environment.wrap(rect.width, IgnorePointer(child: child)),
        );
      },
      child: Overlay(key: overlayKey, initialEntries: entries),
    );
  }

  @override
  Widget build(BuildContext context) {
    // RTL (and any mirrored pane row) puts the logical left pane on the
    // physical right. Slide each page out through that pane's outer edge.
    final bool mirrored = leftRect.left > rightRect.left;
    final Rect offscreenLeft = leftRect.translate(mirrored ? leftRect.width : -leftRect.width, 0);
    final Rect offscreenRight = rightRect.translate(
      mirrored ? -rightRect.width : rightRect.width,
      0,
    );
    final Rect oldLeftDest = isForward ? offscreenLeft : rightRect;
    final Rect oldRightDest = isForward ? leftRect : offscreenRight;

    return Stack(
      children: <Widget>[
        // In reverse, paint the incoming pane underneath the outgoing panes.
        if (!isForward)
          _flyingPane(
            entries: incomingEntries,
            begin: offscreenLeft,
            end: leftRect,
            overlayKey: incomingOverlayKey,
          ),
        _flyingPane(
          entries: oldLeftEntries,
          begin: leftRect,
          end: oldLeftDest,
          overlayKey: oldLeftOverlayKey,
        ),
        _flyingPane(
          entries: oldRightEntries,
          begin: rightRect,
          end: oldRightDest,
          overlayKey: oldRightOverlayKey,
        ),
        // In the forward direction, the incoming pane covers the old right.
        if (isForward)
          _flyingPane(
            entries: incomingEntries,
            begin: offscreenRight,
            end: rightRect,
            overlayKey: incomingOverlayKey,
          ),
      ],
    );
  }
}

/// Owns the overlay entries and animation for one cross-pane transition.
///
/// Transitions cannot overlap. If the navigation history changes before this
/// one finishes, the pane overlays are updated from the latest history after
/// it releases its entries.
class _SplitViewConveyor {
  AnimationController? _controller;

  /// Flight layer stacked above the split row.
  Widget? flyingLayer;

  /// Whether a first frame is pending or an animation is playing.
  bool get running => _running;
  bool _running = false;

  /// Notifies the policy when the pane overlays can be updated again.
  VoidCallback? _onCompleted;

  /// Temporary overlay key for the old left pane.
  GlobalKey<OverlayState> _oldLeftKey = GlobalKey<OverlayState>();

  /// Temporary overlay key for the old right pane.
  GlobalKey<OverlayState> _oldRightKey = GlobalKey<OverlayState>();

  /// Temporary overlay key for the incoming pane.
  GlobalKey<OverlayState> _incomingKey = GlobalKey<OverlayState>();

  GlobalKey<OverlayState> get oldLeftKey => _oldLeftKey;

  GlobalKey<OverlayState> get oldRightKey => _oldRightKey;

  GlobalKey<OverlayState> get incomingKey => _incomingKey;

  /// Entries leaving the left pane.
  List<OverlayEntry> _oldLeftEntries = <OverlayEntry>[];

  /// Entries leaving the right pane.
  List<OverlayEntry> _oldRightEntries = <OverlayEntry>[];

  /// Incoming right-pane entries for a forward transition, or incoming
  /// left-pane entries for a reverse transition.
  List<OverlayEntry> _incomingEntries = <OverlayEntry>[];

  /// The set of entries in the transition, used to suppress their routes'
  /// stacked animations.
  final Set<OverlayEntry> _flying = <OverlayEntry>{};

  /// Creates the controller on first use. One status listener lasts the
  /// navigator's lifetime.
  AnimationController ensureController(TickerProvider vsync, {required VoidCallback onCompleted}) {
    _onCompleted = onCompleted;
    if (_controller != null) {
      return _controller!;
    }
    final controller = AnimationController(vsync: vsync, duration: _kDefaultConveyorDuration);
    controller.addStatusListener(_onStatus);
    return _controller = controller;
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_running) {
      return;
    }
    _onCompleted?.call();
  }

  /// Whether any of [route]'s overlay entries are in this conveyor flight.
  bool isFlying(Route<dynamic> route) {
    if (!_running || _flying.isEmpty) {
      return false;
    }
    return route.overlayEntries.any(_flying.contains);
  }

  /// Records the entries and allocates new overlay identities for this
  /// transition.
  void begin({
    required List<OverlayEntry> oldLeft,
    required List<OverlayEntry> oldRight,
    required List<OverlayEntry> incoming,
  }) {
    _oldLeftEntries = oldLeft;
    _oldRightEntries = oldRight;
    _incomingEntries = incoming;
    _flying
      ..clear()
      ..addAll(oldLeft)
      ..addAll(oldRight)
      ..addAll(incoming);
    _oldLeftKey = GlobalKey<OverlayState>();
    _oldRightKey = GlobalKey<OverlayState>();
    _incomingKey = GlobalKey<OverlayState>();
    _running = true;
  }

  /// Releases entries from the temporary overlays and resets the animation.
  void complete() {
    releaseEntries();
    _running = false;
    flyingLayer = null;
    _controller?.reset();
  }

  /// Detaches entries so they can be inserted into the pane overlays again.
  void releaseEntries() {
    void release(GlobalKey<OverlayState> key, List<OverlayEntry> entries) {
      final OverlayState? overlay = key.currentState;
      if (overlay == null) {
        return;
      }
      for (final entry in entries) {
        if (overlay.containsEntry(entry)) {
          entry.remove();
        }
      }
    }

    release(_oldLeftKey, _oldLeftEntries);
    release(_oldRightKey, _oldRightEntries);
    release(_incomingKey, _incomingEntries);
    _flying.clear();
    _oldLeftEntries = <OverlayEntry>[];
    _oldRightEntries = <OverlayEntry>[];
    _incomingEntries = <OverlayEntry>[];
  }

  void dispose() {
    // Release entries and the controller even if a flight is still running.
    _running = false;
    releaseEntries();
    _controller?.dispose();
    _controller = null;
    _onCompleted = null;
    flyingLayer = null;
  }
}

/// Coordinates cross-pane transitions and the overlay assignments they defer.
extension _SplitViewPolicyConveyor on _SplitViewNavigatorPolicy {
  /// Whether a cross-pane transition or a mode-specific rule replaces the
  /// route's stacked transition.
  bool suppressesTransitionFor(Route<dynamic> route) {
    if (_conveyor.isFlying(route)) {
      return true;
    }
    // A landscape cover already fills the window. Keep its stacked slide
    // from exposing the previous right page as a fullscreen flash when the
    // cover was pushed from the left (no conveyor to abort).
    if (!_splitViewVisible &&
        _isSplitViewActive &&
        SplitViewManager().isForcedLandscape &&
        route is! PopupRoute &&
        identical(
          route,
          _navigator._lastRouteEntryWhereOrNull(_RouteEntry.isPresentPredicate)?.route,
        )) {
      return true;
    }
    return _suppressesPaneStackedTransition(route);
  }

  /// The routes that will occupy the panes after pending history changes.
  ///
  /// If the top route is in the left pane, the right pane can only report
  /// a related route or null. A placeholder is not a route. Until home is
  /// ready, only the top route of the single left-pane stack is reported.
  ({Route<dynamic>? left, Route<dynamic>? right}) _targetVisibleRoutes() {
    final _NonPopupPages snapshot = _nonPopupPages(future: true);
    final List<_RouteEntry> pages = snapshot.stack;
    if (!_homePageReady) {
      // Every route shares the left overlay until home is ready, so only the
      // top route is visible and nothing occupies the right pane.
      return (left: pages.lastOrNull?.route, right: null);
    }
    final _RouteEntry? leftEntry = _targetVisibleLeft(snapshot: snapshot);
    _RouteEntry? rightEntry = pages.isEmpty ? null : pages.last;
    if (identical(rightEntry, leftEntry)) {
      rightEntry = null;
    }
    final Route<dynamic>? rightRoute =
        rightEntry?.route ??
        (_related.isShownBesideHomePage(pages, leftEntry) ? _related.route : null);
    return (left: leftEntry?.route, right: rightRoute);
  }

  bool willPlayConveyor(Route<dynamic>? oldLeft, Route<dynamic>? oldRight) {
    if (_conveyorSuppressed || !_splitViewVisible || !_homePageReady) {
      return false;
    }
    // The destination can require fullscreen before the shared state reflects it.
    final _RouteEntry? top = _navigator._lastRouteEntryWhereOrNull(
      _RouteEntry.willBePresentPredicate,
    );
    if (SplitViewConfig().isForceFullscreenRoute(top?.route.settings.name)) {
      return false;
    }
    // Apply the destination layout directly when animations are disabled.
    if (MediaQuery.maybeOf(_navigator.context)?.disableAnimations ?? false) {
      return false;
    }
    final ({Route<dynamic>? left, Route<dynamic>? right}) next = _targetVisibleRoutes();
    return _shouldPlayConveyor(
      oldLeft: oldLeft,
      oldRight: oldRight,
      newLeft: next.left,
      newRight: next.right,
    );
  }

  void refreshVisibleRoutes() {
    if (_conveyor.running) {
      return;
    }
    if (!_splitViewVisible) {
      // Pane assignments are only published while both panes are visible.
      _visibleLeftRoute = null;
      _visibleRightRoute = null;
      _traceVisibleRoutesIfChanged();
      _publishVisibleRoutesAfterNavigation();
      return;
    }
    final ({Route<dynamic>? left, Route<dynamic>? right}) next = _targetVisibleRoutes();
    _visibleLeftRoute = next.left;
    _visibleRightRoute = next.right;
    _traceVisibleRoutesIfChanged();
    _publishVisibleRoutesAfterNavigation();
    _syncPaneFocusTraversal();
  }

  /// Updates focus traversal in both panes, including routes that do not
  /// rebuild when a popup opens or closes.
  void _syncPaneFocusTraversal() {
    void sync(Route<dynamic>? route) {
      if (route is ModalRoute<dynamic>) {
        route.applySplitViewSkipTraversal();
      }
    }

    sync(_visibleLeftRoute);
    sync(_visibleRightRoute);
    // The related host may be parked in the keep-alive overlay, which is not
    // a visible pane route. Keep its skip-traversal flag in sync.
    sync(_related.route);
  }

  /// Uses the incoming right route's enter duration or the outgoing right
  /// route's exit duration, falling back when no positive duration is defined.
  Duration _conveyorDuration({required bool isForward, required Route<dynamic>? oldRight}) {
    final Route<dynamic>? driving = isForward ? _visibleRightRoute : oldRight;
    if (driving is! TransitionRoute<dynamic>) {
      return _kDefaultConveyorDuration;
    }
    final Duration duration = isForward
        ? driving.transitionDuration
        : driving.reverseTransitionDuration;
    if (duration > Duration.zero) {
      return duration;
    }
    return _kDefaultConveyorDuration;
  }

  /// The pane bounds in the split [Stack]'s coordinates, or null when the
  /// pane bounds are unavailable.
  ({Rect left, Rect right})? _measureConveyorPaneRects() {
    // Use the laid-out widths, which can differ from the configured ratio.
    final leftBox = _leftPaneKey.currentContext?.findRenderObject() as RenderBox?;
    final rightBox = _rightPaneKey.currentContext?.findRenderObject() as RenderBox?;
    final stackBox = _splitStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (leftBox == null ||
        rightBox == null ||
        stackBox == null ||
        leftBox.size.isEmpty ||
        rightBox.size.isEmpty) {
      return null;
    }
    Rect toStack(RenderBox pane) {
      final Offset topLeft = stackBox.globalToLocal(pane.localToGlobal(Offset.zero));
      return topLeft & pane.size;
    }

    return (left: toStack(leftBox), right: toStack(rightBox));
  }

  /// Detaches each distinct entry before it moves to a temporary overlay.
  void _detachEntriesFromSplitOverlays(Iterable<OverlayEntry> entries) {
    for (final entry in Set<OverlayEntry>.of(entries)) {
      if (entry.isInserted) {
        entry.remove();
      }
    }
  }

  /// Disables per-page flights during a batch pop. Rearranges from the
  /// final history after the outermost [action] returns.
  void _suppressConveyorWhile(VoidCallback action) {
    final bool wasSuppressed = _conveyorSuppressed;
    _conveyorSuppressed = true;
    try {
      action();
    } finally {
      _conveyorSuppressed = wasSuppressed;
      if (!wasSuppressed && !_conveyor.running) {
        rearrangeSplitOverlays();
      }
    }
  }

  /// Moves routes between panes using temporary overlays. When [isForward]
  /// is true, the incoming pane enters from the right; otherwise, from the
  /// left.
  void playConveyor({
    required Route<dynamic>? oldLeft,
    required Route<dynamic>? oldRight,
    required bool isForward,
  }) {
    // Finalizing a route can update history before the transition completes.
    if (_conveyor.running) {
      return;
    }

    final ({Rect left, Rect right})? panes = _measureConveyorPaneRects();
    if (panes == null) {
      assert(splitViewDebug(() => 'Conveyor.Skipped reason=panesNotLaidOut'));
      rearrangeSplitOverlays();
      return;
    }

    refreshVisibleRoutes();
    // When a new pair forms, the previous right-pane snapshot may still
    // contain the related route. Animate the pair's source from right to
    // left instead of moving that stale entry.
    final Route<dynamic>? flyingOldRight =
        isForward &&
            _visibleLeftRoute != null &&
            !identical(oldRight, _visibleLeftRoute) &&
            !identical(oldLeft, _visibleLeftRoute)
        ? _visibleLeftRoute
        : oldRight;
    final List<OverlayEntry> oldLeftEntries = _copyOverlayEntries(oldLeft);
    final List<OverlayEntry> oldRightEntries = _copyOverlayEntries(flyingOldRight);
    // Forward incoming enters from the right; reverse incoming from the left.
    final List<OverlayEntry> incomingEntries = _copyOverlayEntries(
      isForward ? _visibleRightRoute : _visibleLeftRoute,
    );

    _detachEntriesFromSplitOverlays(<OverlayEntry>[
      ...oldLeftEntries,
      ...oldRightEntries,
      ...incomingEntries,
    ]);
    assert(
      splitViewDebug(
        () =>
            'Conveyor.Started forward=$isForward '
            'oldLeft=${_SplitViewNavigatorPolicy._routeLabel(oldLeft)} '
            'oldRight=${_SplitViewNavigatorPolicy._routeLabel(flyingOldRight)} '
            'newLeft=${_SplitViewNavigatorPolicy._routeLabel(_visibleLeftRoute)} '
            'newRight=${_SplitViewNavigatorPolicy._routeLabel(_visibleRightRoute)}',
      ),
    );
    _conveyor.begin(oldLeft: oldLeftEntries, oldRight: oldRightEntries, incoming: incomingEntries);

    final AnimationController controller = _conveyor.ensureController(
      _navigator,
      onCompleted: _onConveyorCompleted,
    );
    controller.duration = _conveyorDuration(isForward: isForward, oldRight: oldRight);
    final config = SplitViewConfig();
    final Widget flyingLayer = _SplitViewConveyorLayer(
      animation: controller,
      leftRect: panes.left,
      rightRect: panes.right,
      oldLeftEntries: oldLeftEntries,
      oldRightEntries: oldRightEntries,
      incomingEntries: incomingEntries,
      isForward: isForward,
      oldLeftOverlayKey: _conveyor.oldLeftKey,
      oldRightOverlayKey: _conveyor.oldRightKey,
      incomingOverlayKey: _conveyor.incomingKey,
      environment: _SplitPaneEnvironment(
        mediaQueryData: MediaQuery.of(_navigator.context),
        enableReducedContainerSize: config.enableReducedContainerSize,
        windowView: config.enableReducedContainerSize && config.drawableRectHook
            ? View.of(_navigator.context)
            : null,
      ),
    );
    _conveyor.flyingLayer = flyingLayer;
    _rebuildForSplitView();
    // Lay out the temporary overlays at progress zero before starting the
    // controller, so a slow first build does not skip the beginning.
    SchedulerBinding.instance.addPostFrameCallback((Duration _) {
      if (!_conveyor.running || !identical(_conveyor.flyingLayer, flyingLayer)) {
        return;
      }
      controller.forward(from: 0);
    }, debugLabel: '_SplitViewNavigatorPolicy.startConveyor');
  }

  /// Releases the temporary overlays and assigns entries to the panes for
  /// the latest history.
  void _onConveyorCompleted() {
    _conveyor.complete();
    rearrangeSplitOverlays();
    _rebuildForSplitView();
    assert(
      splitViewDebug(
        () =>
            'Conveyor.Completed '
            'leftTop=${_SplitViewNavigatorPolicy._routeLabel(_visibleLeftRoute)} '
            'rightTop=${_SplitViewNavigatorPolicy._routeLabel(_visibleRightRoute)}',
      ),
    );
  }
}
