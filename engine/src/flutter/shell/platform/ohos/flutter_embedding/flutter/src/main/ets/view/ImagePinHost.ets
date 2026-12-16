// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { ImageResidencyHostBinding } from '../embedding/engine/ImageResidencyNapiHost';
import Log from '../util/Log';
import { ImagePinHostEvent, ImagePinHostObservation } from './ImagePinHostObserver';

export interface ImagePinSurfaceCallbacks {
  area: (ratio: number) => void;
  canSelectTab: () => boolean;
  selection: (ownTabShown: boolean, hidden: boolean) => void;
  recheck: () => void;
}

export interface ImagePinSurface {
  observe(callbacks?: ImagePinSurfaceCallbacks): void;
  readContainerHidden(): boolean;
  readContainerHiddenState?(): boolean | undefined;
  markBackgrounded?(): void;
  recoverOnPositiveAreaAfterBackground?(): boolean | undefined;
}

interface ImagePinSurfaceObservation {
  surface: ImagePinSurface;
  zeroArea: boolean;
}

/** Confirm container and window evidence independently of engine pause/resume. */
export default class ImagePinHost {
  private binding?: ImageResidencyHostBinding;
  private surface?: ImagePinSurfaceObservation;
  private surfaceDetached = false;
  private containerHidden = false;
  private coveredByWindow = false;
  private needsContainerCheck = false;
  private pendingCheck?: number;
  private pendingDetach?: number;
  private lastPublishedKeep = true;
  private readonly viewLabel: () => string;
  private readonly windowObservation: () => ImagePinHostObservation | undefined;

  constructor(viewLabel: () => string, windowObservation: () => ImagePinHostObservation | undefined) {
    this.viewLabel = viewLabel;
    this.windowObservation = windowObservation;
  }

  isEnabled(): boolean { return this.binding !== undefined; }

  attach(binding: ImageResidencyHostBinding, initialSurfaceDetached: boolean = false,
    initialPublishedKeep: boolean = !initialSurfaceDetached): void {
    this.binding = binding;
    this.cancelDetach();
    this.surfaceDetached = initialSurfaceDetached;
    this.lastPublishedKeep = initialPublishedKeep;
    if (this.windowObservation()?.isFrozen() === true) {
      this.needsContainerCheck = true;
    }
    this.refreshSurface();
    this.queueCheck();
  }

  detach(): void {
    const binding = this.binding;
    this.binding = undefined;
    this.cancelDetach();
    this.surfaceDetached = false;
    this.invalidateEvidence();
    // A remaining host still determines the aggregate. Only the last detach
    // notifies native that no host remains attached for this view.
    binding?.dispose();
    this.refreshSurface();
  }

  bindSurface(surface: ImagePinSurface): void {
    const previous = this.surface;
    this.surface = { surface, zeroArea: false };
    this.cancelDetach();
    this.surfaceDetached = false;
    this.invalidateEvidence();
    previous?.surface.observe();
    const canPublishShown = this.lastPublishedKeep ||
      (this.windowObservation()?.isWindowShowing() === true && this.readHidden(surface) === false);
    if (canPublishShown) {
      this.publish('surfaceBound');
    } else {
      this.needsContainerCheck = true;
    }
    this.refreshSurface();
    this.queueCheck();
  }

  clearSurfaceDetached(): void {
    if (!this.surfaceDetached && this.pendingDetach === undefined) { return; }
    this.cancelDetach();
    this.surfaceDetached = false;
    this.needsContainerCheck = true;
  }

  markSurfaceDetached(): void {
    if (!this.binding || this.surface || this.surfaceDetached || this.pendingDetach !== undefined) { return; }
    this.invalidateEvidence();
    this.scheduleDetach();
  }

  unbindSurface(surface: ImagePinSurface | undefined = this.surface?.surface, detached: boolean = false): boolean {
    if (!surface || this.surface?.surface !== surface) { return false; }
    this.surface = undefined;
    this.invalidateEvidence();
    surface.observe();
    if (detached) {
      this.scheduleDetach();
    } else {
      this.cancelDetach();
      this.surfaceDetached = false;
      this.needsContainerCheck = true;
    }
    return true;
  }

  onWindowChanged(event: ImagePinHostEvent): void {
    if (!this.binding) { return; }
    if (event === ImagePinHostEvent.CoverChanged) { this.queueCheck(); return; }
    if (event === ImagePinHostEvent.Background) {
      this.surface?.surface.markBackgrounded?.();
    } else if (event === ImagePinHostEvent.WindowReplaced) {
      this.invalidateEvidence();
      this.needsContainerCheck = true;
      const window: ImagePinHostObservation | undefined = this.windowObservation();
      if (window?.isWindowShowing() === true && !window.isFrozen() && this.checkContainer(window)) {
        this.publish('windowReplaced');
      }
    } else if (event === ImagePinHostEvent.Shown || event === ImagePinHostEvent.Foreground) {
      this.needsContainerCheck = true;
      const window: ImagePinHostObservation | undefined = this.windowObservation();
      if (window?.isWindowShowing() === true && !window.isFrozen() && this.checkContainer(window)) {
        this.publish('windowShown');
      }
    }
    this.refreshSurface();
    if (event !== ImagePinHostEvent.Background) { this.queueCheck(); }
  }

  private readHidden(surface: ImagePinSurface): boolean | undefined {
    return surface.readContainerHiddenState ? surface.readContainerHiddenState() : surface.readContainerHidden();
  }

  private checkContainer(window: ImagePinHostObservation): boolean {
    const current: ImagePinSurfaceObservation | undefined = this.surface;
    if (!current) { return false; }
    if (this.containerHidden || this.coveredByWindow || current.zeroArea || this.needsContainerCheck) {
      this.needsContainerCheck = true;
      if (!this.containerHidden && !window.canConfirmHidden()) { return false; }
      const hidden: boolean | undefined = this.readHidden(current.surface);
      // Keep the last decision until the new observer signals readiness.
      if (hidden === undefined) { return false; }
      this.containerHidden = hidden;
      this.needsContainerCheck = false;
    }
    this.coveredByWindow = false;
    return true;
  }

  private refreshSurface(): void {
    this.cancelCheck();
    if (!this.surface) { return; }
    if (!this.binding) { this.surface.surface.observe(); return; }
    const current: ImagePinSurfaceObservation = { surface: this.surface.surface, zeroArea: false };
    this.surface = current;
    const canObserve = (): boolean =>
      this.surface === current && this.binding !== undefined && this.windowObservation()?.isFrozen() !== true;
    const callbacks: ImagePinSurfaceCallbacks = {
      area: (ratio: number): void => {
        if (!canObserve() || !Number.isFinite(ratio) || ratio < 0 || ratio > 1) { return; }
        const showing = this.windowObservation()?.isWindowShowing();
        if (ratio === 0 || showing === false) {
          current.zeroArea = ratio === 0 && showing === true;
          this.queueCheck();
        } else {
          const recovered = showing === true ? current.surface.recoverOnPositiveAreaAfterBackground?.() : undefined;
          if (recovered === true || (recovered === undefined && this.readHidden(current.surface) === false)) {
            this.recover(current, 'xcomponentArea');
          }
        }
      },
      canSelectTab: () => canObserve() && this.windowObservation()?.isWindowShowing() === true,
      selection: (ownTabShown: boolean, hidden: boolean): void => {
        if (!canObserve()) { return; }
        if (ownTabShown && !hidden && this.readHidden(current.surface) === false) {
          this.recover(current, 'containerShown');
        } else if (hidden && this.windowObservation()?.canConfirmHidden() === true) {
          this.cancelCheck();
          this.coveredByWindow = false;
          this.needsContainerCheck = false;
          this.containerHidden = true;
          this.publish('containerHidden');
        } else {
          this.queueCheck();
        }
      },
      recheck: (): void => {
        if (!canObserve()) { return; }
        this.needsContainerCheck = true;
        this.queueCheck();
      },
    };
    current.surface.observe(callbacks);
  }

  private recover(current: ImagePinSurfaceObservation, reason: string): void {
    this.cancelCheck();
    current.zeroArea = false;
    this.containerHidden = false;
    this.coveredByWindow = false;
    this.needsContainerCheck = false;
    this.publish(reason);
  }

  private queueCheck(): void {
    const binding = this.binding;
    const surface = this.surface;
    if (!binding || !surface || this.pendingCheck !== undefined) { return; }
    const task = setTimeout((): void => {
      if (this.pendingCheck !== task) { return; }
      this.pendingCheck = undefined;
      const window = this.windowObservation();
      if (this.binding !== binding || this.surface !== surface || !window || window.isFrozen()) { return; }
      const showing = window.isWindowShowing();
      if (showing === true) {
        if (!this.checkContainer(window)) { return; }
      } else if (showing === false && window.isCovered()) {
        this.coveredByWindow = true;
      } else {
        return;
      }
      this.publish(this.coveredByWindow ? 'coveredWindow' : this.containerHidden ? 'containerHidden' : 'recheck');
    }, 0);
    this.pendingCheck = task;
  }

  private cancelCheck(): void {
    if (this.pendingCheck === undefined) { return; }
    clearTimeout(this.pendingCheck);
    this.pendingCheck = undefined;
  }

  private scheduleDetach(): void {
    if (!this.binding || this.pendingDetach !== undefined) { return; }
    const binding = this.binding;
    const task = setTimeout((): void => {
      if (this.pendingDetach !== task) { return; }
      this.pendingDetach = undefined;
      if (this.binding !== binding || this.surface) { return; }
      this.surfaceDetached = true;
      this.publish('surfaceDetached');
    }, 0);
    this.pendingDetach = task;
  }

  private cancelDetach(): void {
    if (this.pendingDetach === undefined) { return; }
    clearTimeout(this.pendingDetach);
    this.pendingDetach = undefined;
  }

  private invalidateEvidence(): void {
    this.cancelCheck();
    this.containerHidden = false;
    this.coveredByWindow = false;
    this.needsContainerCheck = false;
  }

  private publish(reason: string): void {
    if (!this.binding || this.pendingDetach !== undefined) { return; }
    if (!this.surfaceDetached && this.windowObservation()?.isFrozen() === true) {
      this.needsContainerCheck = true;
      return;
    }
    const keep = !this.surfaceDetached && !this.containerHidden && !this.coveredByWindow;
    if (keep === this.lastPublishedKeep) { return; }
    this.lastPublishedKeep = keep;
    Log.d('ImagePinHost', 'OHOS image residency host: view=' + this.viewLabel() + ' keep=' + keep + ' reason=' + reason);
    this.binding.setMayBeVisible(keep);
  }
}
