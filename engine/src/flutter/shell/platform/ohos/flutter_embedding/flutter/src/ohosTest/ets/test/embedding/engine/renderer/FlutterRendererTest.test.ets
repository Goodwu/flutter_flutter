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

import { describe, expect, it } from '@ohos/hypium';
import { FlutterRenderer, SurfaceTextureRegistryEntry } from '../../../../../../main/ets/embedding/engine/renderer/FlutterRenderer';
import FlutterNapi from '../../../../../../main/ets/embedding/engine/FlutterNapi';

class CountingNapi extends FlutterNapi {
  unregisterCalls: number = 0;
  lastTextureId: number = -1;
  unregisterTexture(textureId: number): void {
    this.unregisterCalls += 1;
    this.lastTextureId = textureId;
  }
}

class RecordingNapi extends CountingNapi {
  registerTextureId: number = -1;
  registerTextureResult: number = 0;
  nativeWindowIdTextureId: number = -1;
  nativeWindowIdResult: number = 0;
  nativeWindowPtrTextureId: number = -1;
  nativeWindowPtrResult: bigint = BigInt('0');
  pixelMapTextureId: number = -1;
  registeredPixelMap: PixelMap | null = null;
  backgroundPixelMapTextureId: number = -1;
  backgroundPixelMap: PixelMap | null = null;
  backgroundColorTextureId: number = -1;
  backgroundColor: number = 0;
  bufferSizeTextureId: number = -1;
  bufferWidth: number = 0;
  bufferHeight: number = 0;
  resizingTextureId: number = -1;
  resizingWidth: number = 0;
  resizingHeight: number = 0;
  externalImageTextureId: number = -1;
  externalImage: number = 0;
  externalImageResult: boolean = false;
  externalImagePtrTextureId: number = -1;
  externalImagePtr: bigint = BigInt('0');
  externalImagePtrResult: boolean = false;
  resetTextureId: number = -1;
  needSurfaceId: boolean = false;
  resetResult: number = 0;

  registerTexture(textureId: number): number {
    this.registerTextureId = textureId;
    return this.registerTextureResult;
  }

  getTextureNativeWindowId(textureId: number): number {
    this.nativeWindowIdTextureId = textureId;
    return this.nativeWindowIdResult;
  }

  getTextureNativeWindowPtr(textureId: number): bigint {
    this.nativeWindowPtrTextureId = textureId;
    return this.nativeWindowPtrResult;
  }

  registerPixelMap(textureId: number, pixelMap: PixelMap): void {
    this.pixelMapTextureId = textureId;
    this.registeredPixelMap = pixelMap;
  }

  setTextureBackGroundPixelMap(textureId: number, pixelMap: PixelMap): void {
    this.backgroundPixelMapTextureId = textureId;
    this.backgroundPixelMap = pixelMap;
  }

  setTextureBackGroundColor(textureId: number, color: number): void {
    this.backgroundColorTextureId = textureId;
    this.backgroundColor = color;
  }

  setTextureBufferSize(textureId: number, width: number, height: number): void {
    this.bufferSizeTextureId = textureId;
    this.bufferWidth = width;
    this.bufferHeight = height;
  }

  notifyTextureResizing(textureId: number, width: number, height: number): void {
    this.resizingTextureId = textureId;
    this.resizingWidth = width;
    this.resizingHeight = height;
  }

  setExternalNativeImage(textureId: number, nativeImage: number): boolean {
    this.externalImageTextureId = textureId;
    this.externalImage = nativeImage;
    return this.externalImageResult;
  }

  setExternalNativeImagePtr(textureId: number, nativeImagePtr: bigint): boolean {
    this.externalImagePtrTextureId = textureId;
    this.externalImagePtr = nativeImagePtr;
    return this.externalImagePtrResult;
  }

  resetExternalTexture(textureId: number, needSurfaceId: boolean): number {
    this.resetTextureId = textureId;
    this.needSurfaceId = needSurfaceId;
    return this.resetResult;
  }
}

export default function FlutterRendererTest() {
  describe('FlutterRendererTest', () => {
    it('TestCreateSurfaceTexture', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterRenderer = new FlutterRenderer(flutterNapi);
      let surfaceTextureEntry = flutterRenderer.createSurfaceTexture();
      expect(surfaceTextureEntry).not().assertNull();;
      done();
    })

    it('TestGetTextureId', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterRenderer = new FlutterRenderer(flutterNapi);
      let textureId = flutterRenderer.getTextureId();
      expect(textureId == 0).assertFalse();
      done();
    })

    it('TestRegisterPixelMap', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterRenderer = new FlutterRenderer(flutterNapi);
      const pixelMap = {} as PixelMap;
      let textureId = flutterRenderer.registerPixelMap(pixelMap);
      expect(textureId).not().assertNull();
      done();
    })

    it('TestRegisterPixelMapMore', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterRenderer = new FlutterRenderer(flutterNapi);
      const pixelMap1 = {} as PixelMap;
      const pixelMap2 = {} as PixelMap;
      const textureId1 = flutterRenderer.registerPixelMap(pixelMap1);
      const textureId2 = flutterRenderer.registerPixelMap(pixelMap2);
      expect(textureId1).not().assertNull(); // 第一次调用
      expect(textureId2).not().assertNull(); // 第二次调用
      done();
    })

    it('TestRegisterTexturePopulatesEntryAccessors', 0, () => {
      const napi = new RecordingNapi();
      napi.registerTextureResult = 101;
      napi.nativeWindowIdResult = 202;
      napi.nativeWindowPtrResult = BigInt('303');
      const renderer = new FlutterRenderer(napi);

      const entry = renderer.registerTexture(41) as SurfaceTextureRegistryEntry;

      expect(napi.registerTextureId).assertEqual(41);
      expect(napi.nativeWindowIdTextureId).assertEqual(41);
      expect(napi.nativeWindowPtrTextureId).assertEqual(41);
      expect(entry.getTextureId()).assertEqual(41);
      expect(entry.getSurfaceId()).assertEqual(101);
      expect(entry.getNativeWindowId()).assertEqual(202);
      expect(entry.getNativeWindowPtr()).assertEqual(BigInt('303'));
    })

    it('TestPixelMapAndBackgroundForwarding', 0, () => {
      const napi = new RecordingNapi();
      const renderer = new FlutterRenderer(napi);
      const pixelMap = {} as PixelMap;

      const textureId = renderer.registerPixelMap(pixelMap);
      renderer.setTextureBackGroundPixelMap(textureId, pixelMap);
      renderer.setTextureBackGroundColor(textureId, 0x123456);

      expect(napi.pixelMapTextureId).assertEqual(textureId);
      expect(napi.registeredPixelMap === pixelMap).assertEqual(true);
      expect(napi.backgroundPixelMapTextureId).assertEqual(textureId);
      expect(napi.backgroundPixelMap === pixelMap).assertEqual(true);
      expect(napi.backgroundColorTextureId).assertEqual(textureId);
      expect(napi.backgroundColor).assertEqual(0x123456);
    })

    it('TestTextureSizingForwarding', 0, () => {
      const napi = new RecordingNapi();
      const renderer = new FlutterRenderer(napi);

      renderer.setTextureBufferSize(52, 640, 480);
      renderer.notifyTextureResizing(52, 800, 600);

      expect(napi.bufferSizeTextureId).assertEqual(52);
      expect(napi.bufferWidth).assertEqual(640);
      expect(napi.bufferHeight).assertEqual(480);
      expect(napi.resizingTextureId).assertEqual(52);
      expect(napi.resizingWidth).assertEqual(800);
      expect(napi.resizingHeight).assertEqual(600);
    })

    it('TestExternalTextureForwarding', 0, () => {
      const napi = new RecordingNapi();
      napi.externalImageResult = true;
      napi.externalImagePtrResult = false;
      napi.resetResult = 77;
      const renderer = new FlutterRenderer(napi);
      const imagePtr = BigInt('5678');

      const imageResult = renderer.setExternalNativeImage(62, 1234);
      const imagePtrResult = renderer.setExternalNativeImagePtr(62, imagePtr);
      const resetResult = renderer.resetExternalTexture(62, true);

      expect(imageResult).assertEqual(true);
      expect(napi.externalImageTextureId).assertEqual(62);
      expect(napi.externalImage).assertEqual(1234);
      expect(imagePtrResult).assertEqual(false);
      expect(napi.externalImagePtrTextureId).assertEqual(62);
      expect(napi.externalImagePtr).assertEqual(imagePtr);
      expect(resetResult).assertEqual(77);
      expect(napi.resetTextureId).assertEqual(62);
      expect(napi.needSurfaceId).assertEqual(true);
    })

    it('TestUnregisterTextureForwarding', 0, () => {
      const napi = new RecordingNapi();
      const renderer = new FlutterRenderer(napi);

      renderer.unregisterTexture(72);

      expect(napi.unregisterCalls).assertEqual(1);
      expect(napi.lastTextureId).assertEqual(72);
    })

    it('TestOnTrimMemoryThrowsNotImplemented', 0, () => {
      const renderer = new FlutterRenderer(new RecordingNapi());
      let thrownMessage = '';

      try {
        renderer.onTrimMemory(5);
      } catch (e) {
        thrownMessage = (e as Error).message;
      }

      expect(thrownMessage).assertEqual('Method not implemented.');
    })
  })

  describe('SurfaceTextureRegistryEntryReleaseTest', () => {
    it('TestReleaseWithoutNapiIsNoOp', 0, async (done: Function) => {
      let entry = new SurfaceTextureRegistryEntry(9);
      entry.release(); // 未注入 napi:静默 no-op,不应抛出异常
      expect(entry.getTextureId()).assertEqual(9);
      done();
    })

    it('TestReleaseForwardsUnregisterOnce', 0, async (done: Function) => {
      let napi = new CountingNapi();
      let entry = new SurfaceTextureRegistryEntry(7, napi);
      entry.release();
      expect(napi.unregisterCalls).assertEqual(1);
      expect(napi.lastTextureId).assertEqual(7);
      done();
    })

    it('TestSecondReleaseIsIdempotent', 0, async (done: Function) => {
      let napi = new CountingNapi();
      let entry = new SurfaceTextureRegistryEntry(8, napi);
      entry.release();
      entry.release(); // 第二次调用应被防重入挡住
      expect(napi.unregisterCalls).assertEqual(1);
      done();
    })

    it('TestReleaseWithRealNapiWithoutHolder', 0, async (done: Function) => {
      let napi = new FlutterNapi(); // nativeShellHolderId 为 null
      let entry = new SurfaceTextureRegistryEntry(11, napi);
      entry.release(); // 底层应安全 return,不应抛出异常
      expect(entry.getTextureId()).assertEqual(11);
      done();
    })

    it('TestGettersAfterRelease', 0, async (done: Function) => {
      let napi = new CountingNapi();
      let entry = new SurfaceTextureRegistryEntry(12, napi);
      entry.release();
      expect(entry.getTextureId()).assertEqual(12);
      expect(entry.getSurfaceId()).assertEqual(0);
      done();
    })
  })
}
