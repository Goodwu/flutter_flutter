// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { AbilityLifecycleCallback, ApplicationStateChangeCallback, common, UIAbility } from '@kit.AbilityKit';
import window from '@ohos.window';
import Log from '../util/Log';

const TAG = 'ImagePinHostObserver';

export enum ImagePinHostEvent { Background, Foreground, Shown, Hidden, CoverChanged, WindowReplaced }

export interface ImagePinHostObservation {
  isFrozen: () => boolean;
  isWindowShowing: () => boolean | undefined;
  canConfirmHidden: () => boolean;
  isCovered: () => boolean;
  close: () => void;
}

type RemoveObserver = () => void | Promise<void>;

interface ImagePinRegistrationEntry<T> {
  source: T;
  active: boolean;
  remove?: RemoveObserver;
}

const REMOVAL_RETRY_DELAYS_MS: number[] = [0, 50, 200];

export function retireImagePinObserver(role: string, remove: RemoveObserver | undefined, attempt: number = 0): void {
  if (!remove) { return; }
  const failed = (error: Error): void => {
    if (attempt < REMOVAL_RETRY_DELAYS_MS.length) {
      Log.d(TAG, 'image residency ' + role + ' observer removal retry ' + attempt + ' failed: ' + error);
      const delay = REMOVAL_RETRY_DELAYS_MS[attempt];
      setTimeout((): void => { retireImagePinObserver(role, remove, attempt + 1); }, delay);
    } else {
      Log.w(TAG, 'image residency ' + role + ' observer removal failed after retries: ' + error);
    }
  };
  try {
    const completion = remove();
    if (completion) { completion.then(() => {}, failed); }
  } catch (error) { failed(error as Error); }
}

/**
 * Manages one active SDK listener while retiring previous listeners
 * independently so a permanently failing off() never blocks a new generation.
 */
class ImagePinRegistration<T> {
  private entry?: ImagePinRegistrationEntry<T>;
  private readonly role: string;
  private readonly install: (source: T, isCurrent: () => boolean) => RemoveObserver;

  constructor(role: string, install: (source: T, isCurrent: () => boolean) => RemoveObserver) {
    this.role = role;
    this.install = install;
  }

  isActive(): boolean { return this.entry?.active === true; }

  update(source?: T): void {
    const current = this.entry;
    if (current && current.active && current.source === source) {
      return;
    }
    if (current) {
      current.active = false;
      this.entry = undefined;
      retireImagePinObserver(this.role, current.remove, 0);
    }
    if (source === undefined) {
      return;
    }
    const next: ImagePinRegistrationEntry<T> = { source, active: true };
    this.entry = next;
    try {
      next.remove = this.install(source, () => next.active);
    } catch (error) {
      next.active = false;
      this.entry = undefined;
      Log.w(TAG, 'image residency ' + this.role + ' observer failed: ' + error);
    }
  }
}

function isWindowAlive(candidate: window.Window | undefined, expectedId: number): boolean {
  if (!candidate) { return false; }
  try {
    return candidate.getWindowProperties().id === expectedId;
  } catch (error) { return false; }
}

class ImagePinObservedWindow {
  public readonly id: number;
  public source?: window.Window;
  public showing?: boolean;
  public shownSinceBackground: boolean = false;
  public readonly registration: ImagePinRegistration<window.Window>;

  constructor(id: number, changed: (record: ImagePinObservedWindow, event: ImagePinHostEvent) => void) {
    this.id = id;
    this.registration = new ImagePinRegistration<window.Window>('window', (source, current) => {
      const onEvent = (event: window.WindowEventType): void => {
        if (!current() || this.source !== source) { return; }
        if (event === window.WindowEventType.WINDOW_SHOWN) {
          this.showing = true;
          changed(this, ImagePinHostEvent.Shown);
        } else if (event === window.WindowEventType.WINDOW_HIDDEN) {
          this.showing = false;
          changed(this, ImagePinHostEvent.Hidden);
        } else if (event === window.WindowEventType.WINDOW_ACTIVE ||
            event === window.WindowEventType.WINDOW_INACTIVE) {
          // A Flutter-hosted window can itself be the covering window in Case 14;
          // forward focus transitions so covered sibling hosts re-evaluate.
          changed(this, ImagePinHostEvent.CoverChanged);
        }
      };
      source.on('windowEvent', onEvent);
      return () => source.off('windowEvent', onEvent);
    });
  }

  readShowing(): boolean | undefined {
    let showing = this.showing;
    try { showing = this.source?.isWindowShowing() ?? showing; } catch (error) { /* Fall back to the event. */ }
    // SHOWN may precede the synchronous state change or application foreground.
    if (showing === true && this.showing === true) { this.shownSinceBackground = true; }
    return showing;
  }

  hasShownSinceBackground(): boolean {
    return this.shownSinceBackground || (this.showing === true && this.readShowing() === true);
  }

  reset(): void {
    this.showing = undefined;
    this.shownSinceBackground = false;
  }
}

interface ImagePinHostListener {
  window?: ImagePinObservedWindow;
  source?: window.Window;
  changed?: (event: ImagePinHostEvent) => void;
}

interface ImagePinActiveWindow {
  ability: UIAbility;
  stage: window.WindowStage;
  window: window.Window;
  id: number;
}

/** One hub in the application's ArkUI main-thread runtime. */
export default class ImagePinHostObserver {
  private static instance?: ImagePinHostObserver;
  private readonly hosts = new Set<ImagePinHostListener>();
  private readonly windows = new Map<number, ImagePinObservedWindow>();
  private context?: common.ApplicationContext;
  private foreground?: boolean;
  private activeWindow?: ImagePinActiveWindow;

  private readonly application = new ImagePinRegistration<common.ApplicationContext>('application',
    (source, current) => {
      const callback: ApplicationStateChangeCallback = {
        onApplicationForeground: () => { if (current()) { this.setForeground(true); } },
        onApplicationBackground: () => { if (current()) { this.setForeground(false); } },
      };
      source.on('applicationStateChange', callback);
      return () => source.off('applicationStateChange', callback);
    });

  private readonly ability = new ImagePinRegistration<common.ApplicationContext>('ability', (source, current) => {
    const clearStage = (ability: UIAbility, stage: window.WindowStage): void => {
      const active = this.activeWindow;
      if (!current() || active?.ability !== ability) { return; }
      try {
        if (active.stage === stage || active.window === stage.getMainWindowSync()) { this.setActiveWindow(); }
      } catch (error) { /* A retired stage cannot supply window evidence. */ }
    };
    const clearAbility = (ability: UIAbility): void => {
      if (current() && this.activeWindow?.ability === ability) { this.setActiveWindow(); }
    };
    const callback: AbilityLifecycleCallback = {
      onAbilityCreate: () => {},
      onWindowStageCreate: () => {},
      onWindowStageActive: (ability: UIAbility, stage: window.WindowStage): void => {
        if (!current()) { return; }
        try {
          const active = stage.getMainWindowSync();
          this.setActiveWindow({ ability, stage, window: active, id: active.getWindowProperties().id });
        } catch (error) { clearStage(ability, stage); }
      },
      onWindowStageInactive: clearStage,
      onWindowStageDestroy: clearStage,
      onAbilityDestroy: clearAbility,
      onAbilityBackground: clearAbility,
      onAbilityForeground: () => {},
      onAbilityContinue: () => {},
    };
    const id = source.on('abilityLifecycle', callback);
    return () => source.off('abilityLifecycle', id);
  });

  // Case 14: a native covering window without a FlutterView can gain focus
  // slightly after onWindowStageActive / WINDOW_HIDDEN. Watch its events while
  // it is active so covered hosts converge without polling.
  private readonly activeWindowEvents = new ImagePinRegistration<window.Window>('activeWindow',
    (source, current) => {
      const onEvent = (event: window.WindowEventType): void => {
        if (!current() || this.activeWindow?.window !== source) { return; }
        if (event === window.WindowEventType.WINDOW_ACTIVE ||
            event === window.WindowEventType.WINDOW_INACTIVE ||
            event === window.WindowEventType.WINDOW_SHOWN ||
            event === window.WindowEventType.WINDOW_HIDDEN) {
          this.notify(ImagePinHostEvent.CoverChanged);
        }
      };
      source.on('windowEvent', onEvent);
      return () => source.off('windowEvent', onEvent);
    });

  static watch(context: Context, target: window.Window | undefined,
    changed: (event: ImagePinHostEvent) => void): ImagePinHostObservation {
    const observer = ImagePinHostObserver.instance ?? new ImagePinHostObserver();
    ImagePinHostObserver.instance = observer;
    return observer.watch(context, target, changed);
  }

  private watch(context: Context, target: window.Window | undefined,
    changed: (event: ImagePinHostEvent) => void): ImagePinHostObservation {
    let observed: ImagePinObservedWindow | undefined;
    let id: number | undefined;
    try {
      // The returned ApplicationContext wrapper can differ between callers.
      this.context ??= context.getApplicationContext();
    } catch (error) { Log.w(TAG, 'image residency application context unavailable: ' + error); }
    try {
      id = target?.getWindowProperties().id;
      if (id !== undefined) {
        const existing = this.windows.get(id);
        const record = existing ??
          new ImagePinObservedWindow(id,
            (windowRecord, event) => {
              if (event === ImagePinHostEvent.CoverChanged) {
                this.notify(ImagePinHostEvent.CoverChanged);
              } else {
                this.notify(event, windowRecord);
                if (event === ImagePinHostEvent.Shown &&
                    this.activeWindow?.id === windowRecord.id) {
                  // A Flutter-hosted covering window may gain focus before SHOWN.
                  this.notify(ImagePinHostEvent.CoverChanged);
                }
              }
            });
        this.windows.set(id, record);
        const currentSourceAlive = record.source !== undefined &&
          Array.from(this.hosts).some((host) => host.window === record && host.source === record.source) &&
          isWindowAlive(record.source, id);
        if (!record.source) {
          record.source = target;
        } else if (record.source !== target && !currentSourceAlive) {
          record.source = target;
          record.reset();
          this.hosts.forEach((host) => {
            if (host.window === record) { host.changed?.(ImagePinHostEvent.WindowReplaced); }
          });
        }
        observed = record;
      }
    } catch (error) { Log.w(TAG, 'image residency window unavailable: ' + error); }

    const listener: ImagePinHostListener = { window: observed, source: target, changed };
    this.hosts.add(listener);
    this.updateRegistrations();
    const ownWindow = (): ImagePinObservedWindow | undefined => {
      if (!observed || id === undefined || this.windows.get(id) !== observed) { return undefined; }
      if (observed.source === target || isWindowAlive(target, id)) { return observed; }
      return undefined;
    };
    const canConfirmHidden = (): boolean =>
      this.application.isActive() && ownWindow()?.registration.isActive() === true;
    const observation: ImagePinHostObservation = {
      isFrozen: () => this.foreground === false && ownWindow()?.hasShownSinceBackground() !== true,
      isWindowShowing: () => ownWindow()?.readShowing(),
      canConfirmHidden,
      isCovered: (): boolean => {
        const other = this.activeWindow;
        const win = ownWindow();
        if (!canConfirmHidden() || !win || !other || id === other.id) { return false; }
        try {
          // A HIDDEN event can precede Home. Only a live, focused sibling
          // window together with this window's synchronous state proves cover.
          return win.source?.isWindowShowing() === false && other.window.isWindowShowing() && other.window.isFocused();
        } catch (error) { return false; }
      },
      close: (): void => {
        if (!this.hosts.delete(listener)) { return; }
        listener.changed = undefined;
        if (this.hosts.size === 0) {
          this.context = undefined;
          this.foreground = undefined;
          this.activeWindow = undefined;
        }
        this.updateRegistrations();
      },
    };
    return observation;
  }

  private activeCoveringTarget(): window.Window | undefined {
    if (this.hosts.size === 0 || !this.activeWindow) { return undefined; }
    const observed = this.windows.get(this.activeWindow.id);
    if (observed?.registration.isActive()) { return undefined; }
    return this.activeWindow.window;
  }

  private updateRegistrations(): void {
    this.application.update(this.context);
    this.ability.update(this.context);
    const hosts = Array.from(this.hosts);
    this.windows.forEach((record: ImagePinObservedWindow, id: number) => {
      const subscribers = hosts.filter((host) => host.window === record);
      if (subscribers.length === 0) {
        record.registration.update(undefined);
        this.windows.delete(id);
        return;
      }
      const sourceInUse = record.source !== undefined &&
        subscribers.some((host) => host.source === record.source) &&
        isWindowAlive(record.source, id);
      if (!sourceInUse) {
        const replacement = subscribers.find((host) => isWindowAlive(host.source, id)) ?? subscribers[0];
        if (record.source !== replacement.source) {
          record.source = replacement.source;
          record.reset();
        }
      }
      record.registration.update(record.source);
    });
    this.activeWindowEvents.update(this.activeCoveringTarget());
  }

  private hostOwnsRecord(host: ImagePinHostListener, record: ImagePinObservedWindow): boolean {
    if (host.window !== record) { return false; }
    return host.source === record.source || isWindowAlive(host.source, record.id);
  }

  private notify(event: ImagePinHostEvent, record?: ImagePinObservedWindow): void {
    this.hosts.forEach((host) => {
      if (!record || this.hostOwnsRecord(host, record)) { host.changed?.(event); }
    });
  }

  private setForeground(foreground: boolean): void {
    const wasBackground = this.foreground === false;
    if (foreground && this.foreground === true) { return; }
    this.foreground = foreground;
    if (!foreground) {
      this.activeWindow = undefined;
      this.activeWindowEvents.update(undefined);
      this.windows.forEach((record) => record.reset());
      this.notify(ImagePinHostEvent.Background);
    } else {
      this.hosts.forEach((host) => {
        const alreadyShown = wasBackground && host.window !== undefined &&
          this.hostOwnsRecord(host, host.window) &&
          host.window.hasShownSinceBackground() === true;
        host.changed?.(alreadyShown ? ImagePinHostEvent.CoverChanged : ImagePinHostEvent.Foreground);
      });
    }
  }

  private setActiveWindow(active?: ImagePinActiveWindow): void {
    this.activeWindow = active;
    this.activeWindowEvents.update(this.activeCoveringTarget());
    this.notify(ImagePinHostEvent.CoverChanged);
  }
}
