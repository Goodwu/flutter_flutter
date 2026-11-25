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
import { beforeEach, describe, expect, it, Level, MockKit, when, ArgumentMatchers } from '@ohos/hypium';
import TextInputChannel, {
  Configuration,
  InputType,
  TextEditState,
  Autofill,
} from '../../../../../main/ets/embedding/engine/systemchannels/TextInputChannel';
import TextInputPlugin from '../../../../../main/ets/plugin/editing/TextInputPlugin';
import common from '@ohos.app.ability.common';
import DartExecutor from '../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterInjector from '../../../../../main/ets/FlutterInjector';
import { PointerDeviceKind } from '../../../../../main/ets/embedding/ohos/OhosTouchProcessor';
import inputMethod from '@ohos.inputMethod';
import Any from '../../../../../main/ets/plugin/common/Any';
import { ListenableEditingState } from '../../../../../main/ets/plugin/editing/ListenableEditingState';
import { BusinessError } from '@kit.BasicServicesKit';
import DfxLog from '../../../../../main/ets/util/DfxLog';
import deviceInfo from '@ohos.deviceInfo';
import {
  AUTOFILL_SUPPORT_API,
  AutoFillHostInfo,
  OhosAutoFillHelper,
} from '../../../../../main/ets/plugin/editing/OhosAutoFillHelper';

/**
 * State-machine / pure-logic coverage for TextInputMethodHandlerImpl.
 * Every test gets a fresh plugin/channel via beforeEach; the real impl is the
 * handler installed on the channel (`textInputChannel.textInputMethodHandler`),
 * reached through ESObject so private fields can be injected and private
 * methods invoked. Tails that hit the real IMC (attach/showTextInput) are
 * avoided; everything here stays in pure state wiring plus safe channel sends.
 */

function makeAutofill(id: string, hints: string[], text: string): Autofill {
  return new Autofill(id, hints, null,
    new TextEditState(text, text.length, text.length, -1, -1));
}

function makeConfigKind(
  autofill: Autofill | undefined,
  fields: Configuration[],
  textInputType: inputMethod.TextInputType,
  deviceKind: PointerDeviceKind): Configuration {
  return new Configuration(false, false, false, false, false,
    new InputType(textInputType, false, false),
    0, '', autofill, [], deviceKind, fields);
}

function makeConfig(
  autofill: Autofill | undefined,
  fields: Configuration[],
  textInputType: inputMethod.TextInputType): Configuration {
  return makeConfigKind(autofill, fields, textInputType, PointerDeviceKind.UNKNOWN);
}

function makeFieldConfig(id: string, hints: string[], text: string): Configuration {
  return makeConfig(makeAutofill(id, hints, text), [], inputMethod.TextInputType.TEXT);
}

/** setClient with a single-field autofill group so needsAutofill() is true. */
function activateAutofill(h: ESObject, clientId: number): void {
  const pass = makeFieldConfig('pass', ['password'], 'secret');
  h.setClient(clientId, makeConfig(pass.autofill, [pass], inputMethod.TextInputType.TEXT));
}

/**
 * Stand-in for inputMethod.InputMethodController so changeSelection records the call
 * instead of touching a real IMC.
 */
class FakeBusinessError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

class FakeInputMethodController {
  lastSelectionText: string = '';
  lastSelectionStart: number = -1;
  lastSelectionEnd: number = -1;
  changeSelectionCalls: number = 0;
  changeSelectionError: BusinessError | null = null;
  detachCalls: number = 0;
  detachError: BusinessError | null = null;
  detachCallbackError: BusinessError | null = null;
  attachCalls: number = 0;
  lastAttachShowKeyboard: boolean | undefined = undefined;
  lastAttachTextConfig: inputMethod.TextConfig | null = null;
  lastAttachReason: inputMethod.RequestKeyboardReason | undefined = undefined;
  hideTextInputCalls: number = 0;
  hideTextInputError: BusinessError | null = null;
  showTextInputCalls: number = 0;
  showTextInputError: BusinessError | null = null;
  lastRequestReason: inputMethod.RequestKeyboardReason | undefined = undefined;
  updateAttributeCalls: number = 0;
  updateAttributeError: BusinessError | null = null;
  lastInputAttribute: inputMethod.InputAttribute | null = null;
  updateCursorCalls: number = 0;
  updateCursorError: BusinessError | null = null;
  updateCursorThrown: FakeBusinessError | null = null;
  lastCursorInfo: inputMethod.CursorInfo | null = null;
  onEvents: string[] = [];
  offEvents: string[] = [];
  failOnEvent: string = '';

  changeSelection(text: string, selectionStart: number, selectionEnd: number): void;
  changeSelection(text: string, selectionStart: number, selectionEnd: number,
    callback: (err: BusinessError) => void): void;
  changeSelection(text: string, selectionStart: number, selectionEnd: number,
    callback?: (err: BusinessError) => void): void {
    this.changeSelectionCalls++;
    this.lastSelectionText = text;
    this.lastSelectionStart = selectionStart;
    this.lastSelectionEnd = selectionEnd;
    if (callback) {
      callback(this.changeSelectionError === null ? null as Any as BusinessError : this.changeSelectionError);
    }
  }

  hideTextInput(): Promise<void> {
    this.hideTextInputCalls++;
    return this.hideTextInputError === null ? Promise.resolve() : Promise.reject(this.hideTextInputError);
  }

  showTextInput(reason?: inputMethod.RequestKeyboardReason): Promise<void> {
    this.showTextInputCalls++;
    this.lastRequestReason = reason;
    return this.showTextInputError === null ? Promise.resolve() : Promise.reject(this.showTextInputError);
  }

  updateAttribute(attribute: inputMethod.InputAttribute): Promise<void> {
    this.updateAttributeCalls++;
    this.lastInputAttribute = attribute;
    return this.updateAttributeError === null ? Promise.resolve() : Promise.reject(this.updateAttributeError);
  }

  updateCursor(cursorInfo: inputMethod.CursorInfo, callback: (err: BusinessError) => void): void {
    this.updateCursorCalls++;
    this.lastCursorInfo = cursorInfo;
    if (this.updateCursorThrown !== null) {
      throw this.updateCursorThrown;
    }
    callback(this.updateCursorError === null ? null as Any as BusinessError : this.updateCursorError);
  }

  detach(callback?: (err: BusinessError) => void): Promise<void> {
    this.detachCalls++;
    if (callback) {
      callback(this.detachCallbackError === null ? null as Any as BusinessError : this.detachCallbackError);
    }
    return this.detachError === null ? Promise.resolve() : Promise.reject(this.detachError);
  }

  attach(showKeyboard: boolean, textConfig: inputMethod.TextConfig,
    reason?: inputMethod.RequestKeyboardReason): Promise<void> {
    this.attachCalls++;
    this.lastAttachShowKeyboard = showKeyboard;
    this.lastAttachTextConfig = textConfig;
    this.lastAttachReason = reason;
    return Promise.resolve();
  }

  on(type: string, callback: ESObject): void {
    this.onEvents.push(type);
    if (type === this.failOnEvent) {
      throw new FakeBusinessError(12800100, `subscribe ${type} failed`);
    }
  }

  off(type: string, callback?: ESObject): void {
    this.offEvents.push(type);
  }
}

class RejectingAttachError extends Error {
  code: number = 12800001;

  constructor() {
    super('PRIVATE_IME_ERROR');
  }
}

class RejectingAttachController {
  async attach(): Promise<void> {
    throw new RejectingAttachError();
  }
}

async function captureInputLogs(action: () => Promise<void>): Promise<string> {
  const mocker = new MockKit();
  const logs = new Array<string>();
  try {
    const info: Function = mocker.mockFunc(DfxLog, DfxLog.i);
    when(info)(ArgumentMatchers.anyString, ArgumentMatchers.anyString)
      .afterAction((tag: string, format: string) => {
        if (format.includes('[FlutterDFX]')) {
          logs.push(format);
        }
      });
    await action();
    return logs.join('\n');
  } finally {
    mocker.clear(DfxLog);
  }
}

/** Stage preview metadata on the shared handler mEditable via public setters (no real IME merge). */
function stagePreview(h: ESObject, cache: string, preview: string, leftIdx: number, rightIdx: number,
  selStart: number, selEnd: number): void {
  const es: ESObject = h.mEditable as ESObject;
  es.setStringCache(cache);
  es.setSelectionStart(selStart);
  es.setSelectionEnd(selEnd);
  es.setPreviewText(preview);
  es.updatePreviewTextRange(leftIdx, rightIdx);
}

const KEYBOARD_EVENTS: string[] = [
  'insertText',
  'deleteLeft',
  'deleteRight',
  'sendFunctionKey',
  'sendKeyboardStatus',
  'selectByRange',
  'moveCursor',
  'handleExtendAction',
  'selectByMovement',
  'getLeftTextOfCursor',
  'getRightTextOfCursor',
  'getTextIndexAtCursor',
];

function makeHostInfo(bundleName: string = 'com.example.flutter'): AutoFillHostInfo {
  return {
    bundleName: bundleName,
    moduleName: 'entry',
    abilityName: 'EntryAbility',
    pageUrl: 'pages/Index',
  };
}

/** Run API 26+ autofill save scenarios only when the device supports them. */
async function withAutoFillSupport(action: () => Promise<void>): Promise<void> {
  if (deviceInfo.sdkApiVersion < AUTOFILL_SUPPORT_API) {
    console.warn('Autofill save scenario skipped: API 26 or later is required');
    return;
  }
  await action();
}

/** Prevent IME-session tests from calling the real global focusControl API. */
async function withFakeFocus(focusedViewIds: string[], action: () => Promise<void>): Promise<void> {
  const originalRequestFocus: (viewId: string) => boolean = focusControl.requestFocus;
  try {
    focusControl.requestFocus = (viewId: string): boolean => {
      focusedViewIds.push(viewId);
      return true;
    };
    await action();
  } finally {
    focusControl.requestFocus = originalRequestFocus;
  }
}

export default function TextInputPluginStateTest() {
  describe('TextInputPluginStateTest', () => {
    let textInputPlugin: TextInputPlugin;
    let textInputChannelMock: TextInputChannel;
    beforeEach(() => {
      let context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor = new DartExecutor(flutterNapi, assetManager);
      textInputChannelMock = new TextInputChannel(dartExecutor);
      textInputPlugin = new TextInputPlugin(textInputChannelMock, "oh_flutter_state_1", undefined);
    })

    it('getRequestReason_maps_device_kinds', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.TOUCH);
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.TOUCH);
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.MOUSE);
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.MOUSE);
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.STYLUS);
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.OTHER);
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.INVERTED_STYLUS);
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.OTHER);
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.TRACKPAD);
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.OTHER);
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.UNKNOWN);
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.NONE);
      h.configuration = null;
      expect(h.getRequestReason()).assertEqual(inputMethod.RequestKeyboardReason.NONE);
    })

    it('evaluateAutofillRequest_reject_without_autofill', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setClient(100, makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      expect(h.evaluateAutofillRequest()).assertEqual('reject');
    })

    it('evaluateAutofillRequest_reject_suppressed_client', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 101);
      h.autofillSuppressedClientId = 101;
      expect(h.evaluateAutofillRequest()).assertEqual('reject');
    })

    it('evaluateAutofillRequest_reject_in_flight', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 102);
      h.autoFillRequestInFlight = true;
      expect(h.evaluateAutofillRequest()).assertEqual('reject');
    })

    it('evaluateAutofillRequest_reject_already_requested', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 103);
      h.autoFillRequestedClientId = 103;
      h.autoFillSessionActive = true;
      expect(h.evaluateAutofillRequest()).assertEqual('reject');
    })

    it('requestAutofill_proceed_clears_pending', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 111);
      h.lastClientRect = { left: 0, top: 0, width: 100, height: 100 };
      h.isInputMethodAttached = true;
      h.requestAutofill();
      expect(h.pendingAutofillRequest).assertEqual(false);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(false);
    })

    it('isSameAutofillGroup_matrix', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const pass = makeFieldConfig('pass', ['password'], 'secret');
      const user = makeFieldConfig('user', ['username'], 'alice');
      const passOnly = makeConfig(pass.autofill, [pass], inputMethod.TextInputType.TEXT);
      const nextWithoutAutofill = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);

      // L1731 T: needsAutofill() false (nothing configured yet)
      expect(h.isSameAutofillGroup(passOnly)).assertEqual(false);

      activateAutofill(h, 120); // needsAutofill() now true, prevFields=[pass]
      // L1731 F branch: next config autofill undefined -> true -> false
      expect(h.isSameAutofillGroup(nextWithoutAutofill)).assertEqual(false);
      // L1736 T: next fields empty
      expect(h.isSameAutofillGroup(makeConfig(pass.autofill, [], inputMethod.TextInputType.TEXT))).assertEqual(false);
      // L1740 T: length differs (2 vs 1)
      expect(h.isSameAutofillGroup(makeConfig(pass.autofill, [user, pass], inputMethod.TextInputType.TEXT)))
        .assertEqual(false);
      // L1745 T: next field without autofill
      expect(h.isSameAutofillGroup(makeConfig(pass.autofill, [nextWithoutAutofill], inputMethod.TextInputType.TEXT)))
        .assertEqual(false);
      // L1750 T: next field id unknown
      expect(h.isSameAutofillGroup(makeConfig(pass.autofill, [makeFieldConfig('other', ['other'], 'x')],
        inputMethod.TextInputType.TEXT))).assertEqual(false);
      // L1750 F: same group -> true
      expect(h.isSameAutofillGroup(passOnly)).assertEqual(true);
    })

    it('updateConfig_null_is_noop', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const before: ESObject = h.configuration;
      h.updateConfig(null);
      expect(h.configuration).assertEqual(before);
    })

    it('updateConfig_applies_without_autofill', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.updateConfig(makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      expect(h.configuration).not().assertNull();
      expect(h.textConfig.inputAttribute.textInputType).assertEqual(inputMethod.TextInputType.TEXT);
    })

    it('updateConfig_with_autofill', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const pass = makeFieldConfig('pass', ['password'], 'secret');
      h.updateConfig(makeConfig(pass.autofill, [pass], inputMethod.TextInputType.TEXT));
      expect(h.autofillConfiguration).not().assertNull();
    })

    it('canShowTextInput_both_arms', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      expect(h.canShowTextInput()).assertEqual(true); // config null -> true
      h.setClient(130, makeConfig(undefined, [], inputMethod.TextInputType.NONE));
      expect(h.canShowTextInput()).assertEqual(false); // type NONE -> false
    })

    it('clearTextInputClient_platform_view_returns', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setPlatformViewClient(500, true); // VIRTUAL_DISPLAY_PLATFORM_VIEW
      h.clearTextInputClient();
      expect(h.inputTarget.id).assertEqual(500); // untouched
    })

    it('clearTextInputClient_framework_resets', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setClient(501, makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      h.clearTextInputClient();
      expect(h.inputTarget.id).assertEqual(0); // NO_TARGET
      expect(h.inputTarget.type).assertEqual(0); // Type.NO_TARGET
    })

    it('clearPlatformViewClient_non_matching_returns', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setPlatformViewClient(600, false); // PHYSICAL_DISPLAY_PLATFORM_VIEW
      h.clearPlatformViewClient(601);
      expect(h.inputTarget.id).assertEqual(600); // untouched
    })

    it('clearPlatformViewClient_matching_releases', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setPlatformViewClient(601, false);
      h.clearPlatformViewClient(601);
      expect(h.inputTarget.id).assertEqual(0);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.HIDE);
    })

    it('clearPlatformViewClientForTeardown_non_matching_returns', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setPlatformViewClient(700, false);
      h.clearPlatformViewClientForTeardown(701);
      expect(h.inputTarget.id).assertEqual(700); // untouched
    })

    it('clearPlatformViewClientForTeardown_matching_releases', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setPlatformViewClient(701, false);
      h.clearPlatformViewClientForTeardown(701);
      expect(h.inputTarget.id).assertEqual(0);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.HIDE);
    })

    it('applyKeyboardStatus_hide_autofill_active_returns', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.autoFillSessionActive = true;
      h.pendingTeardownPlatformViewClientId = 5;
      h.applyKeyboardStatus(inputMethod.KeyboardStatus.HIDE);
      expect(h.pendingTeardownPlatformViewClientId).assertEqual(5); // returned early
    })

    it('applyKeyboardStatus_hide_ime_changed_returns', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setClient(800, makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      h.previousInputType = inputMethod.TextInputType.NUMBER; // differs from config TEXT
      h.pendingTeardownPlatformViewClientId = 7;
      h.applyKeyboardStatus(inputMethod.KeyboardStatus.HIDE);
      expect(h.pendingTeardownPlatformViewClientId).assertEqual(7); // L1509 T returned
    })

    it('applyKeyboardStatus_hide_sends_connection_closed', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setClient(801, makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      h.previousInputType = inputMethod.TextInputType.TEXT; // matches config
      h.pendingTeardownPlatformViewClientId = 7;
      h.applyKeyboardStatus(inputMethod.KeyboardStatus.HIDE);
      expect(h.pendingTeardownPlatformViewClientId).assertEqual(-1); // reached L1518
    })

    it('applyKeyboardStatus_show_sets_state', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.applyKeyboardStatus(inputMethod.KeyboardStatus.SHOW);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
    })

    it('notifyViewExited_active_resets', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.autoFillSessionActive = true;
      h.autoFillRequestInFlight = true;
      h.autoFillRequestedClientId = 3;
      h.notifyViewExited();
      expect(h.autoFillSessionActive).assertEqual(false);
      expect(h.autoFillRequestInFlight).assertEqual(false);
      expect(h.autoFillRequestedClientId).assertEqual(-1);
    })

    it('updateAutofillConfigurationIfNeeded_matrix', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const pass = makeFieldConfig('pass', ['password'], 'secret');
      const user = makeFieldConfig('user', ['username'], 'alice');
      const plainField = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);

      // L1927 T: fields empty + autofillConfiguration null -> fresh map
      h.updateAutofillConfigurationIfNeeded(makeConfig(pass.autofill, [], inputMethod.TextInputType.TEXT));
      expect(h.autofillConfiguration).not().assertNull();
      expect(h.autofillConfiguration.get('pass')).not().assertNull();

      // L1926 F: fields non-empty; L1934 T skips field without autofill
      h.updateAutofillConfigurationIfNeeded(makeConfig(pass.autofill, [plainField, pass],
        inputMethod.TextInputType.TEXT));
      expect(h.autofillConfiguration.size).assertEqual(1);
      expect(h.autofillConfiguration.get('pass')).not().assertNull();

      // L1919 T: null config clears the map
      h.updateAutofillConfigurationIfNeeded(null);
      expect(h.autofillConfiguration).assertEqual(null);

      // full group rebuild (L1934 F for both fields)
      h.updateAutofillConfigurationIfNeeded(makeConfig(pass.autofill, [user, pass],
        inputMethod.TextInputType.TEXT));
      expect(h.autofillConfiguration.size).assertEqual(2);
    })

    it('autofill_applies_current_field', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const pass = makeFieldConfig('pass', ['password'], 'secret');
      const user = makeFieldConfig('user', ['username'], 'alice');
      h.setClient(900, makeConfig(pass.autofill, [user, pass], inputMethod.TextInputType.TEXT));
      const values = new Map<number, string>();
      values.set(h.nodeIdFor('pass'), 'secret2');
      values.set(h.nodeIdFor('user'), 'alice2');
      let threw = false;
      try {
        textInputPlugin.autofill(values);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertFalse();
      expect(h.autofillFieldTexts.get('pass')).assertEqual('secret2');
      expect(h.autofillFieldTexts.get('user')).assertEqual('alice2');
    })

    it('maybeRunPendingAutofillRequest_matrix', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      // L1758 T: nothing pending
      h.maybeRunPendingAutofillRequest();

      activateAutofill(h, 950);
      // L1761 T: no valid rect
      h.pendingAutofillRequest = true;
      h.maybeRunPendingAutofillRequest();
      expect(h.pendingAutofillRequest).assertEqual(true);

      // L1764 T: suppressed -> clears both flags
      h.lastClientRect = { left: 0, top: 0, width: 100, height: 100 };
      h.autofillSuppressedClientId = 950;
      h.maybeRunPendingAutofillRequest();
      expect(h.pendingAutofillRequest).assertEqual(false);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(false);

      // L1769 T: in flight -> return, pending kept
      h.autofillSuppressedClientId = -1;
      h.pendingAutofillRequest = true;
      h.autoFillRequestInFlight = true;
      h.maybeRunPendingAutofillRequest();
      expect(h.pendingAutofillRequest).assertEqual(true);

      // L1769 F: notifyViewEntered (flutterViewContext undefined -> safe early return)
      h.autoFillRequestInFlight = false;
      h.maybeRunPendingAutofillRequest();
      expect(h.pendingAutofillRequest).assertEqual(false);
    })

    it('rememberCurrentAutofillFieldText_records', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      // L1817 T: no autofill -> no record
      h.rememberCurrentAutofillFieldText();
      const pass = makeFieldConfig('pass', ['password'], 'secret');
      h.setClient(960, makeConfig(pass.autofill, [pass], inputMethod.TextInputType.TEXT));
      // L1817 F: records the (empty) current cache under the autofill id
      h.rememberCurrentAutofillFieldText();
      expect(h.autofillFieldTexts.get('pass')).assertEqual('');
    })

    it('setAutoFillFieldRect_matrix', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const pass = makeFieldConfig('pass', ['password'], 'secret');
      h.setClient(970, makeConfig(pass.autofill, [pass], inputMethod.TextInputType.TEXT));
      // L541 T + L544 F: records rect, no pending
      h.setAutoFillFieldRect(0, 0, 100, 100);
      expect(h.lastClientRect).not().assertNull();
      expect(h.fieldRects.get('pass')).not().assertNull();

      // L546 T: pending + not attached -> pendingAutofillAfterImeAttach
      h.pendingAutofillRequest = true;
      h.setAutoFillFieldRect(0, 0, 100, 100);
      expect(h.pendingAutofillRequest).assertEqual(false);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(true);

      // L546 F: pending + attached -> notifyViewEntered early-return path
      h.pendingAutofillRequest = true;
      h.isInputMethodAttached = true;
      h.setAutoFillFieldRect(0, 0, 100, 100);
      expect(h.pendingAutofillRequest).assertEqual(false);

      // L541 F: no autofill config
      h.setClient(971, makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      h.setAutoFillFieldRect(0, 0, 100, 100);
      expect(h.lastClientRect).not().assertNull();
    })

    it('dfx_show_records_state_without_extra_secure_keyboard_check', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.TOUCH);
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.lastKind = PointerDeviceKind.TOUCH;
      let attachCalls = 0;
      let secureChecks = 0;
      h.attach = async () => { attachCalls++; };
      h.hasSecureKeyboardInSwitch = () => { secureChecks++; return false; };
      const logs = await captureInputLogs(async () => { await h.showTextInput(); });
      expect(logs).assertContain(`ShowTextInput: kindSwitch=false, status=${inputMethod.KeyboardStatus.SHOW}, attached=false, imc=false`);
      expect(logs.split('\n').length).assertEqual(1);
      expect(attachCalls).assertEqual(1);
      expect(secureChecks).assertEqual(1);
    })

    it('dfx_handle_attach_records_both_background_outcomes', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      let background = false;
      h.detachIfBackground = async () => background;
      h.maybeRunPendingAutofillRequest = () => {};
      const logs = await captureInputLogs(async () => {
        await h.handleAttach(true);
        expect(h.isInputMethodAttached).assertEqual(true);
        expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
        background = true;
        await h.handleAttach(true);
      });
      expect(h.isInputMethodAttached).assertEqual(false);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.NONE);
      expect(logs).assertContain('HandleAttach: bgDetached=false, attached=true');
      expect(logs).assertContain('HandleAttach: bgDetached=true, attached=false');
      expect(logs.split('\n').length).assertEqual(2);
    })

    it('dfx_attach_failure_records_code_without_error_message', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.inputMethodController = new RejectingAttachController();
      h.registerPreviewTextCallbacks = () => {};
      const logs = await captureInputLogs(async () => { await h.attach(true); });
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.NONE);
      expect(logs).assertContain('Attach: api=attach, showKeyboard=true, inputType=');
      expect(logs).assertContain('api=attach_or_handleAttach success=false');
      expect(logs).assertContain('code=12800001');
      expect(logs.includes('PRIVATE_')).assertEqual(false);
      expect(logs.split('\n').length).assertEqual(2);
    })

    it('dfx_hide_suppression_keeps_status_and_consumes_token', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.keyboardFocusState = true;
      h.setPlatformViewClient(21, false);
      const logs = await captureInputLogs(async () => { h.hide(); });
      expect(logs).assertContain(`KeyboardHide: status=${inputMethod.KeyboardStatus.SHOW}, skipSuppress=true`);
      expect(logs.split('\n').length).assertEqual(1);
      expect(h.suppressNextHideForPhysicalPlatformView).assertEqual(false);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
      expect(h.keyboardFocusState).assertEqual(true);
    })

    it('dfx_status_records_filters_without_exposing_ime_name', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      h.currentImeName = 'PRIVATE_IME_NAME';
      h.previousInputType = inputMethod.TextInputType.NUMBER;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.autoFillSessionActive = true;
      let closeCalls = 0;
      (textInputChannelMock as ESObject).onConnectionClosed = () => { closeCalls++; };
      const logs = await captureInputLogs(async () => {
        h.applyKeyboardStatus(inputMethod.KeyboardStatus.HIDE);
        expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.HIDE);
        expect(closeCalls).assertEqual(0);
        h.autoFillSessionActive = false;
        h.applyKeyboardStatus(inputMethod.KeyboardStatus.HIDE);
        expect(closeCalls).assertEqual(0);
        h.applyKeyboardStatus(inputMethod.KeyboardStatus.HIDE);
      });
      expect(closeCalls).assertEqual(1);
      expect(logs).assertContain(`ApplyKeyboardStatus: state=${inputMethod.KeyboardStatus.SHOW}->${inputMethod.KeyboardStatus.HIDE}`);
      expect(logs).assertContain('imeSwitched=true, typeSwitched=true, autofillActive=true');
      expect(logs).assertContain('imeSwitched=false, typeSwitched=false, autofillActive=false');
      expect(logs.includes('PRIVATE_')).assertEqual(false);
      const currentImeName = inputMethod.getCurrentInputMethod().name;
      if (currentImeName.length > 0) {
        expect(logs.includes(currentImeName)).assertEqual(false);
      }
      expect(logs.split('\n').length).assertEqual(3);
    })

    it('dfx_soft_callbacks_record_ranges_and_enums_only', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      let previewText = '';
      let functionCalls = 0;
      const editable: ESObject = h.mEditable;
      editable.handleInsertPreviewTextEvent = (text: string, range: inputMethod.Range) => { previewText = text; };
      editable.handleFunctionKey = (key: inputMethod.FunctionKey) => { functionCalls++; };
      const range: inputMethod.Range = { start: 0, end: 3 };
      const key: inputMethod.FunctionKey = { enterKeyType: inputMethod.EnterKeyType.SEARCH };
      const logs = await captureInputLogs(async () => {
        h.setPreviewTextCallback('PRIVATE_PREVIEW_TEXT', range);
        h.sendFunctionKeyCallback(key);
      });
      expect(previewText).assertEqual('PRIVATE_PREVIEW_TEXT');
      expect(functionCalls).assertEqual(1);
      expect(logs).assertContain('ImePreview: range=0-3');
      expect(logs).assertContain(`ImeFuncKey: enterKey=${inputMethod.EnterKeyType.SEARCH}`);
      expect(logs.includes('PRIVATE_')).assertEqual(false);
      expect(logs.split('\n').length).assertEqual(2);
    })

    it('dfx_teardown_records_mismatched_view_without_mutation', Level.LEVEL1, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.keyboardFocusState = true;
      h.setPlatformViewClient(21, false);
      const logs = await captureInputLogs(async () => { h.clearPlatformViewClientForTeardown(22); });
      expect(logs).assertContain(`Teardown: viewId=22, status=${inputMethod.KeyboardStatus.SHOW}`);
      expect(logs.split('\n').length).assertEqual(1);
      expect(h.inputTarget.id).assertEqual(21);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
    })

    it('registerPreviewTextCallbacks_subscription_failure_matrix_unregisters', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const previewEvents: string[] = ['setPreviewText', 'finishTextPreview'];
      for (let index = 0; index < previewEvents.length; index++) {
        const fake = new FakeInputMethodController();
        fake.failOnEvent = previewEvents[index];
        h.inputMethodController = fake as Any as inputMethod.InputMethodController;
        h.registerPreviewTextCallbacks();
        expect(fake.onEvents.join(',')).assertEqual(previewEvents.slice(0, index + 1).join(','));
        expect(fake.offEvents.join(',')).assertEqual(previewEvents.join(','));
      }
    })

    it('listenKeyBoardEvent_subscription_failure_matrix_cancels_all', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      for (let index = 0; index < KEYBOARD_EVENTS.length; index++) {
        const fake = new FakeInputMethodController();
        fake.failOnEvent = KEYBOARD_EVENTS[index];
        h.inputMethodController = fake as Any as inputMethod.InputMethodController;
        h.imcFlag = true;
        h.listenKeyBoardEvent();
        expect(fake.onEvents.join(',')).assertEqual(KEYBOARD_EVENTS.slice(0, index + 1).join(','));
        expect(fake.offEvents.slice(0, KEYBOARD_EVENTS.length).join(',')).assertEqual(KEYBOARD_EVENTS.join(','));
        expect(h.imcFlag).assertEqual(false);
      }
    })

    it('listenKeyBoardEvent_success_registers_all_and_sets_flag', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.listenKeyBoardEvent();
      expect(fake.onEvents.join(',')).assertEqual(KEYBOARD_EVENTS.join(','));
      expect(fake.offEvents.length).assertEqual(0);
      expect(h.imcFlag).assertEqual(true);
    })

    it('keyboard_callbacks_inactive_are_noops', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.isActiveHandler = () => false;
      let editableCalls = 0;
      let statusCalls = 0;
      const editable: Any = h.mEditable;
      editable.handleInsertPreviewTextEvent = () => { editableCalls++; };
      editable.clearPreviewAndComposingState = () => { editableCalls++; };
      editable.handleInsertTextEvent = () => { editableCalls++; };
      editable.handleDeleteEvent = () => { editableCalls++; };
      editable.handleNewlineEvent = () => { editableCalls++; };
      editable.handleFunctionKey = () => { editableCalls++; };
      editable.handleSelectByRangeEvent = () => { editableCalls++; };
      editable.handleMoveCursorEvent = () => { editableCalls++; };
      editable.handleExtendActionEvent = () => { editableCalls++; };
      editable.handleSelectByMovementEvent = () => { editableCalls++; };
      editable.getLeftTextOfCursor = () => { editableCalls++; return 'unexpected'; };
      editable.getRightTextOfCursor = () => { editableCalls++; return 'unexpected'; };
      editable.getSelectionStart = () => { editableCalls++; return 99; };
      h.applyKeyboardStatus = () => { statusCalls++; };

      h.setPreviewTextCallback('preview', { start: 0, end: 1 });
      h.finishPreviewTextCallback();
      h.insertTextCallback('x');
      h.deleteLeftCallback(1);
      h.deleteRightCallback(1);
      h.sendFunctionKeyCallback({ enterKeyType: inputMethod.EnterKeyType.NEWLINE });
      h.sendKeyboardStatusCallback(inputMethod.KeyboardStatus.HIDE);
      h.selectByRangeCallback({ start: 0, end: 1 });
      h.moveCursorCallback(1);
      h.handleExtendActionCallback(2);
      h.selectByMovementCallback(3);

      expect(editableCalls).assertEqual(0);
      expect(statusCalls).assertEqual(0);
      expect(h.getLeftTextOfCursorCallback(1)).assertEqual('');
      expect(h.getRightTextOfCursorCallback(1)).assertEqual('');
      expect(h.getTextIndexAtCursorCallback()).assertEqual(0);
    })

    it('keyboard_callbacks_active_forward_arguments_and_results', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      h.configuration.enableDeltaModel = true;
      const calls: string[] = [];
      const editable: Any = h.mEditable;
      editable.handleInsertPreviewTextEvent = (text: string, range: inputMethod.Range) => {
        calls.push(`preview:${text}:${range.start}:${range.end}`);
      };
      editable.handleInsertTextEvent = (text: string) => { calls.push(`insert:${text}`); };
      editable.handleDeleteEvent = (right: boolean, length: number, delta: boolean) => {
        calls.push(`delete:${right}:${length}:${delta}`);
      };
      editable.handleNewlineEvent = () => { calls.push('newline'); };
      editable.handleFunctionKey = (key: inputMethod.FunctionKey) => {
        calls.push(`function:${key.enterKeyType === inputMethod.EnterKeyType.NEWLINE}`);
      };
      editable.handleSelectByRangeEvent = (range: inputMethod.Range) => {
        calls.push(`range:${range.start}:${range.end}`);
      };
      editable.handleMoveCursorEvent = (direction: number) => { calls.push(`move:${direction}`); };
      editable.handleExtendActionEvent = (action: number) => { calls.push(`extend:${action}`); };
      editable.handleSelectByMovementEvent = (movement: number) => { calls.push(`movement:${movement}`); };
      editable.getLeftTextOfCursor = (length: number) => { calls.push(`left:${length}`); return 'L'; };
      editable.getRightTextOfCursor = (length: number) => { calls.push(`right:${length}`); return 'R'; };
      editable.getSelectionStart = () => { calls.push('index'); return 6; };

      h.setPreviewTextCallback('pre', { start: 0, end: 2 });
      h.insertTextCallback('x');
      h.deleteLeftCallback(1);
      h.deleteRightCallback(2);
      h.sendFunctionKeyCallback({ enterKeyType: inputMethod.EnterKeyType.NEWLINE });
      h.selectByRangeCallback({ start: 2, end: 4 });
      h.moveCursorCallback(7);
      h.handleExtendActionCallback(8);
      h.selectByMovementCallback(9);

      expect(h.getLeftTextOfCursorCallback(3)).assertEqual('L');
      expect(h.getRightTextOfCursorCallback(4)).assertEqual('R');
      expect(h.getTextIndexAtCursorCallback()).assertEqual(6);
      expect(calls.join('|')).assertEqual(
        'preview:pre:0:2|insert:x|delete:false:1:true|delete:true:2:true|newline|function:true|' +
        'range:2:4|move:7|extend:8|movement:9|left:3|right:4|index');
    })

    it('didChangeEditingState_delta_path_uses_delta_channel_and_selection', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      const channel: Any = textInputChannelMock as Any;
      let deltaCalls = 0;
      let fullCalls = 0;
      let deltaClientId = -1;
      channel.updateEditingState = () => { fullCalls++; };
      channel.updateEditingStateWithDeltas = (clientId: number) => {
        deltaCalls++;
        deltaClientId = clientId;
      };
      const config = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      config.enableDeltaModel = true;
      h.setClient(1600, config);

      textInputPlugin.didChangeEditingState(true, false, false);

      expect(deltaCalls).assertEqual(1);
      expect(deltaClientId).assertEqual(1600);
      expect(fullCalls).assertEqual(0);
      expect(fake.changeSelectionCalls).assertEqual(1);
      expect(fake.lastSelectionText).assertEqual('');
    })

    it('setCursorSizeAndPosition_handles_callback_and_synchronous_errors', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      const cursor = { left: 1, top: 2, width: 3, height: 4 } as Any as inputMethod.CursorInfo;
      fake.updateCursorError = new FakeBusinessError(12800101, 'cursor callback failed');
      h.setCursorSizeAndPosition(cursor);
      expect(fake.updateCursorCalls).assertEqual(1);
      expect(fake.lastCursorInfo === cursor).assertTrue();

      fake.updateCursorError = null;
      fake.updateCursorThrown = new FakeBusinessError(12800102, 'cursor sync failed');
      h.setCursorSizeAndPosition(cursor);
      expect(fake.updateCursorCalls).assertEqual(2);
    })

    it('setEditingState_preview_path_preserves_or_aborts_staging_by_text', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;

      stagePreview(h, 'abc', 'b', 1, 2, 2, 2);
      h.setEditingState(new TextEditState('abc', 2, 2, -1, -1));
      expect(h.mEditable.isPreviewStagingActive()).assertEqual(true);
      expect(h.mEditable.getPreviewText()).assertEqual('b');
      expect(fake.lastSelectionText).assertEqual('abc');
      expect(fake.lastSelectionStart).assertEqual(2);

      stagePreview(h, 'abc', 'b', 1, 2, 2, 2);
      h.setEditingState(new TextEditState('xy', 1, 1, -1, -1));
      expect(h.mEditable.isPreviewStagingActive()).assertEqual(false);
      expect(h.mEditable.getPreviewText()).assertEqual('');
      expect(h.mEditable.getStringCache()).assertEqual('xy');
      expect(fake.changeSelectionCalls).assertEqual(2);
      expect(fake.lastSelectionText).assertEqual('xy');
      expect(fake.lastSelectionStart).assertEqual(1);
    })

    it('setEditingState_changeSelection_error_skips_second_push', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      fake.changeSelectionError = new FakeBusinessError(12800103, 'selection failed');
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;

      h.setEditingState(new TextEditState('abc', 1, 2, 0, 1));

      expect(h.mEditable.getStringCache()).assertEqual('abc');
      expect(fake.changeSelectionCalls).assertEqual(1);
      expect(fake.lastSelectionText).assertEqual('');
      expect(fake.lastSelectionStart).assertEqual(-1);
    })

    it('clearPlatformViewClientForTeardown_show_hides_and_releases_owner', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.keyboardFocusState = true;
      h.setPlatformViewClient(1700, false);
      let hideCalls = 0;
      h.hideTextInput = async () => { hideCalls++; };
      const focusedViewIds: string[] = [];

      await withFakeFocus(focusedViewIds, async () => {
        h.clearPlatformViewClientForTeardown(1700);
      });

      expect(focusedViewIds.join(',')).assertEqual('unfocus-xcomponent-node');
      expect(hideCalls).assertEqual(1);
      expect(h.inputTarget.id).assertEqual(0);
      expect(h.inputTarget.type).assertEqual(0);
      expect(h.keyboardFocusState).assertEqual(false);
      expect(h.suppressNextHideForPhysicalPlatformView).assertEqual(false);
      expect(h.pendingTeardownPlatformViewClientId).assertEqual(1700);
    })

    it('showTextInput_rejects_after_ime_show_failure', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      const error = new FakeBusinessError(12800104, 'show failed');
      fake.showTextInputError = error;
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.TOUCH);
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.lastKind = PointerDeviceKind.MOUSE;
      let attachCalls = 0;
      h.attach = async () => { attachCalls++; };
      h.hasSecureKeyboardInSwitch = () => false;
      let caught: Any = null;

      try {
        await h.showTextInput();
      } catch (err) {
        caught = err;
      }

      expect(caught === error).assertTrue();
      expect(attachCalls).assertEqual(1);
      expect(fake.showTextInputCalls).assertEqual(1);
    })

    it('hideTextInput_detach_failure_sets_none_without_unsubscribing', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      fake.detachError = new FakeBusinessError(12800105, 'detach failed');
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;

      await h.hideTextInput();

      expect(fake.detachCalls).assertEqual(1);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.NONE);
      expect(fake.offEvents.length).assertEqual(0);
    })

    it('updateAttribute_failure_is_contained_after_show', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      fake.updateAttributeError = new FakeBusinessError(12800106, 'attribute failed');
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;

      await h.updateAttribute();

      expect(fake.updateAttributeCalls).assertEqual(1);
      expect(fake.lastInputAttribute === h.inputAttribute).assertTrue();
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
    })

    it('onSaveNapiSuccess_clears_pending_and_forwards_once', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      let successCalls = 0;
      let failureCalls = 0;
      h.pendingSaveUserCallback = {
        onSuccess: () => { successCalls++; },
        onFailure: () => { failureCalls++; },
      };

      h.onSaveNapiSuccess();
      h.onSaveNapiSuccess();

      expect(successCalls).assertEqual(1);
      expect(failureCalls).assertEqual(0);
      expect(h.pendingSaveUserCallback).assertEqual(undefined);
    })

    it('finishAutofillContext_save_guards_do_not_start_request', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const helper: Any = OhosAutoFillHelper as Any;
      const originalGetCachedHostInfo: Function = helper.getCachedHostInfo;
      const originalRequestAutoSave: Function = helper.requestAutoSave;
      let hostReads = 0;
      let saveCalls = 0;
      try {
        helper.getCachedHostInfo = () => { hostReads++; return makeHostInfo(); };
        helper.requestAutoSave = () => { saveCalls++; };
        activateAutofill(h, 1800);
        h.flutterViewContext = {} as Any;
        h.autoSaveInFlight = true;
        h.finishAutofillContext(true);
        expect(h.autoSaveInFlight).assertEqual(true);
        expect(h.configuration).not().assertNull();

        h.autoSaveInFlight = false;
        h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
        h.finishAutofillContext(true);
        expect(h.autoSaveInFlight).assertEqual(false);
        expect(hostReads).assertEqual(0);
        expect(saveCalls).assertEqual(0);
      } finally {
        helper.requestAutoSave = originalRequestAutoSave;
        helper.getCachedHostInfo = originalGetCachedHostInfo;
      }
    })

    it('finishAutofillContext_cached_host_save_success_cleans_session', 0, async () => {
      await withAutoFillSupport(async () => {
        const h: ESObject = textInputChannelMock.textInputMethodHandler!;
        const helper: Any = OhosAutoFillHelper as Any;
        const originalGetCachedHostInfo: Function = helper.getCachedHostInfo;
        const originalRequestAutoSave: Function = helper.requestAutoSave;
        let saveCallback: Any = null;
        let savedViewData: Any = null;
        let markRequested: Function = () => {};
        const requested = new Promise<void>((resolve) => { markRequested = resolve; });
        let markFinished: Function = () => {};
        const finished = new Promise<void>((resolve) => { markFinished = resolve; });
        const originalClearContext: Any = h.clearAutofillContext;
        h.clearAutofillContext = () => {
          originalClearContext.call(h);
          markFinished();
        };
        try {
          helper.getCachedHostInfo = () => makeHostInfo();
          helper.requestAutoSave = (uiContext: Any, viewData: Any, callback: Any) => {
            savedViewData = viewData;
            saveCallback = callback;
            markRequested();
          };
          activateAutofill(h, 1801);
          h.flutterViewContext = {} as Any;
          h.lastClientRect = { left: 1, top: 2, width: 30, height: 40 };
          h.autoFillSessionActive = true;
          h.autoFillRequestInFlight = true;
          h.autoFillRequestedClientId = 1801;
          h.pendingAutofillAfterImeAttach = true;

          h.finishAutofillContext(true);
          await requested;

          expect(h.autoSaveInFlight).assertEqual(true);
          expect(saveCallback).not().assertNull();
          expect(savedViewData.pageNodeInfos.length).assertEqual(1);
          expect(savedViewData.pageNodeInfos[0].value).assertEqual('secret');
          expect(savedViewData.pageNodeInfos[0].isFocus).assertEqual(true);

          saveCallback.onSuccess();
          await finished;
          expect(h.autoSaveInFlight).assertEqual(false);
          expect(h.pendingSaveUserCallback).assertEqual(undefined);
          expect(h.configuration).assertEqual(null);
          expect(h.autofillConfiguration).assertEqual(null);
          expect(h.autofillFieldTexts.size).assertEqual(0);
          expect(h.autoFillSessionActive).assertEqual(false);
          expect(h.autoFillRequestInFlight).assertEqual(false);
          expect(h.autoFillRequestedClientId).assertEqual(-1);
          expect(h.pendingAutofillAfterImeAttach).assertEqual(false);
        } finally {
          helper.requestAutoSave = originalRequestAutoSave;
          helper.getCachedHostInfo = originalGetCachedHostInfo;
        }
      });
    })

    it('finishAutofillContext_empty_bundle_aborts_without_napi', 0, async () => {
      await withAutoFillSupport(async () => {
        const h: ESObject = textInputChannelMock.textInputMethodHandler!;
        const helper: Any = OhosAutoFillHelper as Any;
        const originalGetCachedHostInfo: Function = helper.getCachedHostInfo;
        const originalRequestAutoSave: Function = helper.requestAutoSave;
        let saveCalls = 0;
        let markAborted: Function = () => {};
        const aborted = new Promise<void>((resolve) => { markAborted = resolve; });
        const originalClearContext: Any = h.clearAutofillContext;
        h.clearAutofillContext = () => {
          originalClearContext.call(h);
          markAborted();
        };
        try {
          helper.getCachedHostInfo = () => null;
          helper.requestAutoSave = () => { saveCalls++; };
          h.ensureAutoFillHostInfo = () => Promise.resolve(makeHostInfo(''));
          activateAutofill(h, 1802);
          h.flutterViewContext = {} as Any;
          h.autofillFieldTexts.set('pass', 'secret');

          h.finishAutofillContext(true);
          expect(h.autoSaveInFlight).assertEqual(true);
          await aborted;

          expect(saveCalls).assertEqual(0);
          expect(h.autoSaveInFlight).assertEqual(false);
          expect(h.pendingSaveUserCallback).assertEqual(undefined);
          expect(h.autofillFieldTexts.size).assertEqual(0);
          expect(h.configuration).assertEqual(null);
          expect(h.autofillConfiguration).assertEqual(null);
        } finally {
          helper.requestAutoSave = originalRequestAutoSave;
          helper.getCachedHostInfo = originalGetCachedHostInfo;
        }
      });
    })

    it('finishAutofillContext_async_host_success_waits_for_napi_callback', 0, async () => {
      await withAutoFillSupport(async () => {
        const h: ESObject = textInputChannelMock.textInputMethodHandler!;
        const helper: Any = OhosAutoFillHelper as Any;
        const originalGetCachedHostInfo: Function = helper.getCachedHostInfo;
        const originalRequestAutoSave: Function = helper.requestAutoSave;
        let saveCallback: Any = null;
        let markRequested: Function = () => {};
        const requested = new Promise<void>((resolve) => { markRequested = resolve; });
        let markFinished: Function = () => {};
        const finished = new Promise<void>((resolve) => { markFinished = resolve; });
        const originalClearContext: Any = h.clearAutofillContext;
        h.clearAutofillContext = () => {
          originalClearContext.call(h);
          markFinished();
        };
        try {
          helper.getCachedHostInfo = () => null;
          helper.requestAutoSave = (uiContext: Any, viewData: Any, callback: Any) => {
            saveCallback = callback;
            markRequested();
          };
          h.ensureAutoFillHostInfo = () => Promise.resolve(makeHostInfo());
          activateAutofill(h, 1803);
          h.flutterViewContext = {} as Any;

          h.finishAutofillContext(true);
          expect(h.autoSaveInFlight).assertEqual(true);
          await requested;

          expect(saveCallback).not().assertNull();
          expect(h.autoSaveInFlight).assertEqual(true);
          saveCallback.onFailure();
          await finished;
          expect(h.autoSaveInFlight).assertEqual(false);
          expect(h.pendingSaveUserCallback).assertEqual(undefined);
          expect(h.configuration).assertEqual(null);
          expect(h.autofillConfiguration).assertEqual(null);
          expect(h.autofillFieldTexts.size).assertEqual(0);
        } finally {
          helper.requestAutoSave = originalRequestAutoSave;
          helper.getCachedHostInfo = originalGetCachedHostInfo;
        }
      });
    })

    it('finishAutofillContext_host_failure_releases_inflight_and_context', 0, async () => {
      await withAutoFillSupport(async () => {
        const h: ESObject = textInputChannelMock.textInputMethodHandler!;
        const helper: Any = OhosAutoFillHelper as Any;
        const originalGetCachedHostInfo: Function = helper.getCachedHostInfo;
        const originalRequestAutoSave: Function = helper.requestAutoSave;
        let saveCalls = 0;
        let markHandled: Function = () => {};
        const handled = new Promise<void>((resolve) => { markHandled = resolve; });
        try {
          helper.getCachedHostInfo = () => null;
          helper.requestAutoSave = () => { saveCalls++; };
          h.ensureAutoFillHostInfo = () => Promise.reject(new FakeBusinessError(12800107, 'host failed'));
          activateAutofill(h, 1804);
          h.flutterViewContext = {} as Any;
          const originalClearContext: Any = h.clearAutofillContext;
          h.clearAutofillContext = () => {
            originalClearContext.call(h);
            markHandled();
          };

          h.finishAutofillContext(true);
          expect(h.autoSaveInFlight).assertEqual(true);
          await handled;

          expect(saveCalls).assertEqual(0);
          expect(h.autoSaveInFlight).assertEqual(false);
          expect(h.pendingSaveUserCallback).assertEqual(undefined);
          expect(h.configuration).assertEqual(null);
          expect(h.autofillConfiguration).assertEqual(null);
          expect(h.autofillFieldTexts.size).assertEqual(0);
        } finally {
          helper.requestAutoSave = originalRequestAutoSave;
          helper.getCachedHostInfo = originalGetCachedHostInfo;
        }
      });
    })

    it('applyAutofillValues_empty_skips_and_nonempty_restores_in_order', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const calls: string[] = [];
      h.autofill = (values: Map<number, string>) => { calls.push(`apply:${values.size}`); };
      h.restoreImeInputSession = () => { calls.push('restore'); };
      const values = new Map<number, string>();
      values.set(3, 'filled');

      h.applyAutofillValues(new Map<number, string>());
      expect(calls.length).assertEqual(0);
      h.applyAutofillValues(values);
      expect(calls.join(',')).assertEqual('apply:1,restore');
    })

    it('restoreImeInputSession_none_input_keeps_pending_state', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.NONE);
      h.pendingAutofillAfterImeAttach = true;
      h.pendingAutofillRequest = true;
      const focusedViewIds: string[] = [];

      await withFakeFocus(focusedViewIds, async () => { h.restoreImeInputSession(); });

      expect(focusedViewIds.length).assertEqual(0);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(true);
      expect(h.pendingAutofillRequest).assertEqual(true);
      expect(h.keyboardFocusState).assertEqual(false);
    })

    it('restoreImeInputSession_healthy_session_only_restores_focus', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      h.isInputMethodAttached = true;
      h.imcFlag = true;
      h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      h.pendingAutofillAfterImeAttach = true;
      h.pendingAutofillRequest = true;
      const focusedViewIds: string[] = [];

      await withFakeFocus(focusedViewIds, async () => { h.restoreImeInputSession(); });

      expect(focusedViewIds.join(',')).assertEqual(h.focusViewId);
      expect(h.keyboardFocusState).assertEqual(true);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(false);
      expect(h.pendingAutofillRequest).assertEqual(false);
      expect(fake.detachCalls).assertEqual(0);
    })

    it('restoreImeInputSession_detach_success_reattaches_and_relistens', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      h.isInputMethodAttached = true;
      const calls: string[] = [];
      let markListened: Function = () => {};
      const listened = new Promise<void>((resolve) => { markListened = resolve; });
      h.cancelListenKeyBoardEvent = () => { calls.push('cancel'); };
      h.attach = async (showKeyboard: boolean) => {
        calls.push(`attach:${showKeyboard}`);
        h.isInputMethodAttached = true;
        h.keyboardStatus = inputMethod.KeyboardStatus.SHOW;
      };
      h.listenKeyBoardEvent = () => { calls.push('listen'); markListened(); };
      const focusedViewIds: string[] = [];

      await withFakeFocus(focusedViewIds, async () => {
        h.restoreImeInputSession();
        await listened;
      });

      expect(fake.detachCalls).assertEqual(1);
      expect(calls.join(',')).assertEqual('cancel,attach:true,listen');
      expect(h.isInputMethodAttached).assertEqual(true);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
      expect(h.keyboardFocusState).assertEqual(true);
      expect(focusedViewIds.join(',')).assertEqual(h.focusViewId);
    })

    it('restoreImeInputSession_detach_failure_falls_back_to_show', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      fake.detachError = new FakeBusinessError(12800108, 'restore detach failed');
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      let showCalls = 0;
      let markShown: Function = () => {};
      const shown = new Promise<void>((resolve) => { markShown = resolve; });
      h.showTextInput = async () => { showCalls++; markShown(); };
      const focusedViewIds: string[] = [];

      await withFakeFocus(focusedViewIds, async () => {
        h.restoreImeInputSession();
        await shown;
      });

      expect(fake.detachCalls).assertEqual(1);
      expect(showCalls).assertEqual(1);
      expect(h.keyboardFocusState).assertEqual(true);
      expect(focusedViewIds.join(',')).assertEqual(h.focusViewId);
    })

    it('notifyViewEntered_invalid_rect_defers_before_host_lookup', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 1805);
      h.flutterViewContext = {} as Any;
      h.lastClientRect = null;
      let hostCalls = 0;
      h.ensureAutoFillHostInfo = () => { hostCalls++; return Promise.resolve(makeHostInfo()); };

      h.notifyViewEntered();

      expect(h.pendingAutofillRequest).assertEqual(true);
      expect(h.autoFillRequestInFlight).assertEqual(false);
      expect(hostCalls).assertEqual(0);
    })

    it('notifyViewEntered_success_tracks_client_and_applies_values', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const helper: Any = OhosAutoFillHelper as Any;
      const originalRequestAutoFill: Function = helper.requestAutoFill;
      let successCallback: (values: Map<number, string>) => void = () => {};
      let markRequested: Function = () => {};
      const requested = new Promise<void>((resolve) => { markRequested = resolve; });
      let requestedViewData: Any = null;
      let requestedType = -1;
      let appliedValues: Map<number, string> | null = null;
      try {
        helper.requestAutoFill = (uiContext: Any, viewData: Any, autoFillType: number,
          onSuccess: (values: Map<number, string>) => void, onFailure: (errCode: number) => void) => {
          requestedViewData = viewData;
          requestedType = autoFillType;
          successCallback = onSuccess;
          markRequested();
        };
        h.ensureAutoFillHostInfo = () => Promise.resolve(makeHostInfo());
        h.applyAutofillValues = (values: Map<number, string>) => { appliedValues = values; };
        activateAutofill(h, 1806);
        h.flutterViewContext = {} as Any;
        h.lastClientRect = { left: 0, top: 0, width: 100, height: 50 };

        h.notifyViewEntered();
        expect(h.autoFillSessionActive).assertEqual(true);
        expect(h.autoFillRequestInFlight).assertEqual(true);
        await requested;
        const values = new Map<number, string>();
        values.set(h.nodeIdFor('pass'), 'filled-secret');
        successCallback(values);

        expect(appliedValues === values).assertTrue();
        expect(h.autoFillRequestInFlight).assertEqual(false);
        expect(h.autoFillSessionActive).assertEqual(false);
        expect(h.autoFillRequestedClientId).assertEqual(1806);
        expect(requestedType).assertEqual(1);
        expect(requestedViewData.pageNodeInfos.length).assertEqual(1);
        expect(requestedViewData.pageNodeInfos[0].isFocus).assertEqual(true);
      } finally {
        helper.requestAutoFill = originalRequestAutoFill;
      }
    })

    it('detach_forwards_controller_callback_errors', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      fake.detachCallbackError = new FakeBusinessError(12800109, 'detach callback failed');
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;

      textInputPlugin.detach();

      expect(fake.detachCalls).assertEqual(1);
    })

    it('setAutofillUiContext_updates_handler_context', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const context: UIContext = {} as Any as UIContext;

      textInputPlugin.setAutofillUiContext(context);

      expect(h.flutterViewContext === context).assertEqual(true);
    })

    it('setEditableSizeAndTransform_is_a_safe_noop', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      // The handler method is an empty override (a true no-op): snapshot the
      // observable handler state before/after and prove nothing moved.
      const inputTargetBefore: Any = h.inputTarget;
      const editableBefore: string = h.mEditable.getStringCache();
      let threw = false;
      try {
        h.setEditableSizeAndTransform(100, 50, new Array<number>());
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      expect(h.inputTarget === inputTargetBefore).assertTrue();
      expect(h.mEditable.getStringCache()).assertEqual(editableBefore);
    })

    it('isActiveHandler_without_channel_defaults_to_true', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const originalChannel: Any = h.owningChannel;
      try {
        h.owningChannel = null;
        expect(h.isActiveHandler()).assertEqual(true);
      } finally {
        h.owningChannel = originalChannel;
      }
    })

    it('requestAutofill_applies_every_decision_to_pending_state', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      let enteredCalls = 0;
      h.notifyViewEntered = () => { enteredCalls++; };

      h.evaluateAutofillRequest = () => 'reject';
      h.requestAutofill();
      expect(h.pendingAutofillRequest).assertEqual(false);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(false);

      h.evaluateAutofillRequest = () => 'wait-rect';
      h.requestAutofill();
      expect(h.pendingAutofillRequest).assertEqual(true);

      h.pendingAutofillRequest = false;
      h.evaluateAutofillRequest = () => 'wait-ime';
      h.requestAutofill();
      expect(h.pendingAutofillAfterImeAttach).assertEqual(true);

      h.pendingAutofillRequest = true;
      h.evaluateAutofillRequest = () => 'proceed';
      h.requestAutofill();
      expect(h.pendingAutofillRequest).assertEqual(false);
      expect(h.pendingAutofillAfterImeAttach).assertEqual(false);
      expect(enteredCalls).assertEqual(1);
    })

    it('getSaveNapiBridge_forwards_both_callbacks_and_clears_pending', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const bridge: Any = h.getSaveNapiBridge();
      let successCalls = 0;
      let failureCalls = 0;
      h.pendingSaveUserCallback = {
        onSuccess: () => { successCalls++; },
        onFailure: () => { failureCalls++; },
      };

      bridge.onFailure();
      bridge.onFailure();
      expect(failureCalls).assertEqual(1);
      expect(successCalls).assertEqual(0);
      expect(h.pendingSaveUserCallback).assertEqual(undefined);

      h.pendingSaveUserCallback = {
        onSuccess: () => { successCalls++; },
        onFailure: () => { failureCalls++; },
      };
      bridge.onSuccess();
      expect(successCalls).assertEqual(1);
      expect(failureCalls).assertEqual(1);
      expect(h.pendingSaveUserCallback).assertEqual(undefined);
    })

    it('attach_success_applies_handle_attach_callback', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.configuration = makeConfigKind(undefined, [], inputMethod.TextInputType.TEXT, PointerDeviceKind.TOUCH);
      h.registerPreviewTextCallbacks = () => {};
      h.detachIfBackground = async () => false;
      let pendingCalls = 0;
      h.maybeRunPendingAutofillRequest = () => { pendingCalls++; };

      await h.attach(true);

      expect(fake.attachCalls).assertEqual(1);
      expect(fake.lastAttachShowKeyboard).assertEqual(true);
      expect(fake.lastAttachTextConfig === h.textConfig).assertEqual(true);
      expect(h.isInputMethodAttached).assertEqual(true);
      expect(h.keyboardStatus).assertEqual(inputMethod.KeyboardStatus.SHOW);
      expect(pendingCalls).assertEqual(1);
    })

    it('clearAutofillContext_resets_configuration_rectangles_and_maps', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 1900);
      h.lastClientRect = { left: 1, top: 2, width: 30, height: 40 };
      h.lastPageRect = { left: 0, top: 0, width: 300, height: 400 };
      h.fieldRects.set('pass', { left: 1, top: 2, width: 30, height: 40 });

      h.clearAutofillContext();

      expect(h.configuration).assertEqual(null);
      expect(h.autofillConfiguration).assertEqual(null);
      expect(h.nodeIdMap.size).assertEqual(0);
      expect(h.lastClientRect).assertEqual(null);
      expect(h.lastPageRect).assertEqual(null);
      expect(h.fieldRects.size).assertEqual(0);
    })

    it('ensureAutoFillHostInfo_uses_cache_and_loads_only_once', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const helper: Any = OhosAutoFillHelper as Any;
      const originalLoadHostInfo: Function = helper.loadHostInfo;
      try {
        const cached = makeHostInfo('com.example.cached');
        h.autoFillHostInfo = cached;
        const first: AutoFillHostInfo = await h.ensureAutoFillHostInfo();
        expect(first === cached).assertEqual(true);

        const loaded = makeHostInfo('com.example.loaded');
        let loadCalls = 0;
        helper.loadHostInfo = () => {
          loadCalls++;
          return Promise.resolve(loaded);
        };
        h.autoFillHostInfo = null;
        const second: AutoFillHostInfo = await h.ensureAutoFillHostInfo();
        const third: AutoFillHostInfo = await h.ensureAutoFillHostInfo();
        expect(second === loaded).assertEqual(true);
        expect(third === loaded).assertEqual(true);
        expect(loadCalls).assertEqual(1);
      } finally {
        helper.loadHostInfo = originalLoadHostInfo;
      }
    })

    it('applyAutofillEditingState_pushes_selection_when_ime_is_attached', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 1902);
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.isInputMethodAttached = true;
      const channel: Any = textInputChannelMock as Any;
      let updateCalls = 0;
      let updatedClientId = -1;
      let updatedText = '';
      channel.updateEditingState = (clientId: number, text: string) => {
        updateCalls++;
        updatedClientId = clientId;
        updatedText = text;
      };
      const state = new TextEditState('filled', 2, 3, 0, 1);

      h.applyAutofillEditingState(state);

      expect(h.mEditable.getStringCache()).assertEqual('filled');
      // The ListenableEditingState subscriber pushes the new text first, then
      // applyAutofillEditingState pushes the selection explicitly: two updates.
      expect(updateCalls).assertEqual(2);
      expect(updatedClientId).assertEqual(1902);
      expect(updatedText).assertEqual('filled');
      // The ListenableEditingState subscriber's notifyValueChanged pushes the
      // selection first, then applyAutofillEditingState pushes it explicitly.
      expect(fake.changeSelectionCalls).assertEqual(2);
      expect(fake.lastSelectionText).assertEqual('filled');
      expect(fake.lastSelectionStart).assertEqual(2);
      expect(fake.lastSelectionEnd).assertEqual(3);
    })

    it('applyFieldTextsSnapshot_updates_values_and_can_clear_focus', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 1903);
      const viewData: Any = OhosAutoFillHelper.buildViewData(
        makeHostInfo(), h.configuration, h.nodeIdMap, null, null);
      const texts = new Map<string, string>();
      texts.set('pass', 'typed-secret');

      h.applyFieldTextsSnapshotToViewData(viewData, texts, true);

      expect(viewData.pageNodeInfos[0].value).assertEqual('typed-secret');
      expect(viewData.pageNodeInfos[0].isFocus).assertEqual(false);
    })

    it('autofill_skips_plain_empty_and_mismatched_field_values', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      activateAutofill(h, 1904);
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      const channel: Any = textInputChannelMock as Any;
      let taggedUpdates = 0;
      channel.updateEditingStateWithTag = () => { taggedUpdates++; };
      h.autofillConfiguration.set('plain', makeConfig(undefined, [], inputMethod.TextInputType.TEXT));
      h.autofillConfiguration.set('alias', makeFieldConfig('real', ['username'], 'fallback'));
      h.nodeIdMap.set('plain', 6);
      h.nodeIdMap.set('alias', 7);
      const values = new Map<number, string>();
      values.set(h.nodeIdFor('pass'), '');
      values.set(h.nodeIdFor('plain'), 'ignored-plain');
      values.set(h.nodeIdFor('alias'), 'ignored-mismatch');

      h.autofill(values);

      expect(h.autofillFieldTexts.size).assertEqual(0);
      expect(fake.changeSelectionCalls).assertEqual(0);
      expect(taggedUpdates).assertEqual(0);
    })

    it('notifyViewEntered_stale_configuration_cancels_inflight_request', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const helper: Any = OhosAutoFillHelper as Any;
      const originalRequestAutoFill: Function = helper.requestAutoFill;
      let requestCalls = 0;
      try {
        helper.requestAutoFill = () => { requestCalls++; };
        let resolveHost: Function = () => {};
        const hostPromise = new Promise<AutoFillHostInfo>((resolve) => { resolveHost = resolve; });
        h.ensureAutoFillHostInfo = () => hostPromise;
        activateAutofill(h, 1905);
        h.flutterViewContext = {} as Any;
        h.lastClientRect = { left: 0, top: 0, width: 100, height: 50 };

        h.notifyViewEntered();
        expect(h.autoFillRequestInFlight).assertEqual(true);
        h.configuration = null;
        resolveHost(makeHostInfo());
        await hostPromise;

        expect(h.autoFillRequestInFlight).assertEqual(false);
        expect(requestCalls).assertEqual(0);
      } finally {
        helper.requestAutoFill = originalRequestAutoFill;
      }
    })

    it('notifyViewEntered_host_failure_releases_inflight_request', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const helper: Any = OhosAutoFillHelper as Any;
      const originalRequestAutoFill: Function = helper.requestAutoFill;
      let requestCalls = 0;
      try {
        helper.requestAutoFill = () => { requestCalls++; };
        let rejectHost: Function = () => {};
        const hostPromise = new Promise<AutoFillHostInfo>((resolve, reject) => { rejectHost = reject; });
        h.ensureAutoFillHostInfo = () => hostPromise;
        activateAutofill(h, 1906);
        h.flutterViewContext = {} as Any;
        h.lastClientRect = { left: 0, top: 0, width: 100, height: 50 };

        h.notifyViewEntered();
        expect(h.autoFillRequestInFlight).assertEqual(true);
        rejectHost(new FakeBusinessError(12800110, 'host lookup failed'));
        await hostPromise.catch(() => {});

        expect(h.autoFillRequestInFlight).assertEqual(false);
        expect(requestCalls).assertEqual(0);
      } finally {
        helper.requestAutoFill = originalRequestAutoFill;
      }
    })

    it('notifyViewEntered_cancel_result_suppresses_client_and_restores_ime', 0, async () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const helper: Any = OhosAutoFillHelper as Any;
      const originalRequestAutoFill: Function = helper.requestAutoFill;
      let failureCallback: (errCode: number) => void = () => {};
      let markRequested: Function = () => {};
      const requested = new Promise<void>((resolve) => { markRequested = resolve; });
      let restoreCalls = 0;
      try {
        helper.requestAutoFill = (uiContext: Any, viewData: Any, autoFillType: number,
          onSuccess: (values: Map<number, string>) => void, onFailure: (errCode: number) => void) => {
          failureCallback = onFailure;
          markRequested();
        };
        h.ensureAutoFillHostInfo = () => Promise.resolve(makeHostInfo());
        h.restoreImeInputSession = () => { restoreCalls++; };
        activateAutofill(h, 1907);
        h.flutterViewContext = {} as Any;
        h.lastClientRect = { left: 0, top: 0, width: 100, height: 50 };

        h.notifyViewEntered();
        await requested;
        failureCallback(2);

        expect(h.autoFillRequestInFlight).assertEqual(false);
        expect(h.autoFillSessionActive).assertEqual(false);
        expect(h.autofillSuppressedClientId).assertEqual(1907);
        expect(restoreCalls).assertEqual(1);
      } finally {
        helper.requestAutoFill = originalRequestAutoFill;
      }
    })
  })

  describe('TextInputPluginPreviewTest', () => {
    let textInputChannelMock: TextInputChannel;
    let textInputPlugin: TextInputPlugin;
    beforeEach(() => {
      let context: common.Context = getContext();
      const assetManager = context.resourceManager;
      const flutterNapi = FlutterInjector.getInstance().getFlutterNapi();
      const dartExecutor = new DartExecutor(flutterNapi, assetManager);
      textInputChannelMock = new TextInputChannel(dartExecutor);
      textInputPlugin = new TextInputPlugin(textInputChannelMock, "oh_flutter_preview_1", undefined);
    })

    it('finishPreview_clears_staging_and_pushes_cache', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      stagePreview(h, "ni'hao", 'ni', 0, 2, 2, 2);
      let threw = false;
      try {
        h.finishPreviewTextCallback();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertFalse();
      // Finish commits locally: preview cleared, staging off, cache intact.
      expect(h.mEditable.getPreviewText()).assertEqual('');
      expect(h.mEditable.isPreviewStagingActive()).assertEqual(false);
      expect(h.mEditable.getStringCache()).assertEqual("ni'hao");
      // The IMC push is deferred to the IME echo: finishPreviewTextCallback arms
      // mConsumeNextInsertTextIfEquals, and the follow-up insertText('ni') is consumed and
      // synced via syncImcSelectionAfterEditableChange -> changeSelection(cache, 2, 2).
      (h as ESObject).insertTextCallback('ni');
      expect(fake.lastSelectionText).assertEqual("ni'hao");
      expect(fake.lastSelectionStart).assertEqual(2);
      expect(fake.lastSelectionEnd).assertEqual(2);
    })

    it('notifySelectionToFramework_forwards_selection', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.notifySelectionToFramework('abc', 2, 3);
      expect(fake.lastSelectionText).assertEqual('abc');
      expect(fake.lastSelectionStart).assertEqual(2);
      expect(fake.lastSelectionEnd).assertEqual(3);
    })

    it('getEditingState_returns_handler_editable', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.mEditable.setStringCache('proxy-cache');
      expect(textInputPlugin.getEditingState().getStringCache()).assertEqual('proxy-cache');
    })

    it('getKeyboardFocusState_reflects_flag', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.keyboardFocusState = true;
      expect(h.getKeyboardFocusState()).assertEqual(true);
      h.keyboardFocusState = false;
      expect(h.getKeyboardFocusState()).assertEqual(false);
    })

    it('setLastInputType_records_type', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setLastInputType(inputMethod.TextInputType.NUMBER);
      expect(h.lastInputType).assertEqual(inputMethod.TextInputType.NUMBER);
      h.setLastInputType(undefined);
      expect(h.lastInputType).assertEqual(undefined);
    })

    it('cacheMethodCall_is_noop', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      let threw = false;
      try {
        h.cacheMethodCall();
      } catch (e) {
        threw = true;
      }
      expect(threw).assertFalse();
    })

    it('setAutoFillPageRect_records_rect', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      h.setAutoFillPageRect(1, 2, 300, 400);
      expect(h.lastPageRect.left).assertEqual(1);
      expect(h.lastPageRect.top).assertEqual(2);
      expect(h.lastPageRect.width).assertEqual(300);
      expect(h.lastPageRect.height).assertEqual(400);
    })

    it('hasSecureKeyboardInSwitch_compares_last_input_type', 0, () => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      const fake = new FakeInputMethodController();
      h.inputMethodController = fake as Any as inputMethod.InputMethodController;
      h.setLastInputType(inputMethod.TextInputType.TEXT);
      h.configuration = makeConfig(undefined, [], inputMethod.TextInputType.TEXT);
      expect(h.hasSecureKeyboardInSwitch()).assertEqual(false);
      h.setLastInputType(inputMethod.TextInputType.VISIBLE_PASSWORD);
      expect(h.hasSecureKeyboardInSwitch()).assertEqual(true);
    })

    it('getEditingState_returns_own_editable_when_self_is_active', 0, () => {
      // Single-view case: this plugin's handler IS the channel-active one.
      const own = textInputPlugin.getEditingState();
      const active: ESObject = textInputChannelMock.textInputMethodHandler!;
      const ownViaHandler: ListenableEditingState = active.mEditable;
      expect(own === ownViaHandler).assertTrue();
    })

    it('getEditingState_routes_to_active_handler_state_across_views', 0, () => {
      // Multi-view shared-engine case: a second plugin registers AFTER the
      // first, making the second's handler the channel-active one. The first
      // plugin's getEditingState() must route to the ACTIVE handler's
      // editable — key-driven inserts must land in the handler that owns the
      // focused text client, otherwise the framework drops them (stale
      // clientId).
      let secondChannel: TextInputChannel = textInputChannelMock;
      const secondPlugin = new TextInputPlugin(secondChannel, 'oh_flutter_state_2', undefined);
      const activeHandler: ESObject = secondChannel.textInputMethodHandler!;
      const activeEditable: ListenableEditingState = activeHandler.mEditable;
      expect(textInputPlugin.getEditingState() === activeEditable).assertTrue();
      // The active plugin itself still returns its own editable.
      expect(secondPlugin.getEditingState() === activeEditable).assertTrue();
    })

    it('getEditingState_falls_back_to_own_editable_without_accessor', 0, () => {
      // Active handler is another view's but registered WITHOUT an editing
      // state accessor (legacy single-slot path): getActiveEditingState()
      // returns null and the routing must fall back to this plugin's own
      // editable rather than null (KeyEventHandler dereferences it).
      let secondChannel: TextInputChannel = textInputChannelMock;
      const legacyHandler: ESObject = {} as ESObject;
      secondChannel.setTextInputMethodHandler(legacyHandler);
      const own = textInputPlugin.getEditingState();
      const ownViaHandler: ListenableEditingState =
        (textInputPlugin as ESObject).mTextInputHandler.mEditable;
      expect(own === ownViaHandler).assertTrue();
    })

    it('destroy_active_handler_releases_and_reactivates_previous', 0, () => {
      // View A attaches first, view B second (B is active). Destroying B
      // must remove its handler from the stack and re-activate A's handler
      // with its viewId context — the core multi-view teardown contract.
      const secondPlugin = new TextInputPlugin(textInputChannelMock, 'oh_flutter_state_2', undefined);
      expect(textInputChannelMock.textInputMethodHandler === (secondPlugin as ESObject).mTextInputHandler).assertTrue();
      secondPlugin.destroy();
      expect(textInputChannelMock.textInputMethodHandler === (textInputPlugin as ESObject).mTextInputHandler).assertTrue();
      // This describe's plugin was registered with 'oh_flutter_preview_1'
      // (see the TextInputPluginPreviewTest beforeEach); the re-activated
      // callback must restore THAT viewId context.
      expect(textInputChannelMock.textInputCallback?.viewId).assertEqual('oh_flutter_preview_1');
    })

    it('destroy_non_active_handler_skips_imc_detach', 0, () => {
      // View B is active; destroying View A (non-active) must NOT touch the
      // process-wide IMC: no detach()/hideTextInput() on its controller, and
      // the active handler reference stays unchanged. Guards the regression
      // where a background view's teardown collapses the active view's
      // keyboard via the singleton IMC.
      const secondPlugin = new TextInputPlugin(textInputChannelMock, 'oh_flutter_state_2', undefined);
      const activeHandler: ESObject = textInputChannelMock.textInputMethodHandler!;
      // Inject a recording fake into the NON-active handler's controller.
      const fake = new FakeInputMethodController();
      const nonActiveHandler: ESObject = (textInputPlugin as ESObject).mTextInputHandler;
      nonActiveHandler.inputMethodController = fake as ESObject as inputMethod.InputMethodController;
      textInputPlugin.destroy();
      expect(fake.detachCalls).assertEqual(0);
      expect(fake.hideTextInputCalls).assertEqual(0);
      expect(textInputChannelMock.textInputMethodHandler === activeHandler).assertTrue();
    })

    it('handleChangeFocus_queries_input_devices_without_showing_the_ime', 0, async (done: Function) => {
      const h: ESObject = textInputChannelMock.textInputMethodHandler!;
      // keyboardFocusState=false keeps the reattach path out of scope; the
      // real inputDevice.getDeviceList callback still runs and iterates the
      // device list on this hardware. The IME must stay detached throughout:
      // that is the observable proxy for "did not show the IME" (the
      // inputDevice namespace itself is on the do-not-mock list).
      (h as Any).keyboardFocusState = false;
      (h as Any).isInputMethodAttached = false;
      let threw = false;
      try {
        (h as Any).handleChangeFocus(false);
        (h as Any).handleChangeFocus(true);
      } catch (e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      // Wait for the real getDeviceList callback to drain (bounded poll on
      // the observable state instead of a blind sleep).
      for (let i = 0; i < 4; i++) {
        await new Promise<void>((resolve: Function) => setTimeout(resolve, 50));
      }
      expect((h as Any).isInputMethodAttached).assertEqual(false);
      expect((h as Any).keyboardFocusState).assertEqual(false);
      done();
    })
  })
}
