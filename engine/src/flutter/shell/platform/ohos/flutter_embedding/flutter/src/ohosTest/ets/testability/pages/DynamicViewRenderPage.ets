/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import Any from '../../../../main/ets/plugin/common/Any';
import {
  BuilderParams,
  DVModel,
  DVModelChildren,
  DVModelEvents,
  DVModelParameters,
  DynamicView
} from '../../../../main/ets/view/DynamicView/dynamicView';

const CLICK_COUNT_KEY: string = 'dynamicViewRenderClickCount';
const TOUCH_COUNT_KEY: string = 'dynamicViewRenderTouchCount';
const FOCUS_COUNT_KEY: string = 'dynamicViewRenderFocusCount';
const BLUR_COUNT_KEY: string = 'dynamicViewRenderBlurCount';

function incrementCounter(key: string): void {
  const count: number = AppStorage.get<number>(key) ?? 0;
  AppStorage.setOrCreate(key, count + 1);
}

function newParams(width: number, height: number): Any {
  const params: Any = new DVModelParameters() as Any;
  params.width = width;
  params.height = height;
  params.backgroundColor = '#FFFFFFFF';
  params.marginLeft = 2;
  params.marginRight = 2;
  params.marginTop = 2;
  params.marginBottom = 2;
  params.translateX = 0;
  params.translateY = 0;
  params.translateZ = 0;
  params.rotate = 0;
  params.scaleX = 1;
  params.scaleY = 1;
  params.opacity = 1;
  params.direction = Direction.Ltr;
  return params;
}

function addClipParams(params: Any): void {
  params.rectWidth = params.width;
  params.rectHeight = params.height;
  params.rectRadius = 4;
  params.pathWidth = params.width;
  params.pathHeight = params.height;
  params.pathCommands = `M 0 0 L ${params.width} 0 L ${params.width} ${params.height} L 0 ${params.height} Z`;
}

function newEvents(withCallbacks: boolean = false): DVModelEvents {
  const events: Any = new DVModelEvents() as Any;
  if (withCallbacks) {
    events.onClick = (): void => incrementCounter(CLICK_COUNT_KEY);
    events.onTouch = (): void => incrementCounter(TOUCH_COUNT_KEY);
    events.onFocus = (): void => incrementCounter(FOCUS_COUNT_KEY);
    events.onBlur = (): void => incrementCounter(BLUR_COUNT_KEY);
  }
  return events as DVModelEvents;
}

function newModel(compType: string, params: Any, events: DVModelEvents = new DVModelEvents(),
  builder: Any = null): DVModel {
  return new DVModel(compType, params as DVModelParameters, events, new DVModelChildren(), builder);
}

@Builder
function dynamicViewCustomContent(builderParams: BuilderParams) {
  Text(`custom ${(builderParams.params as Any).value}`)
    .id('dynamic_view_custom_content')
    .fontSize(16)
}

function textModel(value: string, width: number = 300, height: number = 36): DVModel {
  const params: Any = newParams(width, height);
  params.value = value;
  params.fontColor = '#FF000000';
  return newModel('Text', params);
}

function createRenderModel(): DVModel {
  const rootParams: Any = newParams(320, 600);
  addClipParams(rootParams);
  const root: DVModel = newModel('Column', rootParams);

  const rowParams: Any = newParams(316, 48);
  addClipParams(rowParams);
  const row: DVModel = newModel('Row', rowParams);
  row.children.push(textModel('dv row child'));
  root.children.push(row);

  const stackParams: Any = newParams(316, 48);
  stackParams.alignContent = Alignment.Center;
  addClipParams(stackParams);
  const stack: DVModel = newModel('Stack', stackParams);
  stack.children.push(textModel('dv stack child'));
  root.children.push(stack);

  root.children.push(textModel('dv text'));

  const imageParams: Any = newParams(48, 48);
  imageParams.src = $r('app.media.icon');
  root.children.push(newModel('Image', imageParams));

  const buttonParams: Any = newParams(260, 44);
  buttonParams.value = 'dv button';
  root.children.push(newModel('Button', buttonParams, newEvents(true)));

  const customParams: Any = newParams(300, 36);
  customParams.value = 'dv custom value';
  root.children.push(newModel('Custom', customParams, new DVModelEvents(), dynamicViewCustomContent));

  // Exercise the empty custom-builder branch without requiring a NodeController.
  root.children.push(newModel('EmptyCustom', newParams(1, 1)));
  return root;
}

@Entry
@Component
struct DynamicViewRenderPage {
  @State rootModel: DVModel = createRenderModel();

  aboutToAppear(): void {
    AppStorage.setOrCreate(CLICK_COUNT_KEY, 0);
    AppStorage.setOrCreate(TOUCH_COUNT_KEY, 0);
    AppStorage.setOrCreate(FOCUS_COUNT_KEY, 0);
    AppStorage.setOrCreate(BLUR_COUNT_KEY, 0);
  }

  build() {
    Column() {
      DynamicView({
        model: this.rootModel,
        params: this.rootModel.params,
        events: this.rootModel.events,
        children: this.rootModel.children,
        customBuilder: dynamicViewCustomContent
      })
    }
    .width('100%')
    .height('100%')
  }
}
