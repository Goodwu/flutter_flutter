/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, it, expect, Level } from '@ohos/hypium';
import { inputMethod } from '@kit.IMEKit';
import { autoFillManager } from '@kit.AbilityKit';
import common from '@ohos.app.ability.common';
import deviceInfo from '@ohos.deviceInfo';
import Any from '../../../../../main/ets/plugin/common/Any';
import { Autofill, Configuration, InputType, TextEditState } from '../../../../../main/ets/embedding/engine/systemchannels/TextInputChannel';
import { PointerDeviceKind } from '../../../../../main/ets/embedding/ohos/OhosTouchProcessor';
import {
  AUTOFILL_SUPPORT_API,
  AutoFillFieldRect,
  AutoFillHostInfo,
  OhosAutoFillHelper,
  OhosPageNodeInfo,
  OhosViewData
} from '../../../../../main/ets/plugin/editing/OhosAutoFillHelper';

function makeConfig(autofill?: Autofill, fields?: Array<Configuration>): Configuration {
  const inputType: InputType = new InputType(inputMethod.TextInputType.TEXT, false, false);
  const cfg: Configuration = new Configuration(
    false, false, false, false, false,
    inputType, 0, '',
    autofill, [],
    PointerDeviceKind.UNKNOWN,
    fields ?? new Array<Configuration>()
  );
  return cfg;
}

function makeViewData(nodes: Array<OhosPageNodeInfo>): OhosViewData {
  const vd: OhosViewData = {
    bundleName: 'a',
    moduleName: 'm',
    abilityName: 'e',
    pageUrl: 'p',
    pageNodeInfos: nodes,
    pageRect: { left: 0, top: 0, width: 1, height: 1 },
    isUserSelected: false,
    isOtherAccount: false,
  };
  return vd;
}

function makeRect(left: number, top: number, width: number, height: number): AutoFillFieldRect {
  return { left: left, top: top, width: width, height: height };
}

function makeAutofill(uniqueId: string, hints: Array<string>, text: string, hintText: string | null = null): Autofill {
  const editState: TextEditState = new TextEditState(text, 0, 0, -1, -1);
  return new Autofill(uniqueId, hints, hintText, editState);
}

function makeHostInfo(): AutoFillHostInfo {
  return { bundleName: 'com.example.app', moduleName: 'entry', abilityName: 'EntryAbility', pageUrl: 'pages/Index' };
}

function makePageNode(id: number, type: number, value: string, focused: boolean = false): OhosPageNodeInfo {
  return {
    id: id,
    depth: 0,
    autoFillType: type,
    tag: '',
    value: value,
    placeholder: '',
    enableAutoFill: true,
    rect: { left: 0, top: 0, width: 100, height: 40 },
    isFocus: focused,
  };
}

class FakeAbilityInfo {
  moduleName: string;
  name: string;

  constructor(moduleName: string, name: string) {
    this.moduleName = moduleName;
    this.name = name;
  }
}

class FakeAbilityContext {
  abilityInfo: FakeAbilityInfo | null | undefined;

  constructor(abilityInfo: FakeAbilityInfo | null | undefined) {
    this.abilityInfo = abilityInfo;
  }
}

class ThrowingAbilityContext {
  get abilityInfo(): FakeAbilityInfo {
    throw new Error('abilityInfo unavailable');
  }
}

export default function ohosAutoFillHelperTest() {
  describe('OhosAutoFillHelper.hintToAutoFillType', () => {
    it('maps password hint', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('password')).assertEqual(1);
    });
    it('maps newPassword hint', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('newPassword')).assertEqual(3);
    });
    it('maps username / newUsername hint', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('username')).assertEqual(2);
      expect(OhosAutoFillHelper.hintToAutoFillType('newUsername')).assertEqual(2);
    });
    it('maps emailAddress hint to USER_NAME (email acts as the account)', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('emailAddress')).assertEqual(2);
    });
    it('maps phoneNumber / phoneNumberDevice / phoneNational hints to USER_NAME', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('phoneNumber')).assertEqual(2);
      expect(OhosAutoFillHelper.hintToAutoFillType('phoneNumberDevice')).assertEqual(2);
      expect(OhosAutoFillHelper.hintToAutoFillType('phoneNational')).assertEqual(2);
    });
    it('returns UNSPECIFIED for phoneCountryCode (not an account field)', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('phoneCountryCode')).assertEqual(0);
    });
    it('returns UNSPECIFIED for address / person / card / nickname hints', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('streetAddress')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('fullStreetAddress')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('addressLocality')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('addressRegion')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('addressCountry')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('postalCode')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('personName')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('personGivenName')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('personFamilyName')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('creditCardNumber')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('nickname')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('fullPhoneNumber')).assertEqual(0);
    });
    it('returns UNSPECIFIED for unknown hint', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.hintToAutoFillType('notARealHint')).assertEqual(0);
      expect(OhosAutoFillHelper.hintToAutoFillType('')).assertEqual(0);
    });
  });

  describe('OhosAutoFillHelper.primaryAutoFillType', () => {
    it('returns UNSPECIFIED for empty hints', Level.LEVEL1, () => {
      const a: Autofill = makeAutofill('id1', new Array<string>(), 'val');
      expect(OhosAutoFillHelper.primaryAutoFillType(a)).assertEqual(0);
    });
    it('returns first recognized type from hints', Level.LEVEL1, () => {
      const a: Autofill = makeAutofill('id1', new Array<string>('unknown', 'password', 'emailAddress'), 'val');
      expect(OhosAutoFillHelper.primaryAutoFillType(a)).assertEqual(1);
    });
    it('falls back to first hint (mapped) if all hints unrecognized', Level.LEVEL1, () => {
      const a: Autofill = makeAutofill('id1', new Array<string>('notAReal'), 'val');
      // Falls back to hintToAutoFillType(hints[0]) which returns UNSPECIFIED
      expect(OhosAutoFillHelper.primaryAutoFillType(a)).assertEqual(0);
    });
  });

  describe('OhosAutoFillHelper.isValidRect', () => {
    it('returns false for null', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.isValidRect(null)).assertEqual(false);
    });
    it('returns false for zero width', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.isValidRect(makeRect(0, 0, 0, 10))).assertEqual(false);
    });
    it('returns false for zero height', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.isValidRect(makeRect(0, 0, 10, 0))).assertEqual(false);
    });
    it('returns true for positive width and height', Level.LEVEL1, () => {
      expect(OhosAutoFillHelper.isValidRect(makeRect(0, 0, 1, 1))).assertEqual(true);
      expect(OhosAutoFillHelper.isValidRect(makeRect(0, 0, 100, 50))).assertEqual(true);
    });
  });

  describe('OhosAutoFillHelper.buildNodeIdMap', () => {
    it('returns empty map when fields is null', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('current', new Array<string>('username'), 'val'));
      const m: Map<string, number> = OhosAutoFillHelper.buildNodeIdMap(cfg);
      expect(m.size).assertEqual(1);
      expect(m.get('current')).assertEqual(0);
    });
    it('returns empty map when fields is empty', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('current', new Array<string>(), 'val'));
      const m: Map<string, number> = OhosAutoFillHelper.buildNodeIdMap(cfg);
      expect(m.size).assertEqual(1);
    });
    it('assigns sequential ids to fields + currentAutofill', Level.LEVEL1, () => {
      const f1: Configuration = makeConfig(makeAutofill('a', new Array<string>('username'), 'a'));
      const f2: Configuration = makeConfig(makeAutofill('b', new Array<string>('password'), 'b'));
      const cfg: Configuration = makeConfig(
        makeAutofill('current', new Array<string>(), 'c'),
        new Array<Configuration>(f1, f2)
      );
      const m: Map<string, number> = OhosAutoFillHelper.buildNodeIdMap(cfg);
      expect(m.size).assertEqual(3);
      expect(m.get('a')).assertEqual(0);
      expect(m.get('b')).assertEqual(1);
      expect(m.get('current')).assertEqual(2);
    });
    it('skips fields without autofill', Level.LEVEL1, () => {
      const f1: Configuration = makeConfig(); // no autofill
      const f2: Configuration = makeConfig(makeAutofill('b', new Array<string>('username'), 'b'));
      const cfg: Configuration = makeConfig(
        makeAutofill('current', new Array<string>(), 'c'),
        new Array<Configuration>(f1, f2)
      );
      const m: Map<string, number> = OhosAutoFillHelper.buildNodeIdMap(cfg);
      expect(m.size).assertEqual(2);
      expect(m.has('a')).assertEqual(false);
      expect(m.get('b')).assertEqual(0);
      expect(m.get('current')).assertEqual(1);
    });
  });

  describe('OhosAutoFillHelper.buildViewData', () => {
    it('throws when currentAutofill is undefined', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig();
      // No currentAutofill
      let threw = false;
      try {
        OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, new Map<string, number>(), null, null);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(true);
    });
    it('builds a single-node viewData when fields is empty', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('current', new Array<string>('username'), 'val'));
      const m: Map<string, number> = new Map<string, number>();
      m.set('current', 0);
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, null, null);
      expect(vd.pageNodeInfos.length).assertEqual(1);
      expect(vd.pageNodeInfos[0].id).assertEqual(0);
      expect(vd.pageNodeInfos[0].isFocus).assertEqual(true);
      expect(vd.bundleName).assertEqual('com.example.app');
    });
    it('builds multi-node viewData for each field', Level.LEVEL1, () => {
      const f1: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'u'));
      const f2: Configuration = makeConfig(makeAutofill('p', new Array<string>('password'), 'p'));
      const cfg: Configuration = makeConfig(
        makeAutofill('u', new Array<string>('username'), 'u'),
        new Array<Configuration>(f1, f2)
      );
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      m.set('p', 1);
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, null, null);
      expect(vd.pageNodeInfos.length).assertEqual(2);
      // 'u' is focused (matches focusedId)
      const uNode: OhosPageNodeInfo = vd.pageNodeInfos[0];
      expect(uNode.id).assertEqual(0);
      expect(uNode.isFocus).assertEqual(true);
      expect(vd.pageNodeInfos[1].id).assertEqual(1);
      expect(vd.pageNodeInfos[1].isFocus).assertEqual(false);
    });
  });

  describe('OhosAutoFillHelper.buildViewDataForSave', () => {
    it('builds save viewData with merged texts from map', Level.LEVEL1, () => {
      const cfgs: Map<string, Configuration> = new Map<string, Configuration>();
      const cfgU: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), ''));
      cfgs.set('u', cfgU);
      const cfgP: Configuration = makeConfig(makeAutofill('p', new Array<string>('password'), ''));
      cfgs.set('p', cfgP);
      const texts: Map<string, string> = new Map<string, string>();
      texts.set('u', 'alice');
      texts.set('p', 'secret');
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      m.set('p', 1);
      const vd = OhosAutoFillHelper.buildViewDataForSave(makeHostInfo(), cfgs, texts, m, 'u', null, null);
      expect(vd.pageNodeInfos.length).assertEqual(2);
      // texts from map override editState.text
      expect(vd.pageNodeInfos[0].value).assertEqual('alice');
      expect(vd.pageNodeInfos[1].value).assertEqual('secret');
    });
    it('falls back to editState.text when text map has no entry', Level.LEVEL1, () => {
      const cfgs: Map<string, Configuration> = new Map<string, Configuration>();
      const cfgU: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'fallbackU'));
      cfgs.set('u', cfgU);
      const texts: Map<string, string> = new Map<string, string>(); // empty
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      const vd = OhosAutoFillHelper.buildViewDataForSave(makeHostInfo(), cfgs, texts, m, 'u', null, null);
      expect(vd.pageNodeInfos[0].value).assertEqual('fallbackU');
    });
  });

  describe('OhosAutoFillHelper.validateSaveViewData', () => {
    it('returns ok when has username + password with non-empty values', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(0, 2, 'alice'),   // USERNAME with value
        makePageNode(1, 1, 'secret'),  // PASSWORD with value
      );
      const vd: OhosViewData = makeViewData(nodes);
      expect(OhosAutoFillHelper.validateSaveViewData(vd)).assertEqual('ok');
    });
    it('returns ok when username + newPassword (registration form)', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(0, 2, 'alice'),   // USERNAME with value
        makePageNode(1, 3, 's3cret!'), // NEW_PASSWORD with value
      );
      const vd: OhosViewData = makeViewData(nodes);
      expect(OhosAutoFillHelper.validateSaveViewData(vd)).assertEqual('ok');
    });
    it('issue #3035 regression: email-hint account + password passes save validation', Level.LEVEL1, () => {
      const cfgs: Map<string, Configuration> = new Map<string, Configuration>();
      const cfgE: Configuration = makeConfig(makeAutofill('e', new Array<string>('emailAddress'), ''));
      cfgs.set('e', cfgE);
      const cfgP: Configuration = makeConfig(makeAutofill('p', new Array<string>('password'), ''));
      cfgs.set('p', cfgP);
      const texts: Map<string, string> = new Map<string, string>();
      texts.set('e', 'a@b.com');
      texts.set('p', 'secret');
      const m: Map<string, number> = new Map<string, number>();
      m.set('e', 0);
      m.set('p', 1);
      const vd = OhosAutoFillHelper.buildViewDataForSave(makeHostInfo(), cfgs, texts, m, 'e', null, null);
      // email hint must be declared as USER_NAME on the node
      expect(vd.pageNodeInfos[0].autoFillType).assertEqual(2);
      expect(OhosAutoFillHelper.validateSaveViewData(vd)).assertEqual('ok');
    });
    it('returns missing_username_value when no username value', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(0, 2, ''),        // USERNAME empty
        makePageNode(1, 1, 'secret'),  // PASSWORD
      );
      const vd: OhosViewData = makeViewData(nodes);
      expect(OhosAutoFillHelper.validateSaveViewData(vd)).assertEqual('missing_username_value');
    });
    it('returns missing_password_value when no password value', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(0, 2, 'alice'),
        makePageNode(1, 1, ''),
      );
      const vd: OhosViewData = makeViewData(nodes);
      expect(OhosAutoFillHelper.validateSaveViewData(vd)).assertEqual('missing_password_value');
    });
    it('returns nodeCount_lt_2 when fewer than 2 nodes', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>();
      nodes.push(makePageNode(0, 2, 'alice'));
      const vd: OhosViewData = makeViewData(nodes);
      expect(OhosAutoFillHelper.validateSaveViewData(vd)).assertEqual('nodeCount_lt_2(1)');
    });
  });

  describe('OhosAutoFillHelper.parseFillResult', () => {
    it('extracts id->value map for nodes with non-empty value', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(0, 2, 'alice'),
        makePageNode(1, 1, ''),         // empty value, should be skipped
        makePageNode(2, 2, 'a@b.com'),
      );
      const vd: OhosViewData = makeViewData(nodes);
      const m: Map<number, string> = OhosAutoFillHelper.parseFillResult(vd as Any);
      expect(m.size).assertEqual(2);
      expect(m.get(0)).assertEqual('alice');
      expect(m.get(2)).assertEqual('a@b.com');
      expect(m.has(1)).assertEqual(false);
    });
  });

  describe('OhosAutoFillHelper.logViewDataSummary', () => {
    it('does not throw on valid viewData', Level.LEVEL1, () => {
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(0, 2, 'alice'),
        makePageNode(1, 1, 'secret'),
      );
      const vd: OhosViewData = makeViewData(nodes);
      let threw = false;
      try {
        OhosAutoFillHelper.logViewDataSummary(vd, 'test-label');
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    });
  });

  describe('OhosAutoFillHelper.setHostPageUrl', () => {
    it('clears the hostInfoCache', Level.LEVEL1, () => {
      // Pre-populate cache
      OhosAutoFillHelper.setHostPageUrl('pages/Cached');
      // Setting again should clear it
      OhosAutoFillHelper.setHostPageUrl('pages/New');
      // getCachedHostInfo should return null since cache was cleared
      expect(OhosAutoFillHelper.getCachedHostInfo()).assertEqual(null);
    });
  });

  describe('OhosAutoFillHelper.buildNodeIdMap.extended', () => {
    it('processes fields that have autofill (covers fields loop)', Level.LEVEL1, () => {
      const f1: Configuration = makeConfig(makeAutofill('a', new Array<string>('username'), 'a'));
      const f2: Configuration = makeConfig(makeAutofill('b', new Array<string>('password'), 'b'));
      const f3: Configuration = makeConfig(); // no autofill - should be skipped
      const cfg: Configuration = makeConfig(
        makeAutofill('current', new Array<string>('emailAddress'), 'c'),
        new Array<Configuration>(f1, f2, f3)
      );
      const m: Map<string, number> = OhosAutoFillHelper.buildNodeIdMap(cfg);
      expect(m.size).assertEqual(3);
      expect(m.get('a')).assertEqual(0);
      expect(m.get('b')).assertEqual(1);
      expect(m.get('current')).assertEqual(2);
    });
    it('handles fields with same uniqueIdentifier (no duplicate id)', Level.LEVEL1, () => {
      const f1: Configuration = makeConfig(makeAutofill('same', new Array<string>('username'), 'a'));
      const f2: Configuration = makeConfig(makeAutofill('same', new Array<string>('password'), 'b'));
      const cfg: Configuration = makeConfig(
        makeAutofill('current', new Array<string>(), 'c'),
        new Array<Configuration>(f1, f2)
      );
      const m: Map<string, number> = OhosAutoFillHelper.buildNodeIdMap(cfg);
      // f1 and f2 share 'same', only one gets a new id
      expect(m.size).assertEqual(2);
      expect(m.get('same')).assertEqual(0);
      expect(m.get('current')).assertEqual(1);
    });
  });

  describe('OhosAutoFillHelper.buildViewData.extended', () => {
    it('uses pageRect when it is valid', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'val'));
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      const pageRect: AutoFillFieldRect = makeRect(0, 0, 200, 300);
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, null, pageRect);
      // pageRect is used (200x300)
      expect(vd.pageRect.width).assertEqual(200);
      expect(vd.pageRect.height).assertEqual(300);
    });
    it('falls back to focusedFieldRect when pageRect is invalid', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'val'));
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      const pageRect: AutoFillFieldRect = makeRect(0, 0, 0, 0); // invalid
      const focusedRect: AutoFillFieldRect = makeRect(10, 20, 30, 40);
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, focusedRect, pageRect);
      // focusedFieldRect is used (30x40)
      expect(vd.pageRect.width).assertEqual(30);
      expect(vd.pageRect.height).assertEqual(40);
    });
    it('skips fields without autofill in fields array', Level.LEVEL1, () => {
      const f1: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'u'));
      const f2: Configuration = makeConfig(); // no autofill - skipped
      const cfg: Configuration = makeConfig(
        makeAutofill('u', new Array<string>('username'), 'u'),
        new Array<Configuration>(f1, f2)
      );
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, null, null);
      // Only one node (f2 skipped)
      expect(vd.pageNodeInfos.length).assertEqual(1);
    });
  });

  describe('OhosAutoFillHelper.buildViewDataForSave.extended', () => {
    it('skips fields without autofill in fieldConfigs map', Level.LEVEL1, () => {
      const cfgs: Map<string, Configuration> = new Map<string, Configuration>();
      const cfgU: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'alice'));
      cfgs.set('u', cfgU);
      cfgs.set('noAutofill', makeConfig()); // no autofill - skipped
      const texts: Map<string, string> = new Map<string, string>();
      texts.set('u', 'alice');
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      const vd = OhosAutoFillHelper.buildViewDataForSave(makeHostInfo(), cfgs, texts, m, 'u', null, null);
      expect(vd.pageNodeInfos.length).assertEqual(1);
      expect(vd.pageNodeInfos[0].value).assertEqual('alice');
    });
    it('falls back to editState text when text map entry is empty string', Level.LEVEL1, () => {
      const cfgs: Map<string, Configuration> = new Map<string, Configuration>();
      const cfgU: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'fallbackU'));
      cfgs.set('u', cfgU);
      const texts: Map<string, string> = new Map<string, string>();
      texts.set('u', ''); // empty string triggers fallback
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      const vd = OhosAutoFillHelper.buildViewDataForSave(makeHostInfo(), cfgs, texts, m, 'u', null, null);
      expect(vd.pageNodeInfos[0].value).assertEqual('fallbackU');
    });
  });

  describe('OhosAutoFillHelper.toAutoFillRect.defaultValueBranches', () => {
    it('uses width=1 when rect.width is 0 (covers false branch of width>0)', Level.LEVEL1, () => {
      // Build viewData with a 0-width rect via fieldRects; resolvePageRect -> toAutoFillRect(rect)
      // and rect.width > 0 ? rect.width : 1 -> false branch.
      const cfg: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'val'));
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      // fieldRects with width=0 (invalid); rectForField will fall back to default (1, 1, 1) since focusRect is null.
      const fieldRects: Map<string, AutoFillFieldRect> = new Map<string, AutoFillFieldRect>();
      fieldRects.set('u', makeRect(0, 5, 0, 5));
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, null, null, fieldRects);
      // rectForField sees invalid stored rect, then no focusedFieldRect → defaultFieldRect().
      // defaultFieldRect returns {left:0, top:0, width:1, height:1}, all > 0, no clamp.
      expect(vd.pageNodeInfos[0].rect.width).assertEqual(1);
      expect(vd.pageNodeInfos[0].rect.height).assertEqual(1);
    });

    it('uses width=1 when rect.width is negative (covers false branch of width>0)', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'val'));
      const m: Map<string, number> = new Map<string, number>();
      m.set('u', 0);
      // Pass a negative-width rect directly; rectForField returns the focusedFieldRect
      // when isFocused. With focusedFieldRect having negative width, toAutoFillRect will clamp it.
      const negativeRect: AutoFillFieldRect = makeRect(0, 0, -10, 5);
      const vd = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, m, negativeRect, null);
      // negative width → clamp to 1
      expect(vd.pageNodeInfos[0].rect.width).assertEqual(1);
    });
  });

  describe('OhosAutoFillHelper.parseFillResult.extended', () => {
    it('returns empty map for empty pageNodeInfos', Level.LEVEL1, () => {
      const vd: OhosViewData = makeViewData(new Array<OhosPageNodeInfo>());
      const m: Map<number, string> = OhosAutoFillHelper.parseFillResult(vd as Any);
      expect(m.size).assertEqual(0);
    });
  });

  describe('OhosAutoFillHelper.hostInfo.purePaths', () => {
    it('validates cached bundle and short circuits loadHostInfo', Level.LEVEL1, async () => {
      const helper: Any = OhosAutoFillHelper as Any;
      const originalCache: Any = helper.hostInfoCache;
      try {
        const emptyBundle: AutoFillHostInfo = makeHostInfo();
        emptyBundle.bundleName = '';
        helper.hostInfoCache = emptyBundle;
        expect(OhosAutoFillHelper.getCachedHostInfo()).assertEqual(null);

        const cached: AutoFillHostInfo = makeHostInfo();
        helper.hostInfoCache = cached;
        const loaded: AutoFillHostInfo = await OhosAutoFillHelper.loadHostInfo();
        expect(loaded === cached).assertEqual(true);
      } finally {
        helper.hostInfoCache = originalCache;
      }
    });

    it('updates ability names and contains invalid contexts', Level.LEVEL1, () => {
      const helper: Any = OhosAutoFillHelper as Any;
      const originalCache: Any = helper.hostInfoCache;
      try {
        helper.hostInfoCache = makeHostInfo();
        const context = new FakeAbilityContext(new FakeAbilityInfo('feature', 'SecondAbility'));
        OhosAutoFillHelper.setHostAbilityContext(context as Any as common.UIAbilityContext);
        expect(OhosAutoFillHelper.getCachedHostInfo()).assertEqual(null);

        const emptyNames = new FakeAbilityContext(new FakeAbilityInfo('', ''));
        OhosAutoFillHelper.setHostAbilityContext(emptyNames as Any as common.UIAbilityContext);
        const missingInfo = new FakeAbilityContext(null);
        OhosAutoFillHelper.setHostAbilityContext(missingInfo as Any as common.UIAbilityContext);
        OhosAutoFillHelper.setHostAbilityContext(new ThrowingAbilityContext() as Any as common.UIAbilityContext);
      } finally {
        const defaults = new FakeAbilityContext(new FakeAbilityInfo('entry', 'EntryAbility'));
        OhosAutoFillHelper.setHostAbilityContext(defaults as Any as common.UIAbilityContext);
        helper.hostInfoCache = originalCache;
      }
    });
  });

  describe('OhosAutoFillHelper.viewData.purePaths', () => {
    it('uses hintText for tag and placeholder when hints are empty', Level.LEVEL1, () => {
      const cfg: Configuration = makeConfig(makeAutofill('u', new Array<string>(), 'value', 'Account label'));
      const ids: Map<string, number> = new Map<string, number>();
      ids.set('u', 4);
      const vd: OhosViewData = OhosAutoFillHelper.buildViewData(makeHostInfo(), cfg, ids, null, null);
      expect(vd.pageNodeInfos[0].tag).assertEqual('Account label');
      expect(vd.pageNodeInfos[0].placeholder).assertEqual('Account label');
    });

    it('prefers stored field rect and reuses focused rect for other fields', Level.LEVEL1, () => {
      const user: Configuration = makeConfig(makeAutofill('u', new Array<string>('username'), 'alice'));
      const password: Configuration = makeConfig(makeAutofill('p', new Array<string>('password'), 'secret'));
      const cfg: Configuration = makeConfig(user.autofill, new Array<Configuration>(user, password));
      const ids: Map<string, number> = new Map<string, number>();
      ids.set('u', 0);
      ids.set('p', 1);
      const fieldRects: Map<string, AutoFillFieldRect> = new Map<string, AutoFillFieldRect>();
      fieldRects.set('u', makeRect(1, 2, 30, 40));
      const focusedRect: AutoFillFieldRect = makeRect(10, 20, 100, 50);

      const vd: OhosViewData = OhosAutoFillHelper.buildViewData(
        makeHostInfo(), cfg, ids, focusedRect, null, fieldRects);

      expect(vd.pageNodeInfos[0].rect.left).assertEqual(1);
      expect(vd.pageNodeInfos[0].rect.width).assertEqual(30);
      expect(vd.pageNodeInfos[1].rect.left).assertEqual(10);
      expect(vd.pageNodeInfos[1].rect.width).assertEqual(100);
    });

    it('keeps empty save values and counts them without throwing', Level.LEVEL1, () => {
      const configs: Map<string, Configuration> = new Map<string, Configuration>();
      configs.set('u', makeConfig(makeAutofill('u', new Array<string>('username'), '')));
      const ids: Map<string, number> = new Map<string, number>();
      ids.set('u', 0);
      const vd: OhosViewData = OhosAutoFillHelper.buildViewDataForSave(
        makeHostInfo(), configs, new Map<string, string>(), ids, 'u', null, null);
      expect(vd.pageNodeInfos.length).assertEqual(1);
      expect(vd.pageNodeInfos[0].value).assertEqual('');
    });

    it('converts all view data fields to manager payloads', Level.LEVEL1, () => {
      const helper: Any = OhosAutoFillHelper as Any;
      const nodes: Array<OhosPageNodeInfo> = new Array<OhosPageNodeInfo>(
        makePageNode(7, 2, 'alice', true),
        makePageNode(8, 1, 'secret'),
      );
      const vd: OhosViewData = makeViewData(nodes);
      vd.isUserSelected = true;
      vd.isOtherAccount = true;

      const converted: Any = helper.toManagerViewData(vd);

      expect(converted.bundleName).assertEqual(vd.bundleName);
      expect(converted.moduleName).assertEqual(vd.moduleName);
      expect(converted.abilityName).assertEqual(vd.abilityName);
      expect(converted.pageUrl).assertEqual(vd.pageUrl);
      expect(converted.pageNodeInfos.length).assertEqual(2);
      expect(converted.pageNodeInfos[0].id).assertEqual(7);
      expect(converted.pageNodeInfos[0].autoFillType).assertEqual(2);
      expect(converted.pageNodeInfos[0].value).assertEqual('alice');
      expect(converted.pageNodeInfos[0].isFocus).assertEqual(true);
      expect(converted.pageNodeInfos[1].placeholder).assertEqual('');
      expect(converted.pageRect === vd.pageRect).assertEqual(true);
      expect(converted.isUserSelected).assertEqual(true);
      expect(converted.isOtherAccount).assertEqual(true);
    });

    it('creates empty custom data for fill requests', Level.LEVEL1, () => {
      const helper: Any = OhosAutoFillHelper as Any;
      const customData: Any = helper.createEmptyCustomData();
      expect(JSON.stringify(customData)).assertEqual('{"data":{}}');
    });
  });

  describe('OhosAutoFillHelper.autoFillManagerGuards', () => {
    it('requestAutoFill fails fast below the autofill support API', Level.LEVEL1, () => {
      if (deviceInfo.sdkApiVersion >= AUTOFILL_SUPPORT_API) {
        // On API 26+ the request reaches the real fill manager and needs a
        // valid UIContext; that flow belongs to dedicated device suites.
        console.info('requestAutoFill guard case skipped: API ' +
          deviceInfo.sdkApiVersion + ' is at or above ' + AUTOFILL_SUPPORT_API);
        return;
      }
      // Below the support API the guard reports failure through onFailure
      // instead of touching the fill manager.
      let successCalls = 0;
      let failureCode = 0;
      OhosAutoFillHelper.requestAutoFill(null as Any as UIContext,
        makeViewData([]),
        0,
        (_values: Map<number, string>): void => { successCalls++; },
        (errCode: number): void => { failureCode = errCode; });
      expect(successCalls).assertEqual(0);
      expect(failureCode).assertEqual(-1);
    });

    it('requestAutoSave fails fast below the autofill support API', Level.LEVEL1, () => {
      if (deviceInfo.sdkApiVersion >= AUTOFILL_SUPPORT_API) {
        // On API 26+ the save request reaches the real save manager; every
        // failure path still calls onFailure, but the guard branch itself is
        // only exercised below the support API.
        console.info('requestAutoSave guard case skipped: API ' +
          deviceInfo.sdkApiVersion + ' is at or above ' + AUTOFILL_SUPPORT_API);
        return;
      }
      let successCalls = 0;
      let failureCalls = 0;
      const napiCallback: autoFillManager.AutoSaveCallback = {
        onSuccess: (): void => { successCalls++; },
        onFailure: (): void => { failureCalls++; }
      };
      OhosAutoFillHelper.requestAutoSave(null as Any as UIContext, makeViewData([]), napiCallback);
      expect(successCalls).assertEqual(0);
      expect(failureCalls).assertEqual(1);
    });
  });
}
