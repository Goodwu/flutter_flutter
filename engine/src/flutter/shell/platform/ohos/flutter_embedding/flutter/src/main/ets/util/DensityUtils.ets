/*
* Copyright (c) 2023 Hunan OpenValley Digital Industry Development Co., Ltd. All rights reserved.
* Use of this source code is governed by a BSD-style license that can be
* found in the LICENSE_KHZG file.
*/
import { display } from '@kit.ArkUI';
import Log from './Log';

const TAG: string = "DensityUtils";

/**
 * Utility class for display densities.
 */
export default class DensityUtils {
  /**
   * Gets the density of a window, i.e. the number of pixels one vp takes in it.
   *
   * display.getDefaultDisplaySync().densityPixels is the global system density and does not
   * reflect the density of a window adjusted via WindowStage.setDefaultDensityEnabled or
   * setCustomDensity; the uiObserver densityUpdate event is not emitted when the system
   * display-size setting changes. Derive the window density from UIContext.px2vp(1) instead:
   * the 1 means "1 px", px2vp(1) is the number of vp one pixel takes in this window, and its
   * reciprocal is the window density. A window pinned to the default density reports the
   * default density, other windows follow the system density. Falls back to the system
   * density when no UIContext is available or the conversion yields no usable value.
   * @param uiContext - The UIContext of the window, or undefined when there is none
   * @returns The window density in pixels per vp.
   */
  static getWindowDensity(uiContext: UIContext | undefined): number {
    try {
      const vpPerPx = uiContext?.px2vp(1) ?? 0;
      if (vpPerPx > 0 && Number.isFinite(vpPerPx)) {
        return 1 / vpPerPx;
      }
    } catch (e) {
      Log.e(TAG, 'getWindowDensity error: ' + JSON.stringify(e));
    }
    return display.getDefaultDisplaySync().densityPixels;
  }
}
