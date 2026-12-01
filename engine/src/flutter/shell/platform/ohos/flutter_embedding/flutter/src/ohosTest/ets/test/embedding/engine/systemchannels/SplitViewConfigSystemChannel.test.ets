import { describe, it, expect, Level } from '@ohos/hypium';
import DartExecutor from '../../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterNapi from '../../../../../../main/ets/embedding/engine/FlutterNapi';
import SplitViewConfigSystemChannel from '../../../../../../main/ets/embedding/engine/systemchannels/SplitViewConfigSystemChannel';
import Any from '../../../../../../main/ets/plugin/common/Any';
import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import window from '@ohos.window';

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
  dartExecutor.onAttachedToNAPI();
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

function stubRawfile(channel: SplitViewConfigSystemChannel, raw: string): void {
  const c: Any = channel;
  c['getAppIconBase64'] = (): string => '';
  c['readConfigFromRawfile'] = (): string | null => raw;
}

function stubRawfileKeepIcon(channel: SplitViewConfigSystemChannel, raw: string): void {
  const c: Any = channel;
  c['readConfigFromRawfile'] = (): string | null => raw;
}

class StubIconResourceManager {
  content: () => string;

  constructor(content: () => string) {
    this.content = content;
  }

  getMediaContentBase64Sync(_id: number): string {
    return this.content();
  }
}

class StubIconContext {
  resourceManager: StubIconResourceManager;

  constructor(content: () => string) {
    this.resourceManager = new StubIconResourceManager(content);
  }
}

function stubIconSource(channel: SplitViewConfigSystemChannel, content: () => string): void {
  const c: Any = channel;
  c['context'] = new StubIconContext(content);
}

function parseSplitFlag(payload: string): boolean | null {
  if (payload === '') {
    return null;
  }
  const msg = JSON.parse(payload) as Record<string, Object>;
  const ws = msg['windowStatus'] as Record<string, Object>;
  return ws['isSystemSplitScreen'] as boolean;
}

class SendProbe {
  sent: string[] = [];
  callback: ((reply: string) => void) | undefined = undefined;

  onSend(message: string, cb?: (reply: string) => void): void {
    this.sent.push(message);
    this.callback = cb;
  }

  reply(): void {
    const pending = this.callback;
    this.callback = undefined;
    if (pending !== undefined) {
      pending('');
    }
  }
}

function probeSend(channel: SplitViewConfigSystemChannel): SendProbe {
  const probe = new SendProbe();
  const c: Any = channel;
  c['channel'].send = (message: string, cb?: (reply: string) => void): void => {
    probe.onSend(message, cb);
  };
  return probe;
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

    it('missing rawfile does not push window status', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '');
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(0);
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      expect(probe.sent.length).assertEqual(0);
    });

    it('missing rawfile does not discard cached window status', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '');
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      channel.sendConfigToFlutter();
      stubRawfile(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      expect(probe.sent.length).assertEqual(2);
      expect(probe.sent[0].indexOf('"mode":1') >= 0).assertEqual(true);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(true);
    });

    it('config reply flushes cached window status', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      stubRawfile(channel, '{"mode":1,"enableWideWindowSplit":true}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(1);
      expect(probe.sent[0].indexOf('enableWideWindowSplit') >= 0).assertEqual(true);
      probe.reply();
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(true);
    });

    it('invalid JSON still enables later window-status pushes', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{bad');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      expect(probe.sent.length).assertEqual(2);
      expect(probe.sent[0]).assertEqual('{bad');
      expect(parseSplitFlag(probe.sent[1])).assertEqual(false);
    });

    it('invalid JSON with an icon still sends the raw config', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => 'QUJD';
      c['readConfigFromRawfile'] = (): string | null => '{bad';
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(1);
      expect(probe.sent[0]).assertEqual('{bad');
    });

    it('null rawfile result skips sending', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => '';
      c['readConfigFromRawfile'] = (): string | null => null;
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(0);
    });

    it('config reply with no cached status still enables later pushes', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      expect(probe.sent.length).assertEqual(1);
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(true);
    });
  });

  describe('SplitViewConfigSystemChannel.updateWindowStatus', () => {
    it('does not throw across status transitions and repeats', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      let threw = false;
      try {
        channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
        channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
        channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
        channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
        channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('keeps reporting changes after a config without split mode', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"enableWideWindowSplit":true}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(true);
    });

    it('does not push status until Dart handles the config', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1,"enableWideWindowSplit":true}');
      const probe = probeSend(channel);
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(1);
      expect(probe.sent[0].indexOf('enableWideWindowSplit') >= 0).assertEqual(true);
      probe.reply();
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(true);
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      expect(probe.sent.length).assertEqual(3);
      expect(parseSplitFlag(probe.sent[2])).assertEqual(false);
    });

    it('same status after Dart is ready does not send again', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      expect(probe.sent.length).assertEqual(2);
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      expect(probe.sent.length).assertEqual(2);
    });

    it('a second config send waits for reply before flushing status', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      expect(probe.sent.length).assertEqual(2);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(3);
      expect(probe.sent[2].indexOf('"mode":1') >= 0).assertEqual(true);
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      expect(probe.sent.length).assertEqual(3);
      probe.reply();
      expect(probe.sent.length).assertEqual(4);
      expect(parseSplitFlag(probe.sent[3])).assertEqual(false);
    });
  });

  describe('SplitViewConfigSystemChannel.sendConfigToFlutter.cache', () => {
    it('null context does not send', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      c['context'] = null;
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      expect(sent.length).assertEqual(0);
    });

    it('injects placeholderIconData into the assembled config', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => 'QUJD';
      c['readConfigFromRawfile'] = (): string | null => '{"mode":1}';
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      expect(sent.length).assertEqual(1);
      expect(sent[0].indexOf('placeholderIconData') >= 0).assertEqual(true);
      expect(sent[0].indexOf('QUJD') >= 0).assertEqual(true);
    });

    it('caches rawfile so it is read once', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      let reads = 0;
      const sent: string[] = [];
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => '';
      c['readConfigFromRawfile'] = (): string | null => {
        reads++;
        const raw = '{"mode":1,"enableWideWindowSplit":true}';
        c['cachedConfigStr'] = raw;
        return raw;
      };
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      channel.sendConfigToFlutter();
      expect(reads).assertEqual(1);
      expect(sent.length).assertEqual(2);
      expect(sent[0]).assertEqual(sent[1]);
    });

    it('invalid JSON still sends the raw config string', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      stubRawfile(channel, '{bad');
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      expect(sent.length).assertEqual(1);
      expect(sent[0]).assertEqual('{bad');
    });
  });

  describe('SplitViewConfigSystemChannel.readConfigFromRawfile', () => {
    it('returns null when context is null', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const c: Any = channel;
      c['context'] = null;
      expect(c['readConfigFromRawfile']()).assertNull();
    });
  });

  describe('SplitViewConfigSystemChannel.getAppIconBase64', () => {
    it('returns empty when context is null', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const c: Any = channel;
      c['context'] = null;
      expect(c['getAppIconBase64']()).assertEqual('');
    });

    it('does not throw and sendConfig still goes out', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfileKeepIcon(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(1);
      expect(probe.sent[0].indexOf('"mode":1') >= 0).assertEqual(true);
    });

    it('strips a data URI prefix from the media content', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubIconSource(channel, () => 'data:image/png;base64,QUJD');
      const c: Any = channel;
      expect(c['getAppIconBase64']()).assertEqual('QUJD');
    });

    it('returns the raw string when there is no data URI prefix', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubIconSource(channel, () => 'QUJD');
      const c: Any = channel;
      expect(c['getAppIconBase64']()).assertEqual('QUJD');
    });

    it('returns empty when reading the app icon throws', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubIconSource(channel, () => {
        throw new Error('icon fail');
      });
      const c: Any = channel;
      expect(c['getAppIconBase64']()).assertEqual('');
    });
  });

  describe('SplitViewConfigSystemChannel.scenarios', () => {
    it('the app reports system split-screen only while it is in it', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      const statuses: window.WindowStatusType[] = [
        window.WindowStatusType.SPLIT_SCREEN,
        window.WindowStatusType.FULL_SCREEN,
        window.WindowStatusType.SPLIT_SCREEN,
        window.WindowStatusType.FULL_SCREEN
      ];
      for (const status of statuses) {
        channel.updateWindowStatus(status);
      }
      expect(probe.sent.length).assertEqual(statuses.length + 1);
      for (let i = 0; i < statuses.length; i++) {
        const inSplit: boolean = statuses[i] === window.WindowStatusType.SPLIT_SCREEN;
        expect(parseSplitFlag(probe.sent[i + 1])).assertEqual(inSplit);
      }
    });

    it('ignores window statuses other than FULL_SCREEN and SPLIT_SCREEN', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      channel.updateWindowStatus(window.WindowStatusType.FLOATING);
      channel.updateWindowStatus(window.WindowStatusType.MINIMIZE);
      channel.updateWindowStatus(window.WindowStatusType.MAXIMIZE);
      expect(probe.sent.length).assertEqual(1);
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      channel.updateWindowStatus(window.WindowStatusType.FLOATING);
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(true);
    });

    it('the same other window status is also reported once', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      probe.reply();
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(false);
    });

    it('only the last window status before Dart is ready is sent', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      // The window changes twice while the user drags it around.
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      channel.updateWindowStatus(window.WindowStatusType.FULL_SCREEN);
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(1);
      probe.reply();
      expect(probe.sent.length).assertEqual(2);
      expect(parseSplitFlag(probe.sent[1])).assertEqual(false);
    });

    it('a repeated Dart reply does not repeat the window status', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      stubRawfile(channel, '{"mode":1}');
      channel.updateWindowStatus(window.WindowStatusType.SPLIT_SCREEN);
      const probe = probeSend(channel);
      channel.sendConfigToFlutter();
      expect(probe.sent.length).assertEqual(1);
      const c: Any = channel;
      c['onConfigReply']('');
      c['onConfigReply']('');
      expect(probe.sent.length).assertEqual(2);
    });

    it('the channel buffer is cut to one message before each config', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const steps: string[] = [];
      const c: Any = channel;
      stubRawfile(channel, '{"mode":1}');
      c['channel'].resizeChannelBuffer = (size: number): void => {
        steps.push('resize ' + size);
      };
      c['channel'].send = (message: string): void => {
        steps.push('send');
      };
      channel.sendConfigToFlutter();
      channel.sendConfigToFlutter();
      expect(steps.length).assertEqual(4);
      expect(steps[0]).assertEqual('resize 1');
      expect(steps[1]).assertEqual('send');
      expect(steps[2]).assertEqual('resize 1');
      expect(steps[3]).assertEqual('send');
    });

    it('the message keeps splitOptions and carries the app icon', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => 'QUJD';
      c['readConfigFromRawfile'] = (): string | null =>
        '{"splitOptions":{"mode":0,"enableWideWindowSplit":true,"homePage":"/home","transPages":["/cart"]}}';
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      const message = JSON.parse(sent[0]) as Record<string, Object>;
      expect(message['placeholderIconData']).assertEqual('QUJD');
      const options = message['splitOptions'] as Record<string, Object>;
      expect(options['mode']).assertEqual(0);
      expect(options['homePage']).assertEqual('/home');
      expect(options['enableWideWindowSplit']).assertEqual(true);
      const transPages = options['transPages'] as string[];
      expect(transPages.length).assertEqual(1);
      expect(transPages[0]).assertEqual('/cart');
    });

    it('the app icon replaces a stale placeholderIconData in the raw file', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => 'QUJD';
      c['readConfigFromRawfile'] = (): string | null => '{"splitOptions":{"mode":1},"placeholderIconData":"stale"}';
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      const message = JSON.parse(sent[0]) as Record<string, Object>;
      expect(message['placeholderIconData']).assertEqual('QUJD');
      const options = message['splitOptions'] as Record<string, Object>;
      expect(options['mode']).assertEqual(1);
    });

    it('a config without splitOptions is sent as it is', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      stubRawfile(channel, '{"mode":1}');
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      expect(sent.length).assertEqual(1);
      expect(sent[0]).assertEqual('{"mode":1}');
      const message = JSON.parse(sent[0]) as Record<string, Object>;
      expect(message['splitOptions'] === undefined).assertEqual(true);
    });

    it('a complete split_config.json passes through with every option', Level.LEVEL1, () => {
      const channel: SplitViewConfigSystemChannel = createChannel();
      const sent: string[] = [];
      const c: Any = channel;
      c['getAppIconBase64'] = (): string => '';
      c['readConfigFromRawfile'] = (): string | null => '{"splitOptions":{'
        + '"enableWideWindowSplit":true,"enableSquareWindowSplit":true,"mode":1,'
        + '"homePage":"/home","relatedPage":"/related",'
        + '"transPages":["/transaction"],"pagePairs":[{"from":"/detail","to":"/editor"}],'
        + '"fullScreenPages":["/fullscreen"],"enableReducedContainerSize":true,'
        + '"supportLandscapeFullscreen":true,"disablePlaceholder":true,"disableDivider":false,'
        + '"wideSplit":{"ratio":"2 | 1"},"squareSplit":{"isDraggable":true},'
        + '"splitDividerColor":{"light":"#FFFFFFFF","dark":"#FF000000"},'
        + '"drawableRectHook":true,"enableInSplitScreen":true}}';
      c['channel'].send = (message: string): void => {
        sent.push(message);
      };
      channel.sendConfigToFlutter();
      const options = (JSON.parse(sent[0]) as Record<string, Object>)['splitOptions'] as Record<string, Object>;
      expect(options['mode']).assertEqual(1);
      expect(options['homePage']).assertEqual('/home');
      expect(options['relatedPage']).assertEqual('/related');
      expect(options['disablePlaceholder']).assertEqual(true);
      expect(options['enableInSplitScreen']).assertEqual(true);
      const pairs = options['pagePairs'] as Record<string, Object>[];
      expect(pairs.length).assertEqual(1);
      expect(pairs[0]['from']).assertEqual('/detail');
      expect(pairs[0]['to']).assertEqual('/editor');
      const wideSplit = options['wideSplit'] as Record<string, Object>;
      expect(wideSplit['ratio']).assertEqual('2 | 1');
      const colors = options['splitDividerColor'] as Record<string, Object>;
      expect(colors['dark']).assertEqual('#FF000000');
    });
  });
}
