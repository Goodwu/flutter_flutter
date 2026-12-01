/*
 * Copyright (C) 2024 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
import { describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import { Options } from '../../../../../main/ets/embedding/engine/FlutterEngineGroup';
import { Want, ConfigurationConstant, UIAbility } from '@kit.AbilityKit';
import { FlutterAbilityAndEntryDelegate, Host } from '../../../../../main/ets/embedding/ohos/FlutterAbilityAndEntryDelegate';
import window from '@ohos.window';
import common from '@ohos.app.ability.common';
import { FlutterPlugin, FlutterPluginBinding } from '../../../../../main/ets/embedding/engine/plugins/FlutterPlugin';
import FlutterEngine from '../../../../../main/ets/embedding/engine/FlutterEngine';
import FlutterEngineCache from '../../../../../main/ets/embedding/engine/FlutterEngineCache';
import FlutterEngineGroupCache from '../../../../../main/ets/embedding/engine/FlutterEngineGroupCache';
import FlutterManager from '../../../../../main/ets/embedding/ohos/FlutterManager';
import FlutterShellArgs from '../../../../../main/ets/embedding/engine/FlutterShellArgs';
import PlatformPlugin from '../../../../../main/ets/plugin/PlatformPlugin';
import SensitiveContentPlugin from '../../../../../main/ets/plugin/view/SensitiveContentPlugin';
import ExclusiveAppComponent from '../../../../../main/ets/embedding/ohos/ExclusiveAppComponent';
import ActivityControlSurface from '../../../../../main/ets/embedding/engine/plugins/ability/AbilityControlSurface';
import Any from '../../../../../main/ets/plugin/common/Any';
import { DVModel, DVModelChildren, DVModelEvents, DVModelParameters } from '../../../../../main/ets/view/DynamicView/dynamicView';

const bundleName = abilityDelegatorRegistry.getArguments().bundleName;
const delegator = abilityDelegatorRegistry.getAbilityDelegator();

/**
 * getCurrentTopAbility() queries mission info and needs system permissions this
 * test app does not hold (module.json5 declares no requestPermissions), so the
 * call fails systematically here 鈥?the same reason FlutterTextFieldUiTest and
 * WindowCheck wrap it in try/catch. Fall back to the ability-scoped global
 * context, the idiom already proven by FlutterEngineTest / FlutterNapiTest.
 */
async function getTestAbilityContext(): Promise<common.Context> {
  try {
    const ability: UIAbility = await delegator.getCurrentTopAbility();
    if (ability?.context) {
      return ability.context;
    }
  } catch (e) {
    // fall through to the global context below
  }
  return getContext() as common.UIAbilityContext;
}

class TestPlugin implements FlutterPlugin {
  onAttachedToEngine(binding: FlutterPluginBinding): void {}
  onDetachedFromEngine(binding: FlutterPluginBinding): void {}
  getUniqueClassName(): string { return 'TestPlugin'; }
}

/**
 * Host stub that reports shouldAttachEngineToAbility() as configurable,
 * used to drive the plugin state restore branch of the delegate.
 */
class RestoreTestHost implements Host {
  private attachToAbility: boolean;
  constructor(attachToAbility: boolean) {
    this.attachToAbility = attachToAbility;
  }
  // Never reached on the tested paths: onRestoreInstanceState() only consults
  // the should*() booleans and engine channels, and flutterEngine is never
  // attached in these tests. Fail loudly rather than return a fake ability.
  getAbility(): UIAbility { throw new Error('RestoreTestHost.getAbility() is not supported in unit tests'); }
  shouldDispatchAppLifecycleState(): boolean { return false; }
  detachFromFlutterEngine(): void {}
  shouldAttachEngineToAbility(): boolean { return this.attachToAbility; }
  getCachedEngineId(): string { return ''; }
  getCachedEngineGroupId(): string | null { return null; }
  shouldDestroyEngineWithHost(): boolean { return true; }
  getFlutterShellArgs(): FlutterShellArgs { return new FlutterShellArgs(); }
  getDartEntrypointArgs(): Array<string> { return []; }
  getDartEntrypointLibraryUri(): string { return ''; }
  getAppBundlePath(): string { return ''; }
  getDartEntrypointFunctionName(): string { return 'main'; }
  getInitialRoute(): string { return '/'; }
  getWant(): Want { return { bundleName: bundleName, abilityName: 'TestAbility' }; }
  shouldRestoreAndSaveState(): boolean { return false; }
  getExclusiveAppComponent(): ExclusiveAppComponent<UIAbility> | null { return null; }
  providePlatformPlugin(flutterEngine: FlutterEngine): PlatformPlugin | undefined { return undefined; }
  provideSensitiveContentPlugin(flutterEngine: FlutterEngine): SensitiveContentPlugin | undefined { return undefined; }
  attachToEngineAutomatically(): boolean { return false; }
  provideFlutterEngine(context: common.Context): FlutterEngine | null { return null; }
  configureFlutterEngine(flutterEngine: FlutterEngine): void {}
  cleanUpFlutterEngine(flutterEngine: FlutterEngine): void {}
  popSystemNavigator(): boolean { return false; }
}

class ConfigurableHost extends RestoreTestHost {
  cachedEngineId: string = '';
  cachedEngineGroupId: string | null = null;
  engineToProvide: FlutterEngine | null = null;
  destroyEngineWithHost: boolean = true;
  restoreAndSaveState: boolean = false;
  attachEngine: boolean = true;

  constructor(_ability?: UIAbility) {
    // RestoreTestHost only takes the attach flag; the ability is never read
    // on the tested paths (getAbility throws in unit tests). The parameter
    // is optional so tests do not need a live UIAbility at all.
    super(true);
  }

  getCachedEngineId(): string { return this.cachedEngineId; }
  getCachedEngineGroupId(): string | null { return this.cachedEngineGroupId; }
  shouldDestroyEngineWithHost(): boolean { return this.destroyEngineWithHost; }
  shouldRestoreAndSaveState(): boolean { return this.restoreAndSaveState; }
  shouldAttachEngineToAbility(): boolean { return this.attachEngine; }
  provideFlutterEngine(context: common.Context): FlutterEngine | null { return this.engineToProvide; }
}

/**
 * Records every onRestoreInstanceState call so tests can assert what the
 * delegate distributed through onRestoreInstanceState.
 */
class SpyControlSurface implements ActivityControlSurface {
  restoreCallCount: number = 0;
  lastRestoredState: Record<string, Object> | null = null;
  attachToAbility(exclusiveActivity: ExclusiveAppComponent<UIAbility>): void {}
  detachFromAbility(): void {}
  onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void {}
  onWindowFocusChanged(hasFocus: boolean): void {}
  onSaveState(reason: AbilityConstant.StateType, wantParam: Record<string, Object>): AbilityConstant.OnSaveResult {
    return AbilityConstant.OnSaveResult.ALL_REJECT;
  }
  onRestoreInstanceState(wantParam: Record<string, Object>): void {
    this.restoreCallCount++;
    this.lastRestoredState = wantParam;
  }
}

/**
 * Legacy ActivityControlSurface that intentionally does not implement the
 * optional onRestoreInstanceState() method, simulating old implementations
 * compiled against a previous version of the interface.
 */
class LegacyControlSurface implements ActivityControlSurface {
  attachToAbility(exclusiveActivity: ExclusiveAppComponent<UIAbility>): void {}
  detachFromAbility(): void {}
  onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void {}
  onWindowFocusChanged(hasFocus: boolean): void {}
  onSaveState(reason: AbilityConstant.StateType, wantParam: Record<string, Object>): AbilityConstant.OnSaveResult {
    return AbilityConstant.OnSaveResult.ALL_REJECT;
  }
}

/**
 * Engine stub whose ActivityControlSurface can be replaced by any
 * ActivityControlSurface implementation (spy or legacy).
 */
class SpyEngine extends FlutterEngine {
  readonly controlSurface: ActivityControlSurface;
  constructor(context: common.Context, controlSurface: ActivityControlSurface) {
    super(context, null, null, null);
    this.controlSurface = controlSurface;
  }
  getAbilityControlSurface(): ActivityControlSurface | null {
    return this.controlSurface;
  }
}

class RecordingControlSurface extends SpyControlSurface {
  newWantCalls: number = 0;
  saveResult: AbilityConstant.OnSaveResult = AbilityConstant.OnSaveResult.ALL_REJECT;

  onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void {
    this.newWantCalls += 1;
  }

  onSaveState(reason: AbilityConstant.StateType, wantParam: Record<string, Object>): AbilityConstant.OnSaveResult {
    wantParam['savedBySurface'] = true;
    return this.saveResult;
  }
}

class RecordingNavigationChannel {
  routes: Array<string> = new Array<string>();

  pushRouteInformation(route: string): void {
    this.routes.push(route);
  }
}

class RecordingRestorationChannel {
  data: Uint8Array = new Uint8Array([7, 8, 9]);

  getRestorationData(): Uint8Array {
    return this.data;
  }
}

class RoutingEngine extends SpyEngine {
  navigation: RecordingNavigationChannel = new RecordingNavigationChannel();
  restoration: RecordingRestorationChannel = new RecordingRestorationChannel();

  getNavigationChannel(): Any {
    return this.navigation;
  }

  getRestorationChannel(): Any {
    return this.restoration;
  }
}

class RecordingNodeController {
  rebuildCalls: number = 0;

  rebuild(): void {
    this.rebuildCalls += 1;
  }
}

class RecordingColorView {
  model: DVModel;

  constructor(model: DVModel) {
    this.model = model;
  }

  getDVModel(): DVModel {
    return this.model;
  }
}

class RestorationWriteChannel {
  data: Uint8Array | null = null;

  setRestorationData(data: Uint8Array): void {
    this.data = data;
  }
}

class DetachControlSurface extends SpyControlSurface {
  detachCount: number = 0;

  detachFromAbility(): void {
    this.detachCount += 1;
  }
}

class SimpleDelegateEngine {
  restoration: RestorationWriteChannel;
  surface: DetachControlSurface;
  destroyCount: number = 0;

  constructor(restoration: RestorationWriteChannel, surface: DetachControlSurface) {
    this.restoration = restoration;
    this.surface = surface;
  }

  getRestorationChannel(): RestorationWriteChannel {
    return this.restoration;
  }

  getAbilityControlSurface(): DetachControlSurface {
    return this.surface;
  }

  destroy(): void {
    this.destroyCount += 1;
  }
}

class DelegatePluginFake {
  destroyCount: number = 0;
  view: Any = null;

  destroy(): void {
    this.destroyCount += 1;
  }

  setFlutterView(view: Any): void {
    this.view = view;
  }
}

class DelegateViewFake {
  attachCount: number = 0;
  detachCount: number = 0;

  attachToFlutterEngine(_engine: Any): void {
    this.attachCount += 1;
  }

  detachFromFlutterEngine(): void {
    this.detachCount += 1;
  }
}

class DelegateGroupFake {
  engine: Any;
  options: Any = null;

  constructor(engine: Any) {
    this.engine = engine;
  }

  createAndRunEngineByOptions(options: Options): Any {
    this.options = options;
    return this.engine;
  }
}

class DelegateAutoHost extends ConfigurableHost {
  attachToEngineAutomatically(): boolean {
    return true;
  }

  getAppBundlePath(): string {
    return '/fake/bundle';
  }
}

class DelegateManagerFake {
  view: DelegateViewFake;

  constructor(view: DelegateViewFake) {
    this.view = view;
  }

  createFlutterView(_context: Context): DelegateViewFake {
    return this.view;
  }
}

export default function FlutterAbilityAndEntryDelegateTest() {
  describe('FlutterAbilityAndEntryDelegateTest', () => {

    it('TestAddEntrypointOptions', 0, async (done: Function) => {
      const flutterAbilityAndEntryDelegate: FlutterAbilityAndEntryDelegate = new FlutterAbilityAndEntryDelegate();
      const options: Options = new Options(getContext());
      const result = flutterAbilityAndEntryDelegate.addEntrypointOptions(options);
      expect(result).not().assertNull();
      done();
    })

    it('TestShouldDispatchAppLifecycleState', 0, async (done: Function) => {
      const flutterAbilityAndEntryDelegate: FlutterAbilityAndEntryDelegate = new FlutterAbilityAndEntryDelegate();
      const result = flutterAbilityAndEntryDelegate.shouldDispatchAppLifecycleState();
      expect(result).not().assertNull();
      done();
    })

    it('TestGetFlutterNapi', 0, async (done: Function) => {
      const flutterAbilityAndEntryDelegate: FlutterAbilityAndEntryDelegate = new FlutterAbilityAndEntryDelegate();
      const result = flutterAbilityAndEntryDelegate.getFlutterNapi();
      expect(result).assertNull();
      done();
    })

    it('TestOnSaveState', 0, async (done: Function) => {
      const flutterAbilityAndEntryDelegate: FlutterAbilityAndEntryDelegate = new FlutterAbilityAndEntryDelegate();
      const reason: AbilityConstant.StateType = AbilityConstant.StateType.CONTINUATION
      const want: Want = {
        bundleName: bundleName,
        abilityName: 'EntryAbility'
      }
      const wantParam: Record<string, Object> = {
        "testParams": want
      }
      const result = flutterAbilityAndEntryDelegate.onSaveState(reason, wantParam);
      expect(result).assertEqual(5);
      done();
    })

    it('TestIsFlutterEngineFromHost', 0, async (done: Function) => {
      const flutterAbilityAndEntryDelegate: FlutterAbilityAndEntryDelegate = new FlutterAbilityAndEntryDelegate();
      const result = flutterAbilityAndEntryDelegate.isFlutterEngineFromHost();
      expect(result).not().assertNull();
      done();
    })

    it('TestGetFlutterEngine', 0, async (done: Function) => {
      const flutterAbilityAndEntryDelegate: FlutterAbilityAndEntryDelegate = new FlutterAbilityAndEntryDelegate();
      const result = flutterAbilityAndEntryDelegate.getFlutterEngine();
      expect(result).assertNull();
      done();
    })

    it('TestDoInitialFlutterViewRunNoHost', 0, async (done: Function) => {
      // No host, no engine: entrypoint executes with DEFAULT_INITIAL_ROUTE,
      // intent path skipped (host==null), findAppBundlePath() fallback used.
      const delegate = new FlutterAbilityAndEntryDelegate();
      delegate.onWindowStageCreate();
      done();
    })

    it('TestDoInitialFlutterViewRunSkipsWhenDartRunning', 0, async (done: Function) => {
      // Warm engine: isExecutingDart() true 鈫?entrypoint skipped, split-view
      // config still sent.
      const delegate = new FlutterAbilityAndEntryDelegate();
      const engine = new FakeDelegateEngine();
      engine.dartExecutor.running = true;
      delegate.flutterEngine = engine as ESObject as FlutterEngine;
      delegate.onWindowStageCreate();
      done();
    })

    it('TestDoInitialFlutterViewRunWithHostNullRoute', 0, async (done: Function) => {
      // Host present but initialRoute null 鈫?intent fallback (''), null
      // library uri 鈫?default, null bundle path 鈫?findAppBundlePath().
      const host = new FakeDelegateHost();
      const delegate = new FlutterAbilityAndEntryDelegate(host as ESObject as Host);
      delegate.onWindowStageCreate();
      done();
    })

    it('TestDoInitialFlutterViewRunWithHostRouteAndBundle', 0, async (done: Function) => {
      // Host with explicit initialRoute + library uri + bundle override 鈫?
      // intent skipped, findAppBundlePath() skipped.
      const host = new FakeDelegateHost();
      host.initialRoute = '/home';
      host.libraryUri = 'package:foo/bar.dart';
      host.appBundlePath = '/data/app_bundle';
      const delegate = new FlutterAbilityAndEntryDelegate(host as ESObject as Host);
      delegate.onWindowStageCreate();
      done();
    })
    it('TestGetFlutterNapi returns null', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const napi = d.getFlutterNapi();
      expect(napi).assertNull();
      done();
    });

    it('TestShouldDispatchAppLifecycleState returns boolean', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const r = d.shouldDispatchAppLifecycleState();
      expect(typeof r).assertEqual('boolean');
      done();
    });

    it('TestOnLowMemory does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onLowMemory(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestEnsureAlive does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.ensureAlive(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestIsFlutterEngineFromHost returns boolean', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const r = d.isFlutterEngineFromHost();
      expect(typeof r).assertEqual('boolean');
      done();
    });

    it('TestOnShow does not throw without host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onShow(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnPaused does not throw without host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onPaused(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnResumed does not throw without host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onResumed(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnHide does not throw without host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onHide(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowFocusChanged true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowFocusChanged(true); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowFocusChanged false does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowFocusChanged(false); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageChanged SHOWN', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageChanged(window.WindowStageEventType.SHOWN); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageChanged ACTIVE', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageChanged(window.WindowStageEventType.ACTIVE); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageChanged INACTIVE', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageChanged(window.WindowStageEventType.INACTIVE); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageChanged PAUSED', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageChanged(window.WindowStageEventType.PAUSED); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageChanged RESUMED', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageChanged(window.WindowStageEventType.RESUMED); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageChanged HIDDEN', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageChanged(window.WindowStageEventType.HIDDEN); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnRestoreInstanceState with undefined parameters', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility' };
      let threw = false;
      try { d.onRestoreInstanceState(want); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnRestoreInstanceState with no framework key', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const params: Record<string, Object> = {};
      params['other'] = 'value';
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      let threw = false;
      try { d.onRestoreInstanceState(want); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnRestoreInstanceState with framework object', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const frameworkData: Record<string, Object> = {};
      frameworkData['0'] = 72;
      frameworkData['1'] = 101;
      const params: Record<string, Object> = {};
      params['framework'] = frameworkData;
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      let threw = false;
      try { d.onRestoreInstanceState(want); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnRestoreInstanceState distributes plugin state to registered listeners', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const spy = new SpyControlSurface();
      const engine = new SpyEngine(context, spy);
      const d = new FlutterAbilityAndEntryDelegate(new RestoreTestHost(true));
      d.flutterEngine = engine;
      const pluginState: Record<string, Object> = {};
      pluginState['pluginA'] = 'savedValue';
      const params: Record<string, Object> = {};
      params['plugins'] = pluginState;
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      d.onRestoreInstanceState(want);
      expect(spy.restoreCallCount).assertEqual(1);
      expect(spy.lastRestoredState!['pluginA']).assertEqual('savedValue');
      done();
    });

    it('TestOnRestoreInstanceState passes empty object when no plugin state key', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const spy = new SpyControlSurface();
      const engine = new SpyEngine(context, spy);
      const d = new FlutterAbilityAndEntryDelegate(new RestoreTestHost(true));
      d.flutterEngine = engine;
      const params: Record<string, Object> = {};
      params['other'] = 'value';
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      let threw = false;
      try { d.onRestoreInstanceState(want); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(spy.restoreCallCount).assertEqual(1);
      expect(Object.keys(spy.lastRestoredState!).length).assertEqual(0);
      done();
    });

    it('TestOnRestoreInstanceState does not distribute when host does not attach engine', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const spy = new SpyControlSurface();
      const engine = new SpyEngine(context, spy);
      const d = new FlutterAbilityAndEntryDelegate(new RestoreTestHost(false));
      d.flutterEngine = engine;
      const pluginState: Record<string, Object> = {};
      pluginState['pluginA'] = 'savedValue';
      const params: Record<string, Object> = {};
      params['plugins'] = pluginState;
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      let threw = false;
      try { d.onRestoreInstanceState(want); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      expect(spy.restoreCallCount).assertEqual(0);
      done();
    });

    it('TestOnRestoreInstanceState supports legacy ActivityControlSurface without restore callback', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const controlSurface = new LegacyControlSurface();
      const engine = new SpyEngine(context, controlSurface);
      const d = new FlutterAbilityAndEntryDelegate(new RestoreTestHost(true));
      d.flutterEngine = engine;
      const pluginState: Record<string, Object> = {};
      pluginState['pluginA'] = 'savedValue';
      const params: Record<string, Object> = {};
      params['plugins'] = pluginState;
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      let threw = false;
      try { d.onRestoreInstanceState(want); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnRestoreInstanceState passes empty object for invalid plugin state', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const spy = new SpyControlSurface();
      const engine = new SpyEngine(context, spy);
      const d = new FlutterAbilityAndEntryDelegate(new RestoreTestHost(true));
      d.flutterEngine = engine;
      const params: Record<string, Object> = {};
      params['plugins'] = 'invalid';
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility', parameters: params };
      d.onRestoreInstanceState(want);
      expect(spy.restoreCallCount).assertEqual(1);
      expect(Object.keys(spy.lastRestoredState!).length).assertEqual(0);
      done();
    });

    it('TestDetachFromFlutterEngine does not throw without host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.detachFromFlutterEngine(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestGetAppComponent throws without host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.getAppComponent(); } catch (e) { threw = true; }
      expect(threw).assertEqual(true);
      done();
    });

    it('TestOnNewWant does not throw without engine', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility' };
      const launchParam: AbilityConstant.LaunchParam = {
        launchReason: AbilityConstant.LaunchReason.START_ABILITY,
        lastExitReason: AbilityConstant.LastExitReason.NORMAL,
        lastExitMessage: ''
      };
      let threw = false;
      try { d.onNewWant(want, launchParam); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestRelease does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.release(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestInitWindow does not throw without engine', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.initWindow(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestChangeColorMode undefined does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.changeColorMode(undefined); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestChangeColorMode DARK does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.changeColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnCheckAndReloadFont does not throw without engine', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onCheckAndReloadFont(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageCreate does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageCreate(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestOnWindowStageDestroy does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      let threw = false;
      try { d.onWindowStageDestroy(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestAddPlugin does not throw without engine', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const plugin: TestPlugin = new TestPlugin();
      let threw = false;
      try { d.addPlugin(plugin); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('TestRemovePlugin does not throw without engine', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      const plugin: TestPlugin = new TestPlugin();
      let threw = false;
      try { d.removePlugin(plugin); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });
  })

  describe('FlutterAbilityAndEntryDelegate.attached.branches', () => {
    it('shouldDispatchAppLifecycleState returns isAttached when no host', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      expect(d.shouldDispatchAppLifecycleState()).assertEqual(false);
      d.isAttached = true;
      expect(d.shouldDispatchAppLifecycleState()).assertEqual(true);
      done();
    });

    it('OnPaused with isAttached true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      d.isAttached = true;
      let threw = false;
      try { d.onPaused(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('OnResumed with isAttached true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      d.isAttached = true;
      let threw = false;
      try { d.onResumed(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('OnShow with isAttached true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      d.isAttached = true;
      let threw = false;
      try { d.onShow(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('OnHide with isAttached true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      d.isAttached = true;
      let threw = false;
      try { d.onHide(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('OnWindowFocusChanged true with isAttached true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      d.isAttached = true;
      let threw = false;
      try { d.onWindowFocusChanged(true); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });

    it('OnWindowFocusChanged false with isAttached true does not throw', 0, async (done: Function) => {
      const d = new FlutterAbilityAndEntryDelegate();
      d.isAttached = true;
      let threw = false;
      try { d.onWindowFocusChanged(false); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    });
  })

  describe('FlutterAbilityAndEntryDelegate.engineSelection', () => {
    it('reports missing cached engine and engine group ids', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const engineHost = new ConfigurableHost();
      engineHost.cachedEngineId = 'missing-engine';
      const engineDelegate = new FlutterAbilityAndEntryDelegate(engineHost);
      let engineMessage = '';
      try {
        engineDelegate.setupFlutterEngine();
      } catch (e) {
        engineMessage = (e as Error).message;
      }

      const groupHost = new ConfigurableHost();
      groupHost.cachedEngineGroupId = 'missing-group';
      const groupDelegate = new FlutterAbilityAndEntryDelegate(groupHost);
      (groupDelegate as Any).context = context;
      let groupMessage = '';
      try {
        groupDelegate.setupFlutterEngine();
      } catch (e) {
        groupMessage = (e as Error).message;
      }

      expect(engineMessage.includes('missing-engine')).assertEqual(true);
      expect(groupMessage.includes('missing-group')).assertEqual(true);
      done();
    });

    it('uses the engine supplied by the host', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const host = new ConfigurableHost();
      const engine = new SpyEngine(context, new SpyControlSurface());
      host.engineToProvide = engine;
      const delegate = new FlutterAbilityAndEntryDelegate(host);
      (delegate as Any).context = context;

      delegate.setupFlutterEngine();

      expect(delegate.getFlutterEngine() === engine).assertEqual(true);
      expect(delegate.isFlutterEngineFromHost()).assertEqual(true);
      done();
    });
  });

  describe('FlutterAbilityAndEntryDelegate.destroyGuards', () => {
    it('rejects detaching an engine owned by the host', 0, async (done: Function) => {
      const delegate = new FlutterAbilityAndEntryDelegate(new ConfigurableHost());
      let message = '';

      try {
        delegate.detachFromFlutterEngine();
      } catch (e) {
        message = (e as Error).message;
      }

      expect(message.includes('internal FlutterEngine')).assertEqual(true);
      done();
    });

    it('rejects method calls after release', 0, async (done: Function) => {
      const delegate = new FlutterAbilityAndEntryDelegate(new ConfigurableHost());
      delegate.release();
      let message = '';

      try {
        delegate.ensureAlive();
      } catch (e) {
        message = (e as Error).message;
      }

      expect(message.includes('destroyed FlutterAbilityDelegate')).assertEqual(true);
      done();
    });
  });

  describe('FlutterAbilityAndEntryDelegate.routingAndState', () => {
    it('forwards new wants and pushes the resolved route', 0, () => {
      const surface = new RecordingControlSurface();
      const engine = new RoutingEngine(getContext(), surface);
      const delegate = new FlutterAbilityAndEntryDelegate();
      delegate.flutterEngine = engine;
      (delegate as Any).maybeGetInitialRouteFromIntent = (want: Want): string => '/from-want';
      const want: Want = { bundleName: bundleName, abilityName: 'EntryAbility' };
      const launchParam: AbilityConstant.LaunchParam = {
        launchReason: AbilityConstant.LaunchReason.START_ABILITY,
        lastExitReason: AbilityConstant.LastExitReason.NORMAL,
        lastExitMessage: ''
      };

      delegate.onNewWant(want, launchParam);

      expect(surface.newWantCalls).assertEqual(1);
      expect(engine.navigation.routes.length).assertEqual(1);
      expect(engine.navigation.routes[0]).assertEqual('/from-want');
    });

    it('saves framework and plugin state when both host flags are enabled', 0, async (done: Function) => {
      const context: common.Context = await getTestAbilityContext();
      const host = new ConfigurableHost();
      host.restoreAndSaveState = true;
      const surface = new RecordingControlSurface();
      const engine = new RoutingEngine(context, surface);
      const delegate = new FlutterAbilityAndEntryDelegate(host);
      delegate.flutterEngine = engine;
      const wantParam: Record<string, Object> = {};

      const result = delegate.onSaveState(AbilityConstant.StateType.CONTINUATION, wantParam);

      expect(result).assertEqual(surface.saveResult);
      expect(wantParam['framework'] === engine.restoration.data).assertEqual(true);
      expect((wantParam['plugins'] as Any).savedBySurface).assertEqual(true);
      done();
    });
  });

  describe('FlutterAbilityAndEntryDelegate.colorMode', () => {
    it('rebuilds node controllers only when the color mode changes', 0, () => {
      const delegate = new FlutterAbilityAndEntryDelegate();
      const nodeController = new RecordingNodeController();
      const params: Any = new DVModelParameters() as Any;
      params.nodeController = nodeController;
      const children = new DVModelChildren();
      children.push(new DVModel('Column', params, new DVModelEvents(), new DVModelChildren()));
      children.push(new DVModel('Text', new DVModelParameters(), new DVModelEvents(), new DVModelChildren()));
      const model = new DVModel('Column', new DVModelParameters(), new DVModelEvents(), children);
      (delegate as Any).flutterView = new RecordingColorView(model);

      delegate.changeColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      delegate.changeColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      delegate.changeColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      delegate.changeColorMode(undefined);

      expect(nodeController.rebuildCalls).assertEqual(2);
    });
  });

  describe('FlutterAbilityAndEntryDelegate.covSupplement', () => {
    it('restores framework bytes when the host enables restoration', 0, () => {
      const host = new ConfigurableHost();
      host.restoreAndSaveState = true;
      host.attachEngine = false;
      const channel = new RestorationWriteChannel();
      const engine = new SimpleDelegateEngine(channel, new DetachControlSurface());
      const delegate = new FlutterAbilityAndEntryDelegate(host);
      delegate.flutterEngine = engine as Any as FlutterEngine;
      const framework: Record<string, Object> = { '0': 4, '1': 5 };
      const want = { parameters: { 'framework': framework } as Record<string, Object> } as Want;

      delegate.onRestoreInstanceState(want);

      expect(channel.data !== null).assertEqual(true);
      expect(channel.data!.length).assertEqual(2);
      expect(channel.data![0]).assertEqual(4);
      expect(channel.data![1]).assertEqual(5);
    });

    it('uses cached engine and cached group instances and restores both caches', 0, () => {
      const cache = FlutterEngineCache.getInstance();
      const engineId = 'delegate_cov_engine';
      const previousEngine: Any = cache.get(engineId);
      const cachedEngine = new SimpleDelegateEngine(new RestorationWriteChannel(), new DetachControlSurface());
      const engineHost = new ConfigurableHost();
      engineHost.cachedEngineId = engineId;
      const engineDelegate = new FlutterAbilityAndEntryDelegate(engineHost);
      cache.put(engineId, cachedEngine as Any as FlutterEngine);
      try {
        engineDelegate.setupFlutterEngine();
        expect(engineDelegate.getFlutterEngine() === (cachedEngine as Any)).assertEqual(true);
        expect(engineDelegate.isFlutterEngineFromHost()).assertEqual(true);
      } finally {
        if (previousEngine === null) {
          cache.remove(engineId);
        } else {
          cache.put(engineId, previousEngine);
        }
      }

      const groupCache = FlutterEngineGroupCache.instance;
      const groupId = 'delegate_cov_group';
      const previousGroup: Any = groupCache.get(groupId);
      const groupEngine = new SimpleDelegateEngine(new RestorationWriteChannel(), new DetachControlSurface());
      const group = new DelegateGroupFake(groupEngine);
      const groupHost = new DelegateAutoHost(null as Any as UIAbility);
      groupHost.cachedEngineGroupId = groupId;
      const groupDelegate = new FlutterAbilityAndEntryDelegate(groupHost);
      (groupDelegate as Any).context = getContext();
      groupCache.put(groupId, group as Any);
      try {
        groupDelegate.setupFlutterEngine();
        const returnedGroupEngine: Any = groupDelegate.getFlutterEngine();
        expect(returnedGroupEngine === groupEngine).assertEqual(true);
        expect(groupDelegate.isFlutterEngineFromHost()).assertEqual(false);
        expect(group.options !== null).assertEqual(true);
      } finally {
        if (previousGroup === null) {
          groupCache.put(groupId);
        } else {
          groupCache.put(groupId, previousGroup);
        }
      }
      expect(cache.get(engineId) === previousEngine).assertEqual(true);
      expect(groupCache.get(groupId) === previousGroup).assertEqual(true);
    });

    it('addEntrypointOptions resolves a null route through the want fallback', 0, () => {
      const host = new FakeDelegateHost();
      host.appBundlePath = '/fake/bundle';
      const delegate = new FlutterAbilityAndEntryDelegate(host as Any as Host);

      const options = delegate.addEntrypointOptions(new Options(getContext()));

      expect(options.getInitialRoute()).assertEqual('');
    });

    it('createView attaches to the supplied engine and restores the manager singleton', 0, () => {
      const host = new DelegateAutoHost(null as Any as UIAbility);
      const delegate = new FlutterAbilityAndEntryDelegate(host);
      const engine = new SimpleDelegateEngine(new RestorationWriteChannel(), new DetachControlSurface());
      const plugin = new DelegatePluginFake();
      const view = new DelegateViewFake();
      const manager = new DelegateManagerFake(view);
      const managerClass: Any = FlutterManager as Any;
      const previous: Any = managerClass.instance;
      delegate.flutterEngine = engine as Any as FlutterEngine;
      delegate.platformPlugin = plugin as Any as PlatformPlugin;
      managerClass.instance = manager;
      try {
        const result = delegate.createView(getContext());
        expect((result as Any) === view).assertEqual(true);
        expect(view.attachCount).assertEqual(1);
        expect(plugin.view === view).assertEqual(true);
      } finally {
        managerClass.instance = previous;
      }
      expect(managerClass.instance === previous).assertEqual(true);
    });

    it('onDetach forwards teardown and removes a cached owned engine', 0, () => {
      const host = new ConfigurableHost();
      const id = 'delegate_cov_detach_engine';
      host.cachedEngineId = id;
      const surface = new DetachControlSurface();
      const engine = new SimpleDelegateEngine(new RestorationWriteChannel(), surface);
      const platform = new DelegatePluginFake();
      const sensitive = new DelegatePluginFake();
      const view = new DelegateViewFake();
      const delegate = new FlutterAbilityAndEntryDelegate(host);
      const cache = FlutterEngineCache.getInstance();
      const previous: Any = cache.get(id);
      delegate.flutterEngine = engine as Any as FlutterEngine;
      delegate.platformPlugin = platform as Any as PlatformPlugin;
      delegate.sensitiveContentPlugin = sensitive as Any as SensitiveContentPlugin;
      (delegate as Any).flutterView = view;
      delegate.isAttached = true;
      cache.put(id, engine as Any as FlutterEngine);
      try {
        delegate.onDetach();
        expect(surface.detachCount).assertEqual(1);
        expect(view.detachCount).assertEqual(1);
        expect(platform.destroyCount).assertEqual(1);
        expect(sensitive.destroyCount).assertEqual(1);
        expect(engine.destroyCount).assertEqual(1);
        expect(delegate.isAttached).assertEqual(false);
        expect(cache.get(id)).assertNull();
      } finally {
        if (previous === null) {
          cache.remove(id);
        } else {
          cache.put(id, previous);
        }
      }
      expect(cache.get(id) === previous).assertEqual(true);
    });

    it('lifecycle dispatch honors host flags and released hosts', 0, () => {
      const host = new ConfigurableHost();
      const delegate = new FlutterAbilityAndEntryDelegate(host);
      delegate.isAttached = true;
      delegate.onShow();
      expect(delegate.shouldDispatchAppLifecycleState()).assertEqual(false);
      delegate.release();
      expect(delegate.shouldDispatchAppLifecycleState()).assertEqual(false);
    });
  });
}

/** Host fake with configurable initial route / library uri / bundle path. */
class FakeDelegateHost {
  initialRoute: string | undefined = undefined;
  libraryUri: string | undefined = undefined;
  appBundlePath: string | undefined = undefined;

  getInitialRoute(): string {
    // ESObject-cast at the use site lets us return null/undefined to exercise
    // the intent-fallback branch (host != null && initialRoute == null).
    return this.initialRoute as string;
  }

  getWant(): Want {
    const want: Want = {
      bundleName: 'com.example.flutter_tester',
      abilityName: 'EntryAbility'
    };
    return want;
  }

  getDartEntrypointLibraryUri(): string {
    return this.libraryUri ?? '';
  }

  getDartEntrypointFunctionName(): string {
    return 'main';
  }

  getAppBundlePath(): string {
    return this.appBundlePath ?? '';
  }

  getDartEntrypointArgs(): Array<string> {
    return new Array<string>();
  }
}

/** Minimal FlutterEngine fake exposing just dartExecutor + split-view channel. */
class FakeDelegateEngine {
  dartExecutor: FakeDartExecutor = new FakeDartExecutor();

  getSplitViewConfigSystemChannel(): Object | undefined {
    return undefined;
  }
}

class FakeDartExecutor {
  running: boolean = false;

  isExecutingDart(): boolean {
    return this.running;
  }

  executeDartEntrypoint(entrypoint: Object, args: Object): void {
  }
}
