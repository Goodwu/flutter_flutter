import { describe, it, expect, Level } from '@ohos/hypium';
import DartExecutor from '../../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterNapi from '../../../../../../main/ets/embedding/engine/FlutterNapi';
import SplitViewConfigSystemChannel from '../../../../../../main/ets/embedding/engine/systemchannels/SplitViewConfigSystemChannel';
import Any from '../../../../../../main/ets/plugin/common/Any';
import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';

class FakeSplitViewResourceManager {
  mediaContent: string = 'data:image/png;base64,aWNvbg==';
  mediaCalls: number = 0;
  lastMediaId: number = -1;
  throwOnMedia: boolean = false;

  getMediaContentBase64Sync(mediaId: number): string {
    this.mediaCalls++;
    this.lastMediaId = mediaId;
    if (this.throwOnMedia) {
      // Deliberately throw to verify the fallback to the original config.
      throw new Error('media lookup failed');
    }
    return this.mediaContent;
  }
}

class FakeSplitViewContext {
  resourceManager: FakeSplitViewResourceManager = new FakeSplitViewResourceManager();
}

class FakeSplitViewMessageChannel {
  resizeCalls: number = 0;
  lastBufferSize: number = -1;
  sendCalls: number = 0;
  lastMessage: string = '';

  resizeChannelBuffer(newSize: number): void {
    this.resizeCalls++;
    this.lastBufferSize = newSize;
  }

  send(message: string): void {
    this.sendCalls++;
    this.lastMessage = message;
  }
}

function createChannel(context: common.Context = getContext()): SplitViewConfigSystemChannel {
  const flutterNapi: FlutterNapi = new FlutterNapi();
  const hostContext: common.Context = getContext();
  const rm: resourceManager.ResourceManager = hostContext.resourceManager;
  const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, rm);
  return new SplitViewConfigSystemChannel(dartExecutor, context);
}

class SplitViewTestSetup {
  channel: SplitViewConfigSystemChannel;
  context: FakeSplitViewContext = new FakeSplitViewContext();
  outgoing: FakeSplitViewMessageChannel = new FakeSplitViewMessageChannel();

  constructor(config: string) {
    this.channel = createChannel(this.context as Any as common.Context);
    const target: Any = this.channel as Any;
    target.channel = this.outgoing;
    target.cachedConfigStr = config;
  }
}

export default function splitViewConfigSystemChannelTest() {
  describe('SplitViewConfigSystemChannel.construct', () => {
    it('constructsWithoutCrash', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      expect(channel).not().assertNull();
    });
  });

  describe('SplitViewConfigSystemChannel.sendConfigToFlutter', () => {
    it('returnsEarlyWhenRawfileNotExist', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      channel.sendConfigToFlutter();
    });

    it('does not throw when called multiple times', Level.LEVEL0, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      let threw = false;
      try {
        channel.sendConfigToFlutter();
        channel.sendConfigToFlutter();
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('returns early when context is null', Level.LEVEL1, () => {
      const setup: SplitViewTestSetup = new SplitViewTestSetup('{"mode":"split"}');
      (setup.channel as Any).context = null;

      setup.channel.sendConfigToFlutter();

      expect(setup.outgoing.resizeCalls).assertEqual(0);
      expect(setup.outgoing.sendCalls).assertEqual(0);
      expect(setup.context.resourceManager.mediaCalls).assertEqual(0);
    });

    it('returns empty icon when context is null', Level.LEVEL1, () => {
      const setup: SplitViewTestSetup = new SplitViewTestSetup('{"mode":"split"}');
      (setup.channel as Any).context = null;

      const icon: string = (setup.channel as Any).getAppIconBase64() as string;

      expect(icon).assertEqual('');
      expect(setup.context.resourceManager.mediaCalls).assertEqual(0);
      expect(setup.outgoing.sendCalls).assertEqual(0);
    });

  });
}
