import { describe, it, expect, Level } from '@ohos/hypium';
import DartExecutor from '../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterNapi from '../../../../../main/ets/embedding/engine/FlutterNapi';
import FlutterEngine from '../../../../../main/ets/embedding/engine/FlutterEngine';
import KeyboardManager from '../../../../../main/ets/embedding/ohos/KeyboardManager';
import TextInputPlugin from '../../../../../main/ets/plugin/editing/TextInputPlugin';
import TextInputChannel from '../../../../../main/ets/embedding/engine/systemchannels/TextInputChannel';
import resourceManager from '@ohos.resourceManager';
import { common } from '@kit.AbilityKit';
import { KeyCode } from '@kit.InputKit';
import Any from '../../../../../main/ets/plugin/common/Any';

class FakeManagerResponder {
  events: Array<Any> = new Array<Any>();

  handleKeyEvent(event: Any): boolean {
    this.events.push(event);
    return true;
  }

  getPressedKeys(): Map<number, number> {
    return new Map<number, number>();
  }
}

class FakeManagerKeyEventChannel {
  keyEvents: Array<Any> = new Array<Any>();
  keyUpValues: Array<boolean> = new Array<boolean>();
  responseCount: number = 0;

  sendFlutterKeyEvent(keyEvent: Any, isKeyUp: boolean, responseHandler: Any): void {
    this.keyEvents.push(keyEvent);
    this.keyUpValues.push(isKeyUp);
    responseHandler.onFrameworkResponse(true);
    this.responseCount++;
  }
}

class FakeManagerKeyEventHandler {
  events: Array<Any> = new Array<Any>();

  handleKeyEvent(event: Any): void {
    this.events.push(event);
  }
}

class KeyboardManagerFakes {
  responder: FakeManagerResponder = new FakeManagerResponder();
  channel: FakeManagerKeyEventChannel = new FakeManagerKeyEventChannel();
  handler: FakeManagerKeyEventHandler = new FakeManagerKeyEventHandler();

  constructor(manager: KeyboardManager) {
    const target: Any = manager;
    target['keyEmbedderResponder'] = this.responder;
    target['keyEventChannel'] = this.channel;
    target['keyEventHandler'] = this.handler;
  }
}

class FakeManagerKeyEvent {
  keyCode: number;
  type: number;
  timestamp: number = 1000;

  constructor(keyCode: number, isDown: boolean) {
    this.keyCode = keyCode;
    this.type = isDown ? 0 : 1;
  }

  getModifierKeyState(keys: string[]): boolean {
    return false;
  }
}

function createKeyboardManager(): KeyboardManager {
  const context: common.Context = getContext();
  const rm: resourceManager.ResourceManager = context.resourceManager;
  const flutterNapi: FlutterNapi = new FlutterNapi();
  const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, rm);
  const engine: FlutterEngine = new FlutterEngine(context, null, flutterNapi, null);
  const textInputChannel: TextInputChannel = new TextInputChannel(dartExecutor);
  const textInputPlugin: TextInputPlugin = new TextInputPlugin(textInputChannel, '0');
  return new KeyboardManager(engine, textInputPlugin);
}

export default function keyboardManagerTest() {
  describe('KeyboardManager.construct', () => {
    it('constructsWithoutCrash', Level.LEVEL1, () => {
      const manager: KeyboardManager = createKeyboardManager();
      expect(manager).not().assertNull();
    });
  });

  describe('KeyboardManager.getKeyboardState', () => {
    it('returnsEmptyMapInitially', Level.LEVEL1, () => {
      const manager: KeyboardManager = createKeyboardManager();
      const state: Map<number, number> = manager.getKeyboardState();
      expect(state).not().assertNull();
      expect(state.size).assertEqual(0);
    });
  });

  describe('KeyboardManager.onKeyPreIme.public', () => {
    it('leaves pre IME key handling unconsumed', Level.LEVEL1, () => {
      const manager = createKeyboardManager();
      const event: Any = new FakeManagerKeyEvent(KeyCode.KEYCODE_A, true);
      expect(manager.onKeyPreIme(event)).assertEqual(false);
    });
  });

  describe('KeyboardManager.onKeyEvent.public', () => {
    it('dispatches keydown and keyup through all keyboard components', Level.LEVEL1, () => {
      const manager = createKeyboardManager();
      const fakes = new KeyboardManagerFakes(manager);
      const downEvent: Any = new FakeManagerKeyEvent(KeyCode.KEYCODE_A, true);
      expect(manager.onKeyEvent(downEvent)).assertEqual(false);
      const upEvent: Any = new FakeManagerKeyEvent(KeyCode.KEYCODE_A, false);
      expect(manager.onKeyEvent(upEvent)).assertEqual(false);

      expect(fakes.responder.events.length).assertEqual(2);
      expect(fakes.responder.events[0]).assertEqual(downEvent);
      expect(fakes.responder.events[1]).assertEqual(upEvent);
      expect(fakes.channel.keyEvents.length).assertEqual(2);
      expect(fakes.channel.keyUpValues[0]).assertEqual(false);
      expect(fakes.channel.keyUpValues[1]).assertEqual(true);
      const wrappedDown: Any = fakes.channel.keyEvents[0];
      const wrappedUp: Any = fakes.channel.keyEvents[1];
      expect(wrappedDown.event).assertEqual(downEvent);
      expect(wrappedUp.event).assertEqual(upEvent);
      expect(fakes.channel.responseCount).assertEqual(2);
      expect(fakes.handler.events.length).assertEqual(2);
      expect(fakes.handler.events[0]).assertEqual(downEvent);
      expect(fakes.handler.events[1]).assertEqual(upEvent);
    });
  });
}
