// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

// ignore_for_file: use_setters_to_change_properties

import 'dart:convert';

import 'package:flutter/foundation.dart';
import '../services/split_view_config_loader.dart';
import 'split_view_debug.dart';

/// Controls the split-view layout and route placement within the app.
///
/// On OpenHarmony, the embedder loads `split_config.json` at startup. Its
/// `splitOptions` object can contain the following settings, for example:
///
/// ```json
/// {
///   "enableWideWindowSplit": true,
///   "enableSquareWindowSplit": true,
///   "mode": 1,
///   "homePage": "/home",
///   "relatedPage": "/related",
///   "transPages": ["/transaction"],
///   "pagePairs": [{"from": "/detail", "to": "/editor"}],
///   "fullScreenPages": ["/fullscreen"],
///   "enableReducedContainerSize": true,
///   "supportLandscapeFullscreen": true,
///   "disablePlaceholder": true,
///   "disableDivider": false,
///   "wideSplit": {"ratio": "2 | 1"},
///   "squareSplit": {"isDraggable": true},
///   "splitDividerColor": {"light": "#FFFFFFFF", "dark": "#FF000000"},
///   "drawableRectHook": true,
///   "enableInSplitScreen": true
/// }
/// ```
///
/// `mode` selects which routing rules are applied. In navigation mode (`1`,
/// the default), `pagePairs` specifies which source routes remain on the left
/// when a matching target opens on the right. In shopping mode (`0`),
/// `transPages` lists routes that open on the right without advancing the left
/// pane. Rules for the other mode are ignored. Related pages and layout
/// settings apply to both modes.
@internal
class SplitViewConfig {
  /// Returns the singleton [SplitViewConfig] instance.
  factory SplitViewConfig() => _instance;

  SplitViewConfig._internal();
  static final SplitViewConfig _instance = SplitViewConfig._internal();

  /// Wide window split switch, default false.
  bool _enableWideWindowSplit = false;

  /// Square window split switch, default false.
  bool _enableSquareWindowSplit = false;

  /// Home page route name. If not specified, first page is the home page.
  String? _homePage;

  /// Pages that need fullscreen display.
  List<String> _fullScreenPages = <String>[];

  /// Component width based on half screen width, default true.
  bool _enableReducedContainerSize = true;

  /// Fullscreen on landscape orientation request, default true.
  bool _supportLandscapeFullscreen = true;

  /// Placeholder icon data (base64 encoded), displayed in split start page.
  String? _placeholderIconData;
  Uint8List? _placeholderIconBytes;
  bool _bytesDecoded = false;

  _SplitViewMode _mode = _SplitViewMode.navigation;

  String? _relatedPage;

  Set<String> _transPageSet = <String>{};

  Map<String, List<_SplitViewPagePair>> _pagePairsByFrom = <String, List<_SplitViewPagePair>>{};

  bool _disablePlaceholder = false;

  bool _disableDivider = false;

  _SplitViewFormStyle _wideSplit = _SplitViewFormStyle.defaults;

  _SplitViewFormStyle _squareSplit = _SplitViewFormStyle.defaults;

  int _splitDividerColorLight = _defaultDividerColor;

  int _splitDividerColorDark = _defaultDividerColor;

  bool _drawableRectHook = false;

  bool _enableInSplitScreen = false;

  /// Whether wide window split is enabled.
  bool get enableWideWindowSplit => _enableWideWindowSplit;

  /// Whether square window split is enabled.
  bool get enableSquareWindowSplit => _enableSquareWindowSplit;

  /// Whether any split mode is enabled.
  bool get isEnabled => _enableWideWindowSplit || _enableSquareWindowSplit;

  /// Home page route name, or null to use the first page.
  String? get homePage => _homePage;

  /// Route names that must display fullscreen.
  List<String> get fullScreenPages => _fullScreenPages;

  /// Whether container width is reduced to half screen.
  bool get enableReducedContainerSize => _enableReducedContainerSize;

  /// Whether fullscreen is allowed for landscape orientation.
  bool get supportLandscapeFullscreen => _supportLandscapeFullscreen;

  /// Placeholder icon data (base64), or null.
  String? get placeholderIconData => _placeholderIconData;

  /// Whether `mode` is shopping (`0`). Defaults to false (navigation).
  @internal
  bool get isShoppingMode => _mode == _SplitViewMode.shopping;

  /// The route name to show beside [homePage] when no other page occupies the
  /// right pane, or null to leave it unset.
  ///
  /// In either mode, the navigator owns the related route without adding it
  /// to the navigation history. See `Navigator.onGenerateRoute`.
  @internal
  String? get relatedPage => _relatedPage;

  /// Whether to leave the right pane empty instead of showing a placeholder
  /// when it has no route. Does not hide the [relatedPage].
  @internal
  bool get disablePlaceholder => _disablePlaceholder;

  /// Whether to hide the divider between panes.
  @internal
  bool get disableDivider => _disableDivider;

  /// Whether the divider can be dragged for a wide or near-square window.
  @internal
  bool isDraggableFor({required bool square}) {
    return (square ? _squareSplit : _wideSplit).isDraggable;
  }

  /// Right-pane fraction of remaining row width for a wide or near-square window.
  @internal
  double rightPaneFractionFor({required bool square}) {
    final _SplitViewFormStyle style = square ? _squareSplit : _wideSplit;
    return style.ratio.right / (style.ratio.left + style.ratio.right);
  }

  /// The ARGB divider color in light mode.
  ///
  /// `splitDividerColor.light` accepts `#RRGGBB` or `#AARRGGBB`. An omitted or
  /// invalid color uses a translucent black, independently of the dark color.
  @internal
  int get splitDividerColorLight => _splitDividerColorLight;

  /// The ARGB divider color in dark mode.
  ///
  /// `splitDividerColor.dark` uses the same format and fallback as
  /// [splitDividerColorLight].
  @internal
  int get splitDividerColorDark => _splitDividerColorDark;

  /// Whether panes report their own metrics through `View.of` instead of the
  /// enclosing window's metrics.
  ///
  /// Applies only when [enableReducedContainerSize] is true. Defaults to false.
  @internal
  bool get drawableRectHook => _drawableRectHook;

  /// Whether the app may show both panes while its window is in system
  /// split-screen.
  ///
  /// The window must still satisfy the split-view size requirements. Defaults
  /// to false.
  @internal
  bool get enableInSplitScreen => _enableInSplitScreen;

  /// Decoded placeholder icon bytes, lazily decoded on first access.
  Uint8List? get placeholderIconBytes {
    if (!_bytesDecoded) {
      _bytesDecoded = true;
      if (_placeholderIconData != null && _placeholderIconData!.isNotEmpty) {
        try {
          _placeholderIconBytes = base64Decode(_placeholderIconData!);
        } catch (e) {
          debugPrint('SplitViewConfig: Failed to decode placeholder icon: $e');
          _placeholderIconBytes = null;
        }
      }
    }
    return _placeholderIconBytes;
  }

  /// Sets the placeholder icon data (base64 encoded string).
  void setPlaceholderIconData(String? data) {
    _placeholderIconData = data;
    _bytesDecoded = false;
    _placeholderIconBytes = null;
  }

  /// Applies configuration received by [SplitViewConfigLoader].
  ///
  /// Does nothing if there is no pending configuration. Otherwise, applies
  /// the same defaults as [_parseMap] and clears the loader's raw map.
  void parseConfigSync() {
    final Map<String, dynamic>? config = SplitViewConfigLoader().getRawConfig();

    if (config == null) {
      return;
    }

    _parseMap(config);

    SplitViewConfigLoader().clearRawConfig();
  }

  /// Applies a decoded `splitOptions` map.
  ///
  /// Missing or invalid values fall back to the defaults for each option.
  void _parseMap(Map<String, dynamic> config) {
    // Type-safe parsing for boolean fields
    _enableWideWindowSplit =
        (config['enableWideWindowSplit'] is bool) && config['enableWideWindowSplit'] as bool;
    _enableSquareWindowSplit =
        (config['enableSquareWindowSplit'] is bool) && config['enableSquareWindowSplit'] as bool;

    // Type-safe parsing for string field, treat empty string as null
    final dynamic homePageValue = config['homePage'];
    if (homePageValue is String && homePageValue.isNotEmpty) {
      _homePage = homePageValue;
    } else {
      _homePage = null;
    }

    // Type-safe parsing for list field with element filtering
    // Also filter out empty strings for consistency
    final dynamic fullScreenPagesValue = config['fullScreenPages'];
    if (fullScreenPagesValue != null && fullScreenPagesValue is List) {
      final List<String> validPages = fullScreenPagesValue
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toList();
      if (validPages.length != fullScreenPagesValue.length) {
        debugPrint(
          'SplitViewConfig: Some fullScreenPages items are not strings or empty and were skipped',
        );
      }
      _fullScreenPages = validPages;
    } else {
      _fullScreenPages = <String>[];
    }

    // Type-safe parsing for remaining boolean fields
    _enableReducedContainerSize =
        config['enableReducedContainerSize'] is! bool ||
        config['enableReducedContainerSize'] as bool;
    _supportLandscapeFullscreen =
        config['supportLandscapeFullscreen'] is! bool ||
        config['supportLandscapeFullscreen'] as bool;

    _mode = _parseMode(config['mode']);
    _relatedPage = _parseRelatedPage(config['relatedPage']);
    // Discard rules from the inactive routing mode, including any rules from
    // an earlier configuration.
    _transPageSet = _mode == _SplitViewMode.shopping
        ? _parseTransPages(config['transPages']).toSet()
        : <String>{};
    _storePagePairs(
      _mode == _SplitViewMode.navigation
          ? _parsePagePairs(config['pagePairs'])
          : const <_SplitViewPagePair>[],
    );
    _disablePlaceholder = _parseBool(config['disablePlaceholder'], fallback: false);
    _disableDivider = _parseBool(config['disableDivider'], fallback: false);
    // The top-level isDraggable is the fallback for each window form.
    final bool fallbackDrag = _parseBool(config['isDraggable'], fallback: false);
    _wideSplit = _parseFormStyle(config['wideSplit'], fallbackDrag: fallbackDrag);
    _squareSplit = _parseFormStyle(config['squareSplit'], fallbackDrag: fallbackDrag);
    final ({int light, int dark}) colors = _parseDividerColors(config['splitDividerColor']);
    _splitDividerColorLight = colors.light;
    _splitDividerColorDark = colors.dark;
    _drawableRectHook = _parseBool(config['drawableRectHook'], fallback: false);
    _enableInSplitScreen = _parseBool(config['enableInSplitScreen'], fallback: false);

    final modeLabel = isShoppingMode ? 'shopping' : 'navigation';
    assert(
      splitViewDebug(
        () =>
            'Parsed config: mode=$modeLabel, '
            'enableWideWindowSplit=$_enableWideWindowSplit, '
            'enableSquareWindowSplit=$_enableSquareWindowSplit, '
            'homePage=$_homePage, '
            'relatedPage=$_relatedPage, '
            'fullScreenPages=$_fullScreenPages, '
            'transPages=${_transPageSet.toList()}, '
            'pagePairsFrom=${_pagePairsByFrom.keys.toList()}, '
            'enableReducedContainerSize=$_enableReducedContainerSize, '
            'supportLandscapeFullscreen=$_supportLandscapeFullscreen, '
            'hasPlaceholderIcon=${_placeholderIconData != null}',
      ),
    );
    // Pack switch states and mode into the trace label so they are visible in
    // HiTrace without relying on the arguments mechanism (which the OHOS
    // systrace recorder does not forward). Other details (homePage,
    // fullScreenPages, ...) are logged via splitViewDebug above.
    splitViewTrace(
      'Config.Parsed wide=$_enableWideWindowSplit square=$_enableSquareWindowSplit mode=$modeLabel',
    );
  }

  /// Sets whether wide window split is enabled.
  void setEnableWideWindowSplit(bool enable) {
    _enableWideWindowSplit = enable;
  }

  /// Sets whether square window split is enabled.
  void setEnableSquareWindowSplit(bool enable) {
    _enableSquareWindowSplit = enable;
  }

  /// Sets the home page route name.
  void setHomePage(String? homePage) {
    _homePage = homePage;
  }

  /// Sets the route names that must display fullscreen.
  void setFullScreenPages(List<String> pages) {
    _fullScreenPages = pages;
  }

  /// Check if the specified route needs fullscreen display.
  bool isForceFullscreenRoute(String? routeName) {
    if (routeName == null || routeName.isEmpty) {
      return false;
    }
    return _fullScreenPages.contains(routeName);
  }

  /// Whether [routeName] is listed in `transPages` for shopping mode.
  ///
  /// These routes stay in the right pane and are not candidates for the left.
  @internal
  bool isTransPageName(String? routeName) {
    return _mode == _SplitViewMode.shopping &&
        routeName != null &&
        _transPageSet.contains(routeName);
  }

  /// Whether a navigation-mode `pagePairs` rule matches [fromName] to [toName].
  ///
  /// The source name must match exactly. The target name can match exactly or
  /// through `*`. Unnamed and fullscreen routes do not form a pair.
  @internal
  bool matchesPagePair(String? fromName, String? toName) {
    if (_mode != _SplitViewMode.navigation || fromName == null || toName == null) {
      return false;
    }
    if (isForceFullscreenRoute(fromName) || isForceFullscreenRoute(toName)) {
      return false;
    }
    final List<_SplitViewPagePair>? pairs = _pagePairsByFrom[fromName];
    if (pairs == null) {
      return false;
    }
    return pairs.any((_SplitViewPagePair pair) => pair.to == '*' || pair.to == toName);
  }

  void _storePagePairs(List<_SplitViewPagePair> pairs) {
    final index = <String, List<_SplitViewPagePair>>{};
    for (final pair in pairs) {
      (index[pair.from] ??= <_SplitViewPagePair>[]).add(pair);
    }
    _pagePairsByFrom = index;
  }

  /// Sets whether container width is reduced to half screen.
  void setEnableReducedContainerSize(bool enable) {
    _enableReducedContainerSize = enable;
  }

  /// Sets whether fullscreen is allowed for landscape orientation.
  void setSupportLandscapeFullscreen(bool enable) {
    _supportLandscapeFullscreen = enable;
  }

  /// Resets all configuration to defaults.
  void reset() {
    _enableWideWindowSplit = false;
    _enableSquareWindowSplit = false;
    _homePage = null;
    _fullScreenPages = <String>[];
    _enableReducedContainerSize = true;
    _supportLandscapeFullscreen = true;
    _mode = _SplitViewMode.navigation;
    _relatedPage = null;
    _transPageSet = <String>{};
    _pagePairsByFrom = <String, List<_SplitViewPagePair>>{};
    _disablePlaceholder = false;
    _disableDivider = false;
    _wideSplit = _SplitViewFormStyle.defaults;
    _squareSplit = _SplitViewFormStyle.defaults;
    _splitDividerColorLight = _defaultDividerColor;
    _splitDividerColorDark = _defaultDividerColor;
    _drawableRectHook = false;
    _enableInSplitScreen = false;
    SplitViewConfigLoader().reset();
  }
}

@immutable
class _SplitViewPagePair {
  const _SplitViewPagePair({required this.from, required this.to});

  final String from;
  final String to;
}

@immutable
class _SplitViewRatio {
  const _SplitViewRatio(this.left, this.right);

  static const _SplitViewRatio oneToOne = _SplitViewRatio(1, 1);
  static const _SplitViewRatio oneToTwo = _SplitViewRatio(1, 2);
  static const _SplitViewRatio twoToOne = _SplitViewRatio(2, 1);

  final int left;
  final int right;
}

enum _SplitViewMode { shopping, navigation }

@immutable
class _SplitViewFormStyle {
  const _SplitViewFormStyle({this.ratio = _SplitViewRatio.oneToOne, this.isDraggable = false});

  static const _SplitViewFormStyle defaults = _SplitViewFormStyle();

  final _SplitViewRatio ratio;
  final bool isDraggable;
}

const int _rgbHexLength = 6;
const int _argbHexLength = 8;
const int _opaqueAlphaMask = 0xFF000000;

final RegExp _splitViewRatioPattern = RegExp(r'^\s*(\d+)\s*\|\s*(\d+)\s*$');

const double _minSplitRightFraction = 1 / 3;
const double _maxSplitRightFraction = 2 / 3;

/// Parses two positive integer weights separated by `|`, with optional spaces.
///
/// Invalid ratios fall back to equal panes. A valid ratio is clamped so each
/// pane receives at least one third of the available pane width.
_SplitViewRatio _parseRatio(dynamic value) {
  if (value is! String) {
    return _SplitViewRatio.oneToOne;
  }
  final Match? match = _splitViewRatioPattern.firstMatch(value);
  if (match == null) {
    return _SplitViewRatio.oneToOne;
  }
  final int? left = int.tryParse(match.group(1)!);
  final int? right = int.tryParse(match.group(2)!);
  if (left == null || right == null || left <= 0 || right <= 0) {
    return _SplitViewRatio.oneToOne;
  }
  final double rightFraction = right / (left + right);
  if (rightFraction < _minSplitRightFraction) {
    return _SplitViewRatio.twoToOne;
  }
  if (rightFraction > _maxSplitRightFraction) {
    return _SplitViewRatio.oneToTwo;
  }
  return _SplitViewRatio(left, right);
}

bool _parseBool(dynamic value, {required bool fallback}) {
  return value is bool ? value : fallback;
}

_SplitViewMode _parseMode(dynamic value) {
  if (value == 0) {
    return _SplitViewMode.shopping;
  }
  if (value != null && value != 1) {
    debugPrint('SplitViewConfig: invalid mode $value, using navigation');
  }
  return _SplitViewMode.navigation;
}

String? _parseRelatedPage(dynamic value) {
  if (value is String && value.isNotEmpty) {
    return value;
  }
  if (value != null) {
    debugPrint('SplitViewConfig: invalid relatedPage $value');
  }
  return null;
}

// Ignore invalid entries without discarding valid routes in the same list.
List<String> _parseTransPages(dynamic value) {
  if (value == null) {
    return <String>[];
  }
  if (value is! List) {
    debugPrint('SplitViewConfig: invalid transPages $value');
    return <String>[];
  }
  final pages = <String>[];
  for (final Object? item in value) {
    if (item is String && item.isNotEmpty) {
      pages.add(item);
      continue;
    }
    debugPrint('SplitViewConfig: invalid transPages item $item');
  }
  return pages;
}

// Ignore invalid pairs without discarding valid pairs in the same list.
List<_SplitViewPagePair> _parsePagePairs(dynamic value) {
  if (value == null) {
    return <_SplitViewPagePair>[];
  }
  if (value is! List) {
    debugPrint('SplitViewConfig: invalid pagePairs $value');
    return <_SplitViewPagePair>[];
  }
  final pairs = <_SplitViewPagePair>[];
  for (final Object? item in value) {
    if (item is Map) {
      final Map<dynamic, dynamic> map = item;
      final dynamic from = map['from'];
      final dynamic to = map['to'];
      if (from is String && from.isNotEmpty && to is String && to.isNotEmpty) {
        pairs.add(_SplitViewPagePair(from: from, to: to));
        continue;
      }
    }
    debugPrint('SplitViewConfig: invalid pagePairs item $item');
  }
  return pairs;
}

// An omitted or invalid per-form drag setting inherits the top-level setting.
_SplitViewFormStyle _parseFormStyle(dynamic value, {required bool fallbackDrag}) {
  if (value is! Map) {
    return _SplitViewFormStyle(isDraggable: fallbackDrag);
  }
  final Map<dynamic, dynamic> map = value;
  return _SplitViewFormStyle(
    ratio: _parseRatio(map['ratio']),
    isDraggable: _parseBool(map['isDraggable'], fallback: fallbackDrag),
  );
}

({int light, int dark}) _parseDividerColors(dynamic value) {
  int light = _defaultDividerColor;
  int dark = _defaultDividerColor;
  if (value is Map) {
    light = _parseColor(value['light']) ?? _defaultDividerColor;
    dark = _parseColor(value['dark']) ?? _defaultDividerColor;
  }
  return (light: light, dark: dark);
}

// RGB values are opaque; ARGB values preserve the configured alpha channel.
int? _parseColor(dynamic value) {
  if (value is! String || !value.startsWith('#')) {
    return null;
  }
  final String hex = value.substring(1);
  if (hex.length != _argbHexLength && hex.length != _rgbHexLength) {
    return null;
  }
  final int? parsed = int.tryParse(hex, radix: 16);
  if (parsed == null) {
    return null;
  }
  if (hex.length == _rgbHexLength) {
    return _opaqueAlphaMask | parsed;
  }
  return parsed;
}

const int _defaultDividerColor = 0x33000000;
