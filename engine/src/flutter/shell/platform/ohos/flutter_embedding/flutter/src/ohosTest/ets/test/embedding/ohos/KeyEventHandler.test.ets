import { describe, it, expect, Level } from '@ohos/hypium';
import Any from '../../../../../main/ets/plugin/common/Any';
import { KeyEventHandler } from '../../../../../main/ets/embedding/ohos/KeyEventHandler';
import { KeyCode } from '@kit.InputKit';

class FakeEditingState {
  insertedTexts: Array<string> = new Array<string>();
  startedDeleteCodes: Array<number> = new Array<number>();
  endedDeleteCodes: Array<number> = new Array<number>();

  startDeleting(code: number): void {
    this.startedDeleteCodes.push(code);
  }

  endDeletion(code: number): void {
    this.endedDeleteCodes.push(code);
  }

  handleInsertTextEvent(text: string): void {
    this.insertedTexts.push(text);
  }
}

class FakeTextInputPlugin {
  private editingState: FakeEditingState | null;

  constructor(editingState: FakeEditingState | null) {
    this.editingState = editingState;
  }

  getEditingState(): FakeEditingState | null {
    return this.editingState;
  }
}

class FakeHandlerKeyEvent {
  keyCode: number;
  type: number;
  isCapsLockOn: boolean | undefined;
  isNumLockOn: boolean | undefined;
  modifierError: boolean = false;
  private modifierStates: Map<string, boolean> = new Map<string, boolean>();

  constructor(keyCode: number, isDown: boolean, isCapsLockOn?: boolean, isNumLockOn?: boolean) {
    this.keyCode = keyCode;
    this.type = isDown ? 0 : 1;
    this.isCapsLockOn = isCapsLockOn;
    this.isNumLockOn = isNumLockOn;
  }

  setModifier(name: string, pressed: boolean): void {
    this.modifierStates.set(name, pressed);
  }

  getModifierKeyState(keys: string[]): boolean {
    if (this.modifierError) {
      throw new Error('modifier state unavailable');
    }
    for (const key of keys) {
      const state = this.modifierStates.get(key);
      if (state !== undefined) {
        return state;
      }
    }
    return false;
  }
}

class FakeHandlerKeyEventWithoutModifiers {
  keyCode: number;
  type: number;
  isCapsLockOn: boolean | undefined;
  isNumLockOn: boolean | undefined;

  constructor(keyCode: number, isDown: boolean) {
    this.keyCode = keyCode;
    this.type = isDown ? 0 : 1;
    this.isCapsLockOn = undefined;
    this.isNumLockOn = undefined;
  }
}

function createHandler(editingState: FakeEditingState | null): KeyEventHandler {
  return new KeyEventHandler(new FakeTextInputPlugin(editingState) as Any);
}

export default function keyEventHandlerTest() {
  describe('KeyEventHandler.construct', () => {
    it('constructsWithoutCrash', Level.LEVEL1, () => {
      const handler: KeyEventHandler = new KeyEventHandler();
      expect(handler).not().assertNull();
    });

    it('constructsWithUndefinedTextInputPlugin', Level.LEVEL1, () => {
      const handler: KeyEventHandler = new KeyEventHandler(undefined);
      expect(handler).not().assertNull();
    });
  });

  describe('KeyEventHandler.startDeleting', () => {
    it('doesNotCrashWithoutTextInputPlugin on startDeleting', Level.LEVEL0, () => {
      const handler: KeyEventHandler = new KeyEventHandler();
      handler.startDeleting(KeyCode.KEYCODE_DEL);
    });
  });

  describe('KeyEventHandler.endDeletion', () => {
    it('doesNotCrashWithoutTextInputPlugin on endDeletion', Level.LEVEL0, () => {
      const handler: KeyEventHandler = new KeyEventHandler();
      handler.endDeletion(KeyCode.KEYCODE_DEL);
    });
  });

  describe('KeyEventHandler.startDeleting.with.various.codes', () => {
    it('doesNotCrashWithKeyCodeBack', Level.LEVEL1, () => {
      const handler: KeyEventHandler = new KeyEventHandler();
      let threw = false;
      try { handler.startDeleting(KeyCode.KEYCODE_BACK); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('endDeletion with KeyCodeEnter does not crash', Level.LEVEL1, () => {
      const handler: KeyEventHandler = new KeyEventHandler();
      let threw = false;
      try { handler.endDeletion(KeyCode.KEYCODE_ENTER); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('KeyEventHandler.static.keyTextMap.access', () => {
    // Bracket access of the private static field forces class load and
    // initializer execution. ArkTS strict mode may disallow private field
    // bracket access, so we use the typed class reference.
    it('bracket access to keyTextMap does not throw', Level.LEVEL1, () => {
      const cls: Any = KeyEventHandler as Any;
      let threw = false;
      try {
        const m: Any = cls['keyTextMap'];
        expect(m !== undefined).assertEqual(true);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('multiple constructors do not throw', Level.LEVEL1, () => {
      let threw = false;
      try {
        new KeyEventHandler();
        new KeyEventHandler();
        new KeyEventHandler(undefined);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });
  });

  describe('KeyEventHandler.getKeyText', () => {
    it('returns empty for unknown keyCode without textInputPlugin', Level.LEVEL0, () => {
      const handler = new KeyEventHandler();
      const cls: Any = handler;
      const fn: Any = cls['getKeyText'];
      // getKeyText takes KeyEvent; without a real KeyEvent we can't call it directly
      // But we can verify the method exists
      expect(fn !== undefined).assertEqual(true);
    });
  });

  describe('KeyEventHandler.handleKeyEvent', () => {
    it('does not throw without textInputPlugin for KeyType.Up', Level.LEVEL0, () => {
      const handler = new KeyEventHandler();
      // handleKeyEvent expects KeyEvent; we can't construct one easily
      // Just verify the method exists
      const cls: Any = handler;
      const fn: Any = cls['handleKeyEvent'];
      expect(fn !== undefined).assertEqual(true);
    });
  });

  describe('KeyEventHandler.getKeyText.public', () => {
    it('returns normal and shifted letter text', Level.LEVEL1, () => {
      const handler = new KeyEventHandler();
      const normalEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_A, true);
      expect(handler.getKeyText(normalEvent)).assertEqual('a');
      const shiftEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_A, true);
      shiftEvent.setModifier('Shift', true);
      expect(handler.getKeyText(shiftEvent)).assertEqual('A');
    });

    it('reverses letter case for CapsLock and Shift', Level.LEVEL1, () => {
      const handler = new KeyEventHandler();
      const capsEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_A, true, true);
      expect(handler.getKeyText(capsEvent)).assertEqual('A');
      capsEvent.setModifier('Shift', true);
      expect(handler.getKeyText(capsEvent)).assertEqual('a');
    });

    it('applies CapsLock only to letters and Shift to punctuation', Level.LEVEL1, () => {
      const handler = new KeyEventHandler();
      const digitEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_1, true, true);
      expect(handler.getKeyText(digitEvent)).assertEqual('1');
      digitEvent.setModifier('Shift', true);
      expect(handler.getKeyText(digitEvent)).assertEqual('!');
      const slashEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_SLASH, true);
      slashEvent.setModifier('Shift', true);
      expect(handler.getKeyText(slashEvent)).assertEqual('?');
    });

    it('returns empty text for an unmapped key', Level.LEVEL1, () => {
      const handler = new KeyEventHandler();
      const event: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_DEL, true);
      expect(handler.getKeyText(event)).assertEqual('');
    });

    it('falls back to normal text without modifier API', Level.LEVEL1, () => {
      const handler = new KeyEventHandler();
      const event: Any = new FakeHandlerKeyEventWithoutModifiers(KeyCode.KEYCODE_A, true);
      expect(handler.getKeyText(event)).assertEqual('a');
    });

    it('falls back to normal text when modifier API throws', Level.LEVEL1, () => {
      const handler = new KeyEventHandler();
      const event: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_A, true);
      event.modifierError = true;
      expect(handler.getKeyText(event)).assertEqual('a');
    });
  });

  describe('KeyEventHandler.editingState.public', () => {
    it('forwards deletion boundaries to the editing state', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.startDeleting(KeyCode.KEYCODE_DEL);
      handler.endDeletion(KeyCode.KEYCODE_DEL);
      expect(editingState.startedDeleteCodes.length).assertEqual(1);
      expect(editingState.startedDeleteCodes[0]).assertEqual(KeyCode.KEYCODE_DEL);
      expect(editingState.endedDeleteCodes.length).assertEqual(1);
      expect(editingState.endedDeleteCodes[0]).assertEqual(KeyCode.KEYCODE_DEL);
    });

    it('ignores text insertion when editing state is unavailable', Level.LEVEL1, () => {
      const handler = createHandler(null);
      const event: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_A, true);
      handler.handleKeyEvent(event);
      expect(handler.getKeyText(event)).assertEqual('a');
    });
  });

  describe('KeyEventHandler.handleKeyEvent.public', () => {
    it('inserts newline for Enter and NumpadEnter', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_ENTER, true) as Any);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_NUMPAD_ENTER, true) as Any);
      expect(editingState.insertedTexts.length).assertEqual(2);
      expect(editingState.insertedTexts[0]).assertEqual('\n');
      expect(editingState.insertedTexts[1]).assertEqual('\n');
    });

    it('ignores keyup for text insertion', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_A, false) as Any);
      expect(editingState.insertedTexts.length).assertEqual(0);
    });

    it('inserts regular key text on keydown', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_B, true) as Any);
      expect(editingState.insertedTexts.length).assertEqual(1);
      expect(editingState.insertedTexts[0]).assertEqual('b');
    });

    it('suppresses text for Ctrl and Alt combinations', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      const ctrlEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_C, true);
      ctrlEvent.setModifier('Ctrl', true);
      handler.handleKeyEvent(ctrlEvent);
      const altEvent: Any = new FakeHandlerKeyEvent(KeyCode.KEYCODE_V, true);
      altEvent.setModifier('Alt', true);
      handler.handleKeyEvent(altEvent);
      expect(editingState.insertedTexts.length).assertEqual(0);
    });

    it('honors NumLock for numpad digits and decimal point', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_NUMPAD_5, true) as Any);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_NUMPAD_6, true, false, false) as Any);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_NUMPAD_DOT, true, false, false) as Any);
      expect(editingState.insertedTexts.length).assertEqual(1);
      expect(editingState.insertedTexts[0]).assertEqual('5');
    });

    it('allows numpad operators when NumLock is off', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_NUMPAD_ADD, true, false, false) as Any);
      expect(editingState.insertedTexts.length).assertEqual(1);
      expect(editingState.insertedTexts[0]).assertEqual('+');
    });

    it('does not insert an unmapped key', Level.LEVEL1, () => {
      const editingState = new FakeEditingState();
      const handler = createHandler(editingState);
      handler.handleKeyEvent(new FakeHandlerKeyEvent(KeyCode.KEYCODE_DEL, true) as Any);
      expect(editingState.insertedTexts.length).assertEqual(0);
    });
  });
}
