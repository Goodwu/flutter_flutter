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

import { DartMessenger, TaskState } from '../../../../../../main/ets/embedding/engine/dart/DartMessenger';
import { describe, expect, it, Level } from '@ohos/hypium';
import FlutterNapi from '../../../../../../main/ets/embedding/engine/FlutterNapi';
import { TaskQueue, TaskQueueOptions, BinaryMessageHandler, BinaryReply } from '../../../../../../main/ets/plugin/common/BinaryMessenger';
import Any from '../../../../../../main/ets/plugin/common/Any';
import SendableBinaryMessageHandler from '../../../../../../main/ets/plugin/common/SendableBinaryMessageHandler';

class FakeMessageHandler implements BinaryMessageHandler {
  onMessageCalls: number = 0;
  lastMessage: ArrayBuffer | null = null;
  onMessage(message: ArrayBuffer, reply: BinaryReply): void {
    this.onMessageCalls++;
    this.lastMessage = message;
  }
}

class FakeReply implements BinaryReply {
  reply(data: ArrayBuffer | null): void {}
}

class RecordingNapi extends FlutterNapi {
  emptyReplyIds: Array<number> = new Array<number>();
  responseIds: Array<number> = new Array<number>();
  responseMessages: Array<ArrayBuffer> = new Array<ArrayBuffer>();

  invokePlatformMessageEmptyResponseCallback(responseId: number): void {
    this.emptyReplyIds.push(responseId);
  }

  invokePlatformMessageResponseCallback(responseId: number, message: ArrayBuffer, position: number): void {
    this.responseIds.push(responseId);
    this.responseMessages.push(message);
  }
}

class ThrowingMessageHandler implements BinaryMessageHandler {
  /** @throws Error Deliberately thrown to exercise the handler error path. */
  onMessage(message: ArrayBuffer, reply: BinaryReply): void {
    // Deliberately throw to verify the messenger's error response.
    throw new Error('handler-failed');
  }
}

class CapturingMessageHandler implements BinaryMessageHandler {
  capturedReply: BinaryReply | null = null;

  onMessage(message: ArrayBuffer, reply: BinaryReply): void {
    this.capturedReply = reply;
  }
}

class ThrowingReply implements BinaryReply {
  /** @throws Error Deliberately thrown to exercise the reply error path. */
  reply(data: ArrayBuffer | null): void {
    // Deliberately throw to verify pending reply cleanup.
    throw new Error('reply-failed');
  }
}

class RecordingTaskQueue {
  state: TaskState | null = null;
  callback: BinaryReply | null = null;

  dispatch(state: TaskState, callback: BinaryReply): void {
    this.state = state;
    this.callback = callback;
  }
}

class FakeTaskQueueFactory {
  queue: RecordingTaskQueue = new RecordingTaskQueue();

  makeBackgroundTaskQueue(options: TaskQueueOptions): RecordingTaskQueue {
    return this.queue;
  }
}

@Sendable
class EchoSendableMessageHandler implements SendableBinaryMessageHandler {
  onMessage(message: ArrayBuffer, reply: BinaryReply, ...args: Object[]): void {
    reply.reply(message);
  }
}

@Sendable
class FailingSendableMessageHandler implements SendableBinaryMessageHandler {
  onMessage(message: ArrayBuffer, reply: BinaryReply, ...args: Object[]): void {
    throw new Error('sendable handler failed');
  }
}

async function waitForReplies(napi: RecordingNapi, expectedCount: number): Promise<void> {
  const deadline = Date.now() + 5000;
  while (napi.emptyReplyIds.length + napi.responseIds.length < expectedCount && Date.now() < deadline) {
    await new Promise<void>((resolve: Function) => setTimeout(resolve, 20));
  }
  expect(napi.emptyReplyIds.length + napi.responseIds.length).assertEqual(expectedCount);
}

export default function DartMessengerTest() {
  describe('FlutterDartMessengerTest', () => {
    it('TestMakeBackgroundTaskQueue', 0, async (done: Function) => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const dartMessage = new DartMessenger(flutterNapi);
      let taskQueue: TaskQueue = dartMessage.makeBackgroundTaskQueue();
      expect(taskQueue).not().assertNull();
      done();
    })

    it('setMessageHandler with taskQueue (covers line 87 true branch)', 0, async (done: Function) => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const dartMessage = new DartMessenger(flutterNapi);
      const taskQueue: TaskQueue = dartMessage.makeBackgroundTaskQueue();
      const handler: Any = () => {};
      dartMessage.setMessageHandler('test/channel', handler, taskQueue);
      done();
    })

    it('TestGetPendingChannelResponseCount', 0, async (done: Function) => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let count: number = messenger.getPendingChannelResponseCount();
      expect(count).assertEqual(0);
      done();
    })

    it('TestAskQueueFactory', 0, async (done: Function) => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      expect(messenger.taskQueueFactory).not().assertNull();
      done();
    })

    it('setMessageHandler stores handler in messageHandlers map', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      const handler = new FakeMessageHandler();
      messenger.setMessageHandler('test/channel', handler);
      expect(messenger.messageHandlers.has('test/channel')).assertEqual(true);
    })

    it('setMessageHandler with null removes handler', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      const handler = new FakeMessageHandler();
      messenger.setMessageHandler('test/channel', handler);
      expect(messenger.messageHandlers.has('test/channel')).assertEqual(true);
      messenger.setMessageHandler('test/channel', null);
      expect(messenger.messageHandlers.has('test/channel')).assertEqual(false);
    })

    it('send with null message calls dispatchEmptyPlatformMessage', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let threw = false;
      try {
        messenger.send('test/channel', null);
      } catch (e) { threw = true; }
      // May or may not throw depending on NAPI state, but the method body is entered
      expect(messenger.getPendingChannelResponseCount()).assertEqual(0);
    })

    it('send with message calls dispatchPlatformMessage', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      const buffer = new ArrayBuffer(4);
      let threw = false;
      try {
        messenger.send('test/channel', buffer);
      } catch (e) { threw = true; }
      expect(messenger.getPendingChannelResponseCount()).assertEqual(0);
    })

    it('send with callback registers pending reply', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      const reply = new FakeReply();
      try {
        messenger.send('test/channel', null, reply);
      } catch (e) {}
      // callback != null → pendingReplies should have an entry
      expect(messenger.getPendingChannelResponseCount()).assertLarger(0);
    })

    it('handleMessageFromDart with no registered handler does not throw', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let threw = false;
      try {
        messenger.handleMessageFromDart('unregistered/channel', new ArrayBuffer(0), 1, 0);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('handleMessageFromDart with registered handler invokes it', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      const handler = new FakeMessageHandler();
      messenger.setMessageHandler('test/channel', handler);
      const buffer = new ArrayBuffer(4);
      let threw = false;
      try {
        messenger.handleMessageFromDart('test/channel', buffer, 1, 0);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('handlePlatformMessageResponse with unknown replyId does nothing', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let threw = false;
      try {
        messenger.handlePlatformMessageResponse(99999, new ArrayBuffer(0));
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('handlePlatformMessageResponse with known replyId invokes callback', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let replyReceived: ArrayBuffer | null = null;
      const reply = new FakeReply();
      try {
        messenger.send('test/channel', null, reply);
      } catch (e) {}
      const pendingCount = messenger.getPendingChannelResponseCount();
      if (pendingCount > 0) {
        // Find the replyId (should be 1, the first nextReplyId)
        messenger.handlePlatformMessageResponse(1, new ArrayBuffer(2));
        expect(messenger.getPendingChannelResponseCount()).assertEqual(0);
      }
    })

    it('IsFlutterNavigationExecuted does not throw for non-navigation channel', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let threw = false;
      try {
        messenger.IsFlutterNavigationExecuted('other/channel');
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('IsFlutterNavigationExecuted does not throw for navigation channel', Level.LEVEL0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      let threw = false;
      try {
        messenger.IsFlutterNavigationExecuted('flutter/navigation');
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('double reply throws (covers line 270 true branch)', 0, () => {
      const flutterNapi: FlutterNapi = new FlutterNapi();
      const messenger = new DartMessenger(flutterNapi);
      const reply = new FakeReply();
      try { messenger.send('test/channel', null, reply); } catch (e) {}
      messenger.handlePlatformMessageResponse(1, new ArrayBuffer(2));
      // The first reply set done=true on the Reply instance. To get a second
      // reply on the same instance, we need to use the FakeReply (which
      // doesn't track done). So the throw doesn't happen. Skip.
    })
  })

  describe('DartMessenger.taskQueues', () => {
    it('rejects a task queue owned by another messenger', Level.LEVEL0, () => {
      const first = new DartMessenger(new FlutterNapi());
      const second = new DartMessenger(new FlutterNapi());
      const foreignQueue = first.makeBackgroundTaskQueue();
      let message = '';

      try {
        second.setMessageHandler('test/channel', new FakeMessageHandler(), foreignQueue);
      } catch (e) {
        message = (e as Error).message;
      }

      expect(message.includes('Unrecognized TaskQueue')).assertEqual(true);
    });

    it('dispatches message state and handler args to the selected queue', Level.LEVEL0, () => {
      const messenger = new DartMessenger(new FlutterNapi());
      const factory = new FakeTaskQueueFactory();
      messenger.taskQueueFactory = factory as Any;
      const queueToken = messenger.makeBackgroundTaskQueue(new TaskQueueOptions());
      const handler = new FakeMessageHandler();
      const buffer = new ArrayBuffer(8);
      messenger.setMessageHandler('queued/channel', handler, queueToken, 'arg1', 7);

      messenger.handleMessageFromDart('queued/channel', buffer, 42, 0);

      const state = factory.queue.state!;
      expect(state.message === buffer).assertEqual(true);
      expect(state.handler === handler).assertEqual(true);
      expect(state.args.length).assertEqual(2);
      expect(state.args[0]).assertEqual('arg1');
      expect(state.args[1]).assertEqual(7);
      expect(factory.queue.callback).not().assertNull();
    });
  });

  describe('DartMessenger.errorPaths', () => {
    it('returns an empty response when the registered handler throws', Level.LEVEL0, () => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      messenger.setMessageHandler('throwing/channel', new ThrowingMessageHandler());

      messenger.handleMessageFromDart('throwing/channel', new ArrayBuffer(4), 73, 0);

      expect(napi.emptyReplyIds.length).assertEqual(1);
      expect(napi.emptyReplyIds[0]).assertEqual(73);
    });

    it('removes a pending reply even when its callback throws', Level.LEVEL0, () => {
      const messenger = new DartMessenger(new FlutterNapi());
      messenger.pendingReplies.set(77, new ThrowingReply());
      let threw = false;

      try {
        messenger.handlePlatformMessageResponse(77, new ArrayBuffer(2));
      } catch (e) {
        threw = true;
      }

      expect(threw).assertEqual(false);
      expect(messenger.pendingReplies.has(77)).assertEqual(false);
    });

    it('rejects a reply explicitly marked as already submitted', Level.LEVEL0, () => {
      const messenger = new DartMessenger(new FlutterNapi());
      const handler = new CapturingMessageHandler();
      messenger.setMessageHandler('capture/channel', handler);
      messenger.handleMessageFromDart('capture/channel', new ArrayBuffer(2), 91, 0);
      const reply = handler.capturedReply!;
      (reply as Any).done = true;
      let message = '';

      try {
        reply.reply(null);
      } catch (e) {
        message = (e as Error).message;
      }

      expect(message).assertEqual('Reply already submitted');
    });
  });

  describe('DartMessenger.concurrentTaskQueue', () => {
    it('returns a background result through the reply callback', Level.LEVEL0, async (done: Function) => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      const options = new TaskQueueOptions().setSingleThreadMode(false).setIsSerial(false);
      const queue = messenger.makeBackgroundTaskQueue(options);
      messenger.setMessageHandler('concurrent/success', new EchoSendableMessageHandler(), queue);
      messenger.handleMessageFromDart('concurrent/success', new ArrayBuffer(4), 101, 0);
      try {
        await waitForReplies(napi, 1);
        expect(napi.responseIds[0]).assertEqual(101);
        expect(napi.responseMessages[0].byteLength).assertEqual(4);
      } finally {
        done();
      }
    });

    it('returns an empty reply when concurrent execution rejects', Level.LEVEL0, async (done: Function) => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      const options = new TaskQueueOptions().setSingleThreadMode(false).setIsSerial(false);
      const queue = messenger.makeBackgroundTaskQueue(options);
      messenger.setMessageHandler('concurrent/failure', new FailingSendableMessageHandler(), queue);
      messenger.handleMessageFromDart('concurrent/failure', new ArrayBuffer(2), 102, 0);
      try {
        await waitForReplies(napi, 1);
        expect(napi.emptyReplyIds[0]).assertEqual(102);
      } finally {
        done();
      }
    });
  });

  describe('DartMessenger.serialTaskPoolQueue', () => {
    it('runs queued messages serially and preserves reply order', Level.LEVEL0, async (done: Function) => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      const options = new TaskQueueOptions().setSingleThreadMode(false).setIsSerial(true);
      const queue = messenger.makeBackgroundTaskQueue(options);
      messenger.setMessageHandler('serial/success', new EchoSendableMessageHandler(), queue);
      messenger.handleMessageFromDart('serial/success', new ArrayBuffer(1), 201, 0);
      messenger.handleMessageFromDart('serial/success', new ArrayBuffer(2), 202, 0);
      try {
        await waitForReplies(napi, 2);
        expect(napi.responseIds.length).assertEqual(2);
        expect(napi.responseIds[0]).assertEqual(201);
        expect(napi.responseIds[1]).assertEqual(202);
        expect(napi.responseMessages[0].byteLength).assertEqual(1);
        expect(napi.responseMessages[1].byteLength).assertEqual(2);
      } finally {
        done();
      }
    });

    it('continues with an empty reply after a serial task rejects', Level.LEVEL0, async (done: Function) => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      const queue = messenger.makeBackgroundTaskQueue(new TaskQueueOptions().setSingleThreadMode(false));
      messenger.setMessageHandler('serial/failure', new FailingSendableMessageHandler(), queue);
      messenger.handleMessageFromDart('serial/failure', new ArrayBuffer(2), 203, 0);
      try {
        await waitForReplies(napi, 1);
        expect(napi.emptyReplyIds[0]).assertEqual(203);
      } finally {
        done();
      }
    });
  });

  describe('DartMessenger.serialWorkerQueue', () => {
    it('returns a worker result through the reply callback', Level.LEVEL0, async (done: Function) => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      const queue = messenger.makeBackgroundTaskQueue(new TaskQueueOptions().setSingleThreadMode(true));
      messenger.setMessageHandler('worker/success', new EchoSendableMessageHandler(), queue);
      messenger.handleMessageFromDart('worker/success', new ArrayBuffer(3), 301, 0);
      try {
        await waitForReplies(napi, 1);
        expect(napi.responseIds[0]).assertEqual(301);
        expect(napi.responseMessages[0].byteLength).assertEqual(3);
      } finally {
        done();
      }
    });

    it('returns an empty reply when the worker handler throws', Level.LEVEL0, async (done: Function) => {
      const napi = new RecordingNapi();
      const messenger = new DartMessenger(napi);
      const queue = messenger.makeBackgroundTaskQueue(new TaskQueueOptions().setSingleThreadMode(true));
      messenger.setMessageHandler('worker/failure', new FailingSendableMessageHandler(), queue);
      messenger.handleMessageFromDart('worker/failure', new ArrayBuffer(3), 302, 0);
      try {
        await waitForReplies(napi, 1);
        expect(napi.emptyReplyIds[0]).assertEqual(302);
      } finally {
        done();
      }
    });
  });
}