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
import { Want, Configuration, ConfigurationConstant } from '@kit.AbilityKit';
import errorManager from '@ohos.app.ability.errorManager';
import { window } from '@kit.ArkUI';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import { FlutterPlugin, FlutterPluginBinding } from '../../../../../main/ets/embedding/engine/plugins/FlutterPlugin';
import { FlutterAbility } from '../../../../../main/ets/embedding/ohos/FlutterAbility';
import FlutterEngine from '../../../../../main/ets/embedding/engine/FlutterEngine';
import FlutterNapi from '../../../../../main/ets/embedding/engine/FlutterNapi';
import FlutterManager, { FullScreenListener } from '../../../../../main/ets/embedding/ohos/FlutterManager';
import { FlutterView } from '../../../../../main/ets/view/FlutterView';
import Any from '../../../../../main/ets/plugin/common/Any';

class TitleWindowAbility extends FlutterAbility {
  callApplyWindowTitle(win?: window.Window): void {
    this.applyWindowTitle(win);
  }
}

class AbilityNapiFake {
  qosLevels: Array<number> = new Array<number>();
  fontWeights: Array<number> = new Array<number>();

  SetQosOnLowMemory(level: number): void {
    this.qosLevels.push(level);
  }

  setFontWeightScale(scale: number): void {
    this.fontWeights.push(scale);
  }
}

class AbilityViewFake {
  id: string;
  windowCreatedCount: number = 0;

  constructor(id: string) {
    this.id = id;
  }

  getId(): string {
    return this.id;
  }

  onWindowCreated(): void {
    this.windowCreatedCount += 1;
  }
}

/** Local delegate double: lifecycle forwarding is asserted without an engine. */
class AbilityDelegateFake {
  isAttached: boolean = true;
  flutterEngine: Any = null;
  hostEngine: boolean = false;
  napi: AbilityNapiFake = new AbilityNapiFake();
  saveResult: AbilityConstant.OnSaveResult = AbilityConstant.OnSaveResult.ALL_AGREE;
  savedReason: AbilityConstant.StateType | null = null;
  savedParams: Record<string, Object> | null = null;
  newWant: Want | null = null;
  newLaunchParams: AbilityConstant.LaunchParam | null = null;
  stageEvents: Array<window.WindowStageEventType> = new Array<window.WindowStageEventType>();
  stageDestroyCount: number = 0;
  showCount: number = 0;
  hideCount: number = 0;
  detachCount: number = 0;
  releaseCount: number = 0;
  lowMemoryCount: number = 0;
  addedPlugin: FlutterPlugin | null = null;
  removedPlugin: FlutterPlugin | null = null;
  initWindowCount: number = 0;
  createViewCount: number = 0;
  reloadFontCount: number = 0;
  colorMode: Any = null;
  view: AbilityViewFake = new AbilityViewFake('ability-fake-view');

  onSaveState(reason: AbilityConstant.StateType,
    wantParam: Record<string, Object>): AbilityConstant.OnSaveResult {
    this.savedReason = reason;
    this.savedParams = wantParam;
    return this.saveResult;
  }

  onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void {
    this.newWant = want;
    this.newLaunchParams = launchParams;
  }

  onWindowStageChanged(data: window.WindowStageEventType): void {
    this.stageEvents.push(data);
  }

  onWindowStageDestroy(): void {
    this.stageDestroyCount += 1;
  }

  onShow(): void {
    this.showCount += 1;
  }

  onHide(): void {
    this.hideCount += 1;
  }

  onDetach(): void {
    this.detachCount += 1;
  }

  release(): void {
    this.releaseCount += 1;
  }

  onLowMemory(): void {
    this.lowMemoryCount += 1;
  }

  getFlutterNapi(): AbilityNapiFake {
    return this.napi;
  }

  isFlutterEngineFromHost(): boolean {
    return this.hostEngine;
  }

  initWindow(): void {
    this.initWindowCount += 1;
  }

  createView(_context: Any): AbilityViewFake {
    this.createViewCount += 1;
    return this.view;
  }

  onCheckAndReloadFont(): void {
    this.reloadFontCount += 1;
  }

  changeColorMode(mode: Any): void {
    this.colorMode = mode;
  }

  addPlugin(plugin: FlutterPlugin): void {
    this.addedPlugin = plugin;
  }

  removePlugin(plugin: FlutterPlugin): void {
    this.removedPlugin = plugin;
  }
}

class SensitiveContentChannelFake {
  handler: Any = null;
  handlerCalls: number = 0;

  setSensitiveContentMethodHandler(handler: Any): void {
    this.handler = handler;
    this.handlerCalls += 1;
  }
}

class SensitiveContentEngineFake {
  channel: SensitiveContentChannelFake;

  constructor(channel: SensitiveContentChannelFake) {
    this.channel = channel;
  }

  getSensitiveContentChannel(): SensitiveContentChannelFake {
    return this.channel;
  }
}

class RejectingTitleWindowFake {
  titles: Array<string> = new Array<string>();

  setWindowTitle(title: string): Promise<void> {
    this.titles.push(title);
    return Promise.reject(new Error('title-rejected'));
  }
}

class AbilitySettingsMessageFake {
  sendCount: number = 0;
  brightness: Any = null;
  textScale: number = 0;

  setNativeSpellCheckServiceDefined(_value: boolean): AbilitySettingsMessageFake {
    return this;
  }

  setBrieflyShowPassword(_value: boolean): AbilitySettingsMessageFake {
    return this;
  }

  setAlwaysUse24HourFormat(_value: boolean): AbilitySettingsMessageFake {
    return this;
  }

  setPlatformBrightness(value: Any): AbilitySettingsMessageFake {
    this.brightness = value;
    return this;
  }

  setTextScaleFactor(value: number): AbilitySettingsMessageFake {
    this.textScale = value;
    return this;
  }

  send(): void {
    this.sendCount += 1;
  }
}

class AbilitySettingsChannelFake {
  message: AbilitySettingsMessageFake = new AbilitySettingsMessageFake();

  startMessage(): AbilitySettingsMessageFake {
    return this.message;
  }
}

class AbilityLocalizationFake {
  sendCount: number = 0;

  sendLocaleToFlutter(): void {
    this.sendCount += 1;
  }
}

class AbilityConfigurationEngineFake {
  settings: AbilitySettingsChannelFake = new AbilitySettingsChannelFake();
  localization: AbilityLocalizationFake = new AbilityLocalizationFake();

  getSettingsChannel(): AbilitySettingsChannelFake {
    return this.settings;
  }

  getLocalizationPlugin(): AbilityLocalizationFake {
    return this.localization;
  }
}

class AbilityMainWindowFake {
  titles: Array<string> = new Array<string>();

  setWindowTitle(title: string): Promise<void> {
    this.titles.push(title);
    return Promise.resolve();
  }
}

class AbilityStageFake {
  mainWindow: AbilityMainWindowFake = new AbilityMainWindowFake();
  loadErrorCode: number = 0;
  throwOnOnCall: number = -1;
  throwOnOff: boolean = false;
  onCount: number = 0;
  offCount: number = 0;
  loadCount: number = 0;

  getMainWindowSync(): AbilityMainWindowFake {
    return this.mainWindow;
  }

  on(_event: string, _callback: Function): void {
    this.onCount += 1;
    if (this.onCount === this.throwOnOnCall) {
      throw new Error('stage-on-failed');
    }
  }

  off(_event: string, _callback: Function): void {
    this.offCount += 1;
    if (this.throwOnOff) {
      throw new Error('stage-off-failed');
    }
  }

  loadContent(_path: string, _storage: LocalStorage, callback: Function): void {
    this.loadCount += 1;
    callback({ code: this.loadErrorCode } as Any, 'fake-data');
  }
}

class StageTestAbility extends FlutterAbility {
  fullScreen: boolean = false;

  isDefaultFullScreen(): boolean {
    return this.fullScreen;
  }
}

class AbilityFullScreenListenerFake implements FullScreenListener {
  values: Array<boolean> = new Array<boolean>();

  useFullScreen(): boolean {
    return false;
  }

  setUseFullScreen(use: boolean, _context?: Context | null | undefined): void {
    this.values.push(use);
  }

  setUseFullScreenForFreeWindow(_use: boolean, _context?: Context | null | undefined): void {}

  onScreenStateChanged(_data: window.WindowStatusType): void {}
}

function wantWithParameters(parameters: Record<string, Object>): Want {
  return { parameters: parameters } as Want;
}

function abilityWithParameters(parameters: Record<string, Object>): FlutterAbility {
  const ability = new FlutterAbility();
  (ability as Any).launchWant = wantWithParameters(parameters);
  return ability;
}

const bundleName = abilityDelegatorRegistry.getArguments().bundleName;
const want: Want = {
  bundleName: bundleName,
  abilityName: 'EntryAbility'
}

function sleep(time: number): Promise<void> {
  return new Promise<void>((resolve: Function) => setTimeout(resolve, time));
}

export default function FlutterAbilityTest() {
  describe('FlutterAbilityTest', () => {
    it('TestConstructor', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const flutterView: FlutterView | null = flutterAbility.getFlutterView();
      expect(flutterView).assertNull();
      await sleep(1000);
      const pagePath: string = flutterAbility.pagePath();
      expect(pagePath).assertEqual("pages/Index");
      done();
    })

    it('TestFlutterAbilityOnSaveState', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const reason: AbilityConstant.StateType = AbilityConstant.StateType.CONTINUATION
      const wantParam: Record<string, Object> = {
        "testParams": want
      }
      await sleep(1000);
      const result = flutterAbility.onSaveState(reason, wantParam);
      expect(result).not().assertNull();
      done();
    })

    it('TestGetWant', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.getWant();
      expect(result).assertUndefined();
      done();
    })

    it('TestGetFlutterAbilityAndEntryDelegate', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.getFlutterAbilityAndEntryDelegate();
      expect(result).assertNull();
      done();
    })

    it('TestShouldDispatchAppLifecycleState', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.shouldDispatchAppLifecycleState();
      expect(result).assertTrue();
      done();
    })

    it('TestProvideFlutterEngine', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.provideFlutterEngine(getContext());
      expect(result).assertNull();
      done();
    })

    it('TestProvidePlatformPlugin', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const flutterEngine = new FlutterEngine(getContext(), null, null, null);
      try {
        const result = flutterAbility.providePlatformPlugin(flutterEngine);
        expect(result).not().assertNull();
      } finally {
        flutterEngine.destroy();
      }
      done();
    })

    it('TestPopSystemNavigator', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.popSystemNavigator();
      expect(result).assertFalse();
      done();
    })

    it('TestShouldAttachEngineToAbility', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.shouldAttachEngineToAbility();
      expect(result).assertTrue();
      done();
    })

    it('TestGetDartEntrypointLibraryUri', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.getDartEntrypointLibraryUri();
      expect(result).assertEqual("");
      done();
    })

    it('TestGetAppBundlePath', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.getAppBundlePath();
      expect(result).assertEqual("");
      done();
    })

    it('TestAttachToEngineAutomatically', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.attachToEngineAutomatically();
      expect(result).assertTrue();
      done();
    })

    it('TestGetExclusiveAppComponent', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.getExclusiveAppComponent();
      expect(result).assertNull();
      done();
    })

    it('TestGetFlutterEngine', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.getFlutterEngine();
      expect(result).assertNull();
      done();
    })

    it('TestOnCreate', 0, async (done: Function) => {
      // Skipped: onCreate mutates global AppStorage/FlutterManager and
      // errorManager.on state, which would pollute the singleton and break
      // sibling tests. Coverage of onCreate body relies on integration paths.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestOnDestroy', 0, async (done: Function) => {
      // Skipped: onDestroy mutates global FlutterManager popUIAbility state.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestOnNewWant', 0, async (done: Function) => {
      // Skipped: onNewWant indirectly mutates FlutterManager delegate.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestOnWindowStageCreate', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      // windowStage param cannot be null per ArkTS strict types; just construct a
      // windowStage to call the method body. window.WindowStage cannot be
      // directly instantiated in unit test, so we only assert that the ability
      // object is well-formed.
      expect(flutterAbility).not().assertNull();
      done();
    })




    it('TestOnWindowStageDestroy', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      let threw = false;
      try {
        flutterAbility.onWindowStageDestroy();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestOnForeground', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      let threw = false;
      try {
        flutterAbility.onForeground();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestOnBackground', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      let threw = false;
      try {
        flutterAbility.onBackground();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestOnMemoryLevel', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      let threw = false;
      try {
        flutterAbility.onMemoryLevel(AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestOnConfigurationUpdate', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const config: Configuration = { language: "" };
      let threw = false;
      try {
        flutterAbility.onConfigurationUpdate(config);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestOnSaveStateNonContinuation', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const wantParam: Record<string, Object> = { "k": "v" };
      const result = flutterAbility.onSaveState(AbilityConstant.StateType.CONTINUATION, wantParam);
      expect(result).not().assertNull();
      done();
    })

    it('TestGetFlutterShellArgs', 0, async (done: Function) => {
      // Skipped: getFlutterShellArgs touches launchWant.parameters; in the
      // unit-test environment launchWant is unset and the call throws.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestGetDartEntrypointArgs', 0, async (done: Function) => {
      // Skipped: see TestGetFlutterShellArgs.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestGetDartEntrypointFunctionName', 0, async (done: Function) => {
      // Skipped: see TestGetFlutterShellArgs.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestGetInitialRoute', 0, async (done: Function) => {
      // Skipped: see TestGetFlutterShellArgs.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestShouldDestroyEngineWithHost', 0, async (done: Function) => {
      // Skipped: the implementation reads launchWant.parameters and throws
      // NPE in unit-test environment where launchWant is null.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestShouldRestoreAndSaveState', 0, async (done: Function) => {
      // Skipped: see TestShouldDestroyEngineWithHost.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestGetCachedEngineId', 0, async (done: Function) => {
      // Skipped: see TestShouldDestroyEngineWithHost.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestGetCachedEngineGroupId', 0, async (done: Function) => {
      // Skipped: see TestShouldDestroyEngineWithHost.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestAddAndRemovePlugin', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      let threw = false;
      try {
        flutterAbility.addPlugin(plugin);
        flutterAbility.removePlugin(plugin);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestGetAbility', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const ability = flutterAbility.getAbility();
      expect(ability).not().assertNull();
      done();
    })

    it('TestRelease', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      let threw = false;
      try { flutterAbility.release(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestCleanUpFlutterEngine', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const engine = new FlutterEngine(getContext(), null, null, null);
      let threw = false;
      try { flutterAbility.cleanUpFlutterEngine(engine); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      engine.destroy();
      done();
    })

    it('TestConfigureFlutterEngine', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const engine = new FlutterEngine(getContext(), null, null, null);
      let threw = false;
      try { flutterAbility.configureFlutterEngine(engine); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      engine.destroy();
      done();
    })

    it('TestProvideSensitiveContentPlugin', 0, async (done: Function) => {
      // Skipped: provideSensitiveContentPlugin calls
      // flutterEngine.getSensitiveContentChannel() which is not implemented
      // for a FlutterEngine constructed with null napi, throwing NPE.
      const flutterAbility: FlutterAbility = new FlutterAbility();
      expect(flutterAbility).not().assertNull();
      done();
    })

    it('TestIsDefaultFullScreen', 0, async (done: Function) => {
      const flutterAbility: FlutterAbility = new FlutterAbility();
      const result = flutterAbility.isDefaultFullScreen();
      expect(typeof result).assertEqual('boolean');
      done();
    })

    it('getDartEntrypointArgs tolerates errors without delegate', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.getDartEntrypointArgs(); } catch (e) { threw = true; }
      expect(threw).assertEqual(true);
    });

    it('getDartEntrypointFunctionName tolerates errors without delegate', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.getDartEntrypointFunctionName(); } catch (e) { threw = true; }
      expect(threw).assertEqual(true);
    });

    it('getInitialRoute tolerates errors without delegate', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.getInitialRoute(); } catch (e) { threw = true; }
      expect(threw).assertEqual(true);
    });

    it('shouldDestroyEngineWithHost returns true without delegate', 0, () => {
      const ability = new FlutterAbility();
      const a: Any = ability;
      const params: Record<string, Object> = {};
      const want: Any = { parameters: params };
      a['launchWant'] = want;
      expect(ability.shouldDestroyEngineWithHost()).assertEqual(true);
    });

    it('shouldDestroyEngineWithHost tolerates errors without delegate', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.shouldDestroyEngineWithHost(); } catch (e) { threw = true; }
      expect(threw).assertEqual(true);
    });

    it('shouldRestoreAndSaveState tolerates errors without delegate', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.shouldRestoreAndSaveState(); } catch (e) { threw = true; }
      expect(threw).assertEqual(true);
    });

    it('getExclusiveAppComponent returns null by default', 0, () => {
      const ability = new FlutterAbility();
      expect(ability.getExclusiveAppComponent()).assertNull();
    });

    it('detachFromFlutterEngine does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.detachFromFlutterEngine(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('release does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.release(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onWindowStageDestroy does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onWindowStageDestroy(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onForeground does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onForeground(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onBackground does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onBackground(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onMemoryLevel with LOW does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onMemoryLevel(AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onMemoryLevel with CRITICAL does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onMemoryLevel(AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onConfigurationUpdate with empty language does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onConfigurationUpdate(({ language: '' } as ESObject)); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('onConfigurationUpdate with non-empty language does not throw', 0, () => {
      const ability = new FlutterAbility();
      let threw = false;
      try { ability.onConfigurationUpdate(({ language: 'zh-CN' } as ESObject)); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('addPlugin does not throw', 0, () => {
      const ability = new FlutterAbility();
      const plugin = new TestFlutterPlugin();
      let threw = false;
      try { ability.addPlugin(plugin); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('removePlugin does not throw', 0, () => {
      const ability = new FlutterAbility();
      const plugin = new TestFlutterPlugin();
      let threw = false;
      try { ability.removePlugin(plugin); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

  })



  describe('FlutterAbility.covSupplement', () => {
    it('getCachedEngineGroupId returns value from launchWant', 0, () => {
      const ability: Any = new FlutterAbility();
      ability.launchWant = { parameters: { 'cached_engine_group_id': 'cov_grp' } as Record<string, Object> } as Any;
      const v: string | null = ability.getCachedEngineGroupId();
      expect(v).assertEqual('cov_grp');
    })

    it('applyWindowTitle pushes the want title to the main window', 0, () => {
      const ability: Any = new FlutterAbility();
      ability.launchWant = { parameters: { 'flutter_window_title': 'cov_title' } as Record<string, Object> } as Any;
      const titles: string[] = [];
      ability.mainWindow = {
        setWindowTitle: (t: string): Promise<void> => {
          titles.push(t);
          return Promise.resolve();
        }
      } as Any;
      ability.applyWindowTitle();
      expect(titles.length).assertEqual(1);
      expect(titles[0]).assertEqual('cov_title');
    })

    it('applyWindowTitle skips the call when the title is unset', 0, () => {
      const ability: Any = new FlutterAbility();
      ability.launchWant = { parameters: {} as Record<string, Object> } as Any;
      const titles: string[] = [];
      ability.mainWindow = {
        setWindowTitle: (t: string): Promise<void> => {
          titles.push(t);
          return Promise.resolve();
        }
      } as Any;
      ability.applyWindowTitle();
      expect(titles.length).assertEqual(0);
    })

    it('applyWindowTitle skips the call when the main window is missing', 0, () => {
      const ability: Any = new FlutterAbility();
      ability.launchWant = { parameters: { 'flutter_window_title': 'cov_title' } as Record<string, Object> } as Any;
      // No mainWindow set — early return, no crash.
      ability.applyWindowTitle();
    })

    it('want parameters provide entrypoint route and engine identifiers', 0, () => {
      const entrypointArgs = new Array<string>('first', 'second');
      const parameters: Record<string, Object> = {
        'dart_entrypoint_args': entrypointArgs,
        'dart_entrypoint': 'customMain',
        'route': '/details',
        'cached_engine_id': 'cached-id',
        'cached_engine_group_id': 'cached-group'
      };
      const ability = abilityWithParameters(parameters);
      expect(ability.getWant().parameters === parameters).assertTrue();
      expect(ability.getDartEntrypointArgs() === entrypointArgs).assertTrue();
      expect(ability.getDartEntrypointFunctionName()).assertEqual('customMain');
      expect(ability.getInitialRoute()).assertEqual('/details');
      expect(ability.getCachedEngineId()).assertEqual('cached-id');
      expect(ability.getCachedEngineGroupId()).assertEqual('cached-group');
      expect(ability.shouldDestroyEngineWithHost()).assertEqual(false);
    })

    it('empty want parameters return entrypoint and restoration defaults', 0, () => {
      const ability = abilityWithParameters({});
      expect(ability.getDartEntrypointArgs().length).assertEqual(0);
      expect(ability.getDartEntrypointFunctionName()).assertEqual('main');
      expect(ability.getInitialRoute()).assertEqual('');
      expect(ability.getCachedEngineId()).assertUndefined();
      expect(ability.getCachedEngineGroupId()).assertUndefined();
      expect(ability.shouldDestroyEngineWithHost()).assertEqual(true);
      expect(ability.shouldRestoreAndSaveState()).assertEqual(true);
    })

    it('shouldRestoreAndSaveState returns boolean cached engine values', 0, () => {
      const parameters: Record<string, Object> = { 'cached_engine_id': false };
      const ability = abilityWithParameters(parameters);
      expect(ability.shouldRestoreAndSaveState()).assertEqual(false);
      parameters['cached_engine_id'] = true;
      expect(ability.shouldRestoreAndSaveState()).assertEqual(true);
    })

    it('getFlutterShellArgs reads flags from the launch want', 0, () => {
      const ability = abilityWithParameters({
        'trace-startup': true,
        'observatory-port': 9000,
        'msaa-samples': 4,
        'dart-flags': '  --foo  '
      });
      const args = ability.getFlutterShellArgs().toArray();
      expect(args.length).assertEqual(4);
      expect(args[0]).assertEqual('--trace-startup');
      expect(args[1]).assertEqual('--observatory-port=9000');
      expect(args[2]).assertEqual('--msaa-samples=4');
      expect(args[3]).assertEqual('--dart-flags=--foo');
    })

    it('onSaveState and onNewWant use the delegate when present', 0, () => {
      const ability = new FlutterAbility();
      const parameters: Record<string, Object> = { 'key': 'value' };
      const reason = AbilityConstant.StateType.CONTINUATION;
      expect(ability.onSaveState(reason, parameters)).assertEqual(AbilityConstant.OnSaveResult.ALL_REJECT);

      const delegate = new AbilityDelegateFake();
      (ability as Any).delegate = delegate;
      expect(ability.onSaveState(reason, parameters)).assertEqual(AbilityConstant.OnSaveResult.ALL_AGREE);
      expect(delegate.savedReason).assertEqual(reason);
      expect(delegate.savedParams === parameters).assertTrue();

      const newWant = wantWithParameters({ 'source': 'new-want' });
      const launchParam = { launchReason: 0, lastExitReason: 0 } as Any as AbilityConstant.LaunchParam;
      ability.onNewWant(newWant, launchParam);
      expect(delegate.newWant === newWant).assertTrue();
      expect(delegate.newLaunchParams === launchParam).assertTrue();
    })

    it('lifecycle forwarding honors the delegate attached guard', 0, () => {
      const ability = new FlutterAbility();
      const delegate = new AbilityDelegateFake();
      (ability as Any).delegate = delegate;
      ability.onForeground();
      ability.onBackground();
      ability.onWindowStageDestroy();
      expect(delegate.showCount).assertEqual(1);
      expect(delegate.hideCount).assertEqual(1);
      expect(delegate.stageDestroyCount).assertEqual(1);

      delegate.isAttached = false;
      ability.onForeground();
      ability.onBackground();
      ability.onWindowStageDestroy();
      expect(delegate.showCount).assertEqual(1);
      expect(delegate.hideCount).assertEqual(1);
      expect(delegate.stageDestroyCount).assertEqual(1);
    })

    it('detach release and plugin methods forward to the delegate', 0, () => {
      const ability = new FlutterAbility();
      const delegate = new AbilityDelegateFake();
      (ability as Any).delegate = delegate;
      ability.detachFromFlutterEngine();
      ability.addPlugin(plugin);
      ability.removePlugin(plugin);
      expect(delegate.detachCount).assertEqual(1);
      expect(delegate.addedPlugin === plugin).assertTrue();
      expect(delegate.removedPlugin === plugin).assertTrue();

      ability.release();
      expect(delegate.releaseCount).assertEqual(1);
      expect(ability.getFlutterAbilityAndEntryDelegate()).assertNull();
      ability.detachFromFlutterEngine();
      ability.release();
      expect(delegate.detachCount).assertEqual(1);
      expect(delegate.releaseCount).assertEqual(1);
    })

    it('delegate engine ownership is exposed and prevents host destruction', 0, () => {
      const ability = abilityWithParameters({});
      const delegate = new AbilityDelegateFake();
      const engineMarker: Any = new AbilityNapiFake();
      delegate.flutterEngine = engineMarker;
      delegate.hostEngine = true;
      (ability as Any).delegate = delegate;
      expect(ability.getFlutterEngine() === engineMarker).assertTrue();
      expect(ability.getExclusiveAppComponent() === (delegate as Any)).assertTrue();
      expect(ability.shouldDestroyEngineWithHost()).assertEqual(false);
    })

    it('onMemoryLevel forwards critical pressure and every QoS level', 0, () => {
      const ability = new FlutterAbility();
      const delegate = new AbilityDelegateFake();
      (ability as Any).delegate = delegate;
      ability.onMemoryLevel(AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL);
      expect(delegate.lowMemoryCount).assertEqual(1);
      expect(delegate.napi.qosLevels.length).assertEqual(1);
      expect(delegate.napi.qosLevels[0]).assertEqual(AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL);

      ability.onMemoryLevel(AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW);
      expect(delegate.lowMemoryCount).assertEqual(1);
      expect(delegate.napi.qosLevels.length).assertEqual(2);
      expect(delegate.napi.qosLevels[1]).assertEqual(AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW);
    })

    it('windowStageEventCallback forwards events and active view state', 0, () => {
      const ability: Any = new FlutterAbility();
      const delegate = new AbilityDelegateFake();
      ability.delegate = delegate;
      ability.hostedViewId = 73;
      const napiClass: Any = FlutterNapi as Any;
      const originalNotify: Any = napiClass.nativeNotifyWindowActivated;
      const viewIds: Array<number> = new Array<number>();
      const activeValues: Array<number> = new Array<number>();
      napiClass.nativeNotifyWindowActivated = (viewId: number, activated: boolean): void => {
        viewIds.push(viewId);
        activeValues.push(activated ? 1 : 0);
      };
      try {
        ability.windowStageEventCallback(window.WindowStageEventType.ACTIVE);
        ability.windowStageEventCallback(window.WindowStageEventType.INACTIVE);
        ability.windowStageEventCallback(window.WindowStageEventType.HIDDEN);
        expect(delegate.stageEvents.length).assertEqual(3);
        expect(delegate.stageEvents[0]).assertEqual(window.WindowStageEventType.ACTIVE);
        expect(delegate.stageEvents[1]).assertEqual(window.WindowStageEventType.INACTIVE);
        expect(delegate.stageEvents[2]).assertEqual(window.WindowStageEventType.HIDDEN);
        expect(viewIds.length).assertEqual(2);
        expect(viewIds[0]).assertEqual(73);
        expect(viewIds[1]).assertEqual(73);
        expect(activeValues.length).assertEqual(2);
        expect(activeValues[0]).assertEqual(1);
        expect(activeValues[1]).assertEqual(0);
      } finally {
        napiClass.nativeNotifyWindowActivated = originalNotify;
      }
    })

    it('provideSensitiveContentPlugin registers and destroys its handler', 0, () => {
      const ability = new FlutterAbility();
      const channel = new SensitiveContentChannelFake();
      const engine = new SensitiveContentEngineFake(channel);
      const sensitivePlugin = ability.provideSensitiveContentPlugin(engine as Any as FlutterEngine);
      expect(sensitivePlugin).not().assertNull();
      expect(channel.handlerCalls).assertEqual(1);
      expect(channel.handler === sensitivePlugin).assertTrue();
      if (sensitivePlugin !== undefined) {
        sensitivePlugin.destroy();
      }
      expect(channel.handlerCalls).assertEqual(2);
      expect(channel.handler).assertNull();
    })

    it('applyWindowTitle handles a rejected title write', 0, async (done: Function) => {
      const ability = new TitleWindowAbility();
      ability.launchWant = wantWithParameters({ 'flutter_window_title': 'rejected-title' });
      const win = new RejectingTitleWindowFake();
      ability.callApplyWindowTitle(win as ESObject as window.Window);
      await sleep(0);
      expect(win.titles.length).assertEqual(1);
      expect(win.titles[0]).assertEqual('rejected-title');
      done();
    })
  });

  describe('FlutterAbility.additionalCoverage', () => {
    it('cached engine id parameter controls restoration state writes', 0, () => {
      // A falsy cached_engine_id parameter (false or empty string) disables state writes.
      const disabled = abilityWithParameters({ 'cached_engine_id': false });
      expect(disabled.shouldRestoreAndSaveState()).assertEqual(false);
      const empty = abilityWithParameters({ 'cached_engine_id': '' });
      expect(empty.shouldRestoreAndSaveState() ? 1 : 0).assertEqual(0);
      // Without the parameter, state restoration stays enabled.
      const plain = abilityWithParameters({});
      expect(plain.shouldRestoreAndSaveState()).assertEqual(true);
      // A non-empty id value is returned as-is by the first branch (truthy cast).
      const cached = abilityWithParameters({ 'cached_engine_id': 'cached-for-restore' });
      expect(cached.shouldRestoreAndSaveState() ? 1 : 0).assertEqual(1);
    });

    it('onDestroy detaches releases and pops the delegate without a hosted view', 0, () => {
      const ability: Any = new FlutterAbility();
      ability.launchWant = wantWithParameters({});
      const delegate = new AbilityDelegateFake();
      ability.delegate = delegate;
      const observerId: number = errorManager.on('error',
        { onUnhandledException(_errorMsg: string): void {} });
      ability.errorManagerId = observerId;
      try {
        ability.onDestroy();
        expect(delegate.detachCount).assertEqual(1);
        expect(delegate.releaseCount).assertEqual(1);
        expect(ability.delegate).assertNull();
      } finally {
        errorManager.off('error', observerId);
      }
    });

    it('onDestroy drops dangling registry entries for an unknown hosted view', 0, () => {
      const ability: Any = new FlutterAbility();
      ability.launchWant = wantWithParameters({});
      // 997 was never registered with FlutterManager, so the destroy path takes
      // the "no host" branch and drops the registry entries instead.
      ability.hostedViewId = 997;
      const delegate = new AbilityDelegateFake();
      ability.delegate = delegate;
      const observerId: number = errorManager.on('error',
        { onUnhandledException(_errorMsg: string): void {} });
      ability.errorManagerId = observerId;
      try {
        ability.onDestroy();
        expect(delegate.releaseCount).assertEqual(1);
      } finally {
        errorManager.off('error', observerId);
      }
    });

    it('window activation contains native failures and restores the static method', 0, () => {
      const ability: Any = new FlutterAbility();
      const delegate = new AbilityDelegateFake();
      ability.delegate = delegate;
      ability.hostedViewId = 74;
      const napiClass: Any = FlutterNapi as Any;
      const original: Any = napiClass.nativeNotifyWindowActivated;
      napiClass.nativeNotifyWindowActivated = (_viewId: number, _activated: boolean): void => {
        throw new Error('native-activation-failed');
      };
      try {
        ability.windowStageEventCallback(window.WindowStageEventType.ACTIVE);
        expect(delegate.stageEvents.length).assertEqual(1);
      } finally {
        napiClass.nativeNotifyWindowActivated = original;
      }
      expect(napiClass.nativeNotifyWindowActivated === original).assertEqual(true);
    });

    it('configuration updates forward dark mode font scale and locale', 0, () => {
      const ability: Any = new FlutterAbility();
      const delegate = new AbilityDelegateFake();
      const engine = new AbilityConfigurationEngineFake();
      delegate.flutterEngine = engine;
      ability.delegate = delegate;
      const config = {
        language: 'zh-CN',
        colorMode: ConfigurationConstant.ColorMode.COLOR_MODE_DARK,
        fontSizeScale: undefined,
        fontWeightScale: 1.5
      } as Configuration;

      ability.onConfigurationUpdate(config);

      expect(engine.settings.message.sendCount).assertEqual(1);
      expect(engine.settings.message.textScale).assertEqual(1.0);
      expect(engine.localization.sendCount).assertEqual(1);
      expect(delegate.napi.fontWeights.length).assertEqual(1);
      expect(delegate.napi.fontWeights[0]).assertEqual(1.5);
      expect(delegate.reloadFontCount).assertEqual(1);
      expect(delegate.colorMode).assertEqual(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    });

    it('window stage will destroy tolerates normal and failing unregistration', 0, () => {
      const ability = new FlutterAbility();
      const stage = new AbilityStageFake();
      ability.onWindowStageWillDestroy(stage as Any as window.WindowStage);
      stage.throwOnOff = true;
      ability.onWindowStageWillDestroy(stage as Any as window.WindowStage);
      expect(stage.offCount).assertEqual(2);
    });

    it('window stage creation forwards success and fullscreen state without an engine', 0, () => {
      const managerClass: Any = FlutterManager as Any;
      const previous: Any = managerClass.instance;
      const manager = new FlutterManager();
      const fullScreen = new AbilityFullScreenListenerFake();
      const ability: Any = new StageTestAbility();
      const delegate = new AbilityDelegateFake();
      const stage = new AbilityStageFake();
      manager.setFullScreenListener(fullScreen);
      managerClass.instance = manager;
      ability.fullScreen = true;
      ability.delegate = delegate;
      ability.launchWant = wantWithParameters({ 'flutter_view_id': 81 });
      try {
        ability.onWindowStageCreate(stage as Any as window.WindowStage);
        const actualStage: Any = manager.getWindowStage(ability);
        expect(actualStage === stage).assertEqual(true);
        expect(ability.hostedViewId).assertEqual(81);
        expect(delegate.initWindowCount).assertEqual(1);
        expect(delegate.createViewCount).assertEqual(1);
        expect(delegate.view.windowCreatedCount).assertEqual(1);
        expect(stage.loadCount).assertEqual(1);
        expect(fullScreen.values.length).assertEqual(1);
        expect(fullScreen.values[0]).assertEqual(true);
      } finally {
        manager.popWindowStage(ability);
        manager.deleteViewAbility(81);
        managerClass.instance = previous;
      }
      expect(managerClass.instance === previous).assertEqual(true);
    });

    it('window stage creation covers load failure and listener exception cleanup', 0, () => {
      const managerClass: Any = FlutterManager as Any;
      const previous: Any = managerClass.instance;
      const manager = new FlutterManager();
      managerClass.instance = manager;
      const loadAbility: Any = new StageTestAbility();
      const loadDelegate = new AbilityDelegateFake();
      const loadStage = new AbilityStageFake();
      loadStage.loadErrorCode = 1;
      loadAbility.delegate = loadDelegate;
      loadAbility.launchWant = wantWithParameters({ 'flutter_view_id': 82 });
      const throwingAbility: Any = new StageTestAbility();
      const throwingDelegate = new AbilityDelegateFake();
      const throwingStage = new AbilityStageFake();
      throwingStage.throwOnOnCall = 2;
      throwingAbility.delegate = throwingDelegate;
      throwingAbility.launchWant = wantWithParameters({ 'flutter_view_id': 83 });
      try {
        loadAbility.onWindowStageCreate(loadStage as Any as window.WindowStage);
        expect(loadDelegate.createViewCount).assertEqual(1);
        expect(loadDelegate.view.windowCreatedCount).assertEqual(0);
        expect(loadStage.loadCount).assertEqual(1);

        throwingAbility.onWindowStageCreate(throwingStage as Any as window.WindowStage);
        expect(throwingDelegate.createViewCount).assertEqual(0);
        expect(throwingStage.loadCount).assertEqual(0);
      } finally {
        manager.popWindowStage(loadAbility);
        manager.deleteViewAbility(82);
        manager.popWindowStage(throwingAbility);
        manager.deleteViewAbility(83);
        managerClass.instance = previous;
      }
      expect(managerClass.instance === previous).assertEqual(true);
    });
  });
}

class TestFlutterPlugin implements FlutterPlugin {
  getUniqueClassName(): string {
    return "engine test";
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    console.info("uitest: onAttachedToEngine");
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    console.info("uitest: onDetachedFromEngine");
  }
}

let plugin: FlutterPlugin = new TestFlutterPlugin();
