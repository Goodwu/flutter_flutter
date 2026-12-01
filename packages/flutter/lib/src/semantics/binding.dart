// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// @docImport 'package:flutter/widgets.dart';
///
/// @docImport 'semantics.dart';
library;

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' as ui show AccessibilityFeatures, SemanticsActionEvent, SemanticsUpdateBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'debug.dart';
import 'semantics.dart';

export 'dart:ui' show AccessibilityFeatures, SemanticsActionEvent, SemanticsUpdateBuilder;

/// Overrides the OHOS inspector platform check in debug tests only.
@visibleForTesting
bool? debugOhosSemanticsEnabledOverride;

/// Whether OHOS inspector semantics attributes should be collected.
bool get ohosSemanticsEnabled {
  bool enabled = !kIsWeb && Platform.operatingSystem == 'ohos';
  assert(() {
    enabled = debugOhosSemanticsEnabledOverride ?? enabled;
    return true;
  }());
  return enabled;
}

// The most the engine accepts in one sidecar message, over which it drops it
// whole (`kInspectorSidecarMaxBytes` and `kInspectorSidecarMaxNodes` there).
const int _kOhosSidecarMaxBytes = 1024 * 1024;
const int _kOhosSidecarMaxNodes = 10000;

// Room left in a message for its envelope, a few dozen bytes.
const int _kOhosMessageOverhead = 1024;

const JsonEncoder _ohosJson = JsonEncoder();

ByteData? _ohosMessage(int viewId, SemanticsOwner owner, int sequence, List<String> nodes) {
  return const StringCodec().encodeMessage(
    '{"version":1,"viewId":$viewId,"epoch":${owner.ohosSemanticsEpoch},'
    '"sequence":$sequence,"nodes":[${nodes.join(',')}]}',
  );
}

void _ohosSend(ByteData? bytes) {
  ServicesBinding.instance.defaultBinaryMessenger
      .send('flutter/ohos_inspector_sidecar_experiment', bytes)
      ?.ignore();
}

// The rect as [left, top, right, bottom]; null when unknown, and empty when
// not finite, which would make the engine reject the whole message.
List<double>? _ohosRect(Rect? rect) {
  if (rect == null) {
    return null;
  }
  if (!rect.isFinite) {
    return const <double>[0, 0, 0, 0];
  }
  return <double>[rect.left, rect.top, rect.right, rect.bottom];
}

final RegExp _ohosSurrogatePattern = RegExp(r'[\uD800-\uDFFF]');

// Replaces unpaired UTF-16 surrogates, which the engine's JSON parser rejects,
// with U+FFFD so that one broken run cannot drop the whole message.
String _ohosSanitizedText(String text) {
  if (!text.contains(_ohosSurrogatePattern)) {
    return text;
  }
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final int unit = text.codeUnitAt(i);
    if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length) {
      final int next = text.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        buffer.writeCharCode(unit);
        buffer.writeCharCode(next);
        i += 1;
        continue;
      }
    }
    buffer.writeCharCode(unit >= 0xD800 && unit <= 0xDFFF ? 0xFFFD : unit);
  }
  return buffer.toString();
}

// Whether one of the ancestors of [node] is in [updated], the attributes of
// the semantics update being sent.
bool _ohosAncestorUpdated(SemanticsNode node, Map<int, OhosSemanticsAttributes>? updated) {
  if (updated == null || updated.isEmpty) {
    return false;
  }
  for (SemanticsNode? ancestor = node.parent; ancestor != null; ancestor = ancestor.parent) {
    if (updated.containsKey(ancestor.id)) {
      return true;
    }
  }
  return false;
}

// The nodes the engine was last told of with runs, which [nodes] may grow by.
// The engine moves a node with the transforms of its ancestors, but not the
// rects of the runs it reports: a node that is not in the message while an
// ancestor of it is gets sent again with the rects of now.
Set<SemanticsNode> _ohosRunsSent(
  SemanticsOwner owner,
  Map<int, OhosSemanticsAttributes> nodes,
  Map<int, OhosSemanticsAttributes>? updated,
) {
  final sent = <SemanticsNode>{};
  for (final SemanticsNode node in owner.ohosNodesWithRuns) {
    if (!identical(node.owner, owner)) {
      continue;
    }
    if (nodes.containsKey(node.id)) {
      // Sent for another reason: what this message says about the runs counts.
      if (nodes[node.id]!.textSpans != null) {
        sent.add(node);
      }
      continue;
    }
    // The engine still has the runs the node was sent with.
    sent.add(node);
    if (_ohosAncestorUpdated(node, updated)) {
      final OhosSemanticsAttributes again = ohosAttributesOf(node.getSemanticsData());
      nodes[node.id] = again;
      if (again.textSpans == null) {
        sent.remove(node);
      }
    }
  }
  return sent;
}

/// The glue between the semantics layer and the Flutter engine.
mixin SemanticsBinding on BindingBase {
  @override
  void initInstances() {
    super.initInstances();
    _instance = this;
    _accessibilityFeatures = platformDispatcher.accessibilityFeatures;
    platformDispatcher
      ..onSemanticsEnabledChanged = _handleSemanticsEnabledChanged
      ..onSemanticsActionEvent = _handleSemanticsActionEvent
      ..onAccessibilityFeaturesChanged = () {
        // TODO(chunhtai): Web should not notify accessibility feature changes during updateSemantics
        // https://github.com/flutter/flutter/issues/158399
        if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
          SchedulerBinding.instance.addPostFrameCallback((Duration duration) {
            handleAccessibilityFeaturesChanged();
          }, debugLabel: 'SemanticsBinding.handleAccessibilityFeaturesChanged');
        } else {
          handleAccessibilityFeaturesChanged();
        }
      };
    _handleSemanticsEnabledChanged();
    addSemanticsEnabledListener(_handleFrameworkSemanticsEnabledChanged);
    // Ensure the initial value is set.
    if (semanticsEnabled) {
      _handleFrameworkSemanticsEnabledChanged();
    }
  }

  /// The current [SemanticsBinding], if one has been created.
  ///
  /// Provides access to the features exposed by this mixin. The binding must
  /// be initialized before using this getter; this is typically done by calling
  /// [runApp] or [WidgetsFlutterBinding.ensureInitialized].
  static SemanticsBinding get instance => BindingBase.checkInstance(_instance);
  static SemanticsBinding? _instance;

  /// Experimental observer for OHOS semantics attribute updates: the attributes
  /// of the nodes updated by one semantics update, Inspector boxes attached.
  @internal
  void Function(int viewId, Map<int, OhosSemanticsAttributes> nodes)? onOhosSemanticsAttributes;

  /// Sends the attributes of a semantics update, with the Inspector [extras]
  /// collected for [owner], without affecting that update. A node that only
  /// has boxes keeps its current attributes, and one that had boxes in the
  /// last message and has none left is sent again, so that the engine drops
  /// the synthetic nodes it added for them.
  @internal
  void sendOhosSemanticsAttributes(int viewId, SemanticsOwner owner, OhosInspectorExtras extras) {
    // Whatever changed in the boxes so far goes out with this message.
    owner.ohosExtrasDirty = false;
    owner.ohosTreeRebuilt = false;
    owner.ohosBoxCount = extras.boxes.length;
    owner.ohosViewId = viewId;
    final Map<int, OhosSemanticsAttributes>? updated = owner.ohosSemanticsAttributes;
    final Map<int, OhosSemanticsAttributes> nodes = {if (updated != null) ...updated};
    final boxed = <SemanticsNode>{};
    for (final OhosInspectorBox box in extras.boxes) {
      final OhosSemanticsAttributes attributes =
          nodes[box.node.id] ?? ohosAttributesOf(box.node.getSemanticsData());
      nodes[box.node.id] = (
        fontSize: attributes.fontSize,
        // A node that stands for a decoration shows its color, not the one
        // the tree gave a box below it.
        backgroundColor: extras.backgrounds[box.node] ?? attributes.backgroundColor,
        textSpans: attributes.textSpans,
        isTextSpan: attributes.isTextSpan,
        scrollable: attributes.scrollable,
        boxes: <OhosInspectorBox>[...?attributes.boxes, box].take(kMaxOhosInspectorBoxes).toList(),
      );
      boxed.add(box.node);
    }
    // The engine replaces the attributes of every node a message carries: a
    // node repeated without its boxes loses the synthetic nodes they added.
    for (final SemanticsNode node in owner.ohosNodesWithBoxes) {
      if (!boxed.contains(node) && identical(node.owner, owner)) {
        nodes[node.id] = ohosAttributesOf(node.getSemanticsData());
      }
    }
    owner.ohosNodesWithBoxes = boxed;
    owner.ohosNodesWithRuns = _ohosRunsSent(owner, nodes, updated);
    if (nodes.isEmpty) {
      return;
    }
    try {
      onOhosSemanticsAttributes?.call(viewId, nodes);
    } catch (_) {
      // The experimental observer must never block normal semantics updates.
    }

    // One node of the message as JSON, without its runs or without its boxes
    // once the message has to shrink. The runs of a node the framework split
    // out carry that node's own entry, which only serves to hand over the
    // rect of its paragraph.
    String encodeNode(MapEntry<int, OhosSemanticsAttributes> entry, bool withRuns, bool withBoxes) {
      final OhosSemanticsAttributes value = entry.value;
      final List<SemanticsTextSpan>? runs = value.textSpans;
      final Rect? paragraphRect = runs == null || runs.isEmpty
          ? null
          : extras.paragraphRects[runs.first.paragraph];
      return _ohosJson.convert(<String, Object?>{
        'id': entry.key,
        'fontSize': value.fontSize,
        'backgroundColor': value.backgroundColor,
        // Rich-text runs, shown as child nodes within the paragraph's rect.
        // The rect is left out until the paragraph is laid out: an explicit
        // null would make the engine reject the whole message.
        if (withRuns && runs != null && !value.isTextSpan)
          'spans': <Map<String, Object?>>[
            for (final SemanticsTextSpan span in runs)
              <String, Object?>{
                'text': _ohosSanitizedText(span.text),
                'fontSize': span.fontSize,
                if (extras.paragraphRects[span.paragraph] case final Rect rect)
                  'rect': _ohosRect(rect),
              },
          ],
        // A text run the framework split into a real node shows as a Span,
        // over the rect of its paragraph like the runs merged into a node are.
        if (value.isTextSpan) 'span': true,
        if (withRuns && value.isTextSpan && paragraphRect != null) 'rect': _ohosRect(paragraphRect),
        // ArkUI-style scrollable; absent leaves it to the scroll actions.
        if (value.scrollable != null) 'scrollable': value.scrollable,
        // Boxes shown as synthetic child nodes of this node.
        if (withBoxes && value.boxes != null && value.boxes!.isNotEmpty)
          'boxes': <Map<String, Object?>>[
            for (final OhosInspectorBox box in value.boxes!)
              <String, Object?>{'rect': _ohosRect(box.rect), 'backgroundColor': box.color},
          ],
      });
    }

    try {
      final List<MapEntry<int, OhosSemanticsAttributes>> entries = nodes.entries.toList();
      final parts = <String>[
        for (final MapEntry<int, OhosSemanticsAttributes> entry in entries)
          encodeNode(entry, true, true),
      ];
      int sequence = owner.nextOhosSemanticsSequence();
      final ByteData? bytes = _ohosMessage(viewId, owner, sequence, parts);
      if (bytes != null &&
          bytes.lengthInBytes <= _kOhosSidecarMaxBytes &&
          parts.length <= _kOhosSidecarMaxNodes) {
        _ohosSend(bytes);
        return;
      }
      // The engine drops a message over one of its caps whole: what does not
      // fit goes in several, and a node too big on its own goes without its
      // runs, then without its boxes, so that the small attributes always
      // arrive.
      var start = 0;
      while (start < parts.length) {
        var end = start;
        int length = _kOhosMessageOverhead;
        while (end < parts.length && end - start < _kOhosSidecarMaxNodes) {
          final int partLength = utf8.encode(parts[end]).length + 1;
          if (end > start && length + partLength > _kOhosSidecarMaxBytes) {
            break;
          }
          length += partLength;
          end += 1;
        }
        List<String> batch = parts.sublist(start, end);
        if (length > _kOhosSidecarMaxBytes) {
          String part = encodeNode(entries[start], false, true);
          if (utf8.encode(part).length + _kOhosMessageOverhead > _kOhosSidecarMaxBytes) {
            part = encodeNode(entries[start], false, false);
          }
          batch = <String>[part];
        }
        _ohosSend(_ohosMessage(viewId, owner, sequence, batch));
        sequence = owner.nextOhosSemanticsSequence();
        start = end;
      }
    } catch (_) {
      // Serialization or transport errors must not block normal semantics.
    }
  }

  /// Whether semantics information must be collected.
  ///
  /// Returns true if either the platform has requested semantics information
  /// to be generated or if [ensureSemantics] has been called otherwise.
  ///
  /// To get notified when this value changes register a listener with
  /// [addSemanticsEnabledListener].
  bool get semanticsEnabled {
    assert(_semanticsEnabled.value == (_outstandingHandles > 0));
    return _semanticsEnabled.value;
  }

  late final ValueNotifier<bool> _semanticsEnabled = ValueNotifier<bool>(
    platformDispatcher.semanticsEnabled,
  );

  /// Adds a `listener` to be called when [semanticsEnabled] changes.
  ///
  /// See also:
  ///
  ///  * [removeSemanticsEnabledListener] to remove the listener again.
  ///  * [ValueNotifier.addListener], which documents how and when listeners are
  ///    called.
  void addSemanticsEnabledListener(VoidCallback listener) {
    _semanticsEnabled.addListener(listener);
  }

  /// Removes a `listener` added by [addSemanticsEnabledListener].
  ///
  /// See also:
  ///
  ///  * [ValueNotifier.removeListener], which documents how listeners are
  ///    removed.
  void removeSemanticsEnabledListener(VoidCallback listener) {
    _semanticsEnabled.removeListener(listener);
  }

  final ObserverList<ValueSetter<ui.SemanticsActionEvent>> _semanticsActionListeners =
      ObserverList<ValueSetter<ui.SemanticsActionEvent>>();

  /// Adds a listener that is called for every [ui.SemanticsActionEvent] received.
  ///
  /// The listeners are called before [performSemanticsAction] is invoked.
  ///
  /// To remove the listener, call [removeSemanticsActionListener].
  void addSemanticsActionListener(ValueSetter<ui.SemanticsActionEvent> listener) {
    _semanticsActionListeners.add(listener);
  }

  /// Removes a listener previously added with [addSemanticsActionListener].
  void removeSemanticsActionListener(ValueSetter<ui.SemanticsActionEvent> listener) {
    _semanticsActionListeners.remove(listener);
  }

  /// The number of clients registered to listen for semantics.
  ///
  /// The number is increased whenever [ensureSemantics] is called and decreased
  /// when [SemanticsHandle.dispose] is called.
  int get debugOutstandingSemanticsHandles => _outstandingHandles;
  int _outstandingHandles = 0;

  /// Creates a new [SemanticsHandle] and requests the collection of semantics
  /// information.
  ///
  /// Semantics information are only collected when there are clients interested
  /// in them. These clients express their interest by holding a
  /// [SemanticsHandle].
  ///
  /// Clients can close their [SemanticsHandle] by calling
  /// [SemanticsHandle.dispose]. Once all outstanding [SemanticsHandle] objects
  /// are closed, semantics information are no longer collected.
  SemanticsHandle ensureSemantics() {
    assert(_outstandingHandles >= 0);
    _outstandingHandles++;
    assert(_outstandingHandles > 0);
    _semanticsEnabled.value = true;
    return SemanticsHandle._(_didDisposeSemanticsHandle);
  }

  void _didDisposeSemanticsHandle() {
    assert(_outstandingHandles > 0);
    _outstandingHandles--;
    assert(_outstandingHandles >= 0);
    _semanticsEnabled.value = _outstandingHandles > 0;
  }

  // Handle for semantics request from the platform.
  SemanticsHandle? _semanticsHandle;

  void _handleSemanticsEnabledChanged() {
    if (platformDispatcher.semanticsEnabled) {
      _semanticsHandle ??= ensureSemantics();
    } else {
      _semanticsHandle?.dispose();
      _semanticsHandle = null;
    }
  }

  void _handleSemanticsActionEvent(ui.SemanticsActionEvent action) {
    final Object? arguments = action.arguments;
    final ui.SemanticsActionEvent decodedAction = arguments is ByteData
        ? action.copyWith(arguments: const StandardMessageCodec().decodeMessage(arguments))
        : action;
    // Listeners may get added/removed while the iteration is in progress. Since the list cannot
    // be modified while iterating, we are creating a local copy for the iteration.
    final List<ValueSetter<ui.SemanticsActionEvent>> localListeners = _semanticsActionListeners
        .toList(growable: false);
    for (final listener in localListeners) {
      if (_semanticsActionListeners.contains(listener)) {
        listener(decodedAction);
      }
    }
    performSemanticsAction(decodedAction);
  }

  void _handleFrameworkSemanticsEnabledChanged() {
    platformDispatcher.setSemanticsTreeEnabled(semanticsEnabled);
  }

  /// Called whenever the platform requests an action to be performed on a
  /// [SemanticsNode].
  ///
  /// This callback is invoked when a user interacts with the app via an
  /// accessibility service (e.g. TalkBack and VoiceOver) and initiates an
  /// action on the focused node.
  ///
  /// Bindings that mixin the [SemanticsBinding] must implement this method and
  /// perform the given `action` on the [SemanticsNode] specified by
  /// [ui.SemanticsActionEvent.nodeId].
  ///
  /// See [dart:ui.PlatformDispatcher.onSemanticsActionEvent].
  @protected
  void performSemanticsAction(ui.SemanticsActionEvent action);

  /// The currently active set of [ui.AccessibilityFeatures].
  ///
  /// This is set when the binding is first initialized and updated whenever a
  /// flag is changed.
  ///
  /// To listen to changes to accessibility features, create a
  /// [WidgetsBindingObserver] and listen to
  /// [WidgetsBindingObserver.didChangeAccessibilityFeatures].
  ui.AccessibilityFeatures get accessibilityFeatures => _accessibilityFeatures;
  late ui.AccessibilityFeatures _accessibilityFeatures;

  /// Called when the platform accessibility features change.
  ///
  /// See [dart:ui.PlatformDispatcher.onAccessibilityFeaturesChanged].
  @protected
  @mustCallSuper
  void handleAccessibilityFeaturesChanged() {
    _accessibilityFeatures = platformDispatcher.accessibilityFeatures;
  }

  /// Creates an empty semantics update builder.
  ///
  /// The caller is responsible for filling out the semantics node updates.
  ///
  /// This method is used by the [SemanticsOwner] to create builder for all its
  /// semantics updates.
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() {
    return ui.SemanticsUpdateBuilder();
  }

  /// The platform is requesting that animations be disabled or simplified.
  ///
  /// This setting can be overridden for testing or debugging by setting
  /// [debugSemanticsDisableAnimations].
  bool get disableAnimations {
    bool value = _accessibilityFeatures.disableAnimations;
    assert(() {
      if (debugSemanticsDisableAnimations != null) {
        value = debugSemanticsDisableAnimations!;
      }
      return true;
    }());
    return value;
  }
}

/// A reference to the semantics information generated by the framework.
///
/// Semantics information are only collected when there are clients interested
/// in them. These clients express their interest by holding a
/// [SemanticsHandle]. When the client no longer needs the
/// semantics information, it must call [dispose] on the [SemanticsHandle] to
/// close it. When all open [SemanticsHandle]s are disposed, the framework will
/// stop updating the semantics information.
///
/// To obtain a [SemanticsHandle], call [SemanticsBinding.ensureSemantics].
class SemanticsHandle {
  SemanticsHandle._(this._onDispose) {
    assert(debugMaybeDispatchCreated('semantics', 'SemanticsHandle', this));
  }

  final VoidCallback _onDispose;

  /// Closes the semantics handle.
  ///
  /// When all the outstanding [SemanticsHandle] objects are closed, the
  /// framework will stop generating semantics information.
  @mustCallSuper
  void dispose() {
    assert(debugMaybeDispatchDisposed(this));
    _onDispose();
  }
}
