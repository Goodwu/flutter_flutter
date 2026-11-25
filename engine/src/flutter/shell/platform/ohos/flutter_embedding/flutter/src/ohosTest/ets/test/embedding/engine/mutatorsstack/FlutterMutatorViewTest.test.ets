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
import { FlutterMutatorView } from '../../../../../../main/ets/embedding/engine/mutatorsstack/FlutterMutatorView';
import { FlutterMutatorsStack } from '../../../../../../main/ets/embedding/engine/mutatorsstack/FlutterMutatorsStack';
import { DVModel, DVModelChildren, DVModelEvents, DVModelParameters } from '../../../../../../main/ets/view/DynamicView/dynamicView';
import Any from '../../../../../../main/ets/plugin/common/Any';

class DVModelParam {
  compType: string;
  children: Array<Any>;
  attributes: Any;
  events: Any;

  constructor(compType: string, children: Array<Any>, attributes: Any, events: Any) {
    this.compType = compType;
    this.children = children;
    this.attributes = attributes;
    this.events = events;
  }
}

export default function FlutterMutatorViewTest() {
  describe('FlutterMutatorViewTest', () => {
    it('TestGetDvModel', 0, async (done: Function) => {
      let flutterMutatorView = new FlutterMutatorView();
      let dvModel = flutterMutatorView.getDvModel();
      expect(dvModel).not().assertNull();
      done();
    })

    it('TestGetDvModelReturnsSameInstanceOnSecondCall', 0, () => {
      const v = new FlutterMutatorView();
      const a = v.getDvModel();
      const b = v.getDvModel();
      expect(a === b).assertEqual(true);
    });

    it('TestSetOnDescendantFocusChangeListenerDoesNotThrow', 0, () => {
      const v = new FlutterMutatorView();
      let threw = false;
      try { v.setOnDescendantFocusChangeListener(() => {}, () => {}); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    });

    it('TestGetDvModelFromSecondViewReturnsDifferent', 0, () => {
      const v1 = new FlutterMutatorView();
      const v2 = new FlutterMutatorView();
      expect(v1.getDvModel() === v2.getDvModel()).assertEqual(false);
    });
  });

  describe('FlutterMutatorView.layout', () => {
    it('applies layout and all mutators when ready to display', 0, () => {
      const view = new FlutterMutatorView();
      const stack = new FlutterMutatorsStack();
      stack.pushClipPath(11, 22, 'M 0 0 L 10 10');
      stack.pushClipRect(33, 44, 5);
      stack.pushTransform([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);

      view.readyToDisplay(stack, 10, 20, 100, 50);

      const params: Any = view.getDvModel()!.getLayoutParams() as Any;
      expect(params.marginLeft).assertEqual(10);
      expect(params.marginTop).assertEqual(20);
      expect(params.width).assertEqual(100);
      expect(params.height).assertEqual(50);
      expect(params.pathWidth).assertEqual(11);
      expect(params.pathHeight).assertEqual(22);
      expect(params.pathCommands).assertEqual('M 0 0 L 10 10');
      expect(params.rectWidth).assertEqual(33);
      expect(params.rectHeight).assertEqual(44);
      expect(params.rectRadius).assertEqual(5);
      expect(params.matrix === stack.getFinalMatrix()).assertEqual(true);
    });

    it('does not apply mutators before ready to display', 0, () => {
      const view = new FlutterMutatorView();
      const params: Any = view.getDvModel()!.getLayoutParams() as Any;

      (view as Any).dealMutators();

      expect(params.pathWidth).assertEqual(undefined);
      expect(params.rectWidth).assertEqual(undefined);
      expect(params.matrix).assertEqual(undefined);
    });

    it('recreates missing layout parameters', 0, () => {
      const view = new FlutterMutatorView();
      (view.getDvModel() as Any).params = null;
      const parameters: Any = new DVModelParameters() as Any;
      parameters.marginLeft = 30;
      parameters.marginTop = 40;
      parameters.width = 200;
      parameters.height = 80;

      view.setLayoutParams(parameters);

      const params: Any = view.getDvModel()!.getLayoutParams() as Any;
      expect(params.marginLeft).assertEqual(30);
      expect(params.marginTop).assertEqual(40);
      expect(params.width).assertEqual(200);
      expect(params.height).assertEqual(80);
    });
  });

  describe('FlutterMutatorView.children', () => {
    it('adds the supplied child model', 0, () => {
      const view = new FlutterMutatorView();
      const child = new DVModel('Text', new DVModelParameters(), new DVModelEvents(), new DVModelChildren());
      const originalCount = view.getDvModel()!.children.length;

      view.addDvModel(child);

      const children = view.getDvModel()!.children;
      expect(children.length).assertEqual(originalCount + 1);
      expect(children[children.length - 1] === child).assertEqual(true);
    });
  });

  describe('FlutterMutatorView.onTouch', () => {
    it('tracks positions for down move and ignores terminal or unknown events', 0, () => {
      const view = new FlutterMutatorView();
      view.readyToDisplay(new FlutterMutatorsStack(), 10, 20, 100, 50);
      const model = view.getDvModel()!;
      const events: Any = model.events as Any;
      const params: Any = model.getLayoutParams() as Any;

      events.onTouch({ type: TouchType.Down } as Any);
      expect(params.translateX).assertEqual(10);
      expect(params.translateY).assertEqual(20);

      const parameters: Any = new DVModelParameters() as Any;
      parameters.marginLeft = 30;
      parameters.marginTop = 40;
      parameters.width = 100;
      parameters.height = 50;
      view.setLayoutParams(parameters);

      events.onTouch({ type: TouchType.Move } as Any);
      expect(params.translateX).assertEqual(10);
      expect(params.translateY).assertEqual(20);
      events.onTouch({ type: TouchType.Move } as Any);
      expect(params.translateX).assertEqual(30);
      expect(params.translateY).assertEqual(40);

      events.onTouch({ type: TouchType.Up } as Any);
      events.onTouch({ type: TouchType.Cancel } as Any);
      events.onTouch({ type: 99 } as Any);
      expect(params.translateX).assertEqual(30);
      expect(params.translateY).assertEqual(40);
    });
  });

  describe('DVModelParam.mirror', () => {
    it('default ctor assigns fields', 0, () => {
      const p = new DVModelParam('row', [], {}, {});
      expect(p.compType).assertEqual('row');
      expect(p.children.length).assertEqual(0);
    });
  });
}
