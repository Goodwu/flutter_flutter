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
import { beforeAll, describe, expect, it } from '@ohos/hypium';
import { FlutterPlugin, FlutterPluginBinding } from '../../../../../main/ets/embedding/engine/plugins/FlutterPlugin';
import FlutterEngine from '../../../../../main/ets/embedding/engine/FlutterEngine';
import PlatformViewsController from '../../../../../main/ets/plugin/platform/PlatformViewsController';
import common from '@ohos.app.ability.common';
import FlutterEngineConnectionRegistry from '../../../../../main/ets/embedding/engine/FlutterEngineConnectionRegistry';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import UIAbility from '@ohos.app.ability.UIAbility';
import Want from '@ohos.app.ability.Want';
import Any from '../../../../../main/ets/plugin/common/Any';
import AbilityAware from '../../../../../main/ets/embedding/engine/plugins/ability/AbilityAware';
import ExclusiveAppComponent from '../../../../../main/ets/embedding/ohos/ExclusiveAppComponent';
import {
  AbilityPluginBinding,
  NewWantListener,
  OnSaveStateListener,
  WindowFocusChangedListener
} from '../../../../../main/ets/embedding/engine/plugins/ability/AbilityPluginBinding';

class TestFlutterPlugin implements FlutterPlugin {
  attached = false;
  detached = false;
  binding: FlutterPluginBinding | null = null;
  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.attached = true;
    this.binding = binding;
  }
  onDetachedFromEngine(binding: FlutterPluginBinding): void { this.detached = true; }
  getUniqueClassName(): string { return 'TestFlutterPlugin'; }
}

class TestAbilityAwarePlugin implements FlutterPlugin, AbilityAware {
  readonly name: string;
  readonly throwOnDetach: boolean;
  abilityBinding: AbilityPluginBinding | null = null;
  attachedToAbilityCalls: number = 0;
  detachedFromAbilityCalls: number = 0;
  detachedFromEngineCalls: number = 0;

  constructor(name: string = 'TestAbilityAwarePlugin', throwOnDetach: boolean = false) {
    this.name = name;
    this.throwOnDetach = throwOnDetach;
  }

  getUniqueClassName(): string { return this.name; }
  onAttachedToEngine(binding: FlutterPluginBinding): void {}
  onDetachedFromEngine(binding: FlutterPluginBinding): void { this.detachedFromEngineCalls++; }
  onAttachedToAbility(binding: AbilityPluginBinding): void {
    this.abilityBinding = binding;
    this.attachedToAbilityCalls++;
  }
  onDetachedFromAbility(): void {
    this.detachedFromAbilityCalls++;
    if (this.throwOnDetach) {
      throw new Error('ability detach failed');
    }
  }
}

class TestExclusiveAbility implements ExclusiveAppComponent<UIAbility> {
  readonly ability: UIAbility;
  detachCalls: number = 0;

  constructor(ability: UIAbility) {
    this.ability = ability;
  }

  detachFromFlutterEngine(): void { this.detachCalls++; }
  getAppComponent(): UIAbility { return this.ability; }
}

class RecordingAbilityListener implements NewWantListener, WindowFocusChangedListener, OnSaveStateListener {
  newWantCalls: number = 0;
  focusCalls: number = 0;
  saveCalls: number = 0;
  restoreCalls: number = 0;

  onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void { this.newWantCalls++; }
  onWindowFocusChanged(hasFocus: boolean): void { this.focusCalls++; }
  onSaveState(reason: AbilityConstant.StateType,
    wantParam: Record<string, Object>): AbilityConstant.OnSaveResult {
    this.saveCalls++;
    return AbilityConstant.OnSaveResult.ALL_AGREE;
  }
  onRestoreInstanceState(wantParam: Record<string, Object>): void { this.restoreCalls++; }
}

export default function FlutterEngineConnectionRegistryTest() {
  let flutterEngineConnectionRegistry: FlutterEngineConnectionRegistry;
  let flutterEngine: FlutterEngine;
  let context: common.UIAbilityContext;
  const platformViewsController = new PlatformViewsController();
  const pluginClassName = 'test';
  const createRegistry = (): FlutterEngineConnectionRegistry => {
    return new FlutterEngineConnectionRegistry(context, flutterEngine, flutterEngine.getFlutterLoader());
  };
  const createAbility = (): TestExclusiveAbility => {
    return new TestExclusiveAbility(context as Any as UIAbility);
  };

  describe('FlutterEngineConnectionRegistryTest', () => {

    beforeAll(() => {
      context = getContext() as common.UIAbilityContext;
      flutterEngine = new FlutterEngine(context, null, null, platformViewsController);
      const flutterLoader = flutterEngine.getFlutterLoader();
      flutterEngineConnectionRegistry = new FlutterEngineConnectionRegistry(context, flutterEngine, flutterLoader);
    })

    it('has', 0, async (done: Function) => {
      console.info("uitest: has begin");
      if (flutterEngineConnectionRegistry) {
        const hasFlag = flutterEngineConnectionRegistry.has(pluginClassName);
        expect(hasFlag).not().assertNull();
      }
      done();
    })

    it('get', 0, async (done: Function) => {
      console.info("uitest: get begin");
      if (flutterEngineConnectionRegistry) {
        const name: FlutterPlugin = flutterEngineConnectionRegistry.get(pluginClassName);
        expect(name).not().assertNull();
      }
      done();
    })

    it('onSaveState', 0, async (done: Function) => {
      console.info("uitest: onSaveState begin");
      const reason = AbilityConstant.StateType.CONTINUATION;
      const wantParam: Record<string, object> = {};
      if (flutterEngineConnectionRegistry) {
        const result: AbilityConstant.OnSaveResult = flutterEngineConnectionRegistry.onSaveState(reason, wantParam);
        expect(result).not().assertNull();
      }
      done();
    })

    it('has returns false for unknown plugin', 0, () => {
      if (flutterEngineConnectionRegistry) {
        const r = flutterEngineConnectionRegistry.has('NonExistentPluginName-xyz');
        expect(r).assertEqual(false);
      }
    });

    it('get returns default plugin for unknown plugin', 0, () => {
      if (flutterEngineConnectionRegistry) {
        const r = flutterEngineConnectionRegistry.get('NonExistentPluginName-xyz');
        expect(r).not().assertNull();
      }
    });

    it('removeAll does not throw', 0, () => {
      if (flutterEngineConnectionRegistry) {
        let threw = false;
        try { flutterEngineConnectionRegistry.removeAll(); } catch (e) { threw = true; }
        expect(threw).assertEqual(false);
      }
    });

    it('add plugin registers and calls onAttachedToEngine', 0, () => {
      const plugin = new TestFlutterPlugin();
      flutterEngineConnectionRegistry.add(plugin);
      expect(flutterEngineConnectionRegistry.has('TestFlutterPlugin')).assertEqual(true);
      expect(plugin.attached).assertEqual(true);
    });

    it('add duplicate plugin does not re-register', 0, () => {
      const plugin1 = new TestFlutterPlugin();
      const plugin2 = new TestFlutterPlugin();
      flutterEngineConnectionRegistry.add(plugin1);
      flutterEngineConnectionRegistry.add(plugin2);
      // Second add should be ignored (already registered)
      expect(flutterEngineConnectionRegistry.has('TestFlutterPlugin')).assertEqual(true);
    });

    it('remove plugin calls onDetachedFromEngine', 0, () => {
      // Clean up any plugin registered by earlier tests so add() is not skipped.
      flutterEngineConnectionRegistry.remove('TestFlutterPlugin');
      const plugin = new TestFlutterPlugin();
      flutterEngineConnectionRegistry.add(plugin);
      flutterEngineConnectionRegistry.remove('TestFlutterPlugin');
      expect(flutterEngineConnectionRegistry.has('TestFlutterPlugin')).assertEqual(false);
      expect(plugin.detached).assertEqual(true);
    });

    it('remove with null className does not throw', 0, () => {
      let threw = false;
      try { flutterEngineConnectionRegistry.remove(''); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('addList adds plugins', 0, () => {
      const plugin1 = new TestFlutterPlugin();
      const set = new Set<FlutterPlugin>();
      set.add(plugin1);
      let threw = false;
      try { flutterEngineConnectionRegistry.addList(set); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('destroy does not throw', 0, () => {
      let threw = false;
      try { flutterEngineConnectionRegistry.destroy(); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  })

  describe('FlutterEngineConnectionRegistry.abilityPlugins', () => {
    it('adds and removes an ability aware plugin while attached', 0, () => {
      const registry = createRegistry();
      const ability = createAbility();
      const plugin = new TestAbilityAwarePlugin();
      registry.attachToAbility(ability);
      registry.add(plugin);
      expect(plugin.attachedToAbilityCalls).assertEqual(1);
      expect(plugin.abilityBinding!.getAbility() === ability.ability).assertEqual(true);

      registry.remove(plugin.name);
      expect(plugin.detachedFromAbilityCalls).assertEqual(1);
      expect(plugin.detachedFromEngineCalls).assertEqual(1);
      expect(registry.has(plugin.name)).assertEqual(false);
    });

    it('detaches the previous exclusive ability when reattaching', 0, () => {
      const registry = createRegistry();
      const plugin = new TestAbilityAwarePlugin();
      const first = createAbility();
      const second = createAbility();
      registry.add(plugin);
      registry.attachToAbility(first);
      registry.attachToAbility(second);
      expect(first.detachCalls).assertEqual(1);
      expect(plugin.detachedFromAbilityCalls).assertEqual(1);
      expect(plugin.attachedToAbilityCalls).assertEqual(2);

      registry.detachFromAbility();
      expect(plugin.detachedFromAbilityCalls).assertEqual(2);
    });

    it('logs a detach failure and still clears the attached ability', 0, () => {
      const registry = createRegistry();
      const plugin = new TestAbilityAwarePlugin('ThrowingAbilityAwarePlugin', true);
      registry.add(plugin);
      registry.attachToAbility(createAbility());
      let threw = false;
      try {
        registry.detachFromAbility();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      expect(plugin.detachedFromAbilityCalls).assertEqual(1);
      registry.detachFromAbility();
      expect(plugin.detachedFromAbilityCalls).assertEqual(1);
    });
  });

  describe('FlutterEngineConnectionRegistry.abilityListenerRouting', () => {
    it('routes ability events and removes every listener type', 0, () => {
      const registry = createRegistry();
      const plugin = new TestAbilityAwarePlugin();
      const listener = new RecordingAbilityListener();
      registry.add(plugin);
      registry.attachToAbility(createAbility());
      const binding = plugin.abilityBinding!;
      binding.addOnNewWantListener(listener);
      binding.addOnWindowFocusChangedListener(listener);
      binding.addOnSaveStateListener(listener);
      const want: Want = { bundleName: 'test.bundle', abilityName: 'TestAbility' };
      const launchParam = { launchReason: 0, lastExitReason: 0 } as Any as AbilityConstant.LaunchParam;
      const wantParam: Record<string, Object> = {};

      registry.onNewWant(want, launchParam);
      registry.onWindowFocusChanged(true);
      expect(registry.onSaveState(AbilityConstant.StateType.CONTINUATION, wantParam))
        .assertEqual(AbilityConstant.OnSaveResult.ALL_AGREE);
      registry.onRestoreInstanceState(wantParam);
      expect(listener.newWantCalls).assertEqual(1);
      expect(listener.focusCalls).assertEqual(1);
      expect(listener.saveCalls).assertEqual(1);
      expect(listener.restoreCalls).assertEqual(1);

      binding.removeOnNewWantListener(listener);
      binding.removeOnWindowFocusChangedListener(listener);
      binding.removeOnSaveStateListener(listener);
      registry.onNewWant(want, launchParam);
      registry.onWindowFocusChanged(false);
      registry.onSaveState(AbilityConstant.StateType.CONTINUATION, wantParam);
      registry.onRestoreInstanceState(wantParam);
      expect(listener.newWantCalls).assertEqual(1);
      expect(listener.focusCalls).assertEqual(1);
      expect(listener.saveCalls).assertEqual(1);
      expect(listener.restoreCalls).assertEqual(1);
    });
  });

  describe('FlutterEngineConnectionRegistry.pluginBindingAssets', () => {
    it('exposes loader assets and the empty default plugin', 0, () => {
      const registry = createRegistry();
      const plugin = new TestFlutterPlugin();
      registry.add(plugin);
      const binding = plugin.binding!;
      const assets = binding.getFlutterAssets();
      const loader = flutterEngine.getFlutterLoader();
      expect(assets.getAssetFilePathByName('images/icon.png', 'sample'))
        .assertEqual(loader.getLookupKeyForAsset('images/icon.png', 'sample'));
      expect(assets.getAssetFilePathBySubpath('images/icon.png', 'sample'))
        .assertEqual(loader.getLookupKeyForAsset('images/icon.png', 'sample'));

      const empty = registry.get('missing-plugin');
      expect(empty.getUniqueClassName()).assertEqual('');
      empty.onAttachedToEngine(binding);
      empty.onDetachedFromEngine(binding);
      expect(registry.has('missing-plugin')).assertEqual(false);
    });
  });
}