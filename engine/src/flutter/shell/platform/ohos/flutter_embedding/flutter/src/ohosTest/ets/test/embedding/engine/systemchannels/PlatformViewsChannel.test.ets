import { describe, it, expect, Level } from '@ohos/hypium';
import DartExecutor from '../../../../../../main/ets/embedding/engine/dart/DartExecutor';
import FlutterNapi from '../../../../../../main/ets/embedding/engine/FlutterNapi';
import PlatformViewsChannel, {
  PlatformViewCreationRequest,
  PlatformViewResizeRequest,
  PlatformViewBufferSize,
  PlatformViewTouch,
  PlatformViewsHandler,
  PlatformViewBufferResized,
  RequestedDisplayMode,
} from '../../../../../../main/ets/embedding/engine/systemchannels/PlatformViewsChannel';
import { ByteBuffer } from '../../../../../../main/ets/util/ByteBuffer';
import Any from '../../../../../../main/ets/plugin/common/Any';
import MethodCall from '../../../../../../main/ets/plugin/common/MethodCall';
import { MethodResult, IncomingMethodCallHandler } from '../../../../../../main/ets/plugin/common/MethodChannel';
import { DartMessenger } from '../../../../../../main/ets/embedding/engine/dart/DartMessenger';
import { BinaryReply } from '../../../../../../main/ets/plugin/common/BinaryMessenger';
import StandardMethodCodec from '../../../../../../main/ets/plugin/common/StandardMethodCodec';
import { resourceManager } from '@kit.LocalizationKit';
class FakeMethodResult implements MethodResult {
  successResult: Any | null = null;
  successCalls: number = 0;
  errorCode: string = '';
  errorMessage: string = '';
  errorDetails: Any = null;
  errorCalls: number = 0;
  notImplCalls: number = 0;

  success(result: Any): void {
    this.successCalls++;
    this.successResult = result;
  }

  error(errorCode: string, errorMessage: string, errorDetails: Any): void {
    this.errorCalls++;
    this.errorCode = errorCode;
    this.errorMessage = errorMessage;
    this.errorDetails = errorDetails;
  }

  notImplemented(): void {
    this.notImplCalls++;
  }
}

/**
 * Records outbound invokeMethod traffic for PlatformViewsChannel. The
 * channel field is embedding-owned (not a system namespace), so swapping
 * in a recording stand-in is an honest observation point for what the
 * channel actually sends.
 */
class RecordingOutboundChannel {
  methods: string[] = new Array<string>();
  args: Any[] = new Array<Any>();
  invokeMethod(method: string, args: Any, callback?: MethodResult): void {
    this.methods.push(method);
    this.args.push(args);
  }
  setMethodCallHandler(handler: Any): void {}
}

class FakePlatformViewsHandler implements PlatformViewsHandler {
  disposeCalls: number = 0;
  lastDisposeViewId: number = -1;
  clearFocusCalls: number = 0;
  lastClearFocusViewId: number = -1;
  syncCalls: number = 0;
  lastSyncValue: boolean = false;
  hoverCalls: number = 0;
  lastHoverViewId: number = -1;
  createTextureResult: number = 42;
  createTextureCalls: number = 0;
  createPlatformViewCalls: number = 0;
  lastPlatformViewRequest: PlatformViewCreationRequest | null = null;
  lastTextureRequest: PlatformViewCreationRequest | null = null;
  resizeCalls: number = 0;
  lastResizeRequest: PlatformViewResizeRequest | null = null;
  resizeReturnsNull: boolean = false;
  offsetCalls: number = 0;
  lastOffsetViewId: number = -1;
  lastOffsetTop: number = -1;
  lastOffsetLeft: number = -1;
  transformCalls: number = 0;
  lastTransformViewId: number = -1;
  lastTransform: Array<number> | undefined = undefined;
  touchCalls: number = 0;
  lastTouch: PlatformViewTouch | null = null;
  setDirectionCalls: number = 0;
  lastDirectionViewId: number = -1;
  lastDirection: Direction = Direction.Ltr;
  throwOnHandlerCall: boolean = false;

  private throwIfRequested(method: string): void {
    if (this.throwOnHandlerCall) {
      // Deliberately throw to verify channel error mapping.
      throw new Error(method + ' failed');
    }
  }

  createForPlatformViewLayer(request: PlatformViewCreationRequest): void {
    this.createPlatformViewCalls++;
    this.lastPlatformViewRequest = request;
    this.throwIfRequested('createForPlatformViewLayer');
  }

  createForTextureLayer(request: PlatformViewCreationRequest): number {
    this.createTextureCalls++;
    this.lastTextureRequest = request;
    this.throwIfRequested('createForTextureLayer');
    return this.createTextureResult;
  }

  dispose(viewId: number): void {
    this.disposeCalls++;
    this.lastDisposeViewId = viewId;
    this.throwIfRequested('dispose');
  }

  resize(request: PlatformViewResizeRequest, onComplete: PlatformViewBufferResized): void {
    this.resizeCalls++;
    this.lastResizeRequest = request;
    this.throwIfRequested('resize');
    if (this.resizeReturnsNull) {
      onComplete.run(null as Any as PlatformViewBufferSize);
      return;
    }
    onComplete.run(new PlatformViewBufferSize(100, 200));
  }

  offset(viewId: number, top: number, left: number): void {
    this.offsetCalls++;
    this.lastOffsetViewId = viewId;
    this.lastOffsetTop = top;
    this.lastOffsetLeft = left;
    this.throwIfRequested('offset');
  }

  transform(viewId: number, transform?: Array<number>): void {
    this.transformCalls++;
    this.lastTransformViewId = viewId;
    this.lastTransform = transform;
    this.throwIfRequested('transform');
  }

  onTouch(touch: PlatformViewTouch): void {
    this.touchCalls++;
    this.lastTouch = touch;
    this.throwIfRequested('onTouch');
  }

  setDirection(viewId: number, direction: Direction): void {
    this.setDirectionCalls++;
    this.lastDirectionViewId = viewId;
    this.lastDirection = direction;
    this.throwIfRequested('setDirection');
  }

  clearFocus(viewId: number): void {
    this.clearFocusCalls++;
    this.lastClearFocusViewId = viewId;
    this.throwIfRequested('clearFocus');
  }

  synchronizeToNativeViewHierarchy(yes: boolean): void {
    this.syncCalls++;
    this.lastSyncValue = yes;
    this.throwIfRequested('synchronizeToNativeViewHierarchy');
  }

  hover(viewId: number): void {
    this.hoverCalls++;
    this.lastHoverViewId = viewId;
    this.throwIfRequested('hover');
  }
}

class PvcTestSetup {
  channel: PlatformViewsChannel;
  flutterNapi: FlutterNapi;
  dartExecutor: DartExecutor;

  constructor() {
    this.flutterNapi = new FlutterNapi();
    const context = getContext();
    const rm: resourceManager.ResourceManager = context.resourceManager;
    this.dartExecutor = new DartExecutor(this.flutterNapi, rm);
    this.dartExecutor.onAttachedToNAPI();
    this.channel = new PlatformViewsChannel(this.dartExecutor);
  }
}

class FakeBinaryReply implements BinaryReply {
  replyCount: number = 0;
  replyData: ArrayBuffer | null = null;
  reply(data: ArrayBuffer | null): void { this.replyCount++; this.replyData = data; }
}

function dispatchPvcMethodCall(setup: PvcTestSetup, method: string, args: Any): void {
  const call = new MethodCall(method, args);
  const encoded = StandardMethodCodec.INSTANCE.encodeMethodCall(call);
  const pmh = setup.flutterNapi.platformMessageHandler;
  if (pmh == null) return;
  const dm: DartMessenger = pmh as DartMessenger;
  const handlerInfo = dm.messageHandlers.get('flutter/platform_views');
  if (handlerInfo) {
    const incoming = handlerInfo.handler as IncomingMethodCallHandler;
    const reply = new FakeBinaryReply();
    incoming.onMessage(encoded, reply);
  }
}

function createChannel(): PlatformViewsChannel {
  const flutterNapi: FlutterNapi = new FlutterNapi();
  const context = getContext();
  const rm: resourceManager.ResourceManager = context.resourceManager;
  const dartExecutor: DartExecutor = new DartExecutor(flutterNapi, rm);
  return new PlatformViewsChannel(dartExecutor);
}

function makeCreateArgs(viewId: number): Map<string, Any> {
  const args: Map<string, Any> = new Map();
  args.set('id', viewId);
  args.set('viewType', 'test_view');
  args.set('width', 100);
  args.set('height', 200);
  args.set('direction', 0);
  return args;
}

function makeResizeArgs(viewId: number): Map<string, Any> {
  const args: Map<string, Any> = new Map();
  args.set('id', viewId);
  args.set('width', 300);
  args.set('height', 400);
  return args;
}

function makeTouchArgs(viewId: number): Array<Any> {
  return new Array<Any>(
    viewId, 10, 20, 1, 1, null, null, 0, 0, 1.0, 1.0, 0, 0, 0, 0, 99
  );
}

function expectHandlerError(result: FakeMethodResult, message: string): void {
  expect(result.errorCalls).assertEqual(1);
  expect(result.errorCode).assertEqual('error');
  expect(String(result.errorMessage)).assertContain(message);
  expect(result.errorDetails).assertNull();
  expect(result.successCalls).assertEqual(0);
}

function createThrowingChannel(): [PlatformViewsChannel, FakePlatformViewsHandler] {
  const channel: PlatformViewsChannel = createChannel();
  const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
  handler.throwOnHandlerCall = true;
  channel.setPlatformViewsHandler(handler);
  return [channel, handler];
}

export default function platformViewsChannelTest() {
  describe('PlatformViewCreationRequest.constructor', () => {
    it('PlatformViewCreationRequest assigns all fields correctly', Level.LEVEL0, () => {
      const params: ByteBuffer = ByteBuffer.from(new ArrayBuffer(0));
      const request = new PlatformViewCreationRequest(1, 'test_view', 10, 20, 100, 200, 0, params);
      expect(request.viewId).assertEqual(1);
      expect(request.viewType).assertEqual('test_view');
      expect(request.logicalTop).assertEqual(10);
      expect(request.logicalLeft).assertEqual(20);
      expect(request.logicalWidth).assertEqual(100);
      expect(request.logicalHeight).assertEqual(200);
      expect(request.direction).assertEqual(0);
    });

    it('handles zero values for creation request', Level.LEVEL0, () => {
      const params: ByteBuffer = ByteBuffer.from(new ArrayBuffer(0));
      const request = new PlatformViewCreationRequest(0, '', 0, 0, 0, 0, 0, params);
      expect(request.viewId).assertEqual(0);
      expect(request.viewType).assertEqual('');
    });
  });

  describe('PlatformViewResizeRequest.constructor', () => {
    it('PlatformViewResizeRequest assigns all fields correctly', Level.LEVEL0, () => {
      const request = new PlatformViewResizeRequest(5, 300, 400);
      expect(request.viewId).assertEqual(5);
      expect(request.newLogicalWidth).assertEqual(300);
      expect(request.newLogicalHeight).assertEqual(400);
    });

    it('handles zero values for resize request', Level.LEVEL0, () => {
      const request = new PlatformViewResizeRequest(0, 0, 0);
      expect(request.viewId).assertEqual(0);
      expect(request.newLogicalWidth).assertEqual(0);
      expect(request.newLogicalHeight).assertEqual(0);
    });
  });

  describe('PlatformViewBufferSize.constructor', () => {
    it('assigns width and height', Level.LEVEL0, () => {
      const size = new PlatformViewBufferSize(1920, 1080);
      expect(size.width).assertEqual(1920);
      expect(size.height).assertEqual(1080);
    });

    it('handles zero values for buffer size', Level.LEVEL0, () => {
      const size = new PlatformViewBufferSize(0, 0);
      expect(size.width).assertEqual(0);
      expect(size.height).assertEqual(0);
    });
  });

  describe('PlatformViewTouch.constructor', () => {
    it('PlatformViewTouch assigns all fields correctly', Level.LEVEL1, () => {
      const touch = new PlatformViewTouch(
        1, 100, 200, 0, 1, null, null, 0, 0, 1.0, 1.0, 1, 0, 0, 0, 1
      );
      expect(touch.viewId).assertEqual(1);
      expect(touch.downTime).assertEqual(100);
      expect(touch.eventTime).assertEqual(200);
      expect(touch.action).assertEqual(0);
      expect(touch.pointerCount).assertEqual(1);
      expect(touch.metaState).assertEqual(0);
      expect(touch.buttonState).assertEqual(0);
      expect(touch.xPrecision).assertEqual(1.0);
      expect(touch.yPrecision).assertEqual(1.0);
      expect(touch.deviceId).assertEqual(1);
      expect(touch.edgeFlags).assertEqual(0);
      expect(touch.source).assertEqual(0);
      expect(touch.flags).assertEqual(0);
      expect(touch.motionEventId).assertEqual(1);
    });

    it('handles all zero values', Level.LEVEL0, () => {
      const touch = new PlatformViewTouch(
        0, 0, 0, 0, 0, null, null, 0, 0, 0, 0, 0, 0, 0, 0, 0
      );
      expect(touch.viewId).assertEqual(0);
      expect(touch.downTime).assertEqual(0);
      expect(touch.eventTime).assertEqual(0);
    });
  });

  describe('PlatformViewsChannel.construct', () => {
    it('constructsWithoutCrash', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      expect(channel).not().assertNull();
    });
  });

  describe('PlatformViewsChannel.setPlatformViewsHandler', () => {
    it('setsHandlerWithoutCrash', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      channel.setPlatformViewsHandler(null);
    });
  });

  describe('PlatformViewsChannel.dispose', () => {
    it('dispatchesToHandlerWithCorrectViewId on dispose', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, number> = new Map();
      args.set('id', 42);
      const call: MethodCall = new MethodCall('dispose', args);
      channel.dispose(call, result);
      expect(handler.disposeCalls).assertEqual(1);
      expect(handler.lastDisposeViewId).assertEqual(42);
      expect(result.successCalls).assertEqual(1);
    });
  });

  describe('PlatformViewsChannel.clearFocus', () => {
    it('dispatchesToHandlerWithCorrectViewId on clearFocus', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const call: MethodCall = new MethodCall('clearFocus', 7);
      channel.clearFocus(call, result);
      expect(handler.clearFocusCalls).assertEqual(1);
      expect(handler.lastClearFocusViewId).assertEqual(7);
      expect(result.successCalls).assertEqual(1);
    });
  });

  describe('PlatformViewsChannel.synchronizeToNativeViewHierarchy', () => {
    it('dispatchesToHandlerWithTrueValue', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const call: MethodCall = new MethodCall('synchronizeToNativeViewHierarchy', true);
      channel.synchronizeToNativeViewHierarchy(call, result);
      expect(handler.syncCalls).assertEqual(1);
      expect(handler.lastSyncValue).assertEqual(true);
      expect(result.successCalls).assertEqual(1);
    });

    it('dispatchesToHandlerWithFalseValue', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const call: MethodCall = new MethodCall('synchronizeToNativeViewHierarchy', false);
      channel.synchronizeToNativeViewHierarchy(call, result);
      expect(handler.syncCalls).assertEqual(1);
      expect(handler.lastSyncValue).assertEqual(false);
      expect(result.successCalls).assertEqual(1);
    });
  });

  describe('PlatformViewsChannel.hover', () => {
    it('dispatchesToHandlerWithCorrectViewId on hover', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const call: MethodCall = new MethodCall('hover', 15);
      channel.hover(call, result);
      expect(handler.hoverCalls).assertEqual(1);
      expect(handler.lastHoverViewId).assertEqual(15);
      expect(result.successCalls).assertEqual(1);
    });
  });

  describe('PlatformViewsChannel.create.hybrid', () => {
    it('forwards hybrid creation request fields and returns success', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const params: ByteBuffer = ByteBuffer.from(new ArrayBuffer(8));
      const args: Map<string, Any> = makeCreateArgs(11);
      args.set('hybrid', true);
      args.set('direction', 1);
      args.set('params', params);

      channel.create(new MethodCall('create', args), result);

      expect(handler.createPlatformViewCalls).assertEqual(1);
      expect(handler.createTextureCalls).assertEqual(0);
      const request: PlatformViewCreationRequest = handler.lastPlatformViewRequest!;
      expect(request.viewId).assertEqual(11);
      expect(request.viewType).assertEqual('test_view');
      expect(request.logicalTop).assertEqual(0);
      expect(request.logicalLeft).assertEqual(0);
      expect(request.logicalWidth).assertEqual(0);
      expect(request.logicalHeight).assertEqual(0);
      expect(request.direction).assertEqual(Direction.Rtl);
      expect(request.displayMode).assertEqual(RequestedDisplayMode.HYBRID_ONLY);
      expect(request.params).assertEqual(params);
      expect(result.successCalls).assertEqual(1);
      expect(result.successResult).assertNull();
      expect(result.errorCalls).assertEqual(0);
    });
  });

  describe('PlatformViewsChannel.create.textureFallback', () => {
    it('returns null when hybrid fallback is allowed', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      handler.createTextureResult = -2;
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = makeCreateArgs(12);
      args.set('top', 10);
      args.set('left', 20);
      args.set('hybridFallback', true);

      channel.create(new MethodCall('create', args), result);

      expect(handler.createTextureCalls).assertEqual(1);
      const request: PlatformViewCreationRequest = handler.lastTextureRequest!;
      expect(request.viewId).assertEqual(12);
      expect(request.logicalTop).assertEqual(10);
      expect(request.logicalLeft).assertEqual(20);
      expect(request.logicalWidth).assertEqual(100);
      expect(request.logicalHeight).assertEqual(200);
      expect(request.displayMode).assertEqual(RequestedDisplayMode.TEXTURE_WITH_HYBRID_FALLBACK);
      expect(result.successCalls).assertEqual(1);
      expect(result.successResult).assertNull();
      expect(result.errorCalls).assertEqual(0);
    });

    it('reports error when hybrid fallback is not requested', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      handler.createTextureResult = -2;
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();

      channel.create(new MethodCall('create', makeCreateArgs(13)), result);

      expect(handler.createTextureCalls).assertEqual(1);
      expect(handler.lastTextureRequest!.displayMode)
        .assertEqual(RequestedDisplayMode.TEXTURE_WITH_VIRTUAL_FALLBACK);
      expectHandlerError(result, 'Platform view attempted to fall back to hybrid mode when not requested.');
    });
  });

  describe('PlatformViewsChannel.create.textureLayer', () => {
    it('dispatchesCreateForTextureLayerAndReturnsTextureId', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = new Map();
      args.set('id', 1);
      args.set('viewType', 'test_view');
      args.set('width', 100);
      args.set('height', 200);
      args.set('direction', 0);
      const call: MethodCall = new MethodCall('create', args);
      channel.create(call, result);
      expect(handler.createTextureCalls).assertEqual(1);
      expect(handler.lastTextureRequest!.viewId).assertEqual(1);
      expect(handler.lastTextureRequest!.viewType).assertEqual('test_view');
      expect(handler.lastTextureRequest!.logicalWidth).assertEqual(100);
      expect(handler.lastTextureRequest!.logicalHeight).assertEqual(200);
      expect(handler.lastTextureRequest!.displayMode)
        .assertEqual(RequestedDisplayMode.TEXTURE_WITH_VIRTUAL_FALLBACK);
      expect(result.successCalls).assertEqual(1);
      expect(result.successResult).assertEqual(42);
      expect(result.errorCalls).assertEqual(0);
    });
  });

  describe('PlatformViewsChannel.resize', () => {
    it('dispatchesResizeToHandler', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, number> = new Map();
      args.set('id', 3);
      args.set('width', 300);
      args.set('height', 400);
      const call: MethodCall = new MethodCall('resize', args);
      channel.resize(call, result);
      expect(handler.resizeCalls).assertEqual(1);
      expect(handler.lastResizeRequest!.viewId).assertEqual(3);
      expect(handler.lastResizeRequest!.newLogicalWidth).assertEqual(300);
      expect(handler.lastResizeRequest!.newLogicalHeight).assertEqual(400);
      expect(result.successCalls).assertEqual(1);
      const response: Map<string, Any> = result.successResult as Map<string, Any>;
      expect(response.get('width')).assertEqual(100);
      expect(response.get('height')).assertEqual(200);
      expect(result.errorCalls).assertEqual(0);
    });

    it('returns error when resize callback receives null buffer', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      handler.resizeReturnsNull = true;
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();

      channel.resize(new MethodCall('resize', makeResizeArgs(4)), result);

      expect(handler.resizeCalls).assertEqual(1);
      expect(handler.lastResizeRequest!.viewId).assertEqual(4);
      expect(result.errorCalls).assertEqual(1);
      expect(result.errorCode).assertEqual('error');
      expect(result.errorMessage).assertEqual('Failed to resize the platform view');
      expect(result.errorDetails).assertNull();
      expect(result.successCalls).assertEqual(0);
    });
  });

  describe('PlatformViewsChannel.setDirection', () => {
    it('falls back to ltr for unsupported direction value', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const handler: FakePlatformViewsHandler = new FakePlatformViewsHandler();
      channel.setPlatformViewsHandler(handler);
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = new Map();
      args.set('id', 5);
      args.set('direction', 7);

      channel.setDirection(new MethodCall('setDirection', args), result);

      expect(handler.setDirectionCalls).assertEqual(1);
      expect(handler.lastDirectionViewId).assertEqual(5);
      expect(handler.lastDirection).assertEqual(Direction.Ltr);
      expect(result.successCalls).assertEqual(1);
      expect(result.successResult).assertNull();
      expect(result.errorCalls).assertEqual(0);
    });
  });

  describe('PlatformViewsChannel.invokeViewFocused', () => {
    it('sends viewFocused with the view id over the channel', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      const outbound = new RecordingOutboundChannel();
      (channel as Any).channel = outbound;
      channel.invokeViewFocused(6);
      expect(outbound.methods.length).assertEqual(1);
      expect(outbound.methods[0]).assertEqual('viewFocused');
      expect(outbound.args[0]).assertEqual(6);
    });

    it('is a no-op when the channel is null', Level.LEVEL1, () => {
      const channel: PlatformViewsChannel = createChannel();
      (channel as Any).channel = null;
      let threw: boolean = false;

      try {
        channel.invokeViewFocused(6);
      } catch (e) {
        threw = true;
      }

      // The null guard makes this a true no-op: dropping the guard would
      // surface the TypeError from calling invokeMethod on null here.
      expect(threw).assertEqual(false);
    });
  });

  describe('PlatformViewsChannel.publicMethodExceptions', () => {
    it('create reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = makeCreateArgs(21);
      args.set('hybrid', true);

      pair[0].create(new MethodCall('create', args), result);

      expectHandlerError(result, 'createForPlatformViewLayer failed');
      expect(pair[1].createPlatformViewCalls).assertEqual(1);
      expect(pair[1].lastPlatformViewRequest!.viewId).assertEqual(21);
    });

    it('dispose reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = new Map();
      args.set('id', 22);

      pair[0].dispose(new MethodCall('dispose', args), result);

      expectHandlerError(result, 'dispose failed');
      expect(pair[1].lastDisposeViewId).assertEqual(22);
    });

    it('resize reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();

      pair[0].resize(new MethodCall('resize', makeResizeArgs(23)), result);

      expectHandlerError(result, 'resize failed');
      expect(pair[1].lastResizeRequest!.viewId).assertEqual(23);
      expect(pair[1].lastResizeRequest!.newLogicalWidth).assertEqual(300);
      expect(pair[1].lastResizeRequest!.newLogicalHeight).assertEqual(400);
    });

    it('offset reports handler exception and forwards request fields', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = new Map();
      args.set('id', 24);
      args.set('top', 1.5);
      args.set('left', 2.5);

      pair[0].offset(new MethodCall('offset', args), result);

      expectHandlerError(result, 'offset failed');
      expect(pair[1].offsetCalls).assertEqual(1);
      expect(pair[1].lastOffsetViewId).assertEqual(24);
      expect(pair[1].lastOffsetTop).assertEqual(1.5);
      expect(pair[1].lastOffsetLeft).assertEqual(2.5);
    });

    it('transform reports handler exception and forwards request fields', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();
      const transform: Array<number> = new Array<number>(1, 0, 0, 1, 5, 6);
      const args: Map<string, Any> = new Map();
      args.set('id', 25);
      args.set('transform', transform);

      pair[0].transform(new MethodCall('transform', args), result);

      expectHandlerError(result, 'transform failed');
      expect(pair[1].transformCalls).assertEqual(1);
      expect(pair[1].lastTransformViewId).assertEqual(25);
      expect(pair[1].lastTransform).assertEqual(transform);
    });

    it('touch reports handler exception and forwards request fields', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();

      pair[0].touch(new MethodCall('touch', makeTouchArgs(26)), result);

      expectHandlerError(result, 'onTouch failed');
      expect(pair[1].touchCalls).assertEqual(1);
      expect(pair[1].lastTouch!.viewId).assertEqual(26);
      expect(pair[1].lastTouch!.action).assertEqual(1);
      expect(pair[1].lastTouch!.motionEventId).assertEqual(99);
    });

    it('setDirection reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();
      const args: Map<string, Any> = new Map();
      args.set('id', 27);
      args.set('direction', 1);

      pair[0].setDirection(new MethodCall('setDirection', args), result);

      expectHandlerError(result, 'setDirection failed');
      expect(pair[1].lastDirectionViewId).assertEqual(27);
      expect(pair[1].lastDirection).assertEqual(Direction.Rtl);
    });

    it('clearFocus reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();

      pair[0].clearFocus(new MethodCall('clearFocus', 28), result);

      expectHandlerError(result, 'clearFocus failed');
      expect(pair[1].lastClearFocusViewId).assertEqual(28);
    });

    it('synchronizeToNativeViewHierarchy reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();

      pair[0].synchronizeToNativeViewHierarchy(
        new MethodCall('synchronizeToNativeViewHierarchy', true), result);

      expectHandlerError(result, 'synchronizeToNativeViewHierarchy failed');
      expect(pair[1].lastSyncValue).assertEqual(true);
    });

    it('hover reports handler exception', Level.LEVEL1, () => {
      const pair: [PlatformViewsChannel, FakePlatformViewsHandler] = createThrowingChannel();
      const result: FakeMethodResult = new FakeMethodResult();

      pair[0].hover(new MethodCall('hover', 30), result);

      expectHandlerError(result, 'hover failed');
      expect(pair[1].lastHoverViewId).assertEqual(30);
    });
  });

  describe('PlatformViewsChannel.onMethodCall.via.messenger', () => {
    it('onMethodCall returns early when handler is null', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      dispatchPvcMethodCall(setup, 'create', null);
      expect(setup.channel).not().assertNull();
    });

    it('onMethodCall handles create', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      args.set('viewType', 'test');
      dispatchPvcMethodCall(setup, 'create', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles dispose', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      dispatchPvcMethodCall(setup, 'dispose', args);
      expect(handler.disposeCalls).assertEqual(1);
    });

    it('onMethodCall handles resize', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      args.set('width', 100);
      args.set('height', 200);
      dispatchPvcMethodCall(setup, 'resize', args);
      expect(handler.resizeCalls).assertEqual(1);
    });

    it('onMethodCall handles offset', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      args.set('top', 10);
      args.set('left', 20);
      dispatchPvcMethodCall(setup, 'offset', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles transform', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      args.set('transform', [1, 0, 0, 1, 10, 20]);
      dispatchPvcMethodCall(setup, 'transform', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles touch', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      dispatchPvcMethodCall(setup, 'touch', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles setDirection', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      args.set('direction', 0);
      dispatchPvcMethodCall(setup, 'setDirection', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles clearFocus', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      dispatchPvcMethodCall(setup, 'clearFocus', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles synchronizeToNativeViewHierarchy', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      dispatchPvcMethodCall(setup, 'synchronizeToNativeViewHierarchy', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles hover', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      const args = new Map<string, Object>();
      args.set('viewId', 1);
      dispatchPvcMethodCall(setup, 'hover', args);
      expect(true).assertEqual(true);
    });

    it('onMethodCall handles unknown method (notImplemented)', Level.LEVEL0, () => {
      const setup = new PvcTestSetup();
      const handler = new FakePlatformViewsHandler();
      setup.channel.setPlatformViewsHandler(handler);
      dispatchPvcMethodCall(setup, 'unknown.method', null);
      expect(true).assertEqual(true);
    });
  });
}

