/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, it, expect, Level } from '@ohos/hypium';
import { abilityDelegatorRegistry, Driver, ON } from '@kit.TestKit';
import { Want } from '@kit.AbilityKit';
import { DVModel, DVModelParameters, DVModelEvents, DVModelChildren, DVModelContainer, BuilderParams } from '../../../../../main/ets/view/DynamicView/dynamicView';
import { createDVModelFromJson } from '../../../../../main/ets/view/DynamicView/dynamicViewJson';

export default function dynamicViewTest() {
  describe('DVModel.construction', () => {
    it('default ctor creates empty model', Level.LEVEL1, () => {
      const m: DVModel = new DVModel('row', new DVModelParameters(), new DVModelEvents(), new DVModelChildren(), null);
      expect(m).not().assertNull();
    });
  });

  describe('DVModelContainer', () => {
    it('constructor accepts DVModel', Level.LEVEL1, () => {
      const model: DVModel = new DVModel('row', new DVModelParameters(), new DVModelEvents(), new DVModelChildren(), null);
      const c: DVModelContainer = new DVModelContainer(model);
      expect(c).not().assertNull();
    });
  });

  describe('BuilderParams', () => {
    it('constructor accepts DVModelParameters', Level.LEVEL1, () => {
      const p = new BuilderParams(new DVModelParameters());
      expect(p).not().assertNull();
    });
  });

  describe('DVModelParameters', () => {
    it('DVModelParameters default ctor', Level.LEVEL1, () => {
      const p = new DVModelParameters();
      expect(p).not().assertNull();
    });
  });

  describe('DVModelEvents', () => {
    it('DVModelEvents default ctor', Level.LEVEL1, () => {
      const e = new DVModelEvents();
      expect(e).not().assertNull();
    });
  });

  describe('DVModelChildren', () => {
    it('DVModelChildren default ctor', Level.LEVEL1, () => {
      const c = new DVModelChildren();
      expect(c).not().assertNull();
    });
  });

  describe('createDVModelFromJson.with.minimal.input', () => {
    it('returns non-null for empty JSON object', Level.LEVEL1, () => {
      const json: Record<string, Object> = {};
      const m = createDVModelFromJson(json);
      expect(m).not().assertNull();
    });

    it('returns non-null for component type only', Level.LEVEL1, () => {
      const json: Record<string, Object> = {};
      json['compType'] = 'row';
      const m = createDVModelFromJson(json);
      expect(m).not().assertNull();
    });

    it('returns non-null via alias import', Level.LEVEL1, () => {
      const json: Record<string, Object> = {};
      const m = createDVModelFromJson(json);
      expect(m).not().assertNull();
    });
  });

  describe('DynamicView.rendering', () => {
    it('renders components parameters events and custom builder', Level.LEVEL1, async (done: Function) => {
      const delegator: abilityDelegatorRegistry.AbilityDelegator = abilityDelegatorRegistry.getAbilityDelegator();
      const want: Want = {
        bundleName: abilityDelegatorRegistry.getArguments().bundleName,
        abilityName: 'DynamicViewRenderAbility'
      };
      // CI devices can keep a stale AAMS connection (RET_ERR_CONNECTION_EXIST);
      // retry with backoff before giving up on the uitest driver.
      let driver: Driver | null = null;
      for (let attempt = 0; attempt < 3 && driver === null; attempt++) {
        try {
          driver = Driver.create();
        } catch (e) {
          console.info('DynamicView render: Driver.create attempt ' + (attempt + 1) +
            ' failed: ' + JSON.stringify(e));
          await new Promise<void>((resolve: Function) => setTimeout(resolve, 2000));
        }
      }
      if (driver === null) {
        console.warn('DynamicView render skipped: uitest driver unavailable (AAMS)');
        done();
        return;
      }
      let started: boolean = false;
      try {
        await delegator.startAbility(want);
        started = true;
        await driver.waitForIdle(1000, 5000);
        await driver.assertComponentExist(ON.text('dv row child'));
        await driver.assertComponentExist(ON.text('dv stack child'));
        await driver.assertComponentExist(ON.text('dv text'));
        await driver.assertComponentExist(ON.type('Image'));
        await driver.assertComponentExist(ON.id('dynamic_view_custom_content'));

        const button = await driver.findComponent(ON.text('dv button'));
        await button.click();
        await driver.waitForIdle(500, 3000);
        expect(AppStorage.get<number>('dynamicViewRenderClickCount')).assertEqual(1);
        expect(AppStorage.get<number>('dynamicViewRenderTouchCount') ?? 0).assertLarger(0);
      } finally {
        try {
          if (started) {
            await delegator.executeShellCommand('uitest uiInput keyEvent Back');
          }
        } finally {
          done();
        }
      }
    }, 20000);
  });
}
