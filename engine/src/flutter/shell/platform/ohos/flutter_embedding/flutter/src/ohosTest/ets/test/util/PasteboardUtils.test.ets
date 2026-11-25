/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, it, expect, Level } from '@ohos/hypium';
import { pasteboard } from '@kit.BasicServicesKit';
import { PasteboardUtils } from '../../../../main/ets/util/PasteboardUtils';

class FakePasteDataRecord {
  validTypes: string[];
  values: Map<string, string> = new Map<string, string>();
  rejectedTypes: string[] = new Array<string>();
  requestedTypes: string[] = new Array<string>();
  requestedTargets: string[] = new Array<string>();

  constructor(validTypes: string[]) {
    this.validTypes = validTypes;
  }

  getValidTypes(targetTypes: string[]): string[] {
    this.requestedTargets = targetTypes;
    return this.validTypes;
  }

  getData(mimeType: string): Promise<string> {
    this.requestedTypes.push(mimeType);
    if (this.rejectedTypes.includes(mimeType)) {
      return Promise.reject(new Error('record data rejected'));
    }
    return Promise.resolve(this.values.get(mimeType) ?? '');
  }

  asRecord(): pasteboard.PasteDataRecord {
    return this as ESObject as pasteboard.PasteDataRecord;
  }
}

class FakeStyledString {
  private value: string;

  constructor(value: string) {
    this.value = value;
  }

  getString(): string {
    return this.value;
  }
}

class StyledStringConverterStub {
  htmlValues: string[] = new Array<string>();
  private styledStringClass: ESObject;
  private originalFromHtml: Function;
  private convertedText: string;
  private shouldReject: boolean;

  constructor(convertedText: string, shouldReject: boolean = false) {
    this.convertedText = convertedText;
    this.shouldReject = shouldReject;
    this.styledStringClass = StyledString as ESObject;
    this.originalFromHtml = this.styledStringClass.fromHtml as Function;
    this.styledStringClass.fromHtml = (html: string): Promise<FakeStyledString> => {
      this.htmlValues.push(html);
      if (this.shouldReject) {
        return Promise.reject(new Error('html conversion rejected'));
      }
      return Promise.resolve(new FakeStyledString(this.convertedText));
    };
  }

  restore(): void {
    this.styledStringClass.fromHtml = this.originalFromHtml;
  }
}

// pasteboard and abilityAccessCtrl module methods are read-only at runtime and cannot be
// monkey-patched. setCopyData, write-failure, and granted getPasteDataAsync scenarios
// must therefore be covered by integration tests.
export default function pasteboardUtilsTest() {
  describe('PasteboardUtils.getTargetTypesData', () => {
    it('returns plain text without reading later types', Level.LEVEL0, async () => {
      const record = new FakePasteDataRecord([
        pasteboard.MIMETYPE_TEXT_PLAIN,
        pasteboard.MIMETYPE_TEXT_HTML
      ]);
      record.values.set(pasteboard.MIMETYPE_TEXT_PLAIN, 'plain text');
      record.values.set(pasteboard.MIMETYPE_TEXT_HTML, '<p>not read</p>');

      const text = await PasteboardUtils.getTargetTypesData(record.asRecord());

      expect(text).assertEqual('plain text');
      expect(record.requestedTargets.length).assertEqual(2);
      expect(record.requestedTargets[0]).assertEqual(pasteboard.MIMETYPE_TEXT_PLAIN);
      expect(record.requestedTargets[1]).assertEqual(pasteboard.MIMETYPE_TEXT_HTML);
      expect(record.requestedTypes.length).assertEqual(1);
      expect(record.requestedTypes[0]).assertEqual(pasteboard.MIMETYPE_TEXT_PLAIN);
    });

    it('converts html text to plain string', Level.LEVEL1, async () => {
      const record = new FakePasteDataRecord([pasteboard.MIMETYPE_TEXT_HTML]);
      record.values.set(pasteboard.MIMETYPE_TEXT_HTML, '<p>Hello <b>world</b></p>');
      const converter = new StyledStringConverterStub('Hello world');
      try {
        const text = await PasteboardUtils.getTargetTypesData(record.asRecord());

        expect(text).assertEqual('Hello world');
        expect(converter.htmlValues.length).assertEqual(1);
        expect(converter.htmlValues[0]).assertEqual('<p>Hello <b>world</b></p>');
      } finally {
        converter.restore();
      }
    });

    it('falls back to html when plain data rejects', Level.LEVEL1, async () => {
      const record = new FakePasteDataRecord([
        pasteboard.MIMETYPE_TEXT_PLAIN,
        pasteboard.MIMETYPE_TEXT_HTML
      ]);
      record.rejectedTypes.push(pasteboard.MIMETYPE_TEXT_PLAIN);
      record.values.set(pasteboard.MIMETYPE_TEXT_HTML, '<p>fallback</p>');
      const converter = new StyledStringConverterStub('fallback');
      try {
        const text = await PasteboardUtils.getTargetTypesData(record.asRecord());

        expect(text).assertEqual('fallback');
        expect(record.requestedTypes.length).assertEqual(2);
        expect(record.requestedTypes[0]).assertEqual(pasteboard.MIMETYPE_TEXT_PLAIN);
        expect(record.requestedTypes[1]).assertEqual(pasteboard.MIMETYPE_TEXT_HTML);
      } finally {
        converter.restore();
      }
    });

    it('returns empty string for no valid types', Level.LEVEL1, async () => {
      const record = new FakePasteDataRecord(new Array<string>());

      const text = await PasteboardUtils.getTargetTypesData(record.asRecord());

      expect(text).assertEqual('');
      expect(record.requestedTypes.length).assertEqual(0);
    });

    it('returns empty string when all values are empty', Level.LEVEL1, async () => {
      const record = new FakePasteDataRecord([
        pasteboard.MIMETYPE_TEXT_PLAIN,
        pasteboard.MIMETYPE_TEXT_HTML
      ]);

      const text = await PasteboardUtils.getTargetTypesData(record.asRecord());

      expect(text).assertEqual('');
      expect(record.requestedTypes.length).assertEqual(2);
    });

    it('returns empty string when html conversion rejects', Level.LEVEL1, async () => {
      const record = new FakePasteDataRecord([pasteboard.MIMETYPE_TEXT_HTML]);
      record.values.set(pasteboard.MIMETYPE_TEXT_HTML, '<p>broken</p>');
      const converter = new StyledStringConverterStub('', true);
      try {
        const text = await PasteboardUtils.getTargetTypesData(record.asRecord());

        expect(text).assertEqual('');
        expect(converter.htmlValues.length).assertEqual(1);
      } finally {
        converter.restore();
      }
    });
  });
}
