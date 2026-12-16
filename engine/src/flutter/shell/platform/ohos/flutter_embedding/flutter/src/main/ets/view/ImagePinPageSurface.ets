// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { FrameNode, uiObserver } from '@kit.ArkUI';
import deviceInfo from '@ohos.deviceInfo';
import flutter from 'libflutter.so';
import FlutterManager from '../embedding/ohos/FlutterManager';
import Log from '../util/Log';
import { FlutterView } from './FlutterView';
import { ImagePinSurface, ImagePinSurfaceCallbacks } from './ImagePinHost';
import { retireImagePinObserver } from './ImagePinHostObserver';

const TAG = 'ImagePinPageSurface';

interface ImagePinAncestors {
  hidden: boolean;
  tabs: Map<number, number>;
}

interface ImagePinTabSelection {
  ownTab: number;
  selectedTab: number;
  staleAfterBackground?: boolean;
}

class ImagePinPageObservation {
  public callbacks?: ImagePinSurfaceCallbacks;
  public positiveReady: boolean = false;
  public onTab?: (info: uiObserver.TabContentInfo) => void;

  constructor(callbacks: ImagePinSurfaceCallbacks) { this.callbacks = callbacks; }
}

/**
 * Observes ArkUI container visibility, TabContent selection, and XComponent
 * visible-area changes for one attached FlutterPage surface.
 */
export default class ImagePinPageSurface implements ImagePinSurface {
  private readonly selection = new Map<number, ImagePinTabSelection>();
  private observation?: ImagePinPageObservation;
  private removeTabObserver?: () => void;
  private readonly context: UIContext;
  private readonly viewId: string;
  private readonly nodeId: number;
  private readonly updatePositiveArea: (area?: (ratio: number) => void, applied?: (ready: boolean) => void) => void;

  constructor(context: UIContext, viewId: string, nodeId: number,
    updatePositiveArea: (area?: (ratio: number) => void, applied?: (ready: boolean) => void) => void) {
    this.context = context;
    this.viewId = viewId;
    this.nodeId = nodeId;
    this.updatePositiveArea = updatePositiveArea;
  }

  readContainerHidden(): boolean {
    return this.readContainerHiddenState() === true;
  }

  readContainerHiddenState(): boolean | undefined {
    const ancestors: ImagePinAncestors | undefined = this.readAncestors();
    if (!ancestors) { return undefined; }
    // A tab mismatch is conclusive even while the area observer is being installed.
    if (this.isHidden(ancestors)) { return true; }
    // An ancestor is hidden, but API 20+ positive-area recovery is not ready yet:
    // keep the last published decision instead of reporting visible.
    if (ancestors.hidden) { return undefined; }
    return false;
  }

  markBackgrounded(): void {
    this.selection.forEach((selection: ImagePinTabSelection) => {
      if (selection.ownTab !== selection.selectedTab) {
        selection.staleAfterBackground = true;
      }
    });
  }

  recoverOnPositiveAreaAfterBackground(): boolean | undefined {
    let hasStaleMismatch = false;
    this.selection.forEach((selection: ImagePinTabSelection) => {
      if (selection.staleAfterBackground && selection.ownTab !== selection.selectedTab) {
        hasStaleMismatch = true;
      }
    });
    if (!hasStaleMismatch) {
      return undefined;
    }
    const ancestors = this.readAncestors();
    if (!ancestors || ancestors.hidden) {
      return false;
    }
    // If the OS dropped a background ON_SHOW, fresh foreground positive area
    // on this live node supersedes the pre-background hidden tab selection.
    this.selection.forEach((selection: ImagePinTabSelection, tabsId: number) => {
      if (selection.staleAfterBackground && selection.ownTab !== selection.selectedTab) {
        this.selection.delete(tabsId);
      }
    });
    return !this.isHidden(ancestors);
  }

  private isHidden(ancestors: ImagePinAncestors): boolean {
    let hidden = ancestors.hidden && this.observation?.positiveReady === true;
    this.selection.forEach((selection: ImagePinTabSelection, tabsId: number) => {
      if (ancestors.tabs.get(tabsId) !== selection.ownTab) {
        this.selection.delete(tabsId);
      } else if (this.observation?.onTab && selection.ownTab !== selection.selectedTab) {
        hidden = true;
      }
    });
    return hidden;
  }

  private currentNode(): FrameNode | undefined {
    const node = this.context.getAttachedFrameNodeById(this.viewId);
    return node?.getUniqueId() === this.nodeId ? node : undefined;
  }

  private readAncestors(): ImagePinAncestors | undefined {
    try {
      let node = this.currentNode();
      if (!node) { return undefined; }
      const tabs = new Map<number, number>();
      let hidden = false;
      let contentId: number | undefined;
      // Visibility is a component property. Do not use isAttached() here:
      // some ArkUI versions implement it using isVisible().
      for (let depth = 0; node && depth < 128; depth++) {
        const id = node.getUniqueId();
        if (id <= 0) { return undefined; }
        hidden = !node.isVisible() || hidden;
        const type = node.getNodeType();
        if (type === 'TabContent') { contentId = id; }
        if (type === 'Tabs' && contentId !== undefined) {
          tabs.set(id, contentId);
          contentId = undefined;
        }
        node = node.getParent() ?? undefined;
      }
      return node ? undefined : { hidden, tabs };
    } catch (error) { return undefined; }
  }

  observe(callbacks?: ImagePinSurfaceCallbacks): void {
    const previous = this.observation;
    if (!callbacks && !previous && !this.removeTabObserver) { return; }
    if (previous) {
      previous.callbacks = undefined;
      previous.onTab = undefined;
    }
    const observation = callbacks ? new ImagePinPageObservation(callbacks) : undefined;
    this.observation = observation;
    this.observeTabSelection(observation);

    if (deviceInfo.sdkApiVersion >= 20 && (previous || observation)) {
      this.updatePositiveArea(observation ? (ratio: number) => observation.callbacks?.area(ratio) : undefined,
        observation ? (ready: boolean): void => {
          if (!observation.callbacks || observation.positiveReady === ready) { return; }
          observation.positiveReady = ready;
          observation.callbacks.recheck();
        } : undefined);
    }
    try {
      const viewId = this.viewId;
      const pre15 = deviceInfo.sdkApiVersion < 15;
      const node = this.currentNode();
      if (node) {
        node.commonEvent.setOnVisibleAreaApproximateChange(
          { ratios: [0.0, 1.0], expectedUpdateInterval: 0 },
          observation || pre15 ? (expanding: boolean, ratio: number): void => {
            if (observation && !observation.callbacks) { return; }
            if (pre15 && expanding) { flutter.nativeUpdateCurrentXComponentId(viewId); }
            observation?.callbacks?.area(ratio);
          } : undefined);
        if (deviceInfo.sdkApiVersion < 20 && observation?.callbacks) {
          observation.positiveReady = true;
          observation.callbacks.recheck();
        }
      }
    } catch (error) { Log.w(TAG, 'image residency area observer unavailable: ' + error); }
  }

  private observeTabSelection(observation?: ImagePinPageObservation): void {
    const previousRemove = this.removeTabObserver;
    this.removeTabObserver = undefined;
    retireImagePinObserver('tab', previousRemove);
    try {
      if (!observation || !this.readAncestors()?.tabs.size) { return; }
      const observer = this.context.getUIObserver();
      const callback = (info: uiObserver.TabContentInfo): void => { observation.onTab?.(info); };
      this.removeTabObserver = () => observer.off('tabContentUpdate', callback);
      observer.on('tabContentUpdate', callback);
      observation.onTab = (info: uiObserver.TabContentInfo): void => {
        const callbacks = observation.callbacks;
        if (!callbacks || info.state !== uiObserver.TabContentState.ON_SHOW) { return; }
        const ancestors = this.readAncestors();
        const ownTab = ancestors?.tabs.get(info.uniqueId);
        if (!ancestors || ownTab === undefined) { return; }
        // Record latest tab selection even while background-frozen so foreground
        // reconciliation sees background tab switches without publishing early.
        // Keep staleAfterBackground set while background-frozen so an intermediate
        // background ON_SHOW does not erase recovery if the final ON_SHOW is dropped.
        const staleAfterBackground = !callbacks.canSelectTab() && ownTab !== info.tabContentUniqueId;
        this.selection.set(info.uniqueId, { ownTab, selectedTab: info.tabContentUniqueId, staleAfterBackground });
        if (!callbacks.canSelectTab()) { return; }
        callbacks.selection(ownTab === info.tabContentUniqueId, this.isHidden(ancestors));
      };
    } catch (error) { Log.w(TAG, 'image residency tab observer unavailable: ' + error); }
  }
}

export type ImagePinModifierUpdater = (
  view: FlutterView | null,
  area?: (ratio: number) => void,
  applied?: (ready: boolean) => void,
) => void;

/**
 * Tracks XComponent surface tokens and viewId rebinding for one FlutterPage.
 */
export class ImagePinPageBinder {
  private nextSurfaceToken: number = 0;
  private activeSurfaceToken: number = 0;
  private bindToken: number = 0;
  private unbind?: () => void;

  onMounted(viewId: string, getUIContext: () => UIContext, updateModifier: ImagePinModifierUpdater): number {
    this.nextSurfaceToken += 1;
    this.activeSurfaceToken = this.nextSurfaceToken;
    this.bind(viewId, getUIContext, updateModifier);
    return this.activeSurfaceToken;
  }

  onDestroyed(token: number): void {
    if (token === 0 || token !== this.activeSurfaceToken) {
      return;
    }
    this.dispose();
  }

  onViewIdChanged(viewId: string, getUIContext: () => UIContext, updateModifier: ImagePinModifierUpdater): void {
    if (this.activeSurfaceToken === 0) {
      return;
    }
    this.bind(viewId, getUIContext, updateModifier);
  }

  dispose(): void {
    this.activeSurfaceToken = 0;
    this.unbind?.();
    this.unbind = undefined;
  }

  private createSurface(view: FlutterView, targetViewId: string, context: UIContext,
    bindToken: number, updateModifier: ImagePinModifierUpdater): ImagePinSurface | undefined {
    const node = context.getAttachedFrameNodeById(targetViewId);
    if (!node || node.getUniqueId() <= 0) {
      return undefined;
    }
    return new ImagePinPageSurface(context, targetViewId, node.getUniqueId(),
      (area, applied) => {
        if (this.bindToken !== bindToken) { return; }
        updateModifier(view, area, applied);
      });
  }

  private bind(targetViewId: string, getUIContext: () => UIContext, updateModifier: ImagePinModifierUpdater): void {
    const previous = this.unbind;
    this.unbind = undefined;
    const bindToken = ++this.bindToken;
    let view: FlutterView | null = null;
    try {
      view = FlutterManager.getInstance().getFlutterView(targetViewId) ?? null;
      updateModifier(view);
      if (view) {
        const context = getUIContext();
        this.unbind = view.bindImagePinPage(
          () => this.createSurface(view!, targetViewId, context, bindToken, updateModifier), context);
      }
    } catch (error) {
      updateModifier(view);
      Log.w(TAG, 'image residency surface unavailable: ' + error);
    }
    previous?.();
  }
}
