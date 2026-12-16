// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Log from '../../util/Log';
import FlutterManager from '../ohos/FlutterManager';

const TAG = 'ImageResidencyNapiHost';

export class ImageResidencyHostBinding {
  private readonly update: (binding: ImageResidencyHostBinding, visible: boolean) => void;
  private readonly end: (binding: ImageResidencyHostBinding) => void;

  constructor(update: (binding: ImageResidencyHostBinding, visible: boolean) => void,
    end: (binding: ImageResidencyHostBinding) => void) {
    this.update = update;
    this.end = end;
  }

  setMayBeVisible(visible: boolean): void { this.update(this, visible); }
  dispose(): void { this.end(this); }
}

export type ImageResidencyAttachmentListener = (attached: boolean) => void;

/**
 * Aggregates per-view host visibility bindings for one FlutterNapi instance.
 * Visibility is always reported to C++, which owns feature enablement.
 */
export default class ImageResidencyNapiHost {
  private readonly getHolderId: () => number | null;
  private readonly writeHostVisible: (holderId: number, viewId: number, visible: boolean) => void;
  private readonly attachListeners = new Set<ImageResidencyAttachmentListener>();
  private readonly bindings = new Map<number, Map<ImageResidencyHostBinding, boolean>>();
  private readonly detachTimers = new Map<number, number>();
  private readonly lastPublishedVisible = new Map<number, boolean>();
  private attachGeneration: number = 0;

  constructor(
    getHolderId: () => number | null,
    writeHostVisible: (holderId: number, viewId: number, visible: boolean) => void,
  ) {
    this.getHolderId = getHolderId;
    this.writeHostVisible = writeHostVisible;
  }

  getAttachGeneration(): number {
    return this.attachGeneration;
  }

  beforeAttach(): void {
    this.attachGeneration++;
    this.clearDetachTimers();
    this.bindings.clear();
  }

  onAttached(): void {
    if (this.attachListeners.size === 0 || this.getHolderId() === null) {
      return;
    }
    const listeners = Array.from(this.attachListeners);
    listeners.forEach((listener: ImageResidencyAttachmentListener): void => {
      try {
        listener(true);
      } catch (error) {
        Log.w(TAG, 'image residency host attach notify failed: ' + error);
      }
    });
  }

  observeAttachment(listener: ImageResidencyAttachmentListener): () => void {
    this.attachListeners.add(listener);
    listener(this.getHolderId() !== null);
    return (): void => { this.attachListeners.delete(listener); };
  }

  getLastPublishedVisibility(viewId: number, fallback: boolean = true): boolean {
    return this.lastPublishedVisible.get(viewId) ?? fallback;
  }

  hasPendingDetach(viewId: number): boolean {
    return this.detachTimers.has(viewId);
  }

  beginHostBinding(viewId: number, initialVisible: boolean = true): ImageResidencyHostBinding | undefined {
    const holderId = this.getHolderId();
    if (!holderId) {
      return undefined;
    }
    this.cancelDetachTimer(viewId);
    const viewBindings = this.bindings.get(viewId) ?? new Map<ImageResidencyHostBinding, boolean>();
    const isCurrent = (): boolean => this.getHolderId() === holderId &&
      this.bindings.get(viewId) === viewBindings;
    const binding = new ImageResidencyHostBinding(
      (current: ImageResidencyHostBinding, visible: boolean): void => {
        if (!isCurrent() || !viewBindings.has(current) || viewBindings.get(current) === visible) { return; }
        viewBindings.set(current, visible);
        this.publishVisibility(holderId, viewId, viewBindings);
      },
      (current: ImageResidencyHostBinding): void => {
        if (!isCurrent() || !viewBindings.delete(current)) { return; }
        if (viewBindings.size === 0) {
          this.bindings.delete(viewId);
          this.scheduleNoHostHidden(holderId, viewId);
        } else {
          this.publishVisibility(holderId, viewId, viewBindings);
        }
      },
    );
    this.bindings.set(viewId, viewBindings);
    viewBindings.set(binding, initialVisible);
    this.publishVisibility(holderId, viewId, viewBindings);
    return binding;
  }

  forgetView(viewId: number): void {
    if (viewId === 0) { return; }
    this.cancelDetachTimer(viewId);
    this.bindings.delete(viewId);
    this.lastPublishedVisible.delete(viewId);
  }

  clearBindings(): void {
    this.clearDetachTimers();
    this.bindings.clear();
    this.lastPublishedVisible.clear();
    const listeners = Array.from(this.attachListeners);
    this.attachListeners.clear();
    listeners.forEach((listener: ImageResidencyAttachmentListener): void => {
      try {
        listener(false);
      } catch (error) {
        Log.w(TAG, 'image residency host cleanup failed: ' + error);
      }
    });
  }

  private cancelDetachTimer(viewId: number): void {
    const timer = this.detachTimers.get(viewId);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.detachTimers.delete(viewId);
    }
  }

  private clearDetachTimers(): void {
    this.detachTimers.forEach((timer: number): void => { clearTimeout(timer); });
    this.detachTimers.clear();
  }

  private scheduleNoHostHidden(holderId: number, viewId: number): void {
    this.cancelDetachTimer(viewId);
    const generation = this.attachGeneration;
    const timer = setTimeout((): void => {
      if (this.detachTimers.get(viewId) !== timer) { return; }
      this.detachTimers.delete(viewId);
      if (this.getHolderId() !== holderId ||
          this.attachGeneration !== generation ||
          this.bindings.has(viewId)) {
        return;
      }
      // OS close and cascade close also drop the host in the detach tick.
      // View 0 outlives its window and must still publish the last detach.
      if (viewId !== 0 && !FlutterManager.getInstance().getHostWindowByView(viewId)) {
        this.lastPublishedVisible.delete(viewId);
        return;
      }
      this.lastPublishedVisible.set(viewId, false);
      this.writeHostVisible(holderId, viewId, false);
    }, 0);
    this.detachTimers.set(viewId, timer);
  }

  private publishVisibility(holderId: number, viewId: number,
    viewBindings: Map<ImageResidencyHostBinding, boolean>): void {
    let visible = false;
    viewBindings.forEach((mayBeVisible: boolean): void => { visible = visible || mayBeVisible; });
    this.lastPublishedVisible.set(viewId, visible);
    this.writeHostVisible(holderId, viewId, visible);
  }
}
