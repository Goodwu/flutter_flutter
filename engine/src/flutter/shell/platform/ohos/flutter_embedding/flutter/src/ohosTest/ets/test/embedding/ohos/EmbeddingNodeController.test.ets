/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, it, expect, Level } from '@ohos/hypium';
import { deviceInfo } from '@kit.BasicServicesKit';
import Any from '../../../../../main/ets/plugin/common/Any';
import PlatformView, { Params } from '../../../../../main/ets/plugin/platform/PlatformView';
import { CustomTouchEvent, CustomTouchObject } from '../../../../../main/ets/plugin/platform/CustomTouchEvent';
import { EmbeddingNodeController } from '../../../../../main/ets/embedding/ohos/EmbeddingNodeController';

class FakePlatformView extends PlatformView {
  getType(): string {
    return 'fake';
  }
  getView(): WrappedBuilder<[Params]> {
    return new WrappedBuilder<[Params]>((_params: Params): void => {});
  }
  onInactive(): void {}
  onActive(): void {}
  getPlatformViewVisibleAreaEventOptions(): Any {
    return null;
  }
  dispose(): void {}
}

class FakePlatformViewEnable extends PlatformView {
  enableFlag: boolean;
  inactiveCount: number = 0;
  activeCount: number = 0;
  optionsCount: number = 0;

  constructor(enable: boolean) {
    super();
    this.enableFlag = enable;
  }
  getType(): string {
    return 'fake';
  }
  getView(): WrappedBuilder<[Params]> {
    return new WrappedBuilder<[Params]>((_params: Params): void => {});
  }
  onInactive(): void {
    this.inactiveCount++;
  }
  onActive(): void {
    this.activeCount++;
  }
  getPlatformViewVisibleAreaEventOptions(): Any {
    this.optionsCount++;
    if (this.enableFlag) {
      return {
        enable: true,
        ratios: [0.5],
        expectedUpdateInterval: 100,
        onInactiveThreshold: 0.4,
        onActiveThreshold: 0.6,
      };
    } else {
      return {
        enable: false,
        ratios: [0.5],
        expectedUpdateInterval: 100,
        onInactiveThreshold: 0.4,
        onActiveThreshold: 0.6,
      };
    }
  }
  dispose(): void {}
}

type VisibleAreaCallback = (isExpanding: boolean, currentRatio: number) => void;

interface VisibleAreaOptionsRecord {
  ratios: Array<number>;
  expectedUpdateInterval: number;
}

interface MouseEventData {
  x: number;
  y: number;
  windowX: number;
  windowY: number;
  displayX: number;
  displayY: number;
  screenX: number;
  screenY: number;
}

class FakeVisibleAreaCommonEvent {
  ratios: Array<number> = new Array<number>();
  expectedUpdateInterval: number = -1;
  registrationCount: number = 0;
  callback: VisibleAreaCallback | null = null;

  setOnVisibleAreaApproximateChange(options: VisibleAreaOptionsRecord, callback: VisibleAreaCallback): void {
    this.registrationCount++;
    this.ratios = options.ratios;
    this.expectedUpdateInterval = options.expectedUpdateInterval;
    this.callback = callback;
  }

  emit(isExpanding: boolean, currentRatio: number): void {
    this.callback?.(isExpanding, currentRatio);
  }
}

class FakeFrameNode {
  commonEvent: FakeVisibleAreaCommonEvent = new FakeVisibleAreaCommonEvent();
}

class FakeBuilderNode {
  frameNode: FakeFrameNode = new FakeFrameNode();
  strategyEvents: Array<Any> = new Array<Any>();
  strategies: Array<Any> = new Array<Any>();
  inputEvents: Array<Any> = new Array<Any>();
  touchEvents: Array<TouchEvent> = new Array<TouchEvent>();
  strategyResult: boolean = true;
  legacyTouchResult: boolean = false;

  getFrameNode(): FakeFrameNode {
    return this.frameNode;
  }

  postInputEventWithStrategy(event: Any, strategy: Any): boolean {
    this.strategyEvents.push(event);
    this.strategies.push(strategy);
    return this.strategyResult;
  }

  postInputEvent(event: Any): void {
    this.inputEvents.push(event);
  }

  postTouchEvent(event: TouchEvent): boolean {
    this.touchEvents.push(event);
    return this.legacyTouchResult;
  }
}

class LegacyBuilderNode {
  inputEvents: Array<Any> = new Array<Any>();
  touchEvents: Array<TouchEvent> = new Array<TouchEvent>();
  touchResult: boolean = false;

  postInputEvent(event: Any): void {
    this.inputEvents.push(event);
  }

  postTouchEvent(event: TouchEvent): boolean {
    this.touchEvents.push(event);
    return this.touchResult;
  }
}

function makeMouseEvent(): MouseEventData {
  return {
    x: 11,
    y: 22,
    windowX: 311,
    windowY: 322,
    displayX: 411,
    displayY: 422,
    screenX: 511,
    screenY: 522,
  };
}

function makeTouch(id: number, x: number, y: number): CustomTouchObject {
  return new CustomTouchObject(TouchType.Move, id, x + 100, y + 100,
    x + 200, y + 200, x + 300, y + 300, x, y);
}

function makeTouchEvent(changedTouches: Array<CustomTouchObject>,
  touches: Array<CustomTouchObject>): CustomTouchEvent {
  return new CustomTouchEvent(TouchType.Move, touches, changedTouches, 123456,
    SourceType.TouchScreen, 0.75, 0.25, -0.5, SourceTool.Finger);
}

export default function embeddingNodeControllerTest() {
  describe('EmbeddingNodeController.constructor', () => {
    it('constructs with default state', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      expect(ctl).not().assertNull();
    });
  });

  describe('EmbeddingNodeController.getEmbedId', () => {
    it('returns empty string for fresh controller', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      expect(ctl.getEmbedId()).assertEqual('');
    });
  });

  describe('EmbeddingNodeController.getBuilderNode', () => {
    it('returns null for fresh controller (no builder yet)', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      expect(ctl.getBuilderNode()).assertEqual(null);
    });
  });

  describe('EmbeddingNodeController.setBuilderNode', () => {
    it('stores null and getBuilderNode returns null', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      ctl.setBuilderNode(null);
      expect(ctl.getBuilderNode()).assertEqual(null);
    });
  });

  describe('EmbeddingNodeController.setRenderOption', () => {
    it('does not throw with valid platform view', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const pv: FakePlatformView = new FakePlatformView();
      let threw = false;
      try {
        ctl.setRenderOption(pv, 'surface-1', 0, 0);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('does not throw with different render types', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const pv: FakePlatformView = new FakePlatformView();
      let threw = false;
      try {
        ctl.setRenderOption(pv, 'surf-A', 1, 0);
        ctl.setRenderOption(pv, 'surf-B', 2, 1);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.setDestroy', () => {
    it('does not throw when setting destroy=true (no builder)', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.setDestroy(true);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('does not throw when setting destroy=false', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.setDestroy(false);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('does not throw when toggling destroy multiple times', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.setDestroy(true);
        ctl.setDestroy(false);
        ctl.setDestroy(true);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.updateNode', () => {
    it('does not throw when builder is null on updateNode', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.updateNode({} as Any);
      } catch (e) {
        threw = true;
      }
      // updateNode is `this.builderNode?.update(arg)` - safe with null builder
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.notifyPlatformViewInvisible', () => {
    it('does not throw when platformView is undefined on notifyInvisible', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.notifyPlatformViewInvisible();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('does not call onInactive when enable is false', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(false);
      ctl.setRenderOption(pv, 'surf-npi', 0, 0);
      ctl.setPlatformViewVisibleAreaEventCallback();
      let threw = false;
      try {
        ctl.notifyPlatformViewInvisible();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      expect(pv.optionsCount).assertEqual(1);
      expect(pv.inactiveCount).assertEqual(0);
    });
  });

  describe('EmbeddingNodeController.disposeFrameNode', () => {
    it('does not throw when builder is null on disposeFrameNode', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.disposeFrameNode();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.setPlatformViewVisibleAreaEventCallback', () => {
    it('does not throw when platformView is undefined on setCallback', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.setPlatformViewVisibleAreaEventCallback();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });

    it('returns early when getPlatformViewVisibleAreaEventOptions returns null', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const pv: FakePlatformView = new FakePlatformView();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(pv, 'surface-1', 0, 0);
      let threw = false;
      try {
        ctl.setPlatformViewVisibleAreaEventCallback();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      expect(builder.frameNode.commonEvent.registrationCount).assertEqual(0);
    });

    it('returns early when enable is false', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(false);
      const builder: FakeBuilderNode = new FakeBuilderNode();
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(pv, 'surf-2', 0, 0);
      let threw = false;
      try {
        ctl.setPlatformViewVisibleAreaEventCallback();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      expect(pv.optionsCount).assertEqual(1);
      expect(builder.frameNode.commonEvent.registrationCount).assertEqual(0);
    });

    it('runs full callback when enable is true (exercises inner branches)', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(true);
      ctl.setRenderOption(pv, 'surf-3', 0, 0);
      let threw = false;
      try {
        ctl.setPlatformViewVisibleAreaEventCallback();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.postMouseEvent', () => {
    it('does not throw with undefined builder', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      let threw = false;
      try {
        ctl.postMouseEvent({} as Any);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.postEvent', () => {
    it('returns false when event is undefined', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const result: boolean = ctl.postEvent(undefined);
      expect(result).assertEqual(false);
    });

    it('does not throw with minimal event object', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      interface Ev { changedTouches: Array<Any>; touches: Array<Any>; }
      const ev: Ev = { changedTouches: new Array<Any>(), touches: new Array<Any>() };
      let threw = false;
      try {
        ctl.postEvent(ev as Any);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('EmbeddingNodeController.visibleAreaRecorder', () => {
    it('registers exact visible area options', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(true);
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(pv, 'visible-surface', 1, Direction.Ltr);

      ctl.setPlatformViewVisibleAreaEventCallback();

      const common: FakeVisibleAreaCommonEvent = builder.frameNode.commonEvent;
      expect(pv.optionsCount).assertEqual(1);
      expect(common.registrationCount).assertEqual(1);
      expect(common.ratios.length).assertEqual(1);
      expect(common.ratios[0]).assertEqual(0.5);
      expect(common.expectedUpdateInterval).assertEqual(100);
      expect(common.callback !== null).assertEqual(true);
    });

    it('fires inactive at and below threshold only while shrinking', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(true);
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(pv, 'inactive-surface', 1, Direction.Ltr);
      ctl.setPlatformViewVisibleAreaEventCallback();
      const common: FakeVisibleAreaCommonEvent = builder.frameNode.commonEvent;

      common.emit(false, 0.4);
      common.emit(false, 0.2);
      common.emit(false, 0.4001);
      common.emit(true, 0.1);

      expect(pv.inactiveCount).assertEqual(2);
      expect(pv.activeCount).assertEqual(0);
    });

    it('fires active at and above threshold only while expanding', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(true);
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(pv, 'active-surface', 1, Direction.Ltr);
      ctl.setPlatformViewVisibleAreaEventCallback();
      const common: FakeVisibleAreaCommonEvent = builder.frameNode.commonEvent;

      common.emit(true, 0.6);
      common.emit(true, 0.8);
      common.emit(true, 0.599);
      common.emit(false, 1.0);

      expect(pv.activeCount).assertEqual(2);
      expect(pv.inactiveCount).assertEqual(0);
    });

    it('notify invisible invokes inactive after enabled registration', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      const pv: FakePlatformViewEnable = new FakePlatformViewEnable(true);
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(pv, 'notify-surface', 1, Direction.Ltr);
      ctl.setPlatformViewVisibleAreaEventCallback();

      ctl.notifyPlatformViewInvisible();
      ctl.notifyPlatformViewInvisible();

      expect(pv.inactiveCount).assertEqual(2);
      expect(pv.activeCount).assertEqual(0);
    });

    it('undefined render option skips callback registration', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      ctl.setBuilderNode(builder as Any);
      let threw: boolean = false;

      try {
        ctl.setRenderOption(undefined as Any, 'undefined-surface', 1, Direction.Rtl);
        ctl.setPlatformViewVisibleAreaEventCallback();
        ctl.notifyPlatformViewInvisible();
      } catch (e) {
        threw = true;
      }

      expect(threw).assertEqual(false);
      expect(builder.frameNode.commonEvent.registrationCount).assertEqual(0);
      expect(ctl.getBuilderNode()).assertEqual(builder as Any);
    });
  });

  describe('EmbeddingNodeController.inputStrategyRecorder', () => {
    it('postMouseEvent aligns window and selects API strategy', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      const event: MouseEventData = makeMouseEvent();
      ctl.setBuilderNode(builder as Any);

      ctl.postMouseEvent(event as Any);

      expect(event.windowX).assertEqual(11);
      expect(event.windowY).assertEqual(22);
      expect(event.displayX).assertEqual(411);
      expect(event.displayY).assertEqual(422);
      expect(event.screenX).assertEqual(511);
      expect(event.screenY).assertEqual(522);
      if (deviceInfo.sdkApiVersion >= 24) {
        expect(builder.strategyEvents.length).assertEqual(1);
        expect(builder.strategyEvents[0]).assertEqual(event as Any);
        expect(builder.strategies[0]).assertEqual(CompetitionStrategy.DEFAULT);
        expect(builder.inputEvents.length).assertEqual(0);
      } else {
        expect(builder.strategyEvents.length).assertEqual(0);
        expect(builder.inputEvents.length).assertEqual(1);
        expect(builder.inputEvents[0]).assertEqual(event as Any);
      }
    });

    it('postMouseEvent falls back when strategy method is absent', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: LegacyBuilderNode = new LegacyBuilderNode();
      const event: MouseEventData = makeMouseEvent();
      ctl.setBuilderNode(builder as Any);

      ctl.postMouseEvent(event as Any);

      expect(builder.inputEvents.length).assertEqual(1);
      expect(builder.inputEvents[0]).assertEqual(event as Any);
      expect(builder.touchEvents.length).assertEqual(0);
      expect(event.windowX).assertEqual(11);
      expect(event.windowY).assertEqual(22);
    });

    it('postEvent strategy success aligns all touch windows', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      const changed: CustomTouchObject = makeTouch(7, 10, 20);
      const active: CustomTouchObject = makeTouch(8, 30, 40);
      const event: CustomTouchEvent = makeTouchEvent([changed], [active]);
      ctl.setBuilderNode(builder as Any);

      const result: boolean = ctl.postEvent(event, true);

      if (deviceInfo.sdkApiVersion >= 24) {
        expect(result).assertEqual(true);
        expect(builder.strategyEvents.length).assertEqual(1);
        expect(builder.strategyEvents[0]).assertEqual(event);
        expect(builder.strategies[0]).assertEqual(CompetitionStrategy.DEFAULT);
        expect(builder.touchEvents.length).assertEqual(0);
        expect(changed.windowX).assertEqual(10);
        expect(changed.windowY).assertEqual(20);
        expect(active.windowX).assertEqual(30);
        expect(active.windowY).assertEqual(40);
      } else {
        expect(result).assertEqual(false);
        expect(builder.strategyEvents.length).assertEqual(0);
        expect(builder.touchEvents.length).assertEqual(1);
        expect(changed.windowX).assertEqual(210);
        expect(changed.windowY).assertEqual(220);
        expect(active.windowX).assertEqual(230);
        expect(active.windowY).assertEqual(240);
      }
      expect(changed.displayX).assertEqual(110);
      expect(changed.displayY).assertEqual(120);
      expect(changed.screenX).assertEqual(310);
      expect(changed.screenY).assertEqual(320);
      expect(active.displayX).assertEqual(130);
      expect(active.displayY).assertEqual(140);
      expect(active.screenX).assertEqual(330);
      expect(active.screenY).assertEqual(340);
    });

    it('postEvent strategy rejection falls back to touch posting', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: FakeBuilderNode = new FakeBuilderNode();
      builder.strategyResult = false;
      builder.legacyTouchResult = true;
      const changed: CustomTouchObject = makeTouch(9, 50, 60);
      const event: CustomTouchEvent = makeTouchEvent([changed], new Array<CustomTouchObject>());
      ctl.setBuilderNode(builder as Any);

      const result: boolean = ctl.postEvent(event, true);

      expect(result).assertEqual(true);
      expect(builder.touchEvents.length).assertEqual(1);
      expect(builder.touchEvents[0]).assertEqual(event);
      if (deviceInfo.sdkApiVersion >= 24) {
        expect(builder.strategyEvents.length).assertEqual(1);
        expect(changed.windowX).assertEqual(50);
        expect(changed.windowY).assertEqual(60);
      } else {
        expect(builder.strategyEvents.length).assertEqual(0);
        expect(changed.windowX).assertEqual(250);
        expect(changed.windowY).assertEqual(260);
      }
    });

    it('postEvent without strategy uses legacy touch posting', Level.LEVEL1, () => {
      const ctl: EmbeddingNodeController = new EmbeddingNodeController();
      const builder: LegacyBuilderNode = new LegacyBuilderNode();
      const changed: CustomTouchObject = makeTouch(10, 70, 80);
      const event: CustomTouchEvent = makeTouchEvent([changed], [changed]);
      ctl.setBuilderNode(builder as Any);

      const result: boolean = ctl.postEvent(event, true);

      expect(result).assertEqual(false);
      expect(builder.touchEvents.length).assertEqual(1);
      expect(builder.touchEvents[0]).assertEqual(event);
      expect(builder.inputEvents.length).assertEqual(0);
      expect(changed.windowX).assertEqual(270);
      expect(changed.windowY).assertEqual(280);
    });
  });

  describe('EmbeddingNodeController.covSupplement', () => {
    it('visible area callback tolerates a released platform view', Level.LEVEL1, () => {
      const ctl = new EmbeddingNodeController();
      const builder = new FakeBuilderNode();
      const view = new FakePlatformViewEnable(true);
      ctl.setBuilderNode(builder as Any);
      ctl.setRenderOption(view, 'released-surface', 1, Direction.Ltr);
      ctl.setPlatformViewVisibleAreaEventCallback();
      (ctl as Any).platformView = undefined;

      builder.frameNode.commonEvent.emit(false, 0.1);

      expect(view.inactiveCount).assertEqual(0);
      expect(view.activeCount).assertEqual(0);
    });

    it('touch alignment rewrites only window coordinates for every touch', Level.LEVEL1, () => {
      const ctl = new EmbeddingNodeController();
      const changed = makeTouch(21, 12, 34);
      const active = makeTouch(22, 56, 78);
      const event = makeTouchEvent([changed], [active]);

      (ctl as Any).alignWindowToLocalForHitTest(event);

      expect(changed.windowX).assertEqual(12);
      expect(changed.windowY).assertEqual(34);
      expect(active.windowX).assertEqual(56);
      expect(active.windowY).assertEqual(78);
      expect(changed.displayX).assertEqual(112);
      expect(changed.screenX).assertEqual(312);
      expect(active.displayX).assertEqual(156);
      expect(active.screenX).assertEqual(356);
    });

    it('postAxisEvent aligns coordinates and uses the available input strategy', Level.LEVEL1, () => {
      const ctl = new EmbeddingNodeController();
      const builder = new FakeBuilderNode();
      const event = makeMouseEvent();
      ctl.setBuilderNode(builder as Any);

      ctl.postAxisEvent(event as Any);

      expect(event.windowX).assertEqual(11);
      expect(event.windowY).assertEqual(22);
      expect(event.displayX).assertEqual(411);
      expect(event.screenX).assertEqual(511);
      if (deviceInfo.sdkApiVersion >= 24) {
        expect(builder.strategyEvents.length).assertEqual(1);
        expect(builder.strategyEvents[0]).assertEqual(event as Any);
        expect(builder.inputEvents.length).assertEqual(0);
      } else {
        expect(builder.strategyEvents.length).assertEqual(0);
        expect(builder.inputEvents.length).assertEqual(1);
        expect(builder.inputEvents[0]).assertEqual(event as Any);
      }
    });
  });
}
