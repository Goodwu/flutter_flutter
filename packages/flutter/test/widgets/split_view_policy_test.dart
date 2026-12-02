// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

import 'dart:convert';
import 'dart:ui' show ViewConstraints;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/src/services/orientation_change_notifier.dart';
import 'package:flutter/src/services/split_view_config_loader.dart';
import 'package:flutter/src/widgets/split_view_config.dart';
import 'package:flutter/src/widgets/split_view_manager.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Helper to build a simple page widget with identifiable text.
/// The body text is 'Page $id' (used for find.text assertions).
Widget _buildPage(String id) {
  return Container(
    alignment: Alignment.center,
    color: const Color(0xFFFFFFFF),
    child: Text('Page $id', style: const TextStyle(fontSize: 32)),
  );
}

Map<String, WidgetBuilder> _pages(Iterable<String> ids) {
  return <String, WidgetBuilder>{
    for (final String id in ids) '/${id.toLowerCase()}': (BuildContext context) => _buildPage(id),
  };
}

PageRouteBuilder<void> _named(String label) {
  return PageRouteBuilder<void>(
    settings: RouteSettings(name: '/${label.toLowerCase()}'),
    pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
        _buildPage(label),
  );
}

void _expectRightFraction({required bool square, required int left, required int right}) {
  expect(
    SplitViewConfig().rightPaneFractionFor(square: square),
    closeTo(right / (left + right), 1e-9),
  );
}

/// Locks landscape in [initState] and restores it in [dispose], matching
/// `ParamImagePage` / `SystemChrome.setPreferredOrientations`.
class _LandscapeLockPage extends StatefulWidget {
  const _LandscapeLockPage({this.restoreOnDispose = true});

  final bool restoreOnDispose;

  @override
  State<_LandscapeLockPage> createState() => _LandscapeLockPageState();
}

class _LandscapeLockPageState extends State<_LandscapeLockPage> {
  @override
  void initState() {
    super.initState();
    OrientationChangeNotifier().notifyLandscapeChange(true);
  }

  @override
  void dispose() {
    if (widget.restoreOnDispose) {
      OrientationChangeNotifier().notifyLandscapeChange(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _buildPage('Full');
  }
}

class _KeepStatePage extends StatefulWidget {
  const _KeepStatePage();

  @override
  State<_KeepStatePage> createState() => _KeepStatePageState();
}

class _KeepStatePageState extends State<_KeepStatePage> {
  String _value = 'empty';

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        setState(() {
          _value = 'kept';
        });
      },
      child: Container(
        alignment: Alignment.center,
        color: const Color(0xFFFFFFFF),
        child: Text(_value, key: const Key('detail-state')),
      ),
    );
  }
}

/// A page that records the [MediaQuery] width it reads against the width it
/// is actually laid out at, on every layout (pages deriving sizes from
/// MediaQuery.size — like the shopping demo's card grid — resize visibly
/// when the two diverge).
class _MqWidthProbePage extends StatelessWidget {
  const _MqWidthProbePage(this.id, this.samples);

  final String id;
  final List<({double mqWidth, double layoutWidth})> samples;

  @override
  Widget build(BuildContext context) {
    final double mqWidth = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        samples.add((mqWidth: mqWidth, layoutWidth: constraints.maxWidth));
        return _buildPage(id);
      },
    );
  }
}

/// Records the width seen by pages that depend only on View.of. A change to
/// FlutterView properties alone does not normally notify that dependency.
class _ViewWidthProbePage extends StatefulWidget {
  const _ViewWidthProbePage(this.widths);

  final List<double> widths;

  @override
  State<_ViewWidthProbePage> createState() => _ViewWidthProbePageState();
}

class _ViewWidthProbePageState extends State<_ViewWidthProbePage> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.widths.add(View.of(context).physicalSize.width);
  }

  @override
  Widget build(BuildContext context) => _buildPage('View width probe');
}

/// Wraps a child with the minimal dependencies needed by [Navigator]:
/// [MediaQuery] and [Directionality].
class _TestDependencies extends StatelessWidget {
  const _TestDependencies({
    required this.child,
    this.textDirection = TextDirection.ltr,
    this.padding,
  });

  final Widget child;
  final TextDirection textDirection;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    var data = MediaQueryData.fromView(View.of(context));
    if (padding != null) {
      data = data.copyWith(padding: padding);
    }
    return MediaQuery(
      data: data,
      child: Directionality(textDirection: textDirection, child: child),
    );
  }
}

/// Builds a minimal split-view test app using pure Widgets-layer APIs.
///
/// [routes] maps route names to page builders. [initialRoute] is the
/// starting route. The app uses [Navigator] with [onGenerateRoute] instead
/// of [MaterialApp], so no Material import is needed.
Widget _buildSplitViewApp({
  String? initialRoute,
  required Map<String, WidgetBuilder> routes,
  GlobalKey<NavigatorState>? navigatorKey,
  List<NavigatorObserver> observers = const <NavigatorObserver>[],
  TextDirection textDirection = TextDirection.ltr,
}) {
  return _TestDependencies(
    textDirection: textDirection,
    child: Navigator(
      key: navigatorKey,
      initialRoute: initialRoute,
      observers: observers,
      onGenerateRoute: (RouteSettings settings) {
        final WidgetBuilder? builder = routes[settings.name];
        if (builder != null) {
          return PageRouteBuilder<void>(
            settings: settings,
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                builder(context),
          );
        }
        return null;
      },
    ),
  );
}

class _RelatedRouteObserver extends NavigatorObserver {
  final List<String?> pushed = <String?>[];
  final List<String?> popped = <String?>[];
  final List<String?> topChanged = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings.name);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    popped.add(route.settings.name);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    topChanged.add(topRoute.settings.name);
  }
}

/// Helper that configures [SplitViewConfig] for testing.
Future<void> _configureSplitView(
  WidgetTester tester, {
  String? homePage,
  List<String> fullScreenPages = const <String>[],
  bool enableWideWindowSplit = true,
  bool enableSquareWindowSplit = false,
  int? mode = 1,
}) async {
  SplitViewConfig().reset();
  await _pushSplitConfig(
    tester,
    jsonEncode(<String, dynamic>{
      'enableWideWindowSplit': enableWideWindowSplit,
      'enableSquareWindowSplit': enableSquareWindowSplit,
      'homePage': homePage,
      'fullScreenPages': fullScreenPages,
      if (mode != null) 'mode': mode,
    }),
  );
}

/// Sets up the test environment for split-view testing:
/// - Configures SplitViewConfig
/// - Sets a wide screen size (1200x900 logical pixels)
/// - Sets SplitViewManager realHomePage
///
/// Platform override must be handled by the caller via
/// `variant: TargetPlatformVariant.only(TargetPlatform.ohos)`.
Future<void> _setupSplitViewEnvironment(
  WidgetTester tester, {
  String? homePage,
  List<String> fullScreenPages = const <String>[],
  bool enableWideWindowSplit = true,
  bool enableSquareWindowSplit = false,
  int? mode = 1,
  Size screenSize = const Size(1200, 900),
}) async {
  await _configureSplitView(
    tester,
    homePage: homePage,
    fullScreenPages: fullScreenPages,
    enableWideWindowSplit: enableWideWindowSplit,
    enableSquareWindowSplit: enableSquareWindowSplit,
    mode: mode,
  );
  SplitViewManager().reset();
  SplitViewManager().setWindowStatus(false);
  SplitViewManager().setRealHomePage(homePage);
  SplitViewManager().initDefaultPlaceholderBuilder();

  // Set a wide screen to trigger split-view.
  tester.view.physicalSize = screenSize * tester.view.devicePixelRatio;
  addTearDown(tester.view.reset);
  addTearDown(_resetSplitViewSingletons);
}

/// Resets split-view singletons (but NOT debugDefaultTargetPlatformOverride,
/// which is managed by [TargetPlatformVariant]).
///
/// [SplitViewManager.reset] intentionally does NOT clear `realHomePage`
/// (it is determined by the app layer), so we clear it explicitly here to
/// ensure test isolation when tests run in randomized order.
void _resetSplitViewSingletons() {
  SplitViewConfig().reset();
  SplitViewManager().setWindowStatus(false);
  SplitViewManager().reset();
  SplitViewManager().setRealHomePage(null);
  SplitViewConfigLoader().reset();
}

Future<void> _pushSplitConfig(WidgetTester tester, String json) async {
  SplitViewConfigLoader().setupSystemChannel();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/split_view_config_system',
    const StringCodec().encodeMessage(json),
    (ByteData? _) {},
  );
  SplitViewConfig().parseConfigSync();
}

/// A page route that slides in from the right, the way OpenHarmony pages do.
/// The page's position shows whether this transition is applied.
PageRouteBuilder<void> _slideRoute(RouteSettings settings, String label, {Widget? page}) {
  return PageRouteBuilder<void>(
    settings: settings,
    pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
        page ?? _buildPage(label),
    transitionsBuilder:
        (BuildContext context, Animation<double> animation, Animation<double> _, Widget child) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(animation),
            child: child,
          );
        },
  );
}

/// Reaches the /list -> /detail page pair: List on the left and Detail1 on
/// the right.
///
/// A [HeroController] is installed the way [MaterialApp] does: it keeps a
/// pushed page offstage in the page's first frame. Each generated detail page
/// shows its own number.
Future<void> _pumpListDetailPair(WidgetTester tester) async {
  await _setupSplitViewEnvironment(tester, homePage: '/home');
  await _pushSplitConfig(
    tester,
    '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
    '"pagePairs":[{"from":"/list","to":"/detail"}]}}',
  );
  var details = 0;
  await tester.pumpWidget(
    _TestDependencies(
      child: Navigator(
        initialRoute: '/home',
        observers: <NavigatorObserver>[HeroController()],
        onGenerateRoute: (RouteSettings settings) {
          switch (settings.name) {
            case '/home':
              return _slideRoute(settings, 'Home');
            case '/list':
              return _slideRoute(settings, 'List');
            case '/detail':
              return _slideRoute(settings, 'Detail${++details}');
            case '/second':
              return _slideRoute(settings, 'Second');
          }
          return null;
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  Navigator.pushNamed(tester.element(find.text('Page Home')), '/list');
  await tester.pumpAndSettle();
  Navigator.pushNamed(tester.element(find.text('Page List')), '/detail');
  await tester.pumpAndSettle();
  expect(tester.getCenter(find.text('Page List')).dx, closeTo(300, 2));
  expect(tester.getCenter(find.text('Page Detail1')).dx, closeTo(900, 2));
}

void main() {
  group('SplitViewConfig shopping fields', () {
    setUp(() {
      SplitViewConfig().reset();
      addTearDown(_resetSplitViewSingletons);
    });
    testWidgets('invalid or missing mode uses navigation', (WidgetTester tester) async {
      SplitViewConfigLoader().setupSystemChannel();
      Future<void> push(String json) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/split_view_config_system',
          const StringCodec().encodeMessage(json),
          (ByteData? _) {},
        );
        SplitViewConfig().parseConfigSync();
      }

      await push('{"mode":2,"wideSplit":{"ratio":"9 | 1"}}');
      expect(SplitViewConfig().isShoppingMode, isFalse);
      expect(SplitViewConfig().isEnabled, isFalse);
      _expectRightFraction(square: false, left: 2, right: 1);

      await push('{"mode":2,"enableWideWindowSplit":true}');
      expect(SplitViewConfig().isShoppingMode, isFalse);
      expect(SplitViewConfig().isEnabled, isTrue);

      await push('{"enableWideWindowSplit":true}');
      expect(SplitViewConfig().isShoppingMode, isFalse);
      expect(SplitViewConfig().isEnabled, isTrue);

      await push('{"relatedPage":"/related"}');
      expect(SplitViewConfig().homePage, isNull);
      expect(SplitViewConfig().relatedPage, '/related');

      await push('{"relatedPage":1}');
      expect(SplitViewConfig().relatedPage, isNull);
      await push('{"relatedPage":""}');
      expect(SplitViewConfig().relatedPage, isNull);

      await push('{"mode":0,"transPages":"LoginPage"}');
      expect(SplitViewConfig().isTransPageName('LoginPage'), isFalse);

      await push('{"mode":1,"pagePairs":{"from":"/spec","to":"/detail"}}');
      expect(SplitViewConfig().matchesPagePair('/spec', '/detail'), isFalse);

      await push('{"mode":0,"pagePairs":[{"from":"/spec","to":"/detail"}]}');
      expect(SplitViewConfig().matchesPagePair('/spec', '/detail'), isFalse);
      await push('{"mode":1,"pagePairs":[{"from":"/spec","to":"/detail"}]}');
      expect(SplitViewConfig().matchesPagePair('/spec', '/detail'), isTrue);

      await push('{"splitOptions":{"mode":0}}');
      expect(SplitViewConfig().isShoppingMode, isTrue);
    });

    testWidgets('transPages and pagePairs are mode-gated; shared fields parse', (
      WidgetTester tester,
    ) async {
      await _pushSplitConfig(tester, '''
{"mode":0,"homePage":"/home","relatedPage":"/rel","fullScreenPages":["/fs"],
"transPages":["/home","/rel","/fs","","/ok",1],
"pagePairs":[{"from":"/a","to":"/b"},"x",{"from":"","to":"/b"},{"from":"/c"},{"from":"/d","to":1}],
"disablePlaceholder":true,"disableDivider":true,"drawableRectHook":true,
"enableInSplitScreen":true,"isDraggable":true,"squareSplit":{"ratio":"1 | 2"},
"splitDividerColor":{"light":"#FF0000","dark":"#800000FF"}}''');
      final config = SplitViewConfig();
      expect(config.isShoppingMode, isTrue);
      expect(config.isTransPageName('/ok'), isTrue);
      expect(config.isTransPageName('/home'), isTrue);
      expect(config.isTransPageName('/rel'), isTrue);
      expect(config.isTransPageName('/fs'), isTrue);
      expect(config.isTransPageName(''), isFalse);
      expect(config.isTransPageName(null), isFalse);
      expect(config.matchesPagePair('/a', '/b'), isFalse);
      expect(config.matchesPagePair(null, '/b'), isFalse);
      expect(config.disablePlaceholder, isTrue);
      expect(config.disableDivider, isTrue);
      expect(config.drawableRectHook, isTrue);
      expect(config.enableInSplitScreen, isTrue);
      expect(config.isDraggableFor(square: false), isTrue);
      expect(config.isDraggableFor(square: true), isTrue);
      _expectRightFraction(square: true, left: 1, right: 2);
      expect(config.splitDividerColorLight, 0xFFFF0000);
      expect(config.splitDividerColorDark, 0x800000FF);

      await _pushSplitConfig(
        tester,
        jsonEncode(<String, dynamic>{
          'mode': 1,
          'homePage': '/home',
          'relatedPage': '/rel',
          'fullScreenPages': <String>['/fs'],
          'transPages': <String>['/ok'],
          'pagePairs': <Map<String, String>>[
            <String, String>{'from': '/a', 'to': '/b'},
          ],
        }),
      );
      expect(config.isTransPageName('/ok'), isFalse);
      expect(config.matchesPagePair('/a', '/b'), isTrue);
      expect(config.matchesPagePair('/c', '/b'), isFalse);
      expect(config.matchesPagePair('/d', '/b'), isFalse);

      await _pushSplitConfig(
        tester,
        jsonEncode(<String, dynamic>{
          'mode': 1,
          'fullScreenPages': <String>['/fs', '/a'],
          'pagePairs': <Map<String, String>>[
            <String, String>{'from': '/a', 'to': '/b'},
            <String, String>{'from': '/spec', 'to': '*'},
          ],
        }),
      );
      expect(config.matchesPagePair('/spec', '/anything'), isTrue);
      expect(config.matchesPagePair('/spec', '/fs'), isFalse);
      expect(config.matchesPagePair('/a', '/b'), isFalse);
      expect(config.matchesPagePair('', '/b'), isFalse);
    });

    testWidgets('parse clamps ratio to [1:2, 2:1] and drops malformed colors', (
      WidgetTester tester,
    ) async {
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"0 | 1"}}');
      _expectRightFraction(square: false, left: 1, right: 1);
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"3 | 2"}}');
      _expectRightFraction(square: false, left: 3, right: 2);
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"23 | 12"}}');
      _expectRightFraction(square: false, left: 23, right: 12);
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"100 | 1"}}');
      _expectRightFraction(square: false, left: 2, right: 1);
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"1 | 100"}}');
      _expectRightFraction(square: false, left: 1, right: 2);
      // Integers that do not fit in a Dart int are invalid (same as ArkUI
      // StringToInt overflow), not clamped.
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"99999999999999999999|1"}}');
      _expectRightFraction(square: false, left: 1, right: 1);
      await _pushSplitConfig(tester, '{"wideSplit":{"ratio":"nope"}}');
      _expectRightFraction(square: false, left: 1, right: 1);

      await _pushSplitConfig(tester, '{"splitDividerColor":{"light":"#ABCDEF","dark":"red"}}');
      expect(SplitViewConfig().splitDividerColorLight, 0xFFABCDEF);
      expect(SplitViewConfig().splitDividerColorDark, 0x33000000);

      await _pushSplitConfig(tester, '{"splitDividerColor":{"light":"#FFF","dark":"#GG000000"}}');
      expect(SplitViewConfig().splitDividerColorLight, 0x33000000);
      expect(SplitViewConfig().splitDividerColorDark, 0x33000000);

      await _pushSplitConfig(
        tester,
        '{"isDraggable":true,"wideSplit":{"isDraggable":false},"squareSplit":"x",'
        '"splitDividerColor":true}',
      );
      expect(SplitViewConfig().isDraggableFor(square: false), isFalse);
      expect(SplitViewConfig().isDraggableFor(square: true), isTrue);
      expect(SplitViewConfig().splitDividerColorLight, 0x33000000);
      expect(SplitViewConfig().splitDividerColorDark, 0x33000000);
    });

    testWidgets('reset restores defaults', (WidgetTester tester) async {
      await _pushSplitConfig(
        tester,
        jsonEncode(<String, dynamic>{
          'mode': 0,
          'relatedPage': '/r',
          'transPages': <String>['/t'],
          'disablePlaceholder': true,
          'disableDivider': true,
          'drawableRectHook': true,
          'enableInSplitScreen': true,
          'isDraggable': true,
          'wideSplit': <String, String>{'ratio': '2 | 1'},
          'splitDividerColor': <String, String>{'light': '#FF0000FF'},
        }),
      );
      SplitViewConfig().reset();
      final config = SplitViewConfig();
      expect(config.isShoppingMode, isFalse);
      expect(config.relatedPage, isNull);
      expect(config.isTransPageName('/t'), isFalse);
      expect(config.disablePlaceholder, isFalse);
      expect(config.disableDivider, isFalse);
      expect(config.drawableRectHook, isFalse);
      expect(config.enableInSplitScreen, isFalse);
      expect(config.isDraggableFor(square: false), isFalse);
      _expectRightFraction(square: false, left: 1, right: 1);
      expect(config.splitDividerColorLight, 0x33000000);
    });

    test('invalid placeholder icon data decodes to null', () {
      final config = SplitViewConfig();
      config.setPlaceholderIconData('AAAA');
      expect(config.placeholderIconBytes, isNotNull);

      config.setPlaceholderIconData('!!!not-base64!!!');
      expect(config.placeholderIconBytes, isNull);
    });
  });

  group('split pane geometry', () {
    testWidgets(
      'ratio 1:2 sizes the left pane to one third of the remaining width',
      (WidgetTester tester) async {
        const screenSize = Size(7000, 900);
        await _setupSplitViewEnvironment(tester, homePage: '/home', screenSize: screenSize);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"wideSplit":{"ratio":"1 | 2"}}}',
        );

        final samples = <({double mqWidth, double layoutWidth})>[];
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _MqWidthProbePage('Home', samples),
            },
          ),
        );
        await tester.pumpAndSettle();

        // Remaining width excludes the 1vp divider. 1:2 is exactly 1/3, not
        // 333/1000 (that quantization is ~2.3px off at this window size).
        // MediaQuery must use the pixel-sliced pane, not window × 1/3.
        expect(samples, isNotEmpty);
        expect(samples.last.layoutWidth, closeTo((7000 - 1) / 3, 1.0));
        expect(samples.last.mqWidth, closeTo(samples.last.layoutWidth, 0.01));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'constrained navigator pane width follows layout, not window × ratio',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"drawableRectHook":true}}',
        );

        final samples = <({double mqWidth, double layoutWidth})>[];
        await tester.pumpWidget(
          Center(
            child: SizedBox(
              width: 1000,
              height: 900,
              child: _buildSplitViewApp(
                initialRoute: '/home',
                routes: <String, WidgetBuilder>{
                  '/home': (BuildContext context) => _MqWidthProbePage('Home', samples),
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(samples, isNotEmpty);
        expect(samples.last.layoutWidth, closeTo((1000 - 1) / 2, 2));
        expect(samples.last.mqWidth, closeTo(samples.last.layoutWidth, 0.01));
        expect(
          View.of(tester.element(find.text('Page Home'))).physicalSize.width,
          closeTo(samples.last.layoutWidth * tester.view.devicePixelRatio, 0.01),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'disableDivider hides the divider and the drag handle',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"disableDivider":true,"isDraggable":true}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_handle')),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'isDraggable ignores ratio, shows the handle, and snaps to 2:1',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"isDraggable":true,"wideSplit":{"ratio":"1 | 2"}}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();

        // Draggable forms ignore ratio: start at 1:1, not the configured 1:2.
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_handle')),
          findsOneWidget,
        );

        await tester.drag(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_handle')),
          const Offset(400, 0),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo((1200 - 1) * (2 / 3) / 2, 5));

        await tester.drag(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_handle')),
          const Offset(-500, 0),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo((1200 - 1) * (1 / 3) / 2, 5));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'enableReducedContainerSize false keeps MediaQuery at the window width',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"enableReducedContainerSize":false}}',
        );

        final samples = <({double mqWidth, double layoutWidth})>[];
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _MqWidthProbePage('Home', samples),
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(samples, isNotEmpty);
        expect(samples.last.layoutWidth, closeTo((1200 - 1) / 2, 2));
        expect(samples.last.mqWidth, closeTo(1200, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'wide and square forms retain separate draggable ratios',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', enableSquareWindowSplit: true);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,'
          '"enableSquareWindowSplit":true,"homePage":"/home",'
          '"wideSplit":{"isDraggable":true},"squareSplit":{"isDraggable":true}}}',
        );
        final samples = <({double mqWidth, double layoutWidth})>[];
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _MqWidthProbePage('Home', samples),
            },
          ),
        );
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_handle')),
          const Offset(-400, 0),
        );
        await tester.pumpAndSettle();
        expect(samples.last.layoutWidth, closeTo(400, 2));

        tester.view.physicalSize = const Size(900, 900) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(samples.last.layoutWidth, closeTo(450, 2));
        await tester.drag(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_handle')),
          const Offset(400, 0),
        );
        await tester.pumpAndSettle();
        expect(samples.last.layoutWidth, closeTo(600, 2));

        tester.view.physicalSize = const Size(1200, 900) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(samples.last.layoutWidth, closeTo(400, 2));
        tester.view.physicalSize = const Size(900, 900) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(samples.last.layoutWidth, closeTo(600, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'splitDividerColor follows light then dark platform brightness',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"splitDividerColor":{"light":"#FFFF0000","dark":"#FF00FF00"}}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();

        ColoredBox dividerColor() {
          return tester.widget<ColoredBox>(
            find.descendant(
              of: find.byKey(const ValueKey<String>('flutter.split_view.divider_line')),
              matching: find.byType(ColoredBox),
            ),
          );
        }

        tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        WidgetsBinding.instance.handlePlatformBrightnessChanged();
        await tester.pump();
        expect(dividerColor().color, const Color(0xFFFF0000));

        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        WidgetsBinding.instance.handlePlatformBrightnessChanged();
        await tester.pump();
        expect(dividerColor().color, const Color(0xFF00FF00));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy shopping', () {
    testWidgets(
      '1 to 2 keeps home on the left without replacing it',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();

        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Detail'), findsOneWidget);
        expect(ModalRoute.of(homeContext)!.isCurrent, isFalse);
        expect(splitViewRouteIsShown(ModalRoute.of(homeContext)!), isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'scheme B from visible left replaces right pages',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/category');
        await tester.pumpAndSettle();
        final BuildContext categoryContext = tester.element(find.text('Page Category'));
        Navigator.pushNamed(categoryContext, '/product');
        await tester.pumpAndSettle();

        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Product'), findsOneWidget);

        final BuildContext leftContext = tester.element(find.text('Page Category'));
        Navigator.pushNamed(leftContext, '/other');
        await tester.pumpAndSettle();

        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Product'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping keeps the page beneath fullscreen after a landscape page is popped',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => Container(
                key: const Key('detail-page'),
                alignment: Alignment.center,
                color: const Color(0xFFFFFFFF),
                child: const Text('Page Detail', style: TextStyle(fontSize: 32)),
              ),
              '/full': (BuildContext context) => _buildPage('Full'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();

        final BuildContext detailContext = tester.element(find.text('Page Detail'));
        Navigator.pushNamed(detailContext, '/full');
        await tester.pumpAndSettle();
        SplitViewManager().setLandscapeFullscreen(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);

        final BuildContext fullContext = tester.element(find.text('Page Full'));
        await Navigator.maybePop(fullContext);
        await tester.pumpAndSettle();
        final double screenWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        final RenderBox settledDetailBox = tester.renderObject<RenderBox>(
          find.byKey(const Key('detail-page')),
        );
        expect(settledDetailBox.size.width, closeTo(screenWidth, screenWidth * 0.1));
        expect(settledDetailBox.localToGlobal(Offset.zero).dx, closeTo(0, 2));
        // Cancelling the request restores home and detail to their panes.
        SplitViewManager().setLandscapeFullscreen(false);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isFalse);
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Detail'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Detail')).dx, greaterThan(screenWidth * 0.6));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pushing a fullScreenPages route preserves its fullscreen transition',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          fullScreenPages: <String>['/full'],
          mode: 0,
        );

        Widget keyedPage(String title, Key key) => Container(
          key: key,
          alignment: Alignment.center,
          color: const Color(0xFFFFFFFF),
          child: Text('Page $title', style: const TextStyle(fontSize: 32)),
        );
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) =>
                  keyedPage('Detail', const Key('push-detail-page')),
              '/full': (BuildContext context) => keyedPage('Full', const Key('push-full-page')),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();

        final BuildContext detailContext = tester.element(find.text('Page Detail'));
        Navigator.pushNamed(detailContext, '/full');
        await tester.pump();
        expect(find.text('Page Full'), findsOneWidget);
        final ModalRoute<dynamic> fullRoute = ModalRoute.of(
          tester.element(find.text('Page Full')),
        )!;
        // A fullscreen cover keeps its own route transition. It must not be
        // added at t = 1 and flown through the split panes first.
        expect(fullRoute.animation!.status, AnimationStatus.forward);
        expect(fullRoute.animation!.value, 0);
        expect(SplitViewManager().isForceFullscreen, isTrue);
        final double screenWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        expect(
          tester.getSize(find.byKey(const Key('push-full-page'))).width,
          closeTo(screenWidth, screenWidth * 0.1),
        );
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);

        await tester.pump(const Duration(milliseconds: 150));
        expect(fullRoute.animation!.value, closeTo(0.5, 0.01));
        expect(
          tester.getSize(find.byKey(const Key('push-full-page'))).width,
          closeTo(screenWidth, 2),
        );
        await tester.pumpAndSettle();

        Navigator.of(tester.element(find.text('Page Full'))).pop();
        await tester.pump();
        expect(fullRoute.animation!.status, AnimationStatus.reverse);
        await tester.pump(const Duration(milliseconds: 150));
        expect(fullRoute.animation!.value, closeTo(0.5, 0.01));
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForceFullscreen, isFalse);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'declarative fullScreenPages route preserves its fullscreen transition',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          fullScreenPages: <String>['/full'],
          mode: 0,
        );
        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/category')]);
        await tester.pumpAndSettle();
        host.setPages(<Page<void>>[
          _NamePage('/home'),
          _NamePage('/category'),
          _NamePage('/detail'),
        ]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        host.setPages(<Page<void>>[
          _NamePage('/home'),
          _NamePage('/category'),
          _NamePage('/detail'),
          _NamePage('/full'),
        ]);
        await tester.pump();
        expect(find.text('Page Full'), findsOneWidget);
        final ModalRoute<dynamic> fullRoute = ModalRoute.of(
          tester.element(find.text('Page Full')),
        )!;
        expect(fullRoute.animation!.status, AnimationStatus.forward);
        expect(fullRoute.animation!.value, 0);
        expect(SplitViewManager().isForceFullscreen, isTrue);
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);
        await tester.pump(const Duration(milliseconds: 150));
        expect(fullRoute.animation!.value, closeTo(0.5, 0.01));
        await tester.pumpAndSettle();

        host.setPages(<Page<void>>[
          _NamePage('/home'),
          _NamePage('/category'),
          _NamePage('/detail'),
        ]);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForceFullscreen, isFalse);
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: popping a fullScreenPages route pushed from the left restores both detail panes',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          fullScreenPages: <String>['/full'],
          mode: 0,
        );

        void pushDetail(BuildContext from, String label) {
          Navigator.push(
            from,
            PageRouteBuilder<void>(
              settings: const RouteSettings(name: '/detail'),
              pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                  _buildPage(label),
            ),
          );
        }

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/full': (BuildContext context) => _buildPage('Full'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        pushDetail(tester.element(find.text('Page Category')), 'Detail A');
        await tester.pumpAndSettle();
        pushDetail(tester.element(find.text('Page Detail A')), 'Detail B');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail A')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail B')).dx, closeTo(900, 2));

        Navigator.pushNamed(tester.element(find.text('Page Detail A')), '/full');
        await tester.pump();
        expect(find.text('Page Full'), findsOneWidget);
        final ModalRoute<dynamic> fullRoute = ModalRoute.of(
          tester.element(find.text('Page Full')),
        )!;
        expect(fullRoute.animation!.status, AnimationStatus.forward);
        await tester.pump(const Duration(milliseconds: 150));
        expect(fullRoute.animation!.value, closeTo(0.5, 0.01));
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForceFullscreen, isTrue);

        await Navigator.maybePop(tester.element(find.text('Page Full')));
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForceFullscreen, isFalse);
        expect(tester.getCenter(find.text('Page Detail A')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail B')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a popup over a forced-landscape cover page stays interactive',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/full': (BuildContext context) => _buildPage('Full'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/full');
        await tester.pumpAndSettle();
        SplitViewManager().setLandscapeFullscreen(true);
        await tester.pumpAndSettle();

        var taps = 0;
        Navigator.push(
          tester.element(find.text('Page Full')),
          _TestPopupRoute(onTap: () => taps++),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(_TestPopupRoute.buttonKey));
        expect(taps, 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping popup on home stays visible after forced landscape',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();

        OrientationChangeNotifier().notifyLandscapeChange(true);
        await tester.pumpAndSettle();

        var taps = 0;
        Navigator.push(
          tester.element(find.text('Page Home')),
          _TestPopupRoute(onTap: () => taps++),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(_TestPopupRoute.buttonKey), findsOneWidget);
        expect(tester.getCenter(find.byKey(_TestPopupRoute.buttonKey)).dx, closeTo(600, 2));
        await tester.tap(find.byKey(_TestPopupRoute.buttonKey));
        expect(taps, 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping popup on home-only split stays in the left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();

        Navigator.push(tester.element(find.text('Page Home')), _TestPopupRoute(onTap: () {}));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.byKey(_TestPopupRoute.buttonKey)).dx, closeTo(300, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a popup listed in fullScreenPages still forces fullscreen',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          fullScreenPages: <String>['/viewer'],
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();
        Navigator.push(
          tester.element(find.text('Page Home')),
          _TestPopupRoute(
            label: 'Viewer',
            settings: const RouteSettings(name: '/viewer'),
          ),
        );
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForceFullscreen, isTrue);

        Navigator.pop(tester.element(find.text('Page Viewer')));
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForceFullscreen, isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'page State survives shopping reparent 2 to 3',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => const _KeepStatePage(),
              '/spec': (BuildContext context) => _buildPage('Spec'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('detail-state')));
        await tester.pump();
        expect(find.text('kept'), findsOneWidget);

        final BuildContext detailContext = tester.element(find.byKey(const Key('detail-state')));
        Navigator.pushNamed(detailContext, '/spec');
        await tester.pumpAndSettle();

        expect(find.text('kept'), findsOneWidget);
        expect(find.text('Page Spec'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy transPages / pagePairs exclusivity', () {
    testWidgets(
      'shopping transPage entering from the right keeps the old left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/trans"]}}',
        );
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navigatorKey,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/trans': (BuildContext context) => _buildPage('Trans'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        final Route<dynamic> categoryRoute = ModalRoute.of(
          tester.element(find.text('Page Category')),
        )!;
        final ValueListenable<({Route<dynamic>? left, Route<dynamic>? right})> visible =
            splitViewVisibleRoutesOf(navigatorKey.currentState!)!;
        final changes = <({Route<dynamic>? left, Route<dynamic>? right})>[];
        void onChange() => changes.add(visible.value);
        visible.addListener(onChange);
        addTearDown(() => visible.removeListener(onChange));

        Navigator.pushNamed(tester.element(find.text('Page Category')), '/trans');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Trans')).dx, closeTo(900, 2));
        expect(splitViewRouteIsShown(categoryRoute), isFalse);
        expect(visible.value.left!.settings.name, '/home');
        expect(visible.value.right!.settings.name, '/trans');
        expect(changes, isNotEmpty);

        await Navigator.maybePop(tester.element(find.text('Page Trans')));
        await tester.pumpAndSettle();
        expect(visible.value.left!.settings.name, '/home');
        expect(visible.value.right!.settings.name, '/category');
        expect(splitViewRouteIsShown(categoryRoute), isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: pushing from a transPage does not slide the left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/trans"]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/trans': (BuildContext context) => _buildPage('Trans'),
              '/product': (BuildContext context) => _buildPage('Product'),
              '/next': (BuildContext context) => _buildPage('Next'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/trans');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Trans')).dx, closeTo(900, 2));

        Navigator.pushNamed(tester.element(find.text('Page Trans')), '/product');
        await tester.pump();
        // No conveyor: the new page is already in the right pane and the
        // left pane did not slide.
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        Navigator.pushNamed(tester.element(find.text('Page Product')), '/next');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Next')).dx, closeTo(900, 2));
        await Navigator.maybePop(tester.element(find.text('Page Next')));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Product')));
        await tester.pumpAndSettle();
        expect(find.text('Page Product'), findsNothing);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Trans')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: pushReplacement from a transPage replaces on the right',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/trans"]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/trans': (BuildContext context) => _buildPage('Trans'),
              '/product': (BuildContext context) => _buildPage('Product'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/trans');
        await tester.pumpAndSettle();

        Navigator.pushReplacementNamed(tester.element(find.text('Page Trans')), '/product');
        await tester.pumpAndSettle();
        expect(find.text('Page Trans'), findsNothing);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Product')));
        await tester.pumpAndSettle();
        expect(find.text('Page Trans'), findsNothing);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: nested transPages stack on the right and pop restores the previous trans',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/checkout","/address","/edit"]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
              '/checkout': (BuildContext context) => _buildPage('Checkout'),
              '/address': (BuildContext context) => _buildPage('Address'),
              '/edit': (BuildContext context) => _buildPage('Edit'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Product')), '/checkout');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Checkout')).dx, closeTo(900, 2));

        Navigator.pushNamed(tester.element(find.text('Page Checkout')), '/address');
        await tester.pump();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Address')).dx, closeTo(900, 2));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Address')).dx, closeTo(900, 2));

        Navigator.pushNamed(tester.element(find.text('Page Address')), '/edit');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Edit')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Edit')));
        await tester.pumpAndSettle();
        expect(find.text('Page Edit'), findsNothing);
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Address')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Address')));
        await tester.pumpAndSettle();
        expect(find.text('Page Address'), findsNothing);
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Checkout')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Checkout')));
        await tester.pumpAndSettle();
        expect(find.text('Page Checkout'), findsNothing);
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));

        Navigator.pushNamed(tester.element(find.text('Page Category')), '/other');
        await tester.pumpAndSettle();
        expect(find.text('Page Product'), findsNothing);
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Other')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping ignores pagePairs: a later push still does right-to-left',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/other');
        await tester.pumpAndSettle();

        // Shopping right-pushes-left: detail becomes the new left. If pagePairs leaked,
        // spec would stay pinned on the left.
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Other')).dx, closeTo(900, 2));
        expect(find.text('Page Spec'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation ignores transPages: the trans route stays on the stack',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/trans"]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/trans': (BuildContext context) => _buildPage('Trans'),
              '/product': (BuildContext context) => _buildPage('Product'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/trans');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Trans')), '/product');
        await tester.pumpAndSettle();
        expect(find.text('Page Trans'), findsNothing);
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Product')));
        await tester.pumpAndSettle();
        // If transPages leaked, the trans route would have been replaced.
        expect(find.text('Page Trans'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Trans')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation pagePairs pin the from-page on the left',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"enableWideWindowSplit":true,"homePage":"/home","mode":1,'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pumpAndSettle();

        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
        expect(find.text('Page Home'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs does not pin a buried from-page under another caller',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"enableWideWindowSplit":true,"homePage":"/home","mode":1,'
          '"pagePairs":[{"from":"/list","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: _pages(<String>['Home', 'List', 'Search', 'Detail']),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/list');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page List')), '/search');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Search')).dx, closeTo(900, 2));

        Navigator.pushNamed(tester.element(find.text('Page Search')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        Navigator.of(tester.element(find.text('Page Detail'))).pop();
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Search')).dx, closeTo(900, 2));
        expect(find.text('Page Detail'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs matches a global Navigator push and wildcard target',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/spec","to":"*"}]}}',
        );
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navigatorKey,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        navigatorKey.currentState!.pushNamed('/spec');
        await tester.pumpAndSettle();
        navigatorKey.currentState!.pushNamed('/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs replaces the right detail when the left page selects another one',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/spec","to":"/detailA"},'
          '{"from":"/spec","to":"/detailB"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detailA': (BuildContext context) => _buildPage('Detail A'),
              '/detailB': (BuildContext context) => _buildPage('Detail B'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detailA');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));

        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detailB');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail B'), findsOneWidget);

        Navigator.pop(tester.element(find.text('Page Detail B')));
        await tester.pumpAndSettle();
        expect(find.text('Page Detail A'), findsNothing);
        expect(find.text('Page Spec'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy replace', () {
    testWidgets('shopping: pushReplacement from sole home keeps normal replacement '
        '(design sec 5.3: plain-push conversion is navigation-mode only)', (
      WidgetTester tester,
    ) async {
      await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

      await tester.pumpWidget(
        _buildSplitViewApp(
          initialRoute: '/home',
          routes: <String, WidgetBuilder>{
            '/home': (BuildContext context) => _buildPage('Home'),
            '/detail': (BuildContext context) => _buildPage('Detail'),
            '/other': (BuildContext context) => _buildPage('Other'),
          },
        ),
      );
      await tester.pumpAndSettle();

      final BuildContext homeContext = tester.element(find.text('Page Home'));
      Navigator.of(homeContext).pushReplacementNamed('/detail');
      await tester.pumpAndSettle();

      // The sole home base has no right stack to clear, so the
      // replacement must replace: home is disposed, detail alone remains.
      expect(find.text('Page Detail'), findsOneWidget);
      expect(find.text('Page Home'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.ohos));

    testWidgets('navigation: pushReplacement to a home page does not trip the '
        'replacement assert', (WidgetTester tester) async {
      await _setupSplitViewEnvironment(tester, homePage: '/home');

      await tester.pumpWidget(
        _buildSplitViewApp(
          initialRoute: '/home',
          routes: <String, WidgetBuilder>{
            '/home': (BuildContext context) => _buildPage('Home'),
            '/detail': (BuildContext context) => _buildPage('Detail'),
          },
        ),
      );
      await tester.pumpAndSettle();

      final BuildContext homeContext = tester.element(find.text('Page Home'));
      Navigator.pushNamed(homeContext, '/detail');
      await tester.pumpAndSettle();

      final BuildContext detailContext = tester.element(find.text('Page Detail'));
      Navigator.of(detailContext).pushReplacementNamed('/home');
      await tester.pumpAndSettle();

      // Pre-fix the clear-all stack reset ran on the replacement path and
      // tripped the pushReplacement debug assert; now the entry keeps its
      // original state and the replacement completes normally.
      expect(find.text('Page Home'), findsOneWidget);
      expect(find.text('Page Detail'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.ohos));

    testWidgets(
      'shopping: replacing from the visible left delivers the replacement result',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();
        final BuildContext detailContext = tester.element(find.text('Page Detail'));
        Navigator.pushNamed(detailContext, '/spec');
        await tester.pumpAndSettle();

        final dynamic specPopped = ModalRoute.of(tester.element(find.text('Page Spec')))!.popped;

        // Replacing from the visible left page clears the right stack; the
        // cleared top must receive the replacement result (pre-fix it got
        // null, diverging from HEAD's replacement contract).
        Navigator.of(
          detailContext,
        ).pushReplacementNamed<Object?, Object?>('/other', result: 'replaced');
        await tester.pumpAndSettle();

        expect(await specPopped, 'replaced');
        expect(find.text('Page Detail'), findsOneWidget);
        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Spec', skipOffstage: false), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets('popup route keeps isCurrent semantics for splitViewRouteIsShown '
        '(design sec 5.5)', (WidgetTester tester) async {
      await _setupSplitViewEnvironment(tester, homePage: '/home');

      await tester.pumpWidget(
        _buildSplitViewApp(
          initialRoute: '/home',
          routes: <String, WidgetBuilder>{
            '/home': (BuildContext context) => _buildPage('Home'),
            '/detail': (BuildContext context) => _buildPage('Detail'),
          },
        ),
      );
      await tester.pumpAndSettle();

      final BuildContext homeContext = tester.element(find.text('Page Home'));
      Navigator.pushNamed(homeContext, '/detail');
      await tester.pumpAndSettle();
      final Route<void> detailRoute = ModalRoute.of(tester.element(find.text('Page Detail')))!;

      final popup = _TestPopupRoute(label: 'Popup');
      Navigator.of(tester.element(find.text('Page Detail'))).push<void>(popup);
      await tester.pumpAndSettle();

      // A popup is never a pane route: while split view is visible its
      // splitViewRouteIsShown must follow isCurrent so its focus scope is not
      // skipped by focus traversal.
      expect(popup.isCurrent, isTrue);
      expect(splitViewRouteIsShown(popup), isTrue);
      expect(splitViewRouteIsShown(detailRoute), isTrue);

      Navigator.of(tester.element(find.text('Page Popup'))).pop();
      await tester.pumpAndSettle();

      expect(popup.isCurrent, isFalse);
      expect(splitViewRouteIsShown(popup), isFalse);
      expect(splitViewRouteIsShown(detailRoute), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.ohos));

    testWidgets(
      'a popup named like home does not clear the history',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        final Route<dynamic> home = ModalRoute.of(tester.element(find.text('Page Home')))!;
        final Route<dynamic> detail = ModalRoute.of(tester.element(find.text('Page Detail')))!;

        Navigator.of(tester.element(find.text('Page Detail'))).push<void>(
          _TestPopupRoute(
            settings: const RouteSettings(name: '/home'),
            label: 'Popup',
          ),
        );
        await tester.pumpAndSettle();

        expect(home.isActive, isTrue);
        expect(detail.isActive, isTrue);
        expect(find.text('Page Popup'), findsOneWidget);

        Navigator.of(tester.element(find.text('Page Popup'))).pop();
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Detail'), findsOneWidget);

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/other');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);
        expect(find.text('Page Other'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pushing home clears a popup together with the old page stack',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        final BuildContext detailContext = tester.element(find.text('Page Detail'));
        Navigator.of(detailContext).push<void>(_TestPopupRoute(label: 'Popup'));
        await tester.pumpAndSettle();

        Navigator.of(detailContext).pushNamed('/home');
        await tester.pumpAndSettle();
        expect(find.text('Page Popup'), findsNothing);
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pushing home from the sole home page keeps the existing route',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();
        final Route<dynamic> home = ModalRoute.of(tester.element(find.text('Page Home')))!;

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/home');
        await tester.pumpAndSettle();

        expect(home.isActive, isTrue);
        expect(find.text('Page Home'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping popup skips pane focus traversal',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        final homeFocus = FocusNode(debugLabel: 'home');
        final detailFocus = FocusNode(debugLabel: 'detail');
        final popupFocus = FocusNode(debugLabel: 'popup');
        addTearDown(homeFocus.dispose);
        addTearDown(detailFocus.dispose);
        addTearDown(popupFocus.dispose);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) =>
                  Focus(focusNode: homeFocus, child: _buildPage('Home')),
              '/detail': (BuildContext context) =>
                  Focus(focusNode: detailFocus, child: _buildPage('Detail')),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        expect(FocusScope.of(tester.element(find.text('Page Home'))).skipTraversal, isFalse);
        expect(FocusScope.of(tester.element(find.text('Page Detail'))).skipTraversal, isFalse);
        final NavigatorState nav = Navigator.of(tester.element(find.text('Page Home')));
        expect(navigatorSplitViewPopupCoversPanes(nav), isFalse);

        Navigator.of(tester.element(find.text('Page Detail'))).push<void>(
          RawDialogRoute<void>(
            barrierDismissible: false,
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) {
              return Focus(autofocus: true, focusNode: popupFocus, child: const Text('Page Popup'));
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(FocusScope.of(tester.element(find.text('Page Home'))).skipTraversal, isTrue);
        expect(FocusScope.of(tester.element(find.text('Page Detail'))).skipTraversal, isTrue);
        expect(FocusScope.of(tester.element(find.text('Page Popup'))).skipTraversal, isFalse);
        expect(navigatorSplitViewPopupCoversPanes(nav), isTrue);
        expect(popupFocus.hasPrimaryFocus, isTrue);

        popupFocus.nextFocus();
        expect(homeFocus.hasPrimaryFocus, isFalse);
        expect(detailFocus.hasPrimaryFocus, isFalse);

        Navigator.of(tester.element(find.text('Page Popup'))).pop();
        await tester.pumpAndSettle();
        expect(FocusScope.of(tester.element(find.text('Page Home'))).skipTraversal, isFalse);
        expect(FocusScope.of(tester.element(find.text('Page Detail'))).skipTraversal, isFalse);
        expect(navigatorSplitViewPopupCoversPanes(nav), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a page covered before home is ready is skipped by focus traversal',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        final homeFocus = FocusNode(debugLabel: 'home');
        final listFocus = FocusNode(debugLabel: 'list');
        addTearDown(homeFocus.dispose);
        addTearDown(listFocus.dispose);

        PageRouteBuilder<void> focusRoute(String name, FocusNode node) {
          final String id = name.substring(1);
          return PageRouteBuilder<void>(
            settings: RouteSettings(name: name),
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                Focus(focusNode: node, child: _buildPage(id[0].toUpperCase() + id.substring(1))),
          );
        }

        // A deep link starts above home, so home is never the top route and
        // is not ready. Every page then shares one stack.
        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              onGenerateInitialRoutes: (NavigatorState _, String _) => <Route<dynamic>>[
                focusRoute('/home', homeFocus),
                focusRoute('/list', listFocus),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page Home'), findsNothing);
        expect(
          FocusScope.of(tester.element(find.text('Page Home', skipOffstage: false))).skipTraversal,
          isTrue,
        );
        expect(FocusScope.of(tester.element(find.text('Page List'))).skipTraversal, isFalse);

        listFocus.requestFocus();
        await tester.pump();
        // Pre-fix traversal entered the covered page, which is never laid
        // out, and threw.
        listFocus.nextFocus();
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(homeFocus.hasFocus, isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets('shopping: left-pane base page is offstage, excluded from semantics, '
        'and keeps state', (WidgetTester tester) async {
      await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

      await tester.pumpWidget(
        _buildSplitViewApp(
          initialRoute: '/home',
          routes: <String, WidgetBuilder>{
            '/home': (BuildContext context) => _buildPage('Home'),
            '/category': (BuildContext context) => _buildPage('Category'),
            '/product': (BuildContext context) => _buildPage('Product'),
          },
        ),
      );
      await tester.pumpAndSettle();

      final BuildContext homeContext = tester.element(find.text('Page Home'));
      Navigator.pushNamed(homeContext, '/category');
      await tester.pumpAndSettle();
      final BuildContext categoryContext = tester.element(find.text('Page Category'));
      Navigator.pushNamed(categoryContext, '/product');
      await tester.pumpAndSettle();

      // 3 pages: left = category, right = product, home in leftBase.
      final SemanticsHandle handle = tester.ensureSemantics();
      // Offstage pages are skipped by the default finder and produce no
      // semantics nodes; pre-fix the left-base page stayed mounted in the
      // left-pane overlay, hit-testable and present in the tree.
      expect(find.text('Page Home'), findsNothing);
      expect(find.text('Page Category'), findsOneWidget);
      expect(find.text('Page Product'), findsOneWidget);
      // ... but its state is kept alive in the base overlay.
      expect(find.text('Page Home', skipOffstage: false), findsOneWidget);
      expect(
        TickerMode.valuesOf(tester.element(find.text('Page Home', skipOffstage: false))).enabled,
        isFalse,
      );
      expect(TickerMode.valuesOf(tester.element(find.text('Page Category'))).enabled, isTrue);
      expect(TickerMode.valuesOf(tester.element(find.text('Page Product'))).enabled, isTrue);
      handle.dispose();

      // Popping back restores it.
      Navigator.of(tester.element(find.text('Page Product'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Page Home', skipOffstage: false), findsOneWidget);
      Navigator.of(tester.element(find.text('Page Category'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Page Home'), findsOneWidget);
      expect(find.text('Page Category'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.ohos));
  });

  // ─── shopping-mode coverage gaps from the design (sec 5.2 / 5.3 / 7.2) ──

  group('SplitViewNavigatorPolicy shopping coverage', () {
    testWidgets(
      'shopping: fade from visible left is visible on the second replace',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        PageRouteBuilder<void> fadeRoute(String label) {
          return PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 600),
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                _buildPage(label),
            transitionsBuilder:
                (
                  BuildContext context,
                  Animation<double> animation,
                  Animation<double> secondaryAnimation,
                  Widget child,
                ) {
                  return FadeTransition(opacity: animation, child: child);
                },
          );
        }

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();

        final PageRouteBuilder<void> first = fadeRoute('FadeA');
        Navigator.push<void>(tester.element(find.text('Page Home')), first);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page FadeA')).dx, closeTo(900, 2));

        final PageRouteBuilder<void> second = fadeRoute('FadeB');
        Navigator.push<void>(tester.element(find.text('Page Home')), second);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        // A plain push from the left pops the right stack: FadeA fades out
        // while FadeB fades in (pre-fix FadeA was completed and stayed fully
        // opaque under FadeB, hiding the fade).
        expect(first.animation!.status, AnimationStatus.reverse);
        expect(first.animation!.value, inExclusiveRange(0.01, 0.99));
        expect(second.animation!.status, AnimationStatus.forward);
        expect(second.animation!.value, inExclusiveRange(0.01, 0.99));
        expect(tester.getCenter(find.text('Page FadeB')).dx, closeTo(900, 2));
        await tester.pumpAndSettle();
        expect(find.text('Page FadeA', skipOffstage: false), findsNothing);
        expect(tester.getCenter(find.text('Page FadeB')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: same-named push still uses the second-from-top as the left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        void pushDetail(BuildContext from, String label) {
          Navigator.push(
            from,
            PageRouteBuilder<void>(
              settings: const RouteSettings(name: '/detail'),
              pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                  _buildPage(label),
            ),
          );
        }

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        pushDetail(tester.element(find.text('Page Category')), 'Detail A');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail A')).dx, closeTo(900, 2));

        pushDetail(tester.element(find.text('Page Detail A')), 'Detail B');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail A')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail B')).dx, closeTo(900, 2));

        await Navigator.maybePop(tester.element(find.text('Page Detail B')));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail A')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    for (final mode in <int>[0, 1]) {
      final modeName = mode == 0 ? 'shopping' : 'navigation';
      Future<void> configureConveyor(WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: mode);
        await _pushSplitConfig(
          tester,
          jsonEncode(<String, dynamic>{
            'enableWideWindowSplit': true,
            'homePage': '/home',
            'relatedPage': '/guide',
            'mode': mode,
            'pagePairs': <Map<String, String>>[
              <String, String>{'from': '/mail', 'to': '/compose'},
            ],
          }),
        );
      }

      testWidgets(
        'conveyor waits for a slow first layout in $modeName mode',
        (WidgetTester tester) async {
          await configureConveyor(tester);
          var prepared = false;
          await tester.pumpWidget(
            _buildSplitViewApp(
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/guide': (BuildContext context) => _buildPage('Guide'),
                '/mail': (BuildContext context) => _buildPage('Mail'),
                '/compose': (BuildContext context) => LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    if (!prepared) {
                      prepared = true;
                      // Cold construction can block longer than the 300ms
                      // conveyor. It must not consume the animation's time.
                      (tester.binding as AutomatedTestWidgetsFlutterBinding).elapseBlocking(
                        const Duration(milliseconds: 400),
                      );
                    }
                    return _buildPage('Compose');
                  },
                ),
              },
            ),
          );
          await tester.pumpAndSettle();
          Navigator.pushNamed(tester.element(find.text('Page Home')), '/mail');
          await tester.pumpAndSettle();

          Navigator.pushNamed(tester.element(find.text('Page Mail')), '/compose');
          await tester.pump(); // Mount and lay out the flying panes.
          expect(prepared, isTrue);
          await tester.pump(); // The animation starts after the slow frame.
          expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(900, 2));

          await tester.pump(const Duration(milliseconds: 150));
          final double midX = tester.getCenter(find.text('Page Mail')).dx;
          expect(midX, inExclusiveRange(320, 600));
          await tester.pumpAndSettle();
          expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(300, 2));
          expect(tester.getCenter(find.text('Page Compose')).dx, closeTo(900, 2));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.ohos),
      );

      testWidgets(
        'conveyor keeps pane followers behind their flying anchors in $modeName mode',
        (WidgetTester tester) async {
          await configureConveyor(tester);
          final link = LayerLink();
          await tester.pumpWidget(
            _buildSplitViewApp(
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/guide': (BuildContext context) => _buildPage('Guide'),
                '/mail': (BuildContext context) =>
                    CompositedTransformTarget(link: link, child: _buildPage('Mail')),
                '/compose': (BuildContext context) => _buildPage('Compose'),
              },
            ),
          );
          await tester.pumpAndSettle();
          Navigator.pushNamed(tester.element(find.text('Page Home')), '/mail');
          await tester.pumpAndSettle();

          final follower = OverlayEntry(
            builder: (BuildContext context) => CompositedTransformFollower(
              link: link,
              child: const SizedBox(width: 10, height: 10, child: Text('Handle')),
            ),
          );
          Overlay.of(tester.element(find.text('Page Mail')), rootOverlay: true).insert(follower);
          await tester.pump();
          expect(find.text('Handle'), findsOneWidget);

          // Text selection handles live in the pane overlay, outside the
          // route entries that are moved to the flying layer.
          Navigator.pushNamed(tester.element(find.text('Page Mail')), '/compose');
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.text('Handle'), findsNothing);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));
          expect(tester.takeException(), isNull);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Handle'), findsOneWidget);
          follower.remove();
          follower.dispose();
        },
        variant: TargetPlatformVariant.only(TargetPlatform.ohos),
      );

      testWidgets(
        'conveyor can be disposed before its first frame in $modeName mode',
        (WidgetTester tester) async {
          await configureConveyor(tester);
          await tester.pumpWidget(
            _buildSplitViewApp(
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/guide': (BuildContext context) => _buildPage('Guide'),
                '/mail': (BuildContext context) => _buildPage('Mail'),
                '/compose': (BuildContext context) => _buildPage('Compose'),
              },
            ),
          );
          await tester.pumpAndSettle();
          Navigator.pushNamed(tester.element(find.text('Page Home')), '/mail');
          await tester.pumpAndSettle();

          Navigator.pushNamed(tester.element(find.text('Page Mail')), '/compose');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.ohos),
      );
    }

    testWidgets(
      'conveyor: old right page is mid-flight at 150ms and settles into the left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        // [Home | Detail] → push Spec: conveyor flies Detail right → left.
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/spec');
        await tester.pump(); // Prepare the flying panes.
        await tester.pump(); // Start the animation at t = 0.
        await tester.pump(const Duration(milliseconds: 150));
        final double midX = tester.getCenter(find.text('Page Detail')).dx;

        await tester.pumpAndSettle();
        final double settleX = tester.getCenter(find.text('Page Detail')).dx;

        // Mid-flight: already left of the right-pane origin (600) but not yet
        // at the left settle position; after settling it sits in the left pane
        // and the new page owns the right pane (design sec 5.7 / 10.1).
        expect(midX, lessThan(600));
        expect(midX, greaterThan(settleX + 20));
        expect(settleX, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'RTL conveyor push and pop keep off-screen pages outside the window',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await tester.pumpWidget(
          _buildSplitViewApp(
            textDirection: TextDirection.rtl,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(300, 2));

        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/spec');
        await tester.pump();
        await tester.pump();
        // Incoming Spec enters from the physical left; Home exits right.
        expect(tester.getCenter(find.text('Page Spec')).dx, lessThan(0));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(300, 2));

        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.getCenter(find.text('Page Home')).dx, greaterThan(1200));
        expect(tester.getCenter(find.text('Page Detail')).dx, inExclusiveRange(600, 880));
        expect(tester.getCenter(find.text('Page Spec')).dx, lessThan(300));

        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));

        Navigator.of(tester.element(find.text('Page Spec'))).pop();
        await tester.pump();
        await tester.pump();
        expect(tester.getCenter(find.text('Page Home')).dx, greaterThan(1200));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));

        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(300, 2));
        expect(find.text('Page Spec'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'conveyor: flying page reads its own rect width, never the full window',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        // The shopping demo derives card aspect ratios from
        // MediaQuery.size.width; the conveyor lifts pages out of the pane
        // MediaQuery scopes, so every sample must still pair the media width
        // with the width the page is actually laid out at (pre-fix the flight
        // frames read the full 1200 window and the cards visibly resized).
        final samples = <({double mqWidth, double layoutWidth})>[];
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _MqWidthProbePage('Detail', samples),
              '/spec': (BuildContext context) => _buildPage('Spec'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        samples.clear();

        // [Home | Detail] → push Spec: Detail lifts into the conveyor layer.
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/spec');
        await tester.pump(); // first flight frame (t = 0, still at right rect)
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();

        expect(samples, isNotEmpty);
        for (final sample in samples) {
          expect(sample.mqWidth, closeTo(sample.layoutWidth, 2.0));
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'conveyor transition suppression skips routes that are not in flight',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navKey,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/spec');
        await tester.pumpAndSettle();

        // Stack [Home(leftBase), Detail | Spec]: pushing Other flies Spec
        // right → left. Home stays in leftBase and must NOT count as in flight
        // (pre-fix the global gate suppressed every route's transitions).
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/other');
        await tester.pump(); // build the first flight frame at t = 0
        await tester.pump(const Duration(milliseconds: 150));

        final Route<dynamic> homeRoute = ModalRoute.of(
          tester.element(find.text('Page Home', skipOffstage: false)),
        )!;
        final Route<dynamic> specRoute = ModalRoute.of(tester.element(find.text('Page Spec')))!;
        expect(navigatorSuppressesSplitTransition(navKey.currentState!, homeRoute), isFalse);
        expect(navigatorSuppressesSplitTransition(navKey.currentState!, specRoute), isTrue);

        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: pushing from home does not suppress the right-pane transition',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navKey,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final ModalRoute<dynamic> categoryRoute = ModalRoute.of(
          tester.element(find.text('Page Category')),
        )!;
        expect(navigatorSuppressesSplitTransition(navKey.currentState!, categoryRoute), isFalse);
        expect(categoryRoute.animation!.status, AnimationStatus.forward);

        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'without drawableRectHook panes see the window FlutterView',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        expect(View.of(tester.element(find.text('Page Detail'))), same(tester.view));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'drawableRectHook reports a pane-sized FlutterView',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"drawableRectHook":true}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        expect(View.of(tester.element(find.text('Page Detail'))), isNot(same(tester.view)));
        final double panePhysicalWidth = View.of(
          tester.element(find.text('Page Detail')),
        ).physicalSize.width;
        expect(panePhysicalWidth, lessThan(tester.view.physicalSize.width * 0.6));
        expect(panePhysicalWidth, greaterThan(tester.view.physicalSize.width * 0.4));
        expect(
          View.of(tester.element(find.text('Page Detail'))).physicalConstraints.maxWidth,
          lessThan(tester.view.physicalConstraints.maxWidth * 0.6),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'drawableRectHook does not produce NaN width when a zero-width pane has unbounded view constraints',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"drawableRectHook":true}}',
        );

        await tester.pumpWidget(
          SizedBox(
            width: 1200,
            height: 900,
            child: _buildSplitViewApp(
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/detail': (BuildContext context) => _buildPage('Detail'),
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        SplitViewManager().setWindowStatus(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isSplitViewActive, isFalse);

        tester.view.physicalConstraints = const ViewConstraints();
        await tester.pump();

        final Iterable<Element> homes = find.text('Page Home', skipOffstage: false).evaluate();
        expect(homes, isNotEmpty);
        for (final element in homes) {
          final ViewConstraints constraints = View.of(element).physicalConstraints;
          expect(constraints.minWidth, isNotNaN);
          expect(constraints.maxWidth, isNotNaN);
          expect(constraints.maxWidth, double.infinity);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    for (final enableInSplitScreen in <bool>[false, true]) {
      testWidgets('drawableRectHook updates single-pane width during system split resize '
          '(enableInSplitScreen=$enableInSplitScreen)', (WidgetTester tester) async {
        final initialSize = enableInSplitScreen ? const Size(500, 900) : const Size(1200, 900);
        await _setupSplitViewEnvironment(tester, homePage: '/home', screenSize: initialSize);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"drawableRectHook":true,"enableInSplitScreen":$enableInSplitScreen}}',
        );
        final widths = <double>[];
        final detailWidths = <double>[];
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _ViewWidthProbePage(widths),
              '/detail': (BuildContext context) => _ViewWidthProbePage(detailWidths),
            },
          ),
        );
        await tester.pumpAndSettle();
        SplitViewManager().setWindowStatus(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isSplitViewActive, isFalse);

        final double dpr = tester.view.devicePixelRatio;
        final double initialPhysicalWidth = initialSize.width * dpr;
        expect(widths.last, closeTo(initialPhysicalWidth, 0.01));

        for (final logicalWidth in <double>[initialSize.width - 40, initialSize.width - 80]) {
          final int previousSampleCount = widths.length;
          tester.view.physicalSize = Size(logicalWidth, initialSize.height) * dpr;
          await tester.pumpAndSettle();
          expect(SplitViewManager().isSplitViewActive, isFalse);
          expect(widths.length, greaterThan(previousSampleCount));
          expect(widths.last, closeTo(logicalWidth * dpr, 0.01));
          expect(
            MediaQuery.sizeOf(tester.element(find.text('Page View width probe'))).width,
            closeTo(logicalWidth, 0.01),
          );
        }

        Navigator.pushNamed(tester.element(find.text('Page View width probe')), '/detail');
        await tester.pumpAndSettle();
        final int previousDetailSampleCount = detailWidths.length;
        final double detailLogicalWidth = initialSize.width - 120;
        tester.view.physicalSize = Size(detailLogicalWidth, initialSize.height) * dpr;
        await tester.pumpAndSettle();
        expect(SplitViewManager().isSplitViewActive, isFalse);
        expect(detailWidths.length, greaterThan(previousDetailSampleCount));
        expect(detailWidths.last, closeTo(detailLogicalWidth * dpr, 0.01));
        expect(
          MediaQuery.sizeOf(tester.element(find.text('Page View width probe'))).width,
          closeTo(detailLogicalWidth, 0.01),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.ohos));
    }

    testWidgets(
      'drawableRectHook updates a fullscreen cover when the window resizes',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"drawableRectHook":true,"enableInSplitScreen":true,'
          '"fullScreenPages":["/full"]}}',
        );
        final widths = <double>[];
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/full': (BuildContext context) => _ViewWidthProbePage(widths),
            },
          ),
        );
        await tester.pumpAndSettle();
        SplitViewManager().setWindowStatus(true);
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/full');
        await tester.pumpAndSettle();

        final int previousSampleCount = widths.length;
        tester.view.physicalSize = const Size(1100, 900) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(widths.length, greaterThan(previousSampleCount));
        expect(widths.last, closeTo(1100 * tester.view.devicePixelRatio, 0.01));
        expect(
          MediaQuery.sizeOf(tester.element(find.text('Page View width probe'))).width,
          closeTo(1100, 0.01),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a popup over a right-pane page stays in the right pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        var taps = 0;
        Navigator.push(
          tester.element(find.text('Page Detail')),
          _TestPopupRoute(onTap: () => taps++),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.byKey(_TestPopupRoute.buttonKey)).dx, closeTo(900, 2));
        await tester.tap(find.byKey(_TestPopupRoute.buttonKey));
        expect(taps, 1);

        Navigator.pop(tester.element(find.byKey(_TestPopupRoute.buttonKey)));
        await tester.pumpAndSettle();
        expect(find.byKey(_TestPopupRoute.buttonKey), findsNothing);
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy declarative pages', () {
    testWidgets(
      'pagePairs pins the outgoing page on a declarative push',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );
        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/spec')]);
        await tester.pumpAndSettle();
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/spec'), _NamePage('/detail')]);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final double midX = tester.getCenter(find.text('Page Spec')).dx;
        await tester.pumpAndSettle();
        final double settleX = tester.getCenter(find.text('Page Spec')).dx;
        expect(midX, lessThan(600));
        expect(midX, greaterThan(settleX + 20));
        expect(settleX, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/detail')]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        host.setPages(<Page<void>>[_NamePage('/home')]);
        await tester.pumpAndSettle();
        expect(find.text('Page Spec'), findsNothing);
        expect(find.text('Page Detail'), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
        expect(tester.state<NavigatorState>(find.byType(Navigator)).canPop(), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'dropping a pagePairs source removes it before home is ready',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );
        await tester.pumpWidget(
          _TestDependencies(
            child: _PagesHost(initialPages: <Page<void>>[_NamePage('/home'), _NamePage('/spec')]),
          ),
        );
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/spec'), _NamePage('/detail')]);
        await tester.pumpAndSettle();

        host.setPages(<Page<void>>[_NamePage('/home')]);
        await tester.pumpAndSettle();
        expect(find.text('Page Spec'), findsNothing);
        expect(find.text('Page Detail'), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
        expect(tester.state<NavigatorState>(find.byType(Navigator)).canPop(), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'home replacing the right pane does not promote a pagePairs from-page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/search","to":"*"}]}}',
        );
        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/search')]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Search')).dx, closeTo(900, 2));

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/mail')]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(900, 2));
        expect(find.text('Page Search'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets('declarative removal of home keeps it pinned while a route remains '
        'above it', (WidgetTester tester) async {
      await _setupSplitViewEnvironment(tester, homePage: '/home');

      await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
      await tester.pumpAndSettle();
      final _PagesHostState host = tester.state(find.byType(_PagesHost));
      // Cold start with home alone sets homePageReady.
      expect(find.text('Page Home'), findsOneWidget);

      host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/list')]);
      await tester.pumpAndSettle();
      expect(find.text('Page Home'), findsOneWidget);
      expect(find.text('Page List'), findsOneWidget);

      // Removing home from the declarative list must NOT dispose it while
      // /list still sits above it: home stays the preserved left pin.
      host.setPages(<Page<void>>[_NamePage('/list')]);
      await tester.pumpAndSettle();
      expect(find.text('Page Home'), findsOneWidget);
      expect(find.text('Page List'), findsOneWidget);

      // With the genuine home preserved at the bottom and exactly one
      // route above it, maybePop reports the app-exit bubble (false).
      final BuildContext listContext = tester.element(find.text('Page List'));
      final bool bubbled = await Navigator.maybePop(listContext);
      await tester.pumpAndSettle();
      expect(bubbled, isFalse);
      expect(find.text('Page Home'), findsOneWidget);
      expect(find.text('Page List'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.ohos));
    testWidgets(
      'shopping: declarative removal of home keeps it pinned while a route remains above it',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        expect(find.text('Page Home'), findsOneWidget);

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/list')]);
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page List'), findsOneWidget);

        // Shopping must preserve home too: dropping it from the declarative
        // list while a route remains above it must not dispose the left
        // home pane (pre-fix the shopping strategy never preserved home).
        host.setPages(<Page<void>>[_NamePage('/list')]);
        await tester.pumpAndSettle();
        expect(find.text('Page Home', skipOffstage: false), findsOneWidget);
        expect(find.text('Page List'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: declarative push flies the old right page into the left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/list')]);
        await tester.pumpAndSettle();

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/list'), _NamePage('/detail')]);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final double midX = tester.getCenter(find.text('Page List')).dx;
        await tester.pumpAndSettle();
        final double settleX = tester.getCenter(find.text('Page List')).dx;
        expect(midX, lessThan(600));
        expect(midX, greaterThan(settleX + 20));
        expect(settleX, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: declarative page from left drops an imperative right page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        Navigator.of(tester.element(find.text('Page Home'))).push(
          PageRouteBuilder<void>(
            settings: const RouteSettings(name: '/edit'),
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                _buildPage('Edit'),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Edit')).dx, closeTo(900, 2));

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/list')]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page List')).dx, closeTo(900, 2));
        expect(find.text('Page Edit'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: declarative page in a narrow window keeps an imperative route',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          mode: 0,
          screenSize: const Size(500, 900),
        );

        final observer = _RelatedRouteObserver();
        await tester.pumpWidget(
          _TestDependencies(child: _PagesHost(observers: <NavigatorObserver>[observer])),
        );
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        Navigator.of(tester.element(find.text('Page Home'))).push(
          PageRouteBuilder<void>(
            settings: const RouteSettings(name: '/edit'),
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                _buildPage('Edit'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page Edit'), findsOneWidget);
        observer.popped.clear();

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/list')]);
        await tester.pumpAndSettle();
        expect(find.text('Page List'), findsOneWidget);
        expect(find.text('Page Edit', skipOffstage: false), findsOneWidget);
        expect(observer.popped, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: declarative transPage keeps the old left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/login"]}}',
        );
        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/category')]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(900, 2));
        final Route<dynamic> categoryRoute = ModalRoute.of(
          tester.element(find.text('Page Category')),
        )!;

        host.setPages(<Page<void>>[
          _NamePage('/home'),
          _NamePage('/category'),
          _NamePage('/login'),
        ]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Login')).dx, closeTo(900, 2));
        expect(splitViewRouteIsShown(categoryRoute), isFalse);

        host.setPages(<Page<void>>[_NamePage('/home'), _NamePage('/category')]);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'maybePop closes a popup above a preserved home instead of bubbling',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');

        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));
        expect(find.text('Page Home'), findsOneWidget);

        // Drop home from `pages`: it stays preserved at _history[0] (see
        // the tests above) with /list above it.
        host.setPages(<Page<void>>[_NamePage('/list')]);
        await tester.pumpAndSettle();
        expect(find.text('Page Home', skipOffstage: false), findsOneWidget);
        expect(find.text('Page List'), findsOneWidget);

        // Pop /list imperatively so the dialog below becomes the only
        // route above the preserved home (history[1]).
        final BuildContext listContext = tester.element(find.text('Page List'));
        Navigator.pop(listContext);
        await tester.pumpAndSettle();
        expect(find.text('Page List'), findsNothing);

        // A dialog above the preserved home is history[1] and the top:
        // maybePop must close it, not report the app-exit bubble.
        final BuildContext homeContext = tester.element(
          find.text('Page Home', skipOffstage: false),
        );
        Navigator.of(homeContext).push(_TestPopupRoute(label: 'Dialog'));
        await tester.pumpAndSettle();
        expect(find.text('Page Dialog'), findsOneWidget);

        final bool popped = await Navigator.maybePop(homeContext);
        await tester.pumpAndSettle();
        expect(popped, isTrue);
        expect(find.text('Page Dialog'), findsNothing);
        expect(find.text('Page Home', skipOffstage: false), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'declarative removal of duplicate homes disposes the unparked copy',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        final disposed = <String>[];

        await tester.pumpWidget(const _TestDependencies(child: _PagesHost()));
        await tester.pumpAndSettle();
        final _PagesHostState host = tester.state(find.byType(_PagesHost));

        // Two same-named homes with distinct keys, plus a detail page.
        host.setPages(<Page<void>>[
          _DisposeTrackingPage('/home', key: const ValueKey<String>('home-a'), disposed: disposed),
          _DisposeTrackingPage('/home', key: const ValueKey<String>('home-b'), disposed: disposed),
          _NamePage('/list'),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Page Home', skipOffstage: false), findsNWidgets(2));
        expect(find.text('Page List'), findsOneWidget);

        // Removing both homes parks the cached home [_RouteEntry]; the
        // other must leave through the delegate's pop path. Pre-fix it was
        // dropped from _history by name without ever being disposed.
        host.setPages(<Page<void>>[_NamePage('/list')]);
        await tester.pumpAndSettle();
        expect(disposed, <String>['/home']);
        expect(find.text('Page Home', skipOffstage: false), findsOneWidget);
        expect(find.text('Page List'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy relatedPage', () {
    testWidgets(
      'related page is visible but absent from the stack and observer events',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"relatedPage":"/related"}}',
        );
        expect(SplitViewConfig().relatedPage, '/related');

        final navigatorKey = GlobalKey<NavigatorState>();
        final observer = _RelatedRouteObserver();
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            navigatorKey: navigatorKey,
            observers: <NavigatorObserver>[observer],
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => _buildPage('Related'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);
        final NavigatorState navigator = navigatorKey.currentState!;
        final ModalRoute<dynamic> home = ModalRoute.of(tester.element(find.text('Page Home')))!;
        final ModalRoute<dynamic> related = ModalRoute.of(
          tester.element(find.text('Page Related')),
        )!;
        expect(home.isCurrent, isTrue);
        expect(home.isFirst, isTrue);
        expect(home.canPop, isFalse);
        expect(related.settings.name, '/related');
        expect(related.isActive, isTrue);
        expect(related.isCurrent, isTrue);
        expect(related.isFirst, isTrue);
        expect(related.canPop, isFalse);
        expect(splitViewRouteIsShown(related), isTrue);
        expect(splitViewVisibleRoutesOf(navigator)!.value.right, same(related));
        expect(navigator.canPop(), isFalse);
        expect(await navigator.maybePop(), isFalse);
        expect(observer.pushed, <String?>['/home']);
        expect(observer.topChanged, <String?>['/home']);

        navigator.push(_TestPopupRoute(label: 'Popup'));
        await tester.pumpAndSettle();
        expect(related.isActive, isTrue);
        expect(related.isFirst, isTrue);
        expect(related.isCurrent, isFalse);
        expect(related.canPop, isFalse);
        navigator.pop();
        await tester.pumpAndSettle();
        expect(related.isCurrent, isTrue);
        expect(observer.pushed, <String?>['/home', null]);
        expect(observer.popped, <String?>[null]);

        Navigator.pushNamed(tester.element(find.text('Page Related')), '/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
        expect(related.isActive, isTrue);
        expect(related.isCurrent, isFalse);
        expect(related.isFirst, isTrue);
        expect(related.canPop, isFalse);
        expect(splitViewRouteIsShown(related), isFalse);
        expect(home.isCurrent, isFalse);
        expect(home.isFirst, isTrue);
        final ModalRoute<dynamic> detail = ModalRoute.of(tester.element(find.text('Page Detail')))!;
        expect(detail.isCurrent, isTrue);
        expect(detail.isFirst, isFalse);
        expect(detail.canPop, isTrue);
        expect(observer.pushed, <String?>['/home', null, '/detail']);
        expect(observer.topChanged, <String?>['/home', null, '/home', '/detail']);

        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);
        expect(splitViewVisibleRoutesOf(navigator)!.value.right, same(related));
        expect(detail.isActive, isFalse);
        expect(detail.isCurrent, isFalse);
        expect(detail.isFirst, isFalse);
        expect(detail.canPop, isFalse);
        expect(observer.popped, <String?>[null, '/detail']);
        expect(observer.topChanged.last, '/home');

        await tester.pumpWidget(const SizedBox.shrink());
        expect(related.isActive, isFalse);
        expect(related.isCurrent, isFalse);
        expect(related.isFirst, isFalse);
        expect(related.canPop, isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping mode also shows the detached relatedPage',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"relatedPage":"/related"}}',
        );
        expect(SplitViewConfig().isShoppingMode, isTrue);
        expect(SplitViewConfig().relatedPage, '/related');

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => _buildPage('Related'),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        // Both modes show the independent related page beside home.
        expect(find.text('Page Related'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    for (final mode in <int>[0, 1]) {
      testWidgets(
        '${mode == 0 ? 'shopping' : 'navigation'}: relatedPage pushReplacement does not replace home',
        (WidgetTester tester) async {
          await _setupSplitViewEnvironment(tester, homePage: '/home', mode: mode);
          await _pushSplitConfig(
            tester,
            '{"splitOptions":{"mode":$mode,"homePage":"/home","enableWideWindowSplit":true,'
            '"relatedPage":"/related"}}',
          );
          final navigatorKey = GlobalKey<NavigatorState>();
          await tester.pumpWidget(
            _buildSplitViewApp(
              navigatorKey: navigatorKey,
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/related': (BuildContext context) => _buildPage('Related'),
                '/detail': (BuildContext context) => _buildPage('Detail'),
              },
            ),
          );
          await tester.pumpAndSettle();
          final Route<dynamic> homeRoute = ModalRoute.of(tester.element(find.text('Page Home')))!;
          expect(find.text('Page Related'), findsOneWidget);

          Navigator.of(tester.element(find.text('Page Related'))).pushReplacementNamed('/detail');
          await tester.pumpAndSettle();

          expect(find.text('Page Home'), findsOneWidget);
          expect(homeRoute.isActive, isTrue);
          expect(find.text('Page Detail'), findsOneWidget);
          expect(navigatorKey.currentState!.canPop(), isTrue);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.ohos),
      );
    }

    testWidgets(
      'relatedPage does not create an app-icon placeholder during repeated pushes',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"relatedPage":"/related","disablePlaceholder":false}}',
        );
        const testIconBase64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        SplitViewConfig().setPlaceholderIconData(testIconBase64);
        SplitViewManager().initDefaultPlaceholderBuilder();

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => _buildPage('Related'),
            },
          ),
        );
        expect(find.byType(Image, skipOffstage: false), findsNothing);
        await tester.pumpAndSettle();
        expect(SplitViewConfig().disablePlaceholder, isFalse);
        expect(find.text('Page Related'), findsOneWidget);
        expect(find.byType(Image, skipOffstage: false), findsNothing);

        for (var i = 0; i < 3; i++) {
          Navigator.pushNamed(tester.element(find.text('Page Home')), '/related');
          await tester.pump();
          expect(find.byType(Image, skipOffstage: false), findsNothing);
          await tester.pumpAndSettle();
          expect(find.text('Page Related'), findsOneWidget);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'placeholder is mounted only for an empty right pane during repeated shopping pushes',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        const testIconBase64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        SplitViewConfig().setPlaceholderIconData(testIconBase64);
        SplitViewManager().initDefaultPlaceholderBuilder();

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);

        for (var i = 0; i < 3; i++) {
          Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
          await tester.pump();
          expect(find.byType(Image, skipOffstage: false), findsNothing);
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.byType(Image, skipOffstage: false), findsNothing);
          if (i == 1) {
            Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
            await tester.pump();
            expect(find.byType(Image, skipOffstage: false), findsNothing);
          }
          await tester.pumpAndSettle();
          expect(find.text('Page Detail'), findsOneWidget);
          expect(find.byType(Image, skipOffstage: false), findsNothing);
        }

        Navigator.pop(tester.element(find.text('Page Detail')));
        await tester.pump();
        expect(find.byType(Image, skipOffstage: false), findsNothing);
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(Image, skipOffstage: false), findsNothing);
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping mode preserves relatedPage state below detail routes',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            navigatorKey: navigatorKey,
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => const _KeepStatePage(),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        final Route<dynamic> related = ModalRoute.of(
          tester.element(find.byKey(const Key('detail-state'))),
        )!;
        await tester.tap(find.byKey(const Key('detail-state')));
        await tester.pump();
        expect(find.text('kept'), findsOneWidget);

        Navigator.pushNamed(tester.element(find.byKey(const Key('detail-state'))), '/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
        expect(find.text('kept'), findsNothing);
        expect(splitViewRouteIsShown(related), isFalse);

        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('kept'), findsOneWidget);
        expect(splitViewVisibleRoutesOf(navigatorKey.currentState!)!.value.right, same(related));
        expect(navigatorKey.currentState!.canPop(), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'relatedPage keeps its identity when the generated route omits settings',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );
        var relatedBuilds = 0;
        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                if (settings.name != '/home' &&
                    settings.name != '/related' &&
                    settings.name != '/detail') {
                  return null;
                }
                if (settings.name == '/related') {
                  relatedBuilds++;
                }
                return PageRouteBuilder<void>(
                  // This is a common route-generator pattern: the route
                  // does not copy the incoming settings.
                  settings: settings.name == '/related' ? null : settings,
                  pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                      switch (settings.name) {
                        '/home' => _buildPage('Home'),
                        '/related' => const _KeepStatePage(),
                        _ => _buildPage('Detail'),
                      },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(relatedBuilds, 1);
        final Route<dynamic> originalRelated = ModalRoute.of(
          tester.element(find.byKey(const Key('detail-state'))),
        )!;
        expect(originalRelated.settings.name, isNull);
        await tester.tap(find.byKey(const Key('detail-state')));
        await tester.pump();
        expect(find.text('kept'), findsOneWidget);

        Navigator.pushNamed(tester.element(find.byKey(const Key('detail-state'))), '/detail');
        await tester.pumpAndSettle();
        Navigator.pop(tester.element(find.text('Page Detail')));
        await tester.pumpAndSettle();

        expect(relatedBuilds, 1);
        expect(find.text('kept'), findsOneWidget);
        expect(
          ModalRoute.of(tester.element(find.byKey(const Key('detail-state')))),
          same(originalRelated),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'declarative pages resolve the related route without onGenerateRoute',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );

        final navigatorKey = GlobalKey<NavigatorState>();
        final observer = _RelatedRouteObserver();
        final pages = ValueNotifier<List<Page<void>>>(<Page<void>>[_NamePage('/home')]);
        await tester.pumpWidget(
          _TestDependencies(
            child: ValueListenableBuilder<List<Page<void>>>(
              valueListenable: pages,
              builder: (BuildContext context, List<Page<void>> value, Widget? child) => Navigator(
                key: navigatorKey,
                pages: value,
                onPopPage: (Route<dynamic> route, Object? result) => route.didPop(result),
                observers: <NavigatorObserver>[observer],
                onGenerateRoute: (RouteSettings settings) => PageRouteBuilder<void>(
                  settings: settings,
                  pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                      _buildPage('Related'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final Route<dynamic> related = ModalRoute.of(tester.element(find.text('Page Related')))!;
        expect(related.settings.name, '/related');
        expect(navigatorKey.currentState!.canPop(), isFalse);
        expect(observer.pushed, <String?>['/home']);

        pages.value = <Page<void>>[_NamePage('/home'), _NamePage('/detail')];
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
        expect(splitViewRouteIsShown(related), isFalse);
        expect(observer.pushed, <String?>['/home', '/detail']);

        pages.value = <Page<void>>[_NamePage('/home')];
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);
        expect(splitViewVisibleRoutesOf(navigatorKey.currentState!)!.value.right, same(related));
        pages.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'reading related isCurrent does not move a page-pair left pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"relatedPage":"/related","pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => _buildPage('Related'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        final Route<dynamic> related = ModalRoute.of(
          tester.element(find.text('Page Related', skipOffstage: false)),
        )!;
        expect(related.isCurrent, isFalse);
        await tester.pump();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'relatedPage host lifecycle probes RouteAware, neighbors, dependencies, and dispose',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );

        final lifecycle = <String>[];
        final routeAwareEvents = <String>[];
        final routeObserver = RouteObserver<ModalRoute<dynamic>>();
        final navObserver = _RelatedRouteObserver();
        final navigatorKey = GlobalKey<NavigatorState>();

        Widget app({EdgeInsets? padding}) {
          return _TestDependencies(
            padding: padding,
            child: Navigator(
              key: navigatorKey,
              observers: <NavigatorObserver>[routeObserver, navObserver],
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                if (settings.name != '/home' &&
                    settings.name != '/related' &&
                    settings.name != '/detail') {
                  return null;
                }
                return _LifecycleProbeRoute(
                  settings: settings,
                  events: lifecycle,
                  builder: (BuildContext context) {
                    return switch (settings.name) {
                      '/home' => _RouteAwareProbe(
                        label: 'Home',
                        observer: routeObserver,
                        events: routeAwareEvents,
                      ),
                      '/related' => _RouteAwareProbe(
                        label: 'Related',
                        observer: routeObserver,
                        events: routeAwareEvents,
                      ),
                      _ => _buildPage('Detail'),
                    };
                  },
                );
              },
            ),
          );
        }

        await tester.pumpWidget(app());
        await tester.pumpAndSettle();

        expect(find.text('Page Related'), findsOneWidget);
        final Route<dynamic> related = ModalRoute.of(tester.element(find.text('Page Related')))!;
        expect(related.isCurrent, isTrue);
        expect(related.isActive, isTrue);
        expect(navObserver.pushed, <String?>['/home']);
        expect(lifecycle, contains('/home:didAdd'));
        expect(lifecycle, contains('/related:didAdd'));
        expect(lifecycle, isNot(contains('/related:didPush')));
        expect(lifecycle.where((String e) => e.startsWith('/related:didChangeNext')), isEmpty);
        expect(lifecycle.where((String e) => e.startsWith('/related:didChangePrevious')), isEmpty);
        expect(routeAwareEvents, containsAll(<String>['Home:didPush', 'Related:didPush']));

        Object? relatedResult = 'pending';
        related.popped.then((Object? value) {
          relatedResult = value;
        });

        Navigator.pushNamed(tester.element(find.text('Page Related')), '/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
        expect(related.isActive, isTrue);
        expect(related.isCurrent, isFalse);
        expect(routeAwareEvents, contains('Home:didPushNext'));
        expect(routeAwareEvents, isNot(contains('Related:didPushNext')));
        expect(lifecycle.where((String e) => e.startsWith('/related:didChangeNext')), isEmpty);
        expect(lifecycle, isNot(contains('/related:dispose')));
        expect(relatedResult, 'pending');

        final int externalBefore = lifecycle
            .where((String e) => e == '/related:changedExternalState')
            .length;
        await tester.pumpWidget(app(padding: const EdgeInsets.only(top: 20)));
        await tester.pumpAndSettle();
        expect(
          lifecycle.where((String e) => e == '/related:changedExternalState').length,
          greaterThan(externalBefore),
        );
        expect(
          ModalRoute.of(tester.element(find.text('Page Related', skipOffstage: false))),
          same(related),
        );

        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);
        expect(routeAwareEvents, contains('Home:didPopNext'));
        expect(routeAwareEvents, isNot(contains('Related:didPopNext')));
        expect(routeAwareEvents, isNot(contains('Related:didPop')));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(relatedResult, isNull);
        expect(lifecycle, contains('/related:dispose'));
        expect(related.isActive, isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'relatedPage is not restored from navigator history',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );

        await tester.pumpWidget(
          RootRestorationScope(
            restorationId: 'root',
            child: _TestDependencies(
              child: Navigator(
                restorationScopeId: 'nav',
                initialRoute: '/home',
                onGenerateRoute: (RouteSettings settings) {
                  if (settings.name != '/home' && settings.name != '/related') {
                    return null;
                  }
                  return PageRouteBuilder<void>(
                    settings: settings,
                    pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) {
                      return settings.name == '/home'
                          ? const _RestorableCountPage('Home')
                          : const _RestorableCountPage('Related');
                    },
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Route<dynamic> relatedBefore = ModalRoute.of(tester.element(find.text('Related:0')))!;
        expect(relatedBefore.restorationScopeId.value, isNull);

        await tester.tap(find.text('Home:0'));
        await tester.pump();
        await tester.tap(find.text('Related:0'));
        await tester.pump();
        expect(find.text('Home:1'), findsOneWidget);
        expect(find.text('Related:1'), findsOneWidget);

        await tester.restartAndRestore();
        await tester.pumpAndSettle();

        expect(find.text('Home:1'), findsOneWidget);
        expect(find.text('Related:0'), findsOneWidget);
        expect(ModalRoute.of(tester.element(find.text('Related:0'))), isNot(same(relatedBefore)));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'relatedPage skipTraversal follows visibility and popup coverage',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );
        final relatedFocus = FocusNode(debugLabel: 'related');
        addTearDown(relatedFocus.dispose);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) =>
                  Focus(focusNode: relatedFocus, child: _buildPage('Related')),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(FocusScope.of(tester.element(find.text('Page Related'))).skipTraversal, isFalse);

        Navigator.of(tester.element(find.text('Page Related'))).push<void>(
          RawDialogRoute<void>(
            barrierDismissible: false,
            pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) {
              return const Text('Page Popup');
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(FocusScope.of(tester.element(find.text('Page Related'))).skipTraversal, isTrue);

        Navigator.of(tester.element(find.text('Page Popup'))).pop();
        await tester.pumpAndSettle();
        expect(FocusScope.of(tester.element(find.text('Page Related'))).skipTraversal, isFalse);

        Navigator.pushNamed(tester.element(find.text('Page Related')), '/detail');
        await tester.pumpAndSettle();
        expect(
          FocusScope.of(
            tester.element(find.text('Page Related', skipOffstage: false)),
          ).skipTraversal,
          isTrue,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'occupancy debug log distinguishes history, related, placeholder, and mirrorBarrier',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );
        const testIconBase64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        SplitViewConfig().setPlaceholderIconData(testIconBase64);
        SplitViewManager().initDefaultPlaceholderBuilder();

        final logs = <String>[];
        final DebugPrintCallback originalPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) {
            logs.add(message);
          }
        };
        try {
          final navigatorKey = GlobalKey<NavigatorState>();
          await tester.pumpWidget(
            _buildSplitViewApp(
              navigatorKey: navigatorKey,
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/related': (BuildContext context) => _buildPage('Related'),
                '/detail': (BuildContext context) => _buildPage('Detail'),
              },
            ),
          );
          await tester.pumpAndSettle();
          expect(_lastOccupancyLog(logs), contains('left=[history:/home]'));
          expect(_lastOccupancyLog(logs), contains('right=[related:/related]'));
          expect(_lastOccupancyLog(logs), isNot(contains('placeholder')));

          navigatorKey.currentState!.pushNamed('/detail');
          await tester.pumpAndSettle();
          expect(_lastOccupancyLog(logs), contains('right=[history:/detail]'));
          expect(_lastOccupancyLog(logs), contains('keepAlive=[related:/related]'));

          navigatorKey.currentState!.pop();
          await tester.pumpAndSettle();
          navigatorKey.currentState!.push(
            _TestPopupRoute(
              label: 'Popup',
              settings: const RouteSettings(name: '/popup'),
            ),
          );
          await tester.pumpAndSettle();
          expect(_lastOccupancyLog(logs), contains('mirrorBarrier'));
          expect(_lastOccupancyLog(logs), contains('popup:/popup'));
          expect(_lastOccupancyLog(logs), contains('related:/related'));

          await tester.pumpWidget(
            _buildSplitViewApp(
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
              },
            ),
          );
          await tester.pumpAndSettle();
          expect(_lastOccupancyLog(logs), contains('right=[placeholder]'));
          expect(_lastOccupancyLog(logs), isNot(contains('related:')));
        } finally {
          debugPrint = originalPrint;
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewManager system split-screen', () {
    tearDown(_resetSplitViewSingletons);
    testWidgets('reset() preserves the native-reported flag', (WidgetTester tester) async {
      final manager = SplitViewManager();
      expect(manager.isSystemSplitScreen, isFalse);

      manager.setWindowStatus(true);
      manager.reset();
      expect(manager.isSystemSplitScreen, isTrue);

      manager.setWindowStatus(false);
      manager.reset();
      expect(manager.isSystemSplitScreen, isFalse);
    });
  });

  group('SplitViewNavigatorPolicy regressions', () {
    testWidgets(
      'shopping: splash stays visible in a narrow window before home is ready',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          mode: 0,
          screenSize: const Size(500, 900),
        );
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/splash',
            routes: <String, WidgetBuilder>{
              '/': (BuildContext context) => _buildPage('Root'),
              '/splash': (BuildContext context) => _buildPage('Splash'),
              '/login': (BuildContext context) => _buildPage('Login'),
              '/home': (BuildContext context) => _buildPage('Home'),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page Splash'), findsOneWidget);

        Navigator.pushNamed(tester.element(find.text('Page Splash')), '/login');
        await tester.pumpAndSettle();
        expect(find.text('Page Login'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: pagePairs detail stays visible in a narrow window before home is ready',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(
          tester,
          homePage: '/home',
          screenSize: const Size(500, 900),
        );
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/list","to":"/detail"}]}}',
        );
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/list',
            routes: <String, WidgetBuilder>{
              '/list': (BuildContext context) => _buildPage('List'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/home': (BuildContext context) => _buildPage('Home'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page List')), '/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: pagePairs pop before home is ready does not play a conveyor',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/list","to":"/detail"}]}}',
        );
        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              initialRoute: '/list',
              onGenerateRoute: (RouteSettings settings) {
                switch (settings.name) {
                  case '/list':
                    return _slideRoute(settings, 'List');
                  case '/detail':
                    return _slideRoute(settings, 'Detail');
                  case '/second':
                    return _slideRoute(settings, 'Second');
                  case '/home':
                    return _slideRoute(settings, 'Home');
                }
                return null;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page List')).dx, closeTo(300, 2));

        Navigator.pushNamed(tester.element(find.text('Page List')), '/detail');
        await tester.pumpAndSettle();

        Navigator.pop(tester.element(find.text('Page Detail')));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        // Stage 1 keeps pages on the left. A conveyor would fly List across
        // from the right half of the window.
        expect(tester.getCenter(find.text('Page List')).dx, lessThan(600));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page List')).dx, closeTo(300, 2));

        Navigator.pushNamed(tester.element(find.text('Page List')), '/second');
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        // A leftover pair target would suppress this enter transition.
        expect(tester.getCenter(find.text('Page Second')).dx, greaterThan(400));
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'placeholder remains while a popup covers the home pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        const testIconBase64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        SplitViewConfig().setPlaceholderIconData(testIconBase64);
        SplitViewManager().initDefaultPlaceholderBuilder();

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);

        Navigator.push(tester.element(find.text('Page Home')), _TestPopupRoute(onTap: () {}));
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);

        Navigator.pop(tester.element(find.byKey(_TestPopupRoute.buttonKey)));
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a navigator lookup during a post-frame callback does not clear the right pane on a key push',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navigatorKey,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        WidgetsBinding.instance.addPostFrameCallback((Duration _) {
          Navigator.of(homeContext);
          Navigator.maybeOf(homeContext);
        });
        await tester.pump();
        navigatorKey.currentState!.pushNamed('/other');
        await tester.pumpAndSettle();

        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Detail', skipOffstage: false), findsOneWidget);
        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'maybeOf from home clears the right pane and survives a frame',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        Navigator.maybeOf(tester.element(find.text('Page Home')))?.pushNamed('/other');
        await tester.pumpAndSettle();
        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        final NavigatorState? navigator = Navigator.maybeOf(tester.element(find.text('Page Home')));
        await tester.pump();
        navigator!.pushNamed('/other');
        await tester.pumpAndSettle();
        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'maybeOf pushReplacement from home keeps the home page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/login': (BuildContext context) => _buildPage('Login'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.maybeOf(tester.element(find.text('Page Home')))?.pushReplacementNamed('/login');
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Login'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'post-frame pushReplacement from home keeps the home page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/login': (BuildContext context) => _buildPage('Login'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        WidgetsBinding.instance.addPostFrameCallback((Duration _) {
          Navigator.of(homeContext).pushReplacementNamed('/login');
        });
        tester.binding.scheduleFrame();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Login'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Login')).dx, closeTo(900, 2));

        Navigator.of(tester.element(find.text('Page Home'))).pushNamed('/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'maybeOf pop from home does not pop the right pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();

        Navigator.maybeOf(homeContext)?.pop();
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);

        final NavigatorState? navigator = Navigator.maybeOf(homeContext);
        await tester.pump();
        navigator!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a home Navigator.of caller still clears the right pane after a frame',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        final NavigatorState navigator = Navigator.of(tester.element(find.text('Page Home')));
        await tester.pump();
        navigator.pushNamed('/other');
        await tester.pumpAndSettle();

        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'maybePop from the home context still does not pop the right pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        Navigator.pushNamed(homeContext, '/detail');
        await tester.pumpAndSettle();

        await Navigator.maybePop(homeContext);
        await tester.pumpAndSettle();

        expect(find.text('Page Detail'), findsOneWidget);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'maybePop after a home Navigator.of lookup pops the right pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        final navigatorKey = GlobalKey<NavigatorState>();
        final popInvokedCalls = <bool>[];

        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              key: navigatorKey,
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                switch (settings.name) {
                  case '/home':
                    return _PopRecordingRoute(
                      popInvokedCalls: popInvokedCalls,
                      page: _buildPage('Home'),
                    );
                  case '/detail':
                    return PageRouteBuilder<void>(
                      settings: settings,
                      pageBuilder:
                          (BuildContext context, Animation<double> _, Animation<double> _) =>
                              _buildPage('Detail'),
                    );
                }
                return null;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        // A leftover idle lookup (selection toolbar, canPop) must not make
        // the next maybePop look like a pop from the home page. Platform
        // back arrives on a later turn, after the freshness microtask.
        Navigator.of(tester.element(find.text('Page Home'))).canPop();
        await Future<void>.value();
        expect(await navigatorKey.currentState!.maybePop(), isTrue);
        await tester.pumpAndSettle();

        expect(find.text('Page Detail'), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
        expect(popInvokedCalls, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation keeps forced landscape after the right detail is popped',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        // The app can request landscape from the left home while a detail
        // occupies the right pane. The detail does not own that request.
        SplitViewManager().setLandscapeFullscreen(true);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(600, 2));

        Navigator.of(tester.element(find.text('Page Detail'))).pop();
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(find.text('Page Detail'), findsNothing);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(600, 2));
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);

        // Only an explicit orientation change restores the split layout.
        SplitViewManager().setLandscapeFullscreen(false);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_line')),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping keeps forced landscape after the right detail is popped',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        OrientationChangeNotifier().notifyLandscapeChange(false);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        // Mirrors the demo button on the left page while detail is on the right.
        OrientationChangeNotifier().notifyLandscapeChange(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(600, 2));

        Navigator.of(tester.element(find.text('Page Detail'))).pop();
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(find.text('Page Detail'), findsNothing);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(600, 2));
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);

        OrientationChangeNotifier().notifyLandscapeChange(false);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(
          find.byKey(const ValueKey<String>('flutter.split_view.divider_line')),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'popping a page that locks landscape in initState restores split without a metrics change',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/full': (BuildContext context) => const _LandscapeLockPage(),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/full');
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(tester.getCenter(find.text('Page Full')).dx, closeTo(600, 2));

        Navigator.of(tester.element(find.text('Page Full'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // Still landscape-covered: the page beneath must occupy the
        // fullscreen pane, not sit offstage behind the placeholder.
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(600, 2));

        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isFalse);
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Detail'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping keeps collapsed fullscreen while orientation restore is delayed',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/full': (BuildContext context) => const _LandscapeLockPage(restoreOnDispose: false),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/full');
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);

        Navigator.of(tester.element(find.text('Page Full'))).pop();
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(600, 2));
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);

        OrientationChangeNotifier().notifyLandscapeChange(false);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'locking landscape mid shopping conveyor does not assert',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          jsonEncode(<String, dynamic>{
            'enableWideWindowSplit': true,
            'enableSquareWindowSplit': true,
            'homePage': '/home',
            'relatedPage': '/related',
            'enableReducedContainerSize': true,
            'supportLandscapeFullscreen': true,
            'disablePlaceholder': true,
            'isDraggable': true,
            'mode': 0,
            'drawableRectHook': true,
            'wideSplit': <String, dynamic>{'ratio': '1 | 2'},
            'squareSplit': <String, dynamic>{'ratio': '1 | 1'},
          }),
        );
        SplitViewManager().setRealHomePage('/home');
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => _buildPage('Related'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/full': (BuildContext context) => const _LandscapeLockPage(),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Related')), '/detail');
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/full');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(find.text('Page Full'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Full')).dx, closeTo(600, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a fullscreen request ends a shopping conveyor before any page moves',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/full': (BuildContext context) => const _LandscapeLockPage(),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        // Full locks landscape in initState, i.e. while its own push would
        // still fly Detail from the right pane into the left one.
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/full');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(SplitViewManager().isForcedLandscape, isTrue);
        // The collapsed layout applies at once: Full covers the window before
        // the conveyor could fly Detail into the left pane.
        expect(tester.getCenter(find.text('Page Full')).dx, closeTo(600, 2));
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);

        // Leaving fullscreen keeps the cover until the orientation is
        // released, with Detail beneath it in the fullscreen pane, then
        // reopens the split with Detail back on the right.
        Navigator.of(tester.element(find.text('Page Full'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(600, 2));
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isFalse);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'locking landscape from the left detail covers without flashing the right page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));

        void pushDetail(BuildContext from, String label) {
          Navigator.push(
            from,
            PageRouteBuilder<void>(
              settings: const RouteSettings(name: '/detail'),
              pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                  _buildPage(label),
            ),
          );
        }

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        pushDetail(tester.element(find.text('Page Category')), 'Detail A');
        await tester.pumpAndSettle();
        pushDetail(tester.element(find.text('Page Detail A')), 'Detail B');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Detail A')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail B')).dx, closeTo(900, 2));

        // Same as ParamImagePage: a sliding push from the left, then lock
        // landscape in initState. The cover must fill the window before the
        // stacked slide can stretch Detail B across it.
        Navigator.push(
          tester.element(find.text('Page Detail A')),
          _slideRoute(const RouteSettings(name: '/full'), 'Full', page: const _LandscapeLockPage()),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(tester.getCenter(find.text('Page Full')).dx, closeTo(600, 2));
        expect(find.byKey(const ValueKey<String>('flutter.split_view.divider_line')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pop conveyor is not cancelled when the popped route finalizes first',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                return PageRouteBuilder<void>(
                  settings: settings,
                  transitionDuration: const Duration(milliseconds: 50),
                  reverseTransitionDuration: const Duration(milliseconds: 50),
                  pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) {
                    return switch (settings.name) {
                      '/home' => _buildPage('Home'),
                      '/detail' => Container(
                        key: const Key('detail-page'),
                        alignment: Alignment.center,
                        color: const Color(0xFFFFFFFF),
                        child: const Text('Page Detail', style: TextStyle(fontSize: 32)),
                      ),
                      '/spec' => _buildPage('Spec'),
                      _ => _buildPage(settings.name ?? 'Unknown'),
                    };
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/spec');
        await tester.pumpAndSettle();

        Navigator.of(tester.element(find.text('Page Spec'))).pop();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        final double at20ms = tester
            .renderObject<RenderBox>(find.byKey(const Key('detail-page')))
            .localToGlobal(Offset.zero)
            .dx;
        expect(at20ms, greaterThan(20));
        expect(at20ms, lessThan(500));

        await tester.pumpAndSettle();
        expect(find.text('Page Spec'), findsNothing);
        expect(find.text('Page Detail'), findsOneWidget);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pop conveyor lasts as long as the route reverse transition',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                return PageRouteBuilder<void>(
                  settings: settings,
                  transitionDuration: const Duration(milliseconds: 500),
                  reverseTransitionDuration: const Duration(milliseconds: 500),
                  pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) {
                    return switch (settings.name) {
                      '/home' => _buildPage('Home'),
                      '/detail' => Container(
                        key: const Key('detail-page'),
                        alignment: Alignment.center,
                        color: const Color(0xFFFFFFFF),
                        child: const Text('Page Detail', style: TextStyle(fontSize: 32)),
                      ),
                      '/spec' => _buildPage('Spec'),
                      _ => _buildPage(settings.name ?? 'Unknown'),
                    };
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Detail')), '/spec');
        await tester.pumpAndSettle();

        Navigator.of(tester.element(find.text('Page Spec'))).pop();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        final double at320ms = tester
            .renderObject<RenderBox>(find.byKey(const Key('detail-page')))
            .localToGlobal(Offset.zero)
            .dx;
        await tester.pump(const Duration(milliseconds: 40));
        final double at360ms = tester
            .renderObject<RenderBox>(find.byKey(const Key('detail-page')))
            .localToGlobal(Offset.zero)
            .dx;
        // A 300ms conveyor would already have parked; a 500ms flight is still
        // interpolating through the last 40ms of this window.
        expect((at360ms - at320ms).abs(), greaterThan(0.5));

        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs pop back to the from-page does not publish it as both panes',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"enableWideWindowSplit":true,"homePage":"/home","mode":1,'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pumpAndSettle();

        Navigator.of(tester.element(find.text('Page Detail'))).pop();
        await tester.pumpAndSettle();

        expect(find.text('Page Detail'), findsNothing);
        expect(find.text('Page Spec'), findsOneWidget);
        // Reverse conveyor restores [Home | Spec]. Spec must not occupy
        // both panes (pre-fix _targetVisibleRoutes published (spec, spec)).
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(900, 2));
        final Route<dynamic> specRoute = ModalRoute.of(tester.element(find.text('Page Spec')))!;
        expect(splitViewRouteIsShown(specRoute), isTrue);
        expect(
          splitViewRouteIsShown(ModalRoute.of(tester.element(find.text('Page Home')))!),
          isTrue,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy remaining production paths', () {
    testWidgets(
      'supportLandscapeFullscreen false keeps split when landscape is requested',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"supportLandscapeFullscreen":false}}',
        );
        OrientationChangeNotifier().notifyLandscapeChange(false);
        addTearDown(() => OrientationChangeNotifier().notifyLandscapeChange(false));

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        OrientationChangeNotifier().notifyLandscapeChange(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isFalse);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        SplitViewManager().setLandscapeFullscreen(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isForcedLandscape, isTrue);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: pagePairs pushAndRemoveUntil keeps the predicate anchor',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/list","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/list': (BuildContext context) => _buildPage('List'),
              '/detail': (BuildContext context) => const _KeepStatePage(),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/list');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page List')), '/detail');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail-state')));
        await tester.pump();
        expect(find.text('kept'), findsOneWidget);

        Navigator.pushNamedAndRemoveUntil(
          tester.element(find.text('Page List')),
          '/detail',
          ModalRoute.withName('/detail'),
        );
        await tester.pumpAndSettle();
        expect(find.text('empty'), findsOneWidget);

        Navigator.pop(tester.element(find.text('empty')));
        await tester.pumpAndSettle();
        expect(find.text('kept'), findsOneWidget);
        expect(find.text('Page List'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: pagePairs pushAndRemoveUntil still drops routes above the predicate',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/list","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/list': (BuildContext context) => _buildPage('List'),
              '/detail': (BuildContext context) => const _KeepStatePage(),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/list');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page List')), '/detail');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail-state')));
        await tester.pump();
        expect(find.text('kept'), findsOneWidget);

        Navigator.pushNamedAndRemoveUntil(
          tester.element(find.text('Page List')),
          '/detail',
          ModalRoute.withName('/list'),
        );
        await tester.pumpAndSettle();
        expect(find.text('empty'), findsOneWidget);

        Navigator.pop(tester.element(find.text('empty')));
        await tester.pumpAndSettle();
        expect(find.text('kept'), findsNothing);
        expect(find.text('Page List'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: pushAndRemoveUntil from home keeps the home page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamedAndRemoveUntil(
          tester.element(find.text('Page Home')),
          '/detail',
          (Route<dynamic> route) => false,
        );
        await tester.pumpAndSettle();

        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Detail'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'post-frame pushNamedAndRemoveUntil from home keeps the home page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/login': (BuildContext context) => _buildPage('Login'),
            },
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext homeContext = tester.element(find.text('Page Home'));
        WidgetsBinding.instance.addPostFrameCallback((Duration _) {
          Navigator.of(
            homeContext,
          ).pushNamedAndRemoveUntil('/login', (Route<dynamic> route) => false);
        });
        tester.binding.scheduleFrame();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Login'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: pushAndRemoveUntil from sole home keeps replacement semantics',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamedAndRemoveUntil(
          tester.element(find.text('Page Home')),
          '/detail',
          (Route<dynamic> route) => false,
        );
        await tester.pumpAndSettle();

        expect(find.text('Page Detail'), findsOneWidget);
        expect(find.text('Page Home'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: pushAndRemoveUntil from the left pane honors a false predicate',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navigatorKey,
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
              '/checkout': (BuildContext context) => _buildPage('Checkout'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();

        Navigator.pushNamedAndRemoveUntil(
          tester.element(find.text('Page Category')),
          '/checkout',
          (Route<dynamic> route) => false,
        );
        await tester.pumpAndSettle();

        expect(find.text('Page Checkout'), findsOneWidget);
        expect(find.text('Page Home'), findsNothing);
        expect(find.text('Page Category'), findsNothing);
        expect(find.text('Page Product'), findsNothing);
        expect(navigatorKey.currentState!.canPop(), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: popUntil home does not hang and leaves the home pane',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();

        Navigator.popUntil(tester.element(find.text('Page Product')), ModalRoute.withName('/home'));
        await tester.pumpAndSettle();

        expect(find.text('Page Product'), findsNothing);
        expect(find.text('Page Category'), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'relatedPage state is retained while the split window is narrow',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => const _KeepStatePage(),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-state')), findsOneWidget);
        final Route<dynamic> related = ModalRoute.of(
          tester.element(find.byKey(const Key('detail-state'))),
        )!;
        await tester.tap(find.byKey(const Key('detail-state')));
        await tester.pump();
        expect(find.text('kept'), findsOneWidget);

        tester.view.physicalSize = const Size(400, 800) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-state')), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
        final ({Route<dynamic>? left, Route<dynamic>? right}) collapsed = splitViewVisibleRoutesOf(
          Navigator.of(tester.element(find.text('Page Home'))),
        )!.value;
        expect(collapsed.left, isNull);
        expect(collapsed.right, isNull);

        tester.view.physicalSize = const Size(1200, 900) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(find.text('kept'), findsOneWidget);
        expect(ModalRoute.of(tester.element(find.byKey(const Key('detail-state')))), same(related));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    for (final mode in <int>[0, 1]) {
      testWidgets(
        'relatedPage appears when a narrow system split-screen window expands (${mode == 0 ? 'shopping' : 'navigation'})',
        (WidgetTester tester) async {
          const narrowSize = Size(500, 900);
          const expandedSize = Size(900, 900);
          await _setupSplitViewEnvironment(tester, homePage: '/home', screenSize: narrowSize);
          await _pushSplitConfig(
            tester,
            '{"splitOptions":{"mode":${mode == 0 ? 0 : 1},'
            '"enableSquareWindowSplit":true,"homePage":"/home","relatedPage":"/related",'
            '"enableInSplitScreen":true,"disablePlaceholder":true}}',
          );
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'flutter/split_view_config_system',
            const StringCodec().encodeMessage('{"windowStatus":{"isSystemSplitScreen":true}}'),
            (ByteData? _) {},
          );

          await tester.pumpWidget(
            _buildSplitViewApp(
              initialRoute: '/home',
              routes: <String, WidgetBuilder>{
                '/home': (BuildContext context) => _buildPage('Home'),
                '/related': (BuildContext context) => _buildPage('Related'),
              },
            ),
          );
          await tester.pumpAndSettle();

          final Finder homePage = find.text('Page Home');
          final Finder relatedPage = find.text('Page Related');
          expect(SplitViewManager().isSystemSplitScreen, isTrue);
          expect(SplitViewManager().isSplitViewActive, isFalse);
          expect(tester.getCenter(homePage).dx, closeTo(narrowSize.width / 2, 2));
          expect(relatedPage, findsNothing);

          tester.view.physicalSize = expandedSize * tester.view.devicePixelRatio;
          await tester.pumpAndSettle();

          expect(SplitViewManager().isSplitViewActive, isTrue);
          expect(tester.getCenter(homePage).dx, closeTo(expandedSize.width / 4, 2));
          expect(relatedPage, findsOneWidget);
          expect(tester.getCenter(relatedPage).dx, closeTo(expandedSize.width * 3 / 4, 2));
          final Route<dynamic> related = ModalRoute.of(tester.element(relatedPage))!;

          tester.view.physicalSize = narrowSize * tester.view.devicePixelRatio;
          await tester.pumpAndSettle();
          expect(relatedPage, findsNothing);

          tester.view.physicalSize = expandedSize * tester.view.devicePixelRatio;
          await tester.pumpAndSettle();
          expect(relatedPage, findsOneWidget);
          expect(ModalRoute.of(tester.element(relatedPage)), same(related));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.ohos),
      );
    }

    testWidgets(
      'a user route with the relatedPage name covers the independent page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/related"}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/related': (BuildContext context) => _buildPage('Related'),
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/related');
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);
        expect(find.text('Page Home'), findsOneWidget);

        await Navigator.maybePop(tester.element(find.text('Page Related')));
        await tester.pumpAndSettle();
        expect(find.text('Page Related'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a missing relatedPage falls back to the placeholder',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/missing"}}',
        );
        const testIconBase64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        SplitViewConfig().setPlaceholderIconData(testIconBase64);
        SplitViewManager().initDefaultPlaceholderBuilder();

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{'/home': (BuildContext context) => _buildPage('Home')},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Missing'), findsNothing);
        expect(find.byType(Image), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a missing relatedPage does not call onUnknownRoute or lock the navigator',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/missing"}}',
        );
        var unknownCalled = false;
        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                if (settings.name == '/home' || settings.name == '/detail') {
                  return PageRouteBuilder<void>(
                    settings: settings,
                    pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) {
                      return _buildPage(settings.name == '/home' ? 'Home' : 'Detail');
                    },
                  );
                }
                return null;
              },
              onUnknownRoute: (RouteSettings settings) {
                unknownCalled = true;
                throw FlutterError('onUnknownRoute ${settings.name}');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(unknownCalled, isFalse);
        expect(find.text('Page Home'), findsOneWidget);
        expect(tester.takeException(), isNull);

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'onGenerateRoute throwing for relatedPage logs the route name',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/broken"}}',
        );
        final DebugPrintCallback originalPrint = debugPrint;
        final logs = <String>[];
        debugPrint = (String? message, {int? wrapWidth}) {
          logs.add(message ?? '');
        };
        try {
          await tester.pumpWidget(
            _TestDependencies(
              child: Navigator(
                initialRoute: '/home',
                onGenerateRoute: (RouteSettings settings) {
                  if (settings.name == '/home') {
                    return PageRouteBuilder<void>(
                      settings: settings,
                      pageBuilder:
                          (BuildContext context, Animation<double> _, Animation<double> _) {
                            return _buildPage('Home');
                          },
                    );
                  }
                  if (settings.name == '/broken') {
                    throw StateError('route table not ready');
                  }
                  return null;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Page Home'), findsOneWidget);
          expect(find.text('Page Broken'), findsNothing);
          expect(logs.join('\n'), contains("onGenerateRoute failed for related page '/broken'"));
        } finally {
          debugPrint = originalPrint;
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs conveyor flies the from-page from the right pane to the left',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final double midX = tester.getCenter(find.text('Page Spec')).dx;

        await tester.pumpAndSettle();
        final double settleX = tester.getCenter(find.text('Page Spec')).dx;

        expect(midX, lessThan(600));
        expect(midX, greaterThan(settleX + 20));
        expect(settleX, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs conveyor flies the from-page from the left pane to the right',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pumpAndSettle();

        Navigator.of(tester.element(find.text('Page Detail'))).pop();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final double midX = tester.getCenter(find.text('Page Spec')).dx;

        await tester.pumpAndSettle();
        final double settleX = tester.getCenter(find.text('Page Spec')).dx;

        expect(midX, greaterThan(600));
        expect(midX, lessThan(settleX - 20));
        expect(settleX, closeTo(900, 2));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(find.text('Page Detail'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs pop restores an outer from-page on the left',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"pagePairs":[{"from":"/search","to":"*"},{"from":"/mail","to":"/compose"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/search': (BuildContext context) => _buildPage('Search'),
              '/mail': (BuildContext context) => _buildPage('Mail'),
              '/compose': (BuildContext context) => _buildPage('Compose'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/search');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Search')), '/mail');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Mail')), '/compose');
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Compose')).dx, closeTo(900, 2));

        Navigator.of(tester.element(find.text('Page Compose'))).pop();
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Search')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(900, 2));
        expect(find.text('Page Compose'), findsNothing);

        Navigator.of(tester.element(find.text('Page Mail'))).pop();
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Search')).dx, closeTo(900, 2));
        expect(find.text('Page Mail'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs after relatedPage: from→to is right-to-left, back is left-to-right',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"relatedPage":"/guide","pagePairs":[{"from":"/mail","to":"/compose"}]}}',
        );
        final pages = ValueNotifier<List<Page<void>>>(<Page<void>>[_NamePage('/home')]);
        await tester.pumpWidget(
          _TestDependencies(
            child: ValueListenableBuilder<List<Page<void>>>(
              valueListenable: pages,
              builder: (BuildContext context, List<Page<void>> value, Widget? child) => Navigator(
                pages: value,
                onDidRemovePage: (Page<Object?> page) {},
                onGenerateRoute: (RouteSettings settings) => PageRouteBuilder<void>(
                  settings: settings,
                  pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
                      _buildPage('Guide'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page Guide'), findsOneWidget);

        pages.value = <Page<void>>[_NamePage('/home'), _NamePage('/mail')];
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(900, 2));

        pages.value = <Page<void>>[_NamePage('/home'), _NamePage('/mail'), _NamePage('/compose')];
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final double pushMidX = tester.getCenter(find.text('Page Mail')).dx;
        await tester.pumpAndSettle();
        expect(pushMidX, greaterThan(tester.getCenter(find.text('Page Mail')).dx + 20));
        expect(pushMidX, lessThan(880));
        expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Compose')).dx, closeTo(900, 2));

        pages.value = <Page<void>>[_NamePage('/home'), _NamePage('/mail')];
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final double popMidX = tester.getCenter(find.text('Page Mail')).dx;
        await tester.pumpAndSettle();
        expect(popMidX, lessThan(tester.getCenter(find.text('Page Mail')).dx - 20));
        expect(popMidX, greaterThan(320));
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Mail')).dx, closeTo(900, 2));
        expect(find.text('Page Compose'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs: back on the from-page pops the to-page',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"enableWideWindowSplit":true,"homePage":"/home",'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/spec': (BuildContext context) => _buildPage('Spec'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pumpAndSettle();

        final bool popped = await Navigator.maybePop(tester.element(find.text('Page Spec')));
        await tester.pumpAndSettle();

        expect(popped, isTrue);
        expect(find.text('Page Detail'), findsNothing);
        expect(find.text('Page Spec'), findsOneWidget);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('SplitViewNavigatorPolicy navigator APIs', () {
    Future<void> openPair(WidgetTester tester) async {
      await _setupSplitViewEnvironment(tester, homePage: '/home');
      await _pushSplitConfig(
        tester,
        '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
        '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
      );
      await tester.pumpWidget(
        _buildSplitViewApp(
          initialRoute: '/home',
          routes: _pages(<String>['Home', 'Spec', 'Detail', 'Other']),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
      await tester.pumpAndSettle();
      Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
      await tester.pumpAndSettle();
    }

    testWidgets(
      'navigation: replace keeps the pagePairs from-page on the left',
      (WidgetTester tester) async {
        await openPair(tester);
        final Route<dynamic> spec = ModalRoute.of(tester.element(find.text('Page Spec')))!;
        Navigator.replace<void>(
          tester.element(find.text('Page Detail')),
          oldRoute: spec,
          newRoute: _named('Other'),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Other')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
        expect(find.text('Page Spec'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: replaceRouteBelow keeps the left pin identity',
      (WidgetTester tester) async {
        await openPair(tester);
        Navigator.replaceRouteBelow<void>(
          tester.element(find.text('Page Detail')),
          anchorRoute: ModalRoute.of(tester.element(find.text('Page Detail')))!,
          newRoute: _named('Other'),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Other')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: removeRoute of the left pin restores home on the left',
      (WidgetTester tester) async {
        await openPair(tester);
        Navigator.removeRoute<void>(
          tester.element(find.text('Page Detail')),
          ModalRoute.of(tester.element(find.text('Page Spec')))!,
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
        expect(find.text('Page Spec'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: removeRouteBelow of the left pin restores home on the left',
      (WidgetTester tester) async {
        await openPair(tester);
        Navigator.removeRouteBelow<void>(
          tester.element(find.text('Page Detail')),
          ModalRoute.of(tester.element(find.text('Page Detail')))!,
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));
        expect(find.text('Page Spec'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: replace migrates the visible left pin',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: _pages(<String>['Home', 'Category', 'Product', 'Other']),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();

        Navigator.replace<void>(
          tester.element(find.text('Page Product')),
          oldRoute: ModalRoute.of(tester.element(find.text('Page Category')))!,
          newRoute: _named('Other'),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Other')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: replace migrates a transPage freeze to the new right route',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":0,"homePage":"/home","enableWideWindowSplit":true,'
          '"transPages":["/trans"]}}',
        );
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: _pages(<String>['Home', 'Category', 'Trans', 'Product']),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/trans');
        await tester.pumpAndSettle();

        Navigator.replace<void>(
          tester.element(find.text('Page Trans')),
          oldRoute: ModalRoute.of(tester.element(find.text('Page Trans')))!,
          newRoute: _named('Product'),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Product')).dx, closeTo(900, 2));
        expect(find.text('Page Trans'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'popUntilWithResult delivers the result to the last popped route',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: _pages(<String>['Home', 'Category', 'Product']),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();

        final Future<dynamic> productPopped = ModalRoute.of(
          tester.element(find.text('Page Product')),
        )!.popped;
        final Future<dynamic> categoryPopped = ModalRoute.of(
          tester.element(find.text('Page Category')),
        )!.popped;
        Navigator.popUntilWithResult<Object?>(
          tester.element(find.text('Page Product')),
          ModalRoute.withName('/home'),
          'done',
        );
        await tester.pumpAndSettle();

        expect(await productPopped, isNull);
        expect(await categoryPopped, 'done');
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Category'), findsNothing);
        expect(find.text('Page Product'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'disableAnimations skips the cross-pane conveyor',
      (WidgetTester tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
          disableAnimations: true,
        );
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"pagePairs":[{"from":"/spec","to":"/detail"}]}}',
        );
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: _pages(<String>['Home', 'Spec', 'Detail']),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/spec');
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Spec')), '/detail');
        await tester.pump();
        await tester.pump();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Detail')).dx, closeTo(900, 2));

        Navigator.pop(tester.element(find.text('Page Detail')));
        await tester.pump();
        await tester.pump();
        expect(tester.getCenter(find.text('Page Spec')).dx, closeTo(900, 2));
        expect(find.text('Page Detail'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'enableInSplitScreen keeps a wide split while the window is in system split-screen',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"enableInSplitScreen":true}}',
        );
        await tester.pumpWidget(
          _buildSplitViewApp(initialRoute: '/home', routes: _pages(<String>['Home'])),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        SplitViewManager().setWindowStatus(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isSplitViewActive, isTrue);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));

        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"enableInSplitScreen":false}}',
        );
        SplitViewManager().setWindowStatus(false);
        await tester.pumpAndSettle();
        SplitViewManager().setWindowStatus(true);
        await tester.pumpAndSettle();
        expect(SplitViewManager().isSplitViewActive, isFalse);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(600, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'drawableRectHook is ignored when enableReducedContainerSize is false',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await _pushSplitConfig(
          tester,
          '{"splitOptions":{"mode":1,"homePage":"/home","enableWideWindowSplit":true,'
          '"drawableRectHook":true,"enableReducedContainerSize":false}}',
        );
        await tester.pumpWidget(
          _buildSplitViewApp(initialRoute: '/home', routes: _pages(<String>['Home'])),
        );
        await tester.pumpAndSettle();
        expect(View.of(tester.element(find.text('Page Home'))), same(tester.view));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'split-view navigator APIs are inert when split is disabled',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', enableWideWindowSplit: false);
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _buildSplitViewApp(
            navigatorKey: navKey,
            initialRoute: '/home',
            routes: _pages(<String>['Home']),
          ),
        );
        await tester.pumpAndSettle();
        final NavigatorState nav = navKey.currentState!;
        final Route<dynamic> home = ModalRoute.of(tester.element(find.text('Page Home')))!;
        expect(splitViewVisibleRoutesOf(nav), isNull);
        expect(navigatorSuppressesSplitTransition(nav, home), isFalse);
        expect(navigatorSplitViewPopupCoversPanes(nav), isFalse);
        expect(splitViewRouteIsShown(home), isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });

  group('split-view push/pop regressions', () {
    testWidgets(
      'pop from home with local history reports the blocked pop',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        final navigatorKey = GlobalKey<NavigatorState>();
        final popInvokedCalls = <bool>[];
        var localHistoryRemoved = 0;

        await tester.pumpWidget(
          _TestDependencies(
            child: Navigator(
              key: navigatorKey,
              initialRoute: '/home',
              onGenerateRoute: (RouteSettings settings) {
                switch (settings.name) {
                  case '/home':
                    return _PopRecordingRoute(
                      popInvokedCalls: popInvokedCalls,
                      page: _buildPage('Home'),
                    );
                  case '/detail':
                    return PageRouteBuilder<void>(
                      settings: settings,
                      pageBuilder:
                          (BuildContext context, Animation<double> _, Animation<double> _) =>
                              _buildPage('Detail'),
                    );
                }
                return null;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Home manages an in-page overlay via local history, then a detail
        // page occupies the right pane.
        final ModalRoute<dynamic> homeRoute = ModalRoute.of(
          tester.element(find.text('Page Home')),
        )!;
        homeRoute.addLocalHistoryEntry(LocalHistoryEntry(onRemove: () => localHistoryRemoved++));
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();
        expect(find.text('Page Detail'), findsOneWidget);

        Navigator.pop(tester.element(find.text('Page Home')));
        await tester.pumpAndSettle();

        expect(localHistoryRemoved, 1);
        expect(popInvokedCalls, <bool>[false]);
        // The pop was blocked: home stays on the left, detail on the right.
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Detail'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pop from a non-home left-pane page dismisses its local history only',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();
        // Shopping mode keeps Category on the left beside Product.
        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Product'), findsOneWidget);

        // Category manages in-page overlays (e.g. bottom sheets) through
        // local history, the way ScaffoldState.showBottomSheet does.
        final ModalRoute<dynamic> categoryRoute = ModalRoute.of(
          tester.element(find.text('Page Category')),
        )!;
        var localHistoryRemoved = 0;
        categoryRoute.addLocalHistoryEntry(
          LocalHistoryEntry(onRemove: () => localHistoryRemoved++),
        );
        categoryRoute.addLocalHistoryEntry(
          LocalHistoryEntry(onRemove: () => localHistoryRemoved++),
        );

        // Each pop from the left pane dismisses one overlay only.
        Navigator.pop(tester.element(find.text('Page Category')));
        await tester.pumpAndSettle();
        expect(localHistoryRemoved, 1);
        expect(find.text('Page Product'), findsOneWidget);

        Navigator.pop(tester.element(find.text('Page Category')));
        await tester.pumpAndSettle();
        expect(localHistoryRemoved, 2);
        expect(find.text('Page Product'), findsOneWidget);

        // Without local history, a pop from the left pane keeps the default
        // behavior: the right-pane page is popped.
        Navigator.pop(tester.element(find.text('Page Category')));
        await tester.pumpAndSettle();
        expect(find.text('Page Product'), findsNothing);
        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'closing the top page local history starts no cross-pane transition',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();
        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Product'), findsOneWidget);

        // Product is the top page in the right pane and owns local history,
        // the way ScaffoldState.showBottomSheet registers a bottom sheet.
        final ModalRoute<dynamic> productRoute = ModalRoute.of(
          tester.element(find.text('Page Product')),
        )!;
        var localHistoryRemoved = 0;
        productRoute.addLocalHistoryEntry(LocalHistoryEntry(onRemove: () => localHistoryRemoved++));

        // Closing that overlay pops the top page's own history. The page does
        // not leave, so no cross-pane transition may start: one played for the
        // predicted departure inserts the same entries into two overlays.
        Navigator.pop(tester.element(find.text('Page Product')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(localHistoryRemoved, 1);
        expect(find.text('Page Product'), findsOneWidget);
        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Home'), findsNothing);

        // Without local history the same pop removes the page as usual.
        Navigator.pop(tester.element(find.text('Page Product')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Page Product'), findsNothing);
        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'shopping: push from the left pane removes a right page that has local history',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home', mode: 0);

        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/category': (BuildContext context) => _buildPage('Category'),
              '/product': (BuildContext context) => _buildPage('Product'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/category');
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Category')), '/product');
        await tester.pumpAndSettle();
        expect(find.text('Page Category'), findsOneWidget);
        expect(find.text('Page Product'), findsOneWidget);

        // Product holds in-page overlays through local history, the way
        // ScaffoldState.showBottomSheet does.
        final ModalRoute<dynamic> productRoute = ModalRoute.of(
          tester.element(find.text('Page Product')),
        )!;
        var localHistoryRemoved = 0;
        productRoute.addLocalHistoryEntry(LocalHistoryEntry(onRemove: () => localHistoryRemoved++));
        productRoute.addLocalHistoryEntry(LocalHistoryEntry(onRemove: () => localHistoryRemoved++));

        Navigator.pushNamed(tester.element(find.text('Page Category')), '/other');
        await tester.pumpAndSettle();

        expect(localHistoryRemoved, 2);
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Other')).dx, closeTo(900, 2));
        expect(find.text('Page Product', skipOffstage: false), findsNothing);

        // The stack is Home, Category, Other — not Home, Category, Product, Other.
        Navigator.pop(tester.element(find.text('Page Other')));
        await tester.pumpAndSettle();
        expect(find.text('Page Other'), findsNothing);
        expect(find.text('Page Product', skipOffstage: false), findsNothing);
        expect(tester.getCenter(find.text('Page Home')).dx, closeTo(300, 2));
        expect(tester.getCenter(find.text('Page Category')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'navigation: push from home removes a right page that has local history',
      (WidgetTester tester) async {
        await _setupSplitViewEnvironment(tester, homePage: '/home');
        await tester.pumpWidget(
          _buildSplitViewApp(
            initialRoute: '/home',
            routes: <String, WidgetBuilder>{
              '/home': (BuildContext context) => _buildPage('Home'),
              '/detail': (BuildContext context) => _buildPage('Detail'),
              '/other': (BuildContext context) => _buildPage('Other'),
            },
          ),
        );
        await tester.pumpAndSettle();
        Navigator.pushNamed(tester.element(find.text('Page Home')), '/detail');
        await tester.pumpAndSettle();

        final ModalRoute<dynamic> detailRoute = ModalRoute.of(
          tester.element(find.text('Page Detail')),
        )!;
        var localHistoryRemoved = 0;
        detailRoute.addLocalHistoryEntry(LocalHistoryEntry(onRemove: () => localHistoryRemoved++));

        Navigator.pushNamed(tester.element(find.text('Page Home')), '/other');
        await tester.pumpAndSettle();

        expect(localHistoryRemoved, 1);
        expect(find.text('Page Home'), findsOneWidget);
        expect(find.text('Page Other'), findsOneWidget);
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);

        Navigator.pop(tester.element(find.text('Page Other')));
        await tester.pumpAndSettle();
        expect(find.text('Page Other'), findsNothing);
        expect(find.text('Page Detail', skipOffstage: false), findsNothing);
        expect(find.text('Page Home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a right-pane page replaced in place by a push stays in place until removed',
      (WidgetTester tester) async {
        await _pumpListDetailPair(tester);
        final Offset shownAt = tester.getCenter(find.text('Page Detail1'));
        final BuildContext listContext = tester.element(find.text('Page List'));

        // Pushing the target again replaces the right pane in place. The new
        // page is offstage in its first frame, so the page it replaces must
        // keep covering the pane instead of starting to slide away.
        Navigator.pushNamed(listContext, '/detail');
        await tester.pump();
        expect(find.text('Page Detail2'), findsNothing);
        expect(tester.getCenter(find.text('Page Detail1', skipOffstage: false)), shownAt);
        await tester.pump(const Duration(milliseconds: 48));
        expect(tester.getCenter(find.text('Page Detail1', skipOffstage: false)), shownAt);
        expect(tester.getCenter(find.text('Page Detail2')), shownAt);

        // The same holds when the previous replacement is still entering.
        Navigator.pushNamed(listContext, '/detail');
        await tester.pump();
        expect(find.text('Page Detail3'), findsNothing);
        expect(tester.getCenter(find.text('Page Detail2', skipOffstage: false)), shownAt);

        await tester.pumpAndSettle();
        expect(find.text('Page Detail1'), findsNothing);
        expect(find.text('Page Detail2'), findsNothing);
        expect(tester.getCenter(find.text('Page Detail3')), shownAt);
        expect(tester.getCenter(find.text('Page List')).dx, closeTo(300, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a right-pane page replaced in place by a replacement stays in place',
      (WidgetTester tester) async {
        await _pumpListDetailPair(tester);
        final Offset shownAt = tester.getCenter(find.text('Page Detail1'));
        final BuildContext listContext = tester.element(find.text('Page List'));

        Navigator.of(listContext).pushReplacementNamed('/detail');
        await tester.pump();
        expect(find.text('Page Detail2'), findsNothing);
        // The replaced page is completed rather than popped and waits beneath.
        expect(tester.getCenter(find.text('Page Detail1', skipOffstage: false)), shownAt);
        await tester.pump(const Duration(milliseconds: 48));
        expect(tester.getCenter(find.text('Page Detail1', skipOffstage: false)), shownAt);
        expect(tester.getCenter(find.text('Page Detail2')), shownAt);

        // Replacing again while the previous replacement is still entering:
        // it is completed too and must not jump to its animation position.
        Navigator.of(listContext).pushReplacementNamed('/detail');
        await tester.pump();
        expect(find.text('Page Detail3'), findsNothing);
        expect(tester.getCenter(find.text('Page Detail2', skipOffstage: false)), shownAt);

        await tester.pumpAndSettle();
        expect(find.text('Page Detail1'), findsNothing);
        expect(find.text('Page Detail2'), findsNothing);
        expect(tester.getCenter(find.text('Page Detail3')), shownAt);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'a right-pane page popped without a replacement keeps its exit transition',
      (WidgetTester tester) async {
        await _pumpListDetailPair(tester);
        Navigator.pushNamed(tester.element(find.text('Page Detail1')), '/second');
        await tester.pumpAndSettle();
        final Offset shownAt = tester.getCenter(find.text('Page Second'));

        // Nothing takes the pane's place, so the page slides out as usual.
        Navigator.pop(tester.element(find.text('Page Second')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 48));
        final Finder leaving = find.text('Page Second', skipOffstage: false);
        expect(tester.getCenter(leaving).dx, greaterThan(shownAt.dx));

        await tester.pumpAndSettle();
        expect(find.text('Page Second'), findsNothing);
        expect(tester.getCenter(find.text('Page Detail1')), shownAt);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );

    testWidgets(
      'pagePairs: a third page above the pair keeps its enter transition',
      (WidgetTester tester) async {
        await _pumpListDetailPair(tester);
        Navigator.pushNamed(tester.element(find.text('Page Detail1')), '/second');
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(tester.getCenter(find.text('Page Second')).dx, greaterThan(920));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.text('Page Second')).dx, closeTo(900, 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.ohos),
    );
  });
}

/// Home route that records [Route.onPopInvokedWithResult] calls, to assert
/// the split-view home-pop interception contract.
class _PopRecordingRoute extends PageRouteBuilder<Object?> {
  _PopRecordingRoute({required this.popInvokedCalls, required this.page})
    : super(
        settings: const RouteSettings(name: '/home'),
        pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) => page,
      );

  final List<bool> popInvokedCalls;
  final Widget page;

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    super.onPopInvokedWithResult(didPop, result);
    popInvokedCalls.add(didPop);
  }
}

/// Minimal popup route for split-view popup tests.
class _TestPopupRoute extends PopupRoute<void> {
  _TestPopupRoute({this.label = '', super.settings, this.onTap});

  static const Key buttonKey = Key('tap-popup-button');

  final String label;
  final VoidCallback? onTap;

  @override
  Color? get barrierColor => const Color(0x80000000);

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    if (onTap != null) {
      return Center(
        child: GestureDetector(
          key: buttonKey,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: const SizedBox(width: 100, height: 100),
        ),
      );
    }
    return _buildPage(label);
  }
}

/// A [Page] that builds a named route with the test page scaffold.
class _NamePage extends Page<void> {
  // Keys are required for declarative removal: without them the navigator
  // re-pairs surviving pages with bottom routes by runtimeType only and
  // renames them instead of preserving route identity.
  _NamePage(String name, {LocalKey? key}) : super(key: key ?? ValueKey<String>(name), name: name);

  @override
  Route<void> createRoute(BuildContext context) {
    final String id = name!.replaceFirst('/', '');
    return PageRouteBuilder<void>(
      settings: this,
      pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
          _buildPage(id[0].toUpperCase() + id.substring(1)),
    );
  }
}

/// A [_NamePage] whose route records its own disposal, so tests can
/// detect declarative-removal leaks (a route dropped from `_history`
/// without the delegate's pop path never disposes).
class _DisposeTrackingPage extends _NamePage {
  _DisposeTrackingPage(super.name, {super.key, required this.disposed});

  final List<String> disposed;

  @override
  Route<void> createRoute(BuildContext context) {
    final String id = name!.replaceFirst('/', '');
    return _DisposeTrackingRoute(
      settings: this,
      page: _buildPage(id[0].toUpperCase() + id.substring(1)),
      onDispose: () => disposed.add(name!),
    );
  }
}

class _DisposeTrackingRoute extends PageRouteBuilder<void> {
  _DisposeTrackingRoute({
    required RouteSettings settings,
    required Widget page,
    required this.onDispose,
  }) : super(
         settings: settings,
         pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) => page,
       );

  final void Function() onDispose;

  @override
  void dispose() {
    onDispose();
    super.dispose();
  }
}

/// Rebuildable declarative-pages host for preservation tests.
class _PagesHost extends StatefulWidget {
  const _PagesHost({this.initialPages, this.observers = const <NavigatorObserver>[]});

  /// Replaces the usual lone home page. A stack that starts deeper never
  /// shows home on top, so home is not ready.
  final List<Page<void>>? initialPages;
  final List<NavigatorObserver> observers;

  @override
  State<_PagesHost> createState() => _PagesHostState();
}

String _lastOccupancyLog(List<String> logs) {
  return logs.lastWhere((String line) => line.startsWith('SplitView: occupancy'));
}

class _LifecycleProbeRoute extends PageRouteBuilder<void> {
  _LifecycleProbeRoute({
    required super.settings,
    required WidgetBuilder builder,
    required this.events,
  }) : super(
         pageBuilder: (BuildContext context, Animation<double> _, Animation<double> _) =>
             builder(context),
       );

  final List<String> events;

  String get _tag => settings.name ?? 'unnamed';

  @override
  void didAdd() {
    events.add('$_tag:didAdd');
    super.didAdd();
  }

  @override
  TickerFuture didPush() {
    events.add('$_tag:didPush');
    return super.didPush();
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    events.add('$_tag:didChangeNext:${nextRoute?.settings.name}');
    super.didChangeNext(nextRoute);
  }

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    events.add('$_tag:didChangePrevious:${previousRoute?.settings.name}');
    super.didChangePrevious(previousRoute);
  }

  @override
  void changedExternalState() {
    events.add('$_tag:changedExternalState');
    super.changedExternalState();
  }

  @override
  void dispose() {
    events.add('$_tag:dispose');
    super.dispose();
  }
}

class _RouteAwareProbe extends StatefulWidget {
  const _RouteAwareProbe({required this.label, required this.observer, required this.events});

  final String label;
  final RouteObserver<ModalRoute<dynamic>> observer;
  final List<String> events;

  @override
  State<_RouteAwareProbe> createState() => _RouteAwareProbeState();
}

class _RouteAwareProbeState extends State<_RouteAwareProbe> with RouteAware {
  bool _subscribed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (!_subscribed && route != null) {
      widget.observer.subscribe(this, route);
      _subscribed = true;
    }
  }

  @override
  void dispose() {
    widget.observer.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPush() => widget.events.add('${widget.label}:didPush');

  @override
  void didPop() => widget.events.add('${widget.label}:didPop');

  @override
  void didPushNext() => widget.events.add('${widget.label}:didPushNext');

  @override
  void didPopNext() => widget.events.add('${widget.label}:didPopNext');

  @override
  Widget build(BuildContext context) => _buildPage(widget.label);
}

class _RestorableCountPage extends StatefulWidget {
  const _RestorableCountPage(this.label);

  final String label;

  @override
  State<_RestorableCountPage> createState() => _RestorableCountPageState();
}

class _RestorableCountPageState extends State<_RestorableCountPage> with RestorationMixin {
  final RestorableInt count = RestorableInt(0);

  @override
  String get restorationId => 'count-${widget.label}';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(count, 'count');
  }

  @override
  void dispose() {
    count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        setState(() {
          count.value++;
        });
      },
      child: Text('${widget.label}:${count.value}', key: Key('count-${widget.label}')),
    );
  }
}

class _PagesHostState extends State<_PagesHost> {
  late List<Page<void>> _pages = widget.initialPages ?? <Page<void>>[_NamePage('/home')];

  void setPages(List<Page<void>> pages) {
    setState(() {
      _pages = pages;
    });
  }

  @override
  Widget build(BuildContext context) {
    return _TestDependencies(
      child: Navigator(
        pages: _pages,
        observers: widget.observers,
        onPopPage: (Route<dynamic> route, Object? result) => route.didPop(result),
      ),
    );
  }
}
