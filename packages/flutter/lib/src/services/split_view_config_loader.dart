// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

import '../widgets/split_view_config.dart';
import '../widgets/split_view_debug.dart';
import '../widgets/split_view_manager.dart';
import 'message_codecs.dart';
import 'platform_channel.dart';

/// Receives split-view configuration and window status from OpenHarmony.
///
/// The embedder sends JSON on `flutter/split_view_config_system`. Configuration
/// is applied to the app's split-view options, while the platform window
/// state is stored independently of the configuration.
@internal
class SplitViewConfigLoader {
  /// Returns the singleton [SplitViewConfigLoader] instance.
  factory SplitViewConfigLoader() => _instance;

  SplitViewConfigLoader._internal();
  static final SplitViewConfigLoader _instance = SplitViewConfigLoader._internal();

  static const String _systemChannelName = 'flutter/split_view_config_system';

  Map<String, dynamic>? _rawConfig;

  /// Returns the raw config map received from the platform, or null.
  Map<String, dynamic>? getRawConfig() => _rawConfig;

  static Map<String, dynamic> _extractSplitOptions(Map<String, dynamic> fullConfig) {
    final dynamic splitOptions = fullConfig['splitOptions'];
    if (splitOptions != null && splitOptions is Map) {
      return Map<String, dynamic>.from(splitOptions);
    }
    return fullConfig;
  }

  /// Registers the handler for configuration and window status messages.
  ///
  /// The embedder waits for a configuration reply before sending its cached
  /// window status. This keeps a status message from replacing buffered
  /// configuration before the handler is registered.
  void setupSystemChannel() {
    const channel = BasicMessageChannel<String>(_systemChannelName, StringCodec());
    channel.setMessageHandler((String? message) async {
      if (message != null && message.isNotEmpty) {
        try {
          final fullConfig = jsonDecode(message) as Map<String, dynamic>;
          // Status messages do not change the application's split-view options.
          if (_tryApplyWindowStatus(fullConfig)) {
            return '';
          }
          final Map<String, dynamic> config = _extractSplitOptions(fullConfig);
          _rawConfig = config;

          assert(splitViewDebug(() => 'Received raw config from platform: $config'));
          splitViewTrace('ConfigLoader.Received');

          SplitViewConfig().parseConfigSync();
          final dynamic iconData = fullConfig['placeholderIconData'];
          if (iconData != null && iconData is String) {
            SplitViewConfig().setPlaceholderIconData(iconData);
          }
        } catch (e) {
          developer.log('SystemChannel config parse failed: $e', name: 'SplitViewConfig');
        }
      }
      return '';
    });
  }

  /// Clears the raw config and resets the loader state.
  void reset() {
    _rawConfig = null;
  }

  /// Clears the cached raw config (called after [SplitViewConfig] parses it).
  void clearRawConfig() {
    _rawConfig = null;
  }
}

/// Handles [message] if `windowStatus` is its only key.
///
/// Returns true even if this payload is invalid, so it is not treated as
/// configuration. Returns false for other messages.
bool _tryApplyWindowStatus(Map<String, dynamic> message) {
  if (message.length != 1 || !message.containsKey('windowStatus')) {
    return false;
  }
  final Object? payload = message['windowStatus'];
  if (payload is Map) {
    final Object? value = payload['isSystemSplitScreen'];
    if (value is bool) {
      assert(splitViewDebug(() => 'WindowStatus.Received isSystemSplitScreen=$value'));
      SplitViewManager().setWindowStatus(value);
    }
  }
  return true;
}
