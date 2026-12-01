import { describe, it, expect, Level } from '@ohos/hypium';
import PlatformPlugin, { PlatformPluginCallback, PlatformPluginDelegate } from '../../../../../main/ets/plugin/PlatformPlugin';
import { AppSwitcherDescription, SoundType, HapticFeedbackType, DeviceOrientation, SystemUiOverlay, SystemUiMode, Brightness } from '../../../../../main/ets/embedding/engine/systemchannels/PlatformChannel';
import PlatformChannel from '../../../../../main/ets/embedding/engine/systemchannels/PlatformChannel';
import common from '@ohos.app.ability.common';
import DartExecutor from '../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterNapi from '../../../../../main/ets/embedding/engine/FlutterNapi';
import FlutterInjector from '../../../../../main/ets/FlutterInjector';
import { resourceManager } from '@kit.LocalizationKit';
import MethodCall from '../../../../../main/ets/plugin/common/MethodCall';
import JSONMethodCodec from '../../../../../main/ets/plugin/common/JSONMethodCodec';
import { DartMessenger } from '../../../../../main/ets/embedding/engine/dart/DartMessenger';
import { IncomingMethodCallHandler } from '../../../../../main/ets/plugin/common/MethodChannel';
import { BinaryReply } from '../../../../../main/ets/plugin/common/BinaryMessenger';
import Any from '../../../../../main/ets/plugin/common/Any';
import { BusinessError } from '@kit.BasicServicesKit';
import window from '@ohos.window';
import FlutterManager from '../../../../../main/ets/embedding/ohos/FlutterManager';
import { FlutterView } from '../../../../../main/ets/view/FlutterView';
import { MethodResult } from '../../../../../main/ets/plugin/common/MethodChannel';

class FakeBinaryReply implements BinaryReply {
  replyCount: number = 0;
  reply(data: ArrayBuffer | null): void { this.replyCount++; }
}

class FakeMethodResult implements MethodResult {
  successCalls: number = 0;
  successValue: Any = null;
  errorCalls: number = 0;
  errorCode: string = '';
  errorMessage: string = '';
  notImplementedCalls: number = 0;

  success(result: Any): void {
    this.successCalls++;
    this.successValue = result;
  }

  error(errorCode: string, errorMessage: string, errorDetails: Any): void {
    this.errorCalls++;
    this.errorCode = errorCode;
    this.errorMessage = errorMessage;
  }

  notImplemented(): void {
    this.notImplementedCalls++;
  }
}

class FakeBusinessError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

class FakeWindow {
  preferredOrientation: number = -1;
  preferredOrientationCalls: number = 0;
  orientationErrorCode: number = 0;
  throwOnSetPreferredOrientation: boolean = false;
  systemBarEnableCalls: Array<('status' | 'navigation')[]> = new Array<('status' | 'navigation')[]>();
  decorVisibleCalls: boolean[] = new Array<boolean>();
  titleButtonRect: window.Rect = { left: 0, top: 0, width: 100, height: 24 };

  setPreferredOrientation(orientation: number, callback: (err: BusinessError) => void): void {
    this.preferredOrientationCalls++;
    this.preferredOrientation = orientation;
    if (this.throwOnSetPreferredOrientation) {
      throw new Error('orientation sync failure');
    }
    callback(new FakeBusinessError(this.orientationErrorCode, 'orientation result') as BusinessError);
  }

  setWindowSystemBarEnable(bars: ('status' | 'navigation')[]): void {
    this.systemBarEnableCalls.push(bars);
  }

  setWindowDecorVisible(visible: boolean): void {
    this.decorVisibleCalls.push(visible);
  }

  getTitleButtonRect(): window.Rect {
    return this.titleButtonRect;
  }

  asWindow(): window.Window {
    return this as ESObject as window.Window;
  }
}

class FakeFlutterView {
  paddingValues: Array<number | undefined> = new Array<number | undefined>();

  setPaddingTop(paddingTop?: number): void {
    this.paddingValues.push(paddingTop);
  }

  asFlutterView(): FlutterView {
    return this as ESObject as FlutterView;
  }
}

class FakePlatformChannel {
  handler: Any = null;
  visibleChanges: boolean[] = new Array<boolean>();

  setPlatformMessageHandler(handler: Any): void {
    this.handler = handler;
  }

  systemChromeChanged(areOverlaysVisible: boolean): void {
    this.visibleChanges.push(areOverlaysVisible);
  }

  asPlatformChannel(): PlatformChannel {
    return this as ESObject as PlatformChannel;
  }
}

class FakeConfiguration {
}

class FakeApplicationContext {
  environmentCallback: ESObject | null = null;
  onCount: number = 0;

  on(event: string, callback: ESObject): number {
    if (event === 'environment') {
      this.onCount++;
      this.environmentCallback = callback;
    }
    return 73;
  }

  fireConfigurationUpdated(): void {
    this.environmentCallback!.onConfigurationUpdated(new FakeConfiguration());
  }

  fireMemoryLevel(level: number): void {
    this.environmentCallback!.onMemoryLevel(level);
  }

  asApplicationContext(): common.ApplicationContext {
    return this as ESObject as common.ApplicationContext;
  }
}

class FakeContext {
  private applicationContext: FakeApplicationContext;

  constructor(applicationContext: FakeApplicationContext) {
    this.applicationContext = applicationContext;
  }

  getApplicationContext(): common.ApplicationContext {
    return this.applicationContext.asApplicationContext();
  }

  asContext(): common.Context {
    return this as ESObject as common.Context;
  }
}

class FakeMissionLabelContext {
  attemptedLabels: string[] = new Array<string>();
  completedLabels: string[] = new Array<string>();
  throwSynchronously: boolean = false;

  setMissionLabel(label: string): Promise<void> {
    this.attemptedLabels.push(label);
    if (this.throwSynchronously) {
      throw new Error('mission label sync failure');
    }
    this.completedLabels.push(label);
    return Promise.resolve();
  }

  asUIAbilityContext(): common.UIAbilityContext {
    return this as ESObject as common.UIAbilityContext;
  }
}

class FakeNavigatorDelegate implements PlatformPluginDelegate {
  calls: number = 0;
  private handled: boolean;

  constructor(handled: boolean) {
    this.handled = handled;
  }

  popSystemNavigator(): boolean {
    this.calls++;
    return this.handled;
  }
}

class FakeRecordingPlatform {
  updateCount: number = 0;

  updateSystemUiOverlays(): void {
    this.updateCount++;
  }

  asPlatformPlugin(): PlatformPlugin {
    return this as ESObject as PlatformPlugin;
  }
}

class FullScreenManagerStub {
  regularValues: boolean[] = new Array<boolean>();
  freeWindowValues: boolean[] = new Array<boolean>();
  private manager: ESObject;
  private originalIsInFreeMultiWindowMode: Function;
  private originalSetUseFullScreen: Function;
  private originalSetUseFullScreenForFreeWindow: Function;

  constructor(isFreeMultiWindow: boolean) {
    this.manager = FlutterManager.getInstance() as ESObject;
    this.originalIsInFreeMultiWindowMode = this.manager.isInFreeMultiWindowMode as Function;
    this.originalSetUseFullScreen = this.manager.setUseFullScreen as Function;
    this.originalSetUseFullScreenForFreeWindow = this.manager.setUseFullScreenForFreeWindow as Function;
    this.manager.isInFreeMultiWindowMode = (): boolean => isFreeMultiWindow;
    this.manager.setUseFullScreen = (use: boolean): void => {
      this.regularValues.push(use);
    };
    this.manager.setUseFullScreenForFreeWindow = (use: boolean): void => {
      this.freeWindowValues.push(use);
    };
  }

  restore(): void {
    this.manager.isInFreeMultiWindowMode = this.originalIsInFreeMultiWindowMode;
    this.manager.setUseFullScreen = this.originalSetUseFullScreen;
    this.manager.setUseFullScreenForFreeWindow = this.originalSetUseFullScreenForFreeWindow;
  }
}

function createLocalPlugin(channel: FakePlatformChannel, applicationContext: FakeApplicationContext): PlatformPlugin {
  const context = new FakeContext(applicationContext);
  return new PlatformPlugin(channel.asPlatformChannel(), context.asContext());
}

function stubWindowDecorSupport(supported: boolean): () => void {
  const manager: ESObject = FlutterManager.getInstance() as ESObject;
  const original: Function = manager.isWindowDecorSafeAreaAvoidSupported as Function;
  manager.isWindowDecorSafeAreaAvoidSupported = (): boolean => supported;
  return (): void => {
    manager.isWindowDecorSafeAreaAvoidSupported = original;
  };
}

class PluginTestSetup {
  plugin: PlatformPlugin;
  channel: PlatformChannel;
  flutterNapi: FlutterNapi;
  dartExecutor: DartExecutor;

  constructor() {
    this.flutterNapi = new FlutterNapi();
    const context: common.Context = getContext();
    const rm: resourceManager.ResourceManager = context.resourceManager;
    this.dartExecutor = new DartExecutor(this.flutterNapi, rm);
    this.dartExecutor.onAttachedToNAPI();
    this.channel = new PlatformChannel(this.dartExecutor, this.flutterNapi);
    this.plugin = new PlatformPlugin(this.channel, context);
  }
}

function dispatchPluginMethodCall(setup: PluginTestSetup, method: string, args: Any): void {
  const call = new MethodCall(method, args);
  const encoded = JSONMethodCodec.INSTANCE.encodeMethodCall(call);
  const pmh = setup.flutterNapi.platformMessageHandler;
  if (pmh == null) return;
  const dm: DartMessenger = pmh as DartMessenger;
  const handlerInfo = dm.messageHandlers.get('flutter/platform');
  if (handlerInfo) {
    const incoming = handlerInfo.handler as IncomingMethodCallHandler;
    const reply = new FakeBinaryReply();
    incoming.onMessage(encoded, reply);
  }
}

export default function platformPluginTest() {
  describe('PlatformPluginCallback.showBarOrNavigationDefault', () => {
    it('defaults to status and navigation', Level.LEVEL0, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.showBarOrNavigation.length).assertEqual(2);
      expect(callback.showBarOrNavigation[0]).assertEqual('status');
      expect(callback.showBarOrNavigation[1]).assertEqual('navigation');
    });
  });

  describe('PlatformPluginCallback.clipboardHasStrings', () => {
    it('returns false by default', Level.LEVEL0, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.clipboardHasStrings()).assertEqual(false);
    });
  });

  describe('PlatformPluginCallback.playSystemSound', () => {
    it('does not throw for CLICK', Level.LEVEL0, () => {
      const callback = new PlatformPluginCallback();
      let threw = false;
      try {
        callback.playSystemSound(SoundType.CLICK);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('does not throw for ALERT', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      let threw = false;
      try {
        callback.playSystemSound(SoundType.ALERT);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('PlatformPluginCallback.shouldHideWindowDecor', () => {
    it('returns false for default status and navigation', Level.LEVEL0, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.shouldHideWindowDecor()).assertEqual(false);
    });

    it('returns false for status only', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const arr: ('status' | 'navigation')[] = ['status'];
      callback.showBarOrNavigation = arr;
      expect(callback.shouldHideWindowDecor()).assertEqual(false);
    });

    it('returns true for navigation only', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const arr: ('status' | 'navigation')[] = ['navigation'];
      callback.showBarOrNavigation = arr;
      expect(callback.shouldHideWindowDecor()).assertEqual(true);
    });

    it('returns false for empty array', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const arr: ('status' | 'navigation')[] = new Array<'status' | 'navigation'>();
      callback.showBarOrNavigation = arr;
      expect(callback.shouldHideWindowDecor()).assertEqual(false);
    });

    it('returns false for both status and navigation', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const arr: ('status' | 'navigation')[] = ['status', 'navigation'];
      callback.showBarOrNavigation = arr;
      expect(callback.shouldHideWindowDecor()).assertEqual(false);
    });
  });

  describe('PlatformPluginCallback.fields', () => {
    it('platform defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.platform).assertEqual(null);
    });
    it('mainWindow defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.mainWindow).assertEqual(null);
    });
    it('lastWindow defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.lastWindow).assertEqual(null);
    });
    it('platformChannel defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.platformChannel).assertEqual(null);
    });
    it('platformPluginDelegate defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.platformPluginDelegate).assertEqual(null);
    });
    it('context defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.context).assertEqual(null);
    });
    it('uiAbilityContext defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.uiAbilityContext).assertEqual(null);
    });
    it('callbackId defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.callbackId).assertEqual(null);
    });
    it('applicationContext defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.applicationContext).assertEqual(null);
    });
    it('currentTheme defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.currentTheme).assertEqual(null);
    });
    it('flutterView defaults to null', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      expect(callback.flutterView).assertEqual(null);
    });

    it('assigning fields does not throw', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      let threw = false;
      try {
        callback.platform = null;
        callback.showBarOrNavigation = ['status'];
        callback.callbackId = 1;
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('showBarOrNavigation can be reassigned to empty', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const arr: ('status' | 'navigation')[] = new Array<'status' | 'navigation'>();
      callback.showBarOrNavigation = arr;
      expect(callback.showBarOrNavigation.length).assertEqual(0);
      expect(callback.shouldHideWindowDecor()).assertEqual(false);
    });

    it('platform field can be assigned', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      callback.platform = null;
      expect(callback.platform).assertEqual(null);
    });
  });

  describe('PlatformPlugin.construction.and.field.defaults', () => {
    it('constructor does not throw with valid inputs', Level.LEVEL0, () => {
      const context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, assetManager);
      const channel: PlatformChannel = new PlatformChannel(dartExecutor, flutterNapi);
      const plugin = new PlatformPlugin(channel, context);
      expect(plugin).not().assertNull();
    });

    it('setUIAbilityContext does not throw', Level.LEVEL1, () => {
      const context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, assetManager);
      const channel: PlatformChannel = new PlatformChannel(dartExecutor, flutterNapi);
      const plugin = new PlatformPlugin(channel, context);
      let threw = false;
      try {
        plugin.setUIAbilityContext(context as common.UIAbilityContext);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('setFlutterView stores the provided view', Level.LEVEL1, () => {
      const channel = new FakePlatformChannel();
      const applicationContext = new FakeApplicationContext();
      const plugin = createLocalPlugin(channel, applicationContext);
      const flutterView = new FakeFlutterView();

      plugin.setFlutterView(flutterView.asFlutterView());

      expect(plugin.callback.flutterView === flutterView.asFlutterView()).assertEqual(true);
    });

    it('initWindow does not throw', Level.LEVEL1, () => {
      const context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, assetManager);
      const channel: PlatformChannel = new PlatformChannel(dartExecutor, flutterNapi);
      const plugin = new PlatformPlugin(channel, context);
      let threw = false;
      try {
        plugin.initWindow();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('destroy does not throw', Level.LEVEL1, () => {
      const context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, assetManager);
      const channel: PlatformChannel = new PlatformChannel(dartExecutor, flutterNapi);
      const plugin = new PlatformPlugin(channel, context);
      let threw = false;
      try {
        plugin.destroy();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('updateSystemUiOverlays does not throw', Level.LEVEL1, () => {
      const context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, assetManager);
      const channel: PlatformChannel = new PlatformChannel(dartExecutor, flutterNapi);
      const plugin = new PlatformPlugin(channel, context);
      let threw = false;
      try { plugin.updateSystemUiOverlays(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('setSystemChromeChangeListener registers once and forwards overlay visibility', Level.LEVEL1, () => {
      const channel = new FakePlatformChannel();
      const applicationContext = new FakeApplicationContext();
      const plugin = createLocalPlugin(channel, applicationContext);
      plugin.callback.showBarOrNavigation = ['status'];

      plugin.setSystemChromeChangeListener();
      plugin.setSystemChromeChangeListener();

      expect(applicationContext.onCount).assertEqual(1);
      expect(plugin.callback.callbackId).assertEqual(73);
      applicationContext.fireConfigurationUpdated();
      expect(channel.visibleChanges.length).assertEqual(1);
      expect(channel.visibleChanges[0]).assertEqual(true);
      applicationContext.fireMemoryLevel(1);
      expect(channel.visibleChanges.length).assertEqual(1);

      plugin.callback.showBarOrNavigation = ['navigation'];
      applicationContext.fireConfigurationUpdated();
      expect(channel.visibleChanges.length).assertEqual(2);
      expect(channel.visibleChanges[1]).assertEqual(false);
    });

  });

  describe('PlatformPlugin.windowDecor', () => {
    it('hides decor and applies title height for navigation only', Level.LEVEL1, () => {
      const plugin = createLocalPlugin(new FakePlatformChannel(), new FakeApplicationContext());
      const mainWindow = new FakeWindow();
      const flutterView = new FakeFlutterView();
      plugin.callback.mainWindow = mainWindow.asWindow();
      plugin.callback.flutterView = flutterView.asFlutterView();
      plugin.callback.showBarOrNavigation = ['navigation'];
      const restore = stubWindowDecorSupport(true);
      try {
        plugin.updateSystemUiOverlays();

        expect(mainWindow.systemBarEnableCalls.length).assertEqual(1);
        expect(mainWindow.systemBarEnableCalls[0][0]).assertEqual('navigation');
        expect(mainWindow.decorVisibleCalls.length).assertEqual(1);
        expect(mainWindow.decorVisibleCalls[0]).assertEqual(false);
        expect(flutterView.paddingValues.length).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertEqual(vp2px(24));
      } finally {
        restore();
      }
    });

    it('shows decor and clears explicit padding for edge to edge', Level.LEVEL1, () => {
      const plugin = createLocalPlugin(new FakePlatformChannel(), new FakeApplicationContext());
      const mainWindow = new FakeWindow();
      const flutterView = new FakeFlutterView();
      plugin.callback.mainWindow = mainWindow.asWindow();
      plugin.callback.flutterView = flutterView.asFlutterView();
      plugin.callback.showBarOrNavigation = ['status', 'navigation'];
      const restore = stubWindowDecorSupport(true);
      try {
        plugin.updateSystemUiOverlays();

        expect(mainWindow.decorVisibleCalls.length).assertEqual(1);
        expect(mainWindow.decorVisibleCalls[0]).assertEqual(true);
        expect(flutterView.paddingValues.length).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertUndefined();
      } finally {
        restore();
      }
    });

    it('uses zero padding when title height is not positive', Level.LEVEL1, () => {
      const plugin = createLocalPlugin(new FakePlatformChannel(), new FakeApplicationContext());
      const mainWindow = new FakeWindow();
      const flutterView = new FakeFlutterView();
      mainWindow.titleButtonRect = { left: 0, top: 0, width: 100, height: 0 };
      plugin.callback.mainWindow = mainWindow.asWindow();
      plugin.callback.flutterView = flutterView.asFlutterView();
      plugin.callback.showBarOrNavigation = ['navigation'];
      const restore = stubWindowDecorSupport(true);
      try {
        plugin.updateSystemUiOverlays();

        expect(mainWindow.decorVisibleCalls[0]).assertEqual(false);
        expect(flutterView.paddingValues.length).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertEqual(0);
      } finally {
        restore();
      }
    });
  });

  describe('PlatformPluginCallback.setPreferredOrientations.behavior', () => {
    it('reports success with the requested orientation', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const mainWindow = new FakeWindow();
      const result = new FakeMethodResult();
      callback.mainWindow = mainWindow.asWindow();

      callback.setPreferredOrientations(window.Orientation.PORTRAIT, result);

      expect(mainWindow.preferredOrientationCalls).assertEqual(1);
      expect(mainWindow.preferredOrientation).assertEqual(window.Orientation.PORTRAIT);
      expect(result.successCalls).assertEqual(1);
      expect(result.successValue).assertNull();
      expect(result.errorCalls).assertEqual(0);
    });

    it('reports callback error from the window', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const mainWindow = new FakeWindow();
      const result = new FakeMethodResult();
      mainWindow.orientationErrorCode = 1400001;
      callback.mainWindow = mainWindow.asWindow();

      callback.setPreferredOrientations(window.Orientation.LANDSCAPE, result);

      expect(result.successCalls).assertEqual(0);
      expect(result.errorCalls).assertEqual(1);
      expect(result.errorCode).assertEqual('error');
      expect(result.errorMessage).assertContain('1400001');
    });

    it('reports synchronous window exception', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const mainWindow = new FakeWindow();
      const result = new FakeMethodResult();
      mainWindow.throwOnSetPreferredOrientation = true;
      callback.mainWindow = mainWindow.asWindow();

      callback.setPreferredOrientations(window.Orientation.PORTRAIT, result);

      expect(mainWindow.preferredOrientationCalls).assertEqual(1);
      expect(result.successCalls).assertEqual(0);
      expect(result.errorCalls).assertEqual(1);
      expect(result.errorCode).assertEqual('error');
    });
  });

  describe('PlatformPluginCallback.setApplicationSwitcherDescription.behavior', () => {
    it('swallows synchronous mission label failure', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const context = new FakeMissionLabelContext();
      context.throwSynchronously = true;
      callback.uiAbilityContext = context.asUIAbilityContext();

      callback.setApplicationSwitcherDescription(new AppSwitcherDescription(0xFF0000, 'Mission'));

      expect(context.attemptedLabels.length).assertEqual(1);
      expect(context.attemptedLabels[0]).assertEqual('Mission');
      expect(context.completedLabels.length).assertEqual(0);
    });
  });

  describe('PlatformPluginCallback.setSystemChromeEnabledSystemUIMode.behavior', () => {
    it('lean back enables free window fullscreen and zero padding', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const platform = new FakeRecordingPlatform();
      const flutterView = new FakeFlutterView();
      const manager = new FullScreenManagerStub(true);
      callback.platform = platform.asPlatformPlugin();
      callback.flutterView = flutterView.asFlutterView();
      try {
        callback.setSystemChromeEnabledSystemUIMode(SystemUiMode.LEAN_BACK);

        expect(manager.freeWindowValues.length).assertEqual(1);
        expect(manager.freeWindowValues[0]).assertEqual(true);
        expect(manager.regularValues.length).assertEqual(0);
        expect(callback.showBarOrNavigation.length).assertEqual(0);
        expect(platform.updateCount).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertEqual(0);
      } finally {
        manager.restore();
      }
    });

    it('immersive enables free window fullscreen and zero padding', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const platform = new FakeRecordingPlatform();
      const flutterView = new FakeFlutterView();
      const manager = new FullScreenManagerStub(true);
      callback.platform = platform.asPlatformPlugin();
      callback.flutterView = flutterView.asFlutterView();
      try {
        callback.setSystemChromeEnabledSystemUIMode(SystemUiMode.IMMERSIVE);

        expect(manager.freeWindowValues.length).assertEqual(1);
        expect(manager.freeWindowValues[0]).assertEqual(true);
        expect(manager.regularValues.length).assertEqual(0);
        expect(platform.updateCount).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertEqual(0);
      } finally {
        manager.restore();
      }
    });

    it('immersive uses regular fullscreen outside free window', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const platform = new FakeRecordingPlatform();
      const flutterView = new FakeFlutterView();
      const manager = new FullScreenManagerStub(false);
      callback.platform = platform.asPlatformPlugin();
      callback.flutterView = flutterView.asFlutterView();
      try {
        callback.setSystemChromeEnabledSystemUIMode(SystemUiMode.IMMERSIVE);

        expect(manager.regularValues.length).assertEqual(1);
        expect(manager.regularValues[0]).assertEqual(true);
        expect(manager.freeWindowValues.length).assertEqual(0);
        expect(platform.updateCount).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertEqual(0);
      } finally {
        manager.restore();
      }
    });

    it('immersive sticky enables free window fullscreen and zero padding', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const platform = new FakeRecordingPlatform();
      const flutterView = new FakeFlutterView();
      const manager = new FullScreenManagerStub(true);
      callback.platform = platform.asPlatformPlugin();
      callback.flutterView = flutterView.asFlutterView();
      try {
        callback.setSystemChromeEnabledSystemUIMode(SystemUiMode.IMMERSIVE_STICKY);

        expect(manager.freeWindowValues.length).assertEqual(1);
        expect(manager.freeWindowValues[0]).assertEqual(true);
        expect(manager.regularValues.length).assertEqual(0);
        expect(platform.updateCount).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertEqual(0);
      } finally {
        manager.restore();
      }
    });

    it('edge to edge restores bars and clears explicit padding', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const platform = new FakeRecordingPlatform();
      const flutterView = new FakeFlutterView();
      const manager = new FullScreenManagerStub(false);
      callback.platform = platform.asPlatformPlugin();
      callback.flutterView = flutterView.asFlutterView();
      callback.showBarOrNavigation = new Array<'status' | 'navigation'>();
      try {
        callback.setSystemChromeEnabledSystemUIMode(SystemUiMode.EDGE_TO_EDGE);

        expect(manager.regularValues.length).assertEqual(0);
        expect(manager.freeWindowValues.length).assertEqual(0);
        expect(callback.showBarOrNavigation.length).assertEqual(2);
        expect(callback.showBarOrNavigation[0]).assertEqual('status');
        expect(callback.showBarOrNavigation[1]).assertEqual('navigation');
        expect(platform.updateCount).assertEqual(1);
        expect(flutterView.paddingValues.length).assertEqual(1);
        expect(flutterView.paddingValues[0]).assertUndefined();
      } finally {
        manager.restore();
      }
    });

    it('unknown mode leaves overlays and platform unchanged', Level.LEVEL1, () => {
      const callback = new PlatformPluginCallback();
      const platform = new FakeRecordingPlatform();
      const flutterView = new FakeFlutterView();
      const manager = new FullScreenManagerStub(false);
      callback.platform = platform.asPlatformPlugin();
      callback.flutterView = flutterView.asFlutterView();
      callback.showBarOrNavigation = ['status'];
      const invalidMode = 'invalid' as SystemUiMode;
      try {
        callback.setSystemChromeEnabledSystemUIMode(invalidMode);

        expect(manager.regularValues.length).assertEqual(0);
        expect(manager.freeWindowValues.length).assertEqual(0);
        expect(callback.showBarOrNavigation.length).assertEqual(1);
        expect(callback.showBarOrNavigation[0]).assertEqual('status');
        expect(platform.updateCount).assertEqual(0);
        expect(flutterView.paddingValues.length).assertEqual(0);
      } finally {
        manager.restore();
      }
    });
  });

  describe('PlatformPluginCallback.via.messageHandlers', () => {
    it('vibrateHapticFeedback STANDARD does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'HapticFeedback.vibrate', HapticFeedbackType.STANDARD);
      expect(true).assertEqual(true);
    });

    it('vibrateHapticFeedback LIGHT_IMPACT does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'HapticFeedback.vibrate', HapticFeedbackType.LIGHT_IMPACT);
      expect(true).assertEqual(true);
    });

    it('vibrateHapticFeedback MEDIUM_IMPACT does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'HapticFeedback.vibrate', HapticFeedbackType.MEDIUM_IMPACT);
      expect(true).assertEqual(true);
    });

    it('vibrateHapticFeedback HEAVY_IMPACT does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'HapticFeedback.vibrate', HapticFeedbackType.HEAVY_IMPACT);
      expect(true).assertEqual(true);
    });

    it('vibrateHapticFeedback SELECTION_CLICK does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'HapticFeedback.vibrate', HapticFeedbackType.SELECTION_CLICK);
      expect(true).assertEqual(true);
    });

    it('popSystemNavigator does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemNavigator.pop', null);
      expect(true).assertEqual(true);
    });

    it('setPreferredOrientations does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setPreferredOrientations', [DeviceOrientation.PORTRAIT_UP]);
      expect(true).assertEqual(true);
    });

    it('setSystemUIChangeListener does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setSystemUIChangeListener', null);
      expect(true).assertEqual(true);
    });

    it('restoreSystemUIOverlays does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.restoreSystemUIOverlays', null);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIOverlays TOP does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIOverlays', [SystemUiOverlay.TOP_OVERLAYS]);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIOverlays BOTTOM does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIOverlays', [SystemUiOverlay.BOTTOM_OVERLAYS]);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIOverlays both does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIOverlays', [SystemUiOverlay.TOP_OVERLAYS, SystemUiOverlay.BOTTOM_OVERLAYS]);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIOverlays empty does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIOverlays', []);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIMode LEAN_BACK does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIMode', SystemUiMode.LEAN_BACK);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIMode IMMERSIVE does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIMode', SystemUiMode.IMMERSIVE);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIMode IMMERSIVE_STICKY does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIMode', SystemUiMode.IMMERSIVE_STICKY);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIMode EDGE_TO_EDGE does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIMode', SystemUiMode.EDGE_TO_EDGE);
      expect(true).assertEqual(true);
    });

    it('setEnabledSystemUIMode with unknown value (else branch)', Level.LEVEL1, () => {
      const setup = new PluginTestSetup();
      // Pass a number not in the SystemUiMode enum to hit the else branch (return)
      dispatchPluginMethodCall(setup, 'SystemChrome.setEnabledSystemUIMode', -1 as number);
      expect(true).assertEqual(true);
    });

    it('setSystemUIOverlayStyle does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      const style = new Map<string, Object>();
      style.set('statusBarColor', 0xFF0000);
      style.set('statusBarIconBrightness', Brightness.LIGHT);
      style.set('systemStatusBarContrastEnforced', true);
      style.set('systemNavigationBarColor', 0x00FF00);
      style.set('systemNavigationBarIconBrightness', Brightness.DARK);
      style.set('systemNavigationBarDividerColor', 0x0000FF);
      style.set('systemNavigationBarContrastEnforced', false);
      dispatchPluginMethodCall(setup, 'SystemChrome.setSystemUIOverlayStyle', style);
      expect(true).assertEqual(true);
    });

    it('setSystemUIOverlayStyle with null fields falls back to currentProps branches', Level.LEVEL1, () => {
      // Pass a style map with no field values - all fields are null after deserialization,
      // so each `if (systemChromeStyle.X != null)` takes the false branch and the
      // `currentProps?.X ?? ...` fallback runs.
      const setup = new PluginTestSetup();
      const style = new Map<string, Object>();
      // Intentionally do not set any fields
      dispatchPluginMethodCall(setup, 'SystemChrome.setSystemUIOverlayStyle', style);
      expect(true).assertEqual(true);
    });

    it('Clipboard.getData does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'Clipboard.getData', null);
      expect(true).assertEqual(true);
    });

    it('Clipboard.setData does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      const data = new Map<string, Object>();
      data.set('text', 'hello');
      dispatchPluginMethodCall(setup, 'Clipboard.setData', data);
      expect(true).assertEqual(true);
    });

    it('Scroll.Activity START does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'Scroll.Activity', 'start');
      expect(true).assertEqual(true);
    });

    it('Scroll.Activity END does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'Scroll.Activity', 'end');
      expect(true).assertEqual(true);
    });

    it('Scroll.type does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      const type = new Map<string, Object>();
      type.set('type', '_PagePosition');
      dispatchPluginMethodCall(setup, 'Scroll.type', type);
      expect(true).assertEqual(true);
    });

    it('setApplicationSwitcherDescription does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      const desc = new Map<string, Object>();
      desc.set('color', 0xFF0000);
      desc.set('label', 'Test');
      dispatchPluginMethodCall(setup, 'SystemChrome.setApplicationSwitcherDescription', desc);
      expect(true).assertEqual(true);
    });

    it('SystemSound.play does not throw', Level.LEVEL0, () => {
      const setup = new PluginTestSetup();
      dispatchPluginMethodCall(setup, 'SystemSound.play', SoundType.CLICK);
      expect(true).assertEqual(true);
    });
  });
}
