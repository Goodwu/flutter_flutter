// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import window from '@ohos.window';
import ImageResidencyNapiHost from '../embedding/engine/ImageResidencyNapiHost';
import { numericViewId } from '../embedding/ohos/windowing/WindowingUtils';
import Log from '../util/Log';
import ImagePinHost, { ImagePinSurface } from './ImagePinHost';
import ImagePinHostObserver, { ImagePinHostEvent, ImagePinHostObservation } from './ImagePinHostObserver';

const TAG = 'ImagePinViewController';

/**
 * Connects one FlutterView's engine, window, and FlutterPage surface lifecycles
 * to its ImagePinHost without bloating FlutterView itself.
 */
export default class ImagePinViewController {
  private readonly getContext: () => Context;
  private readonly getViewId: () => string;
  private readonly getMainWindow: () => window.Window | null;
  private readonly host: ImagePinHost;
  private observation?: ImagePinHostObservation;
  private observedWindow?: window.Window;
  private uiContext?: UIContext;
  private surfaceFactory?: () => ImagePinSurface | undefined;
  private surface?: ImagePinSurface;
  // A page can disappear before the engine finishes attaching to native.
  private surfaceDetached: boolean = false;
  private surfaceRetryTimer?: number;
  private stopObservingAttachment?: () => void;

  constructor(
    getContext: () => Context,
    getViewId: () => string,
    getMainWindow: () => window.Window | null,
  ) {
    this.getContext = getContext;
    this.getViewId = getViewId;
    this.getMainWindow = getMainWindow;
    this.host = new ImagePinHost(getViewId, () => this.observation);
  }

  /**
   * Registers a surface provider for this view and binds it immediately when
   * attached to an engine.
   */
  bindPage(createSurface: () => ImagePinSurface | undefined, uiContext: UIContext): () => void {
    this.clearBoundSurface(false);
    this.surfaceFactory = createSurface;
    this.surfaceDetached = false;
    this.uiContext = uiContext;
    this.host.clearSurfaceDetached();
    if (this.host.isEnabled()) {
      this.materializeSurface();
    }
    return (): void => {
      if (this.surfaceFactory !== createSurface) { return; }
      this.surfaceFactory = undefined;
      this.surfaceDetached = true;
      this.clearBoundSurface(true);
      this.uiContext = undefined;
      if (this.host.isEnabled()) { this.observeWindow(); }
    };
  }

  bindEngine(napiHost: ImageResidencyNapiHost | undefined): void {
    this.unbindEngine();
    if (!napiHost) { return; }
    const viewId: number = this.resolveViewId();
    let stop: (() => void) | undefined;
    const cancel = (): void => { stop?.(); };
    this.stopObservingAttachment = cancel;
    stop = napiHost.observeAttachment((attached: boolean): void => {
      if (this.stopObservingAttachment !== cancel) { return; }
      if (attached) {
        if (this.host.isEnabled()) { return; }
        this.observeWindow();
        const preserveLastVisible =
          this.observation?.isFrozen() === true ||
          this.observation?.isWindowShowing() !== true ||
          napiHost.hasPendingDetach(viewId);
        const initialVisible = this.surfaceDetached
          ? false
          : (preserveLastVisible ? napiHost.getLastPublishedVisibility(viewId, true) : true);
        const binding = napiHost.beginHostBinding(viewId, initialVisible);
        if (binding) {
          this.host.attach(binding, this.surfaceDetached, initialVisible);
          this.materializeSurface();
        } else {
          const observation = this.observation;
          this.observation = undefined;
          this.observedWindow = undefined;
          observation?.close();
        }
      } else if (this.host.isEnabled()) {
        this.unbindEngine();
      }
    });
    if (this.stopObservingAttachment !== cancel) { stop(); }
  }

  unbindEngine(): void {
    const stop = this.stopObservingAttachment;
    this.stopObservingAttachment = undefined;
    stop?.();
    if (this.host.isEnabled()) { this.host.detach(); }
    const observation = this.observation;
    this.observation = undefined;
    this.observedWindow = undefined;
    observation?.close();
  }

  destroy(): void {
    this.unbindEngine();
    this.surfaceFactory = undefined;
    this.clearBoundSurface();
  }

  private resolveViewId(): number {
    const id = this.getViewId();
    if (!/^[0-9]+$/.test(id)) {
      return 0;
    }
    const parsed = numericViewId(id);
    return Number.isSafeInteger(parsed) && parsed >= 0 ? parsed : 0;
  }

  private materializeSurface(allowRetry: boolean = true): void {
    if (this.surface || !this.surfaceFactory) { return; }
    this.cancelSurfaceRetry();
    const factory = this.surfaceFactory;
    let surface: ImagePinSurface | undefined;
    try {
      surface = factory();
    } catch (error) {
      Log.w(TAG, 'image residency surface unavailable: ' + error);
      return;
    }
    if (!surface) {
      if (allowRetry && this.surfaceFactory === factory && this.host.isEnabled()) {
        this.surfaceRetryTimer = setTimeout((): void => {
          this.surfaceRetryTimer = undefined;
          if (this.surfaceFactory === factory && this.host.isEnabled()) {
            this.materializeSurface(false);
          }
        }, 0);
      }
      return;
    }
    try {
      this.surface = surface;
      if (this.host.isEnabled()) { this.observeWindow(); }
      this.host.bindSurface(surface);
    } catch (error) {
      if (this.surface === surface) {
        this.surface = undefined;
      }
      Log.w(TAG, 'image residency surface bind failed: ' + error);
    }
  }

  private cancelSurfaceRetry(): void {
    if (this.surfaceRetryTimer !== undefined) {
      clearTimeout(this.surfaceRetryTimer);
      this.surfaceRetryTimer = undefined;
    }
  }

  private clearBoundSurface(detached: boolean = false): void {
    this.cancelSurfaceRetry();
    const surface = this.surface;
    this.surface = undefined;
    if (surface) {
      this.host.unbindSurface(surface, detached);
    } else if (detached && this.host.isEnabled()) {
      this.host.markSurfaceDetached();
    }
    if (!this.surfaceFactory) {
      this.uiContext = undefined;
    }
  }

  private observeWindow(): void {
    let target: window.Window | undefined;
    try {
      if (this.uiContext) {
        const name = this.uiContext.getWindowName();
        if (name) { target = window.findWindow(name); }
      } else if (this.resolveViewId() === 0) {
        target = this.getMainWindow() ?? undefined;
      }
    } catch (error) { Log.w(TAG, 'image residency window unavailable: ' + error); }
    if (this.observation && this.observedWindow === target) { return; }
    const previous = this.observation;
    this.observedWindow = target;
    this.observation = ImagePinHostObserver.watch(this.getContext(), target,
      (event: ImagePinHostEvent): void => { this.host.onWindowChanged(event); });
    // Join the new window before leaving the old one to retain application state.
    previous?.close();
  }
}
