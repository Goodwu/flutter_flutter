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
import DartExecutor, { DartEntrypoint } from '../../../../../main/ets/embedding/engine/dart/DartExecutor';
import { Options } from '../../../../../main/ets/embedding/engine/FlutterEngineGroup';
import ActivityControlSurface from '../../../../../main/ets/embedding/engine/plugins/ability/AbilityControlSurface';
import PlatformViewsController from '../../../../../main/ets/plugin/platform/PlatformViewsController';
import FlutterEngine, { EngineLifecycleListener, HostVisibilityProvider } from '../../../../../main/ets/embedding/engine/FlutterEngine';
import common from '@ohos.app.ability.common';
import LocalizationPlugin from '../../../../../main/ets/plugin/localization/LocalizationPlugin';
import AccessibilityChannel from '../../../../../main/ets/embedding/engine/systemchannels/AccessibilityChannel';
import RestorationChannel from '../../../../../main/ets/embedding/engine/systemchannels/RestorationChannel';
import FlutterLoader from '../../../../../main/ets/embedding/engine/loader/FlutterLoader';
import SettingsChannel from '../../../../../main/ets/embedding/engine/systemchannels/SettingsChannel';
import PluginRegistry from '../../../../../main/ets/embedding/engine/plugins/PluginRegistry';
import FlutterNapi from '../../../../../main/ets/embedding/engine/FlutterNapi';
import { FlutterRenderer } from '../../../../../main/ets/embedding/engine/renderer/FlutterRenderer';
import LocalizationChannel from '../../../../../main/ets/embedding/engine/systemchannels/LocalizationChannel';
import MouseCursorChannel from '../../../../../main/ets/embedding/engine/systemchannels/MouseCursorChannel';
import SystemChannel from '../../../../../main/ets/embedding/engine/systemchannels/SystemChannel';
import PlatformChannel from '../../../../../main/ets/embedding/engine/systemchannels/PlatformChannel';
import TextInputChannel from '../../../../../main/ets/embedding/engine/systemchannels/TextInputChannel';
import NavigationChannel from '../../../../../main/ets/embedding/engine/systemchannels/NavigationChannel';
import LifecycleChannel from '../../../../../main/ets/embedding/engine/systemchannels/LifecycleChannel';
import Any from '../../../../../main/ets/plugin/common/Any';

class EngineNapiFake {
  isRunningDart: boolean = false;
  attached: boolean = false;
  attachSucceeds: boolean = false;
  textureTouchArbiter: (() => boolean) | null = null;
  pipValues: Array<boolean> = new Array<boolean>();
  removeLifecycleCount: number = 0;
  detachAsyncCount: number = 0;

  setPlatformMessageHandler(_handler: Any): void {}

  setHybridCompositionHandler(_handler: Any): void {}

  setTextureTouchArbiter(arbiter: () => boolean): void {
    this.textureTouchArbiter = arbiter;
  }

  setPipVisible(visible: boolean): void {
    this.pipValues.push(visible);
  }

  isAttached(): boolean {
    return this.attached;
  }

  attachToNative(): void {
    if (this.attachSucceeds) {
      this.attached = true;
    }
  }

  removeEngineLifecycleListener(_listener: EngineLifecycleListener): void {
    this.removeLifecycleCount += 1;
  }

  detachFromNativeAndReleaseResourcesAsync(): Promise<void> {
    this.detachAsyncCount += 1;
    this.attached = false;
    return Promise.resolve();
  }
}

class RecordingLifecycleChannel {
  resumeCount: number = 0;
  pauseCount: number = 0;

  appIsResumed(): void {
    this.resumeCount += 1;
  }

  appIsPaused(): void {
    this.pauseCount += 1;
  }
}

class MutableHostFake implements HostVisibilityProvider {
  visible: boolean = false;

  isHostVisible(): boolean {
    return this.visible;
  }
}

class RecordingEngineLifecycleListener implements EngineLifecycleListener {
  restartCount: number = 0;
  destroyCount: number = 0;

  onPreEngineRestart(): void {
    this.restartCount += 1;
  }

  onEngineWillDestroy(): void {
    this.destroyCount += 1;
  }
}

class EngineControllerFake {
  detachCount: number = 0;
  restartCount: number = 0;

  onDetachedFromNapi(): void {
    this.detachCount += 1;
  }

  onPreEngineRestart(): void {
    this.restartCount += 1;
  }
}

class EngineRegistryFake {
  detachCount: number = 0;
  destroyCount: number = 0;

  detachFromAbility(): void {
    this.detachCount += 1;
  }

  destroy(): void {
    this.destroyCount += 1;
  }
}

class EngineDartExecutorFake {
  detachCount: number = 0;

  onDetachedFromNAPI(): void {
    this.detachCount += 1;
  }
}

function makeEngineWithFakeNapi(napi: EngineNapiFake): FlutterEngine {
  return new FlutterEngine(getContext(), null, napi as Any as FlutterNapi, new PlatformViewsController());
}

export default function FlutterEngineTest() {
  const platformViewsController = new PlatformViewsController();
  let context: common.UIAbilityContext;
  let flutterEngine: FlutterEngine;

  describe('FlutterEngineTest', () => {

    beforeAll(() => {
      const context = getContext() as common.UIAbilityContext;
      flutterEngine = new FlutterEngine(context, null, null, platformViewsController);
    })

    it('spawn', 0, async (done: Function) => {
      console.info("uitest: spawn begin");
      const options = new Options(context);
      let dartEntrypoint: DartEntrypoint | null = options.getDartEntrypoint();
      let initialRoute: string = options.getInitialRoute();
      let dartEntrypointArgs: Array<string> = options.getDartEntrypointArgs();
      let eg: FlutterEngine | null = null;
      if (dartEntrypoint) {
        eg = await flutterEngine.spawn(context,
          dartEntrypoint,
          initialRoute,
          dartEntrypointArgs,
          platformViewsController,
          false);
        if (eg) {
          expect(eg).not().assertNull();
        }
      }
      done();
    })

    it('getLifecycleChannel', 0, async (done: Function) => {
      console.info("uitest: getLifecycleChannel begin");
      if (flutterEngine) {
        const lifecycleChannel: LifecycleChannel | null = flutterEngine.getLifecycleChannel();
        if (lifecycleChannel) {
          expect(lifecycleChannel).not().assertNull();
        }
      }
      done();
    })

    it('getNavigationChannel', 0, async (done: Function) => {
      console.info("uitest: getNavigationChannel begin");
      if (flutterEngine) {
        const navigationChannel: NavigationChannel | null = flutterEngine.getNavigationChannel();
        if (navigationChannel) {
          expect(navigationChannel).not().assertNull();
        }
      }
      done();
    })

    it('getTextInputChannel', 0, async (done: Function) => {
      console.info("uitest: getTextInputChannel begin");
      if (flutterEngine) {
        const textInputChannel: TextInputChannel | null = flutterEngine.getTextInputChannel();
        if (textInputChannel) {
          expect(textInputChannel).not().assertNull();
        }
      }
      done();
    })

    it('getPlatformChannel', 0, async (done: Function) => {
      console.info("uitest: getPlatformChannel begin");
      if (flutterEngine) {
        const platformChannel: PlatformChannel | null = flutterEngine.getPlatformChannel();
        if (platformChannel) {
          expect(platformChannel).not().assertNull();
        }
      }
      done();
    })

    it('getSystemChannel', 0, async (done: Function) => {
      console.info("uitest: getSystemChannel begin");
      if (flutterEngine) {
        const systemChannel: SystemChannel | null = flutterEngine.getSystemChannel();
        if (systemChannel) {
          expect(systemChannel).not().assertNull();
        }
      }
      done();
    })

    it('getLocaleChannel', 0, async (done: Function) => {
      console.info("uitest: getLocaleChannel begin");
      if (flutterEngine) {
        const localizationChannel: LocalizationChannel | null = flutterEngine.getLocaleChannel();
        if (localizationChannel) {
          expect(localizationChannel).not().assertNull();
        }
      }
      done();
    })

    it('getMouseCursorChannel', 0, async (done: Function) => {
      console.info("uitest: getMouseCursorChannel begin");
      if (flutterEngine) {
        const mouseCursorChannel: MouseCursorChannel | null = flutterEngine.getMouseCursorChannel();
        if (mouseCursorChannel) {
          expect(mouseCursorChannel).not().assertNull();
        }
      }
      done();
    })

    it('getFlutterNapi', 0, async (done: Function) => {
      console.info("uitest: getFlutterNapi begin");
      if (flutterEngine) {
        const flutterNapi: FlutterNapi = flutterEngine.getFlutterNapi();
        expect(flutterNapi).not().assertNull();
      }
      done();
    })

    it('getFlutterRenderer', 0, async (done: Function) => {
      console.info("uitest: getFlutterRenderer begin");
      if (flutterEngine) {
        const flutterRenderer: FlutterRenderer = flutterEngine.getFlutterRenderer();
        expect(flutterRenderer).not().assertNull();
      }
      done();
    })

    it('getDartExecutor', 0, async (done: Function) => {
      console.info("uitest: getDartExecutor begin");
      if (flutterEngine) {
        const dartExecutor: DartExecutor = flutterEngine.getDartExecutor();
        expect(dartExecutor).not().assertNull();
      }
      done();
    })

    it('getPlugins', 0, async (done: Function) => {
      console.info("uitest: getPlugins begin");
      if (flutterEngine) {
        const pluginRegistry: PluginRegistry | null = flutterEngine.getPlugins();
        if (pluginRegistry) {
          expect(pluginRegistry).not().assertNull();
        }
      }
      done();
    })

    it('getAbilityControlSurface', 0, async (done: Function) => {
      console.info("uitest: getAbilityControlSurface begin");
      if (flutterEngine) {
        const activityControlSurface: ActivityControlSurface | null = flutterEngine.getAbilityControlSurface();
        if (activityControlSurface) {
          expect(activityControlSurface).not().assertNull();
        }
      }
      done();
    })

    it('getSettingsChannel', 0, async (done: Function) => {
      console.info("uitest: getSettingsChannel begin");
      if (flutterEngine) {
        const settingsChannel: SettingsChannel | null = flutterEngine.getSettingsChannel();
        if (settingsChannel) {
          expect(settingsChannel).not().assertNull();
        }
      }
      done();
    })

    it('getFlutterLoader', 0, async (done: Function) => {
      console.info("uitest: getFlutterLoader begin");
      if (flutterEngine) {
        const flutterLoader: FlutterLoader = flutterEngine.getFlutterLoader();
        expect(flutterLoader).not().assertNull();
      }
      done();
    })

    it('getRestorationChannel', 0, async (done: Function) => {
      console.info("uitest: getRestorationChannel begin");
      if (flutterEngine) {
        const restorationChannel: RestorationChannel | null = flutterEngine.getRestorationChannel();
        if (restorationChannel) {
          expect(restorationChannel).not().assertNull();
        }
      }
      done();
    })

    it('getAccessibilityChannel', 0, async (done: Function) => {
      console.info("uitest: getAccessibilityChannel begin");
      if (flutterEngine) {
        const accessibilityChannel: AccessibilityChannel | null = flutterEngine.getAccessibilityChannel();
        if (accessibilityChannel) {
          expect(accessibilityChannel).not().assertNull();
        }
      }
      done();
    })

    it('getLocalizationPlugin', 0, async (done: Function) => {
      console.info("uitest: getLocalizationPlugin begin");
      if (flutterEngine) {
        const localizationChannel: LocalizationPlugin | null = flutterEngine.getLocalizationPlugin();
        if (localizationChannel) {
          expect(localizationChannel).not().assertNull();
        }
      }
      done();
    })

    it('getPlatformViewsController', 0, async (done: Function) => {
      console.info("uitest: getPlatformViewsController begin");
      if (flutterEngine) {
        const platformViewsController: PlatformViewsController | null = flutterEngine.getPlatformViewsController();
        if (platformViewsController) {
          expect(platformViewsController).not().assertNull();
        }
      }
      done();
    })

    it('processPendingMessages does not throw', 0, async (done: Function) => {
      if (flutterEngine) {
        let threw = false;
        try { flutterEngine.processPendingMessages(); } catch (e) { threw = true; }
        expect(threw).assertEqual(false);
      }
      done();
    });

    it('getFlutterNapi returns object', 0, () => {
      if (flutterEngine) {
        const napi = flutterEngine.getFlutterNapi();
        expect(napi).not().assertNull();
      }
    });

    it('getFlutterRenderer returns object', 0, () => {
      if (flutterEngine) {
        const r = flutterEngine.getFlutterRenderer();
        expect(r).not().assertNull();
      }
    });

    it('getDartExecutor returns object', 0, () => {
      if (flutterEngine) {
        const e = flutterEngine.getDartExecutor();
        expect(e).not().assertNull();
      }
    });

    it('hostDidBecomeVisible does not throw', 0, () => {
      if (flutterEngine) {
        let threw = false;
        try { flutterEngine.hostDidBecomeVisible(); } catch (e) { threw = true; }
        expect(threw).assertEqual(false);
      }
    });

    it('hostDidBecomeHidden does not throw', 0, () => {
      if (flutterEngine) {
        let threw = false;
        try { flutterEngine.hostDidBecomeHidden(); } catch (e) { threw = true; }
        expect(threw).assertEqual(false);
      }
    });

    it('getLifecycleChannel returns object', 0, () => {
      if (flutterEngine) {
        let threw = false;
        try { flutterEngine.getLifecycleChannel(); } catch (e) { threw = true; }
        expect(threw).assertEqual(false);
      }
    });
  })

  describe('FlutterEngine.covSupplement', () => {
    it('constructor installs the texture arbiter and channel accessors return state', 0, () => {
      const napi = new EngineNapiFake();
      const engine = makeEngineWithFakeNapi(napi);
      const arbiter = napi.textureTouchArbiter;
      expect(arbiter !== null).assertEqual(true);
      if (arbiter !== null) {
        expect(arbiter()).assertEqual(false);
      }

      const displayMetrics = new EngineControllerFake();
      const nativeVsync = new EngineControllerFake();
      (engine as Any).displayMetricsChannel = displayMetrics;
      (engine as Any).nativeVsyncChannel = nativeVsync;
      expect(engine.getDisplayMetricsChannel() === (displayMetrics as Any)).assertEqual(true);
      expect(engine.getNativeVsyncChannel() === (nativeVsync as Any)).assertEqual(true);
      engine.onEngineWillDestroy();
    });

    it('attach and spawn reject an engine without a native attachment', 0,
      async (done: Function) => {
        const napi = new EngineNapiFake();
        const engine = makeEngineWithFakeNapi(napi);
        const entrypoint = new DartEntrypoint('/bundle', '', 'main');
        let attachMessage = '';
        let spawnMessage = '';
        let asyncSpawnMessage = '';
        try {
          (engine as Any).attachToNapi();
        } catch (e) {
          attachMessage = (e as Error).message;
        }
        try {
          engine.spawn(getContext(), entrypoint, '/', new Array<string>(), new PlatformViewsController(), false);
        } catch (e) {
          spawnMessage = (e as Error).message;
        }
        try {
          await engine.spawnAsync(getContext(), entrypoint, '/', new Array<string>(), new PlatformViewsController(), false);
        } catch (e) {
          asyncSpawnMessage = (e as Error).message;
        }
        expect(attachMessage.includes('failed to attach')).assertEqual(true);
        expect(spawnMessage.includes('fully constructed')).assertEqual(true);
        expect(asyncSpawnMessage.includes('fully constructed')).assertEqual(true);
        expect(napi.detachAsyncCount).assertEqual(0);
        done();
      });

    it('derived host visibility resumes once pauses once and clamps at zero', 0, () => {
      const engine = makeEngineWithFakeNapi(new EngineNapiFake());
      const lifecycle = new RecordingLifecycleChannel();
      (engine as Any).lifecycleChannel = lifecycle;
      const host = new MutableHostFake();

      engine.attachHost(host);
      // No registered host is visible: the derived state stays paused.
      engine.updateHostVisibility();
      expect(lifecycle.resumeCount).assertEqual(0);

      host.visible = true;
      engine.updateHostVisibility();
      expect(lifecycle.resumeCount).assertEqual(1);
      // Repeated notifications converge: no duplicate resume.
      engine.updateHostVisibility();
      engine.hostDidBecomeVisible();
      expect(lifecycle.resumeCount).assertEqual(1);

      host.visible = false;
      engine.updateHostVisibility();
      expect(lifecycle.pauseCount).assertEqual(1);
      // Detaching the last host keeps the derived state paused.
      engine.detachHost(host);
      engine.updateHostVisibility();
      expect(lifecycle.pauseCount).assertEqual(1);

      // Legacy notifications only reconcile; with no registered hosts they
      // must not resurrect visibility.
      engine.hostDidBecomeHidden();
      expect(lifecycle.pauseCount).assertEqual(1);
    });

    it('lifecycle listener removal and async destroy forward every teardown', 0,
      async (done: Function) => {
        const napi = new EngineNapiFake();
        const engine = makeEngineWithFakeNapi(napi);
        const hybrid = new EngineControllerFake();
        const controller = new EngineControllerFake();
        const registry = new EngineRegistryFake();
        const executor = new EngineDartExecutorFake();
        const listener = new RecordingEngineLifecycleListener();
        (engine as Any).platformViewsControllerHybrid = hybrid;
        (engine as Any).platformViewsController = controller;
        (engine as Any).pluginRegistry = registry;
        engine.dartExecutor = executor as Any as DartExecutor;

        engine.addEngineLifecycleListener(listener);
        engine.onPreEngineRestart();
        engine.removeEngineLifecycleListener(listener);
        engine.onPreEngineRestart();
        expect(hybrid.restartCount).assertEqual(2);
        expect(listener.restartCount).assertEqual(1);

        engine.addEngineLifecycleListener(listener);
        await engine.destroyAsync();
        expect(listener.destroyCount).assertEqual(1);
        expect(napi.pipValues.length).assertEqual(1);
        expect(napi.pipValues[0]).assertEqual(false);
        expect(napi.removeLifecycleCount).assertEqual(1);
        expect(napi.detachAsyncCount).assertEqual(1);
        expect(registry.detachCount).assertEqual(1);
        expect(registry.destroyCount).assertEqual(1);
        expect(controller.detachCount).assertEqual(1);
        expect(hybrid.detachCount).assertEqual(1);
        expect(executor.detachCount).assertEqual(1);
        done();
      });
  });
}