import { describe, it, expect, Level } from '@ohos/hypium';
import ArrayList from '@ohos.util.ArrayList';
import inputMethod from '@ohos.inputMethod';
import { PreviewEditingState, isPreviewTextSupported } from '../../../../../main/ets/plugin/editing/PreviewEditingState';
import { ListenableEditingState } from '../../../../../main/ets/plugin/editing/ListenableEditingState';
import { TextEditingDelta } from '../../../../../main/ets/plugin/editing/TextEditingDelta';
import {
  Configuration,
  InputType
} from '../../../../../main/ets/embedding/engine/systemchannels/TextInputChannel';
import { PointerDeviceKind } from '../../../../../main/ets/embedding/ohos/OhosTouchProcessor';
import Any from '../../../../../main/ets/plugin/common/Any';
interface Range {
  start: number,
  end: number
}

function makeRange(start: number, end: number): Range {
  return { start, end };
}

function makeConfiguration(enableDeltaModel: boolean): Configuration {
  return new Configuration(false, false, false, false, enableDeltaModel,
    new InputType(inputMethod.TextInputType.TEXT, false, false),
    0, '', undefined, [], PointerDeviceKind.UNKNOWN, new Array<Configuration>());
}

class SyncRecorder {
  fullStateCalls: number = 0;
  fullStateClientId: number = -1;
  fullStateText: string = '';
  fullStateSelectionStart: number = -1;
  fullStateSelectionEnd: number = -1;
  fullStateComposingStart: number = -1;
  fullStateComposingEnd: number = -1;
  deltaCalls: number = 0;
  deltaClientId: number = -1;
  deltaBatch: ArrayList<TextEditingDelta> | null = null;
  notifyCalls: number = 0;
  notifyText: string = '';
  notifySelectionStart: number = -1;
  notifySelectionEnd: number = -1;

  recordFullState(clientId: number, text: string, selectionStart: number, selectionEnd: number,
    composingStart: number, composingEnd: number): void {
    this.fullStateCalls += 1;
    this.fullStateClientId = clientId;
    this.fullStateText = text;
    this.fullStateSelectionStart = selectionStart;
    this.fullStateSelectionEnd = selectionEnd;
    this.fullStateComposingStart = composingStart;
    this.fullStateComposingEnd = composingEnd;
  }

  recordDeltas(clientId: number, batch: ArrayList<TextEditingDelta>): void {
    this.deltaCalls += 1;
    this.deltaClientId = clientId;
    this.deltaBatch = batch;
  }

  recordSelection(text: string, selectionStart: number, selectionEnd: number): void {
    this.notifyCalls += 1;
    this.notifyText = text;
    this.notifySelectionStart = selectionStart;
    this.notifySelectionEnd = selectionEnd;
  }
}

function syncWithRecorder(editable: ListenableEditingState, inputTargetId: number,
  configuration: Configuration | null, recorder: SyncRecorder): void {
  PreviewEditingState.syncEditingState(editable, inputTargetId, configuration,
    (clientId: number, text: string, selectionStart: number, selectionEnd: number,
      composingStart: number, composingEnd: number): void => {
      recorder.recordFullState(clientId, text, selectionStart, selectionEnd, composingStart, composingEnd);
    },
    (clientId: number, batch: ArrayList<TextEditingDelta>): void => {
      recorder.recordDeltas(clientId, batch);
    },
    (text: string, selectionStart: number, selectionEnd: number): void => {
      recorder.recordSelection(text, selectionStart, selectionEnd);
    });
}

export default function previewEditingStateTest() {
  // ==================== initPreviewRangeSplice ====================
  describe('initPreviewRangeSplice', () => {
    it('skips when no active preview', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'ni';
      ctx.prevPreview = '';
      ctx.prevLen = 0;
      ctx.hadActivePreview = false;
      ctx.oldLeft = 0;
      ctx.textForMerge = 'ni';
      ctx.initPreviewRangeSplice(makeRange(1, 3));
      expect(ctx.textForMerge).assertEqual('ni');
    });

    it('skips when range is invalid {-1,-1}', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'n';
      ctx.prevPreview = 'nihao';
      ctx.prevLen = 5;
      ctx.hadActivePreview = true;
      ctx.oldLeft = 2;
      ctx.textForMerge = 'n';
      ctx.initPreviewRangeSplice(makeRange(-1, -1));
      expect(ctx.textForMerge).assertEqual('n');
    });

    it('splices correctly with leftIdx offset', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'n';
      ctx.prevPreview = 'nihao';
      ctx.prevLen = 5;
      ctx.hadActivePreview = true;
      ctx.oldLeft = 2;
      ctx.textForMerge = 'n';
      ctx.initPreviewRangeSplice(makeRange(3, 5));
      expect(ctx.textForMerge).assertEqual('nnao');
    });

    it('splices correctly without offset and zero left index', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'x';
      ctx.prevPreview = 'abc';
      ctx.prevLen = 3;
      ctx.hadActivePreview = true;
      ctx.oldLeft = 0;
      ctx.textForMerge = 'x';
      ctx.initPreviewRangeSplice(makeRange(1, 3));
      expect(ctx.textForMerge).assertEqual('ax');
    });

    it('clamps splice range to preview bounds', Level.LEVEL1, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'x';
      ctx.prevPreview = 'abc';
      ctx.prevLen = 3;
      ctx.hadActivePreview = true;
      ctx.oldLeft = 0;
      ctx.textForMerge = 'x';
      ctx.initPreviewRangeSplice(makeRange(1, 100));
      expect(ctx.textForMerge).assertEqual('ax');
    });

    it('swaps when start > end', Level.LEVEL1, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'x';
      ctx.prevPreview = 'abc';
      ctx.prevLen = 3;
      ctx.hadActivePreview = true;
      ctx.oldLeft = 0;
      ctx.textForMerge = 'x';
      ctx.initPreviewRangeSplice(makeRange(3, 1));
      expect(ctx.textForMerge).assertEqual('ax');
    });
  });

    // ==================== applyLocalFullBodyPreviewMerge ====================

  describe('applyLocalFullBodyPreviewMerge', () => {
    it('sets textForMerge to imeText in full-body mode', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'nihao';
      ctx.hadActivePreview = true;
      ctx.prevLen = 5;
      ctx.imeFullBodyMode = true;
      ctx.textForMerge = 'old';
      ctx.applyLocalFullBodyPreviewMerge();
      expect(ctx.textForMerge).assertEqual('nihao');
    });

    it('keeps a shorter CJK candidate when the previous preview already contains CJK', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeFullBodyMode = true;
      ctx.hadActivePreview = true;
      ctx.prevPreview = '你好h';
      ctx.prevLen = 3;
      ctx.imeText = '您';
      ctx.textForMerge = '你好h';
      ctx.applyLocalFullBodyPreviewMerge();
      expect(ctx.textForMerge).assertEqual('您');
    });

    it('skips when not full-body mode', Level.LEVEL0, () => {
      const ctx = new PreviewEditingState();
      ctx.imeText = 'nihao';
      ctx.hadActivePreview = true;
      ctx.prevLen = 5;
      ctx.imeFullBodyMode = false;
      ctx.textForMerge = 'old';
      ctx.applyLocalFullBodyPreviewMerge();
      expect(ctx.textForMerge).assertEqual('old');
    });
  });

    // ==================== applyImePreviewStringCacheAndRange ====================

  describe('applyImePreviewStringCacheAndRange', () => {
    it('first preview with valid range inserts at range', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好');
      editable.setSelectionStart(2);
      editable.setSelectionEnd(2);

      const ctx = new PreviewEditingState();
      ctx.imeText = 'nihao';
      ctx.effectiveText = 'nihao';
      ctx.hadActivePreview = false;
      ctx.prevLen = 0;

      ctx.applyImePreviewStringCacheAndRange(makeRange(2, 2), editable);
      expect(editable.getStringCache()).assertEqual('你好nihao');
      expect(editable.getLeftIdxOfPreviewTextRange()).assertEqual(2);
      expect(editable.getRightIdxOfPreviewTextRange()).assertEqual(7);
    });

    it('first preview with invalid range uses cursor position', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好');
      editable.setSelectionStart(2);
      editable.setSelectionEnd(2);

      const ctx = new PreviewEditingState();
      ctx.imeText = 'nihao';
      ctx.effectiveText = 'nihao';
      ctx.hadActivePreview = false;
      ctx.prevLen = 0;

      ctx.applyImePreviewStringCacheAndRange(makeRange(-1, -1), editable);
      expect(editable.getStringCache()).assertEqual('你好nihao');
      expect(editable.getLeftIdxOfPreviewTextRange()).assertEqual(2);
    });

    it('first preview replaces selection range', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好world');
      editable.setSelectionStart(2);
      editable.setSelectionEnd(7);

      const ctx = new PreviewEditingState();
      ctx.imeText = 'nihao';
      ctx.effectiveText = 'nihao';
      ctx.hadActivePreview = false;
      ctx.prevLen = 0;

      ctx.applyImePreviewStringCacheAndRange(makeRange(-1, -1), editable);
      expect(editable.getStringCache()).assertEqual('你好nihao');
    });

    it('preview update replaces span content', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao');
      editable.updatePreviewTextRange(2, 7);
      editable.setPreviewText('nihao');

      const ctx = new PreviewEditingState();
      ctx.imeText = 'nni';
      ctx.effectiveText = 'nni';
      ctx.hadActivePreview = true;
      ctx.prevPreview = 'nihao';
      ctx.prevLen = 5;

      ctx.applyImePreviewStringCacheAndRange(makeRange(3, 7), editable);
      expect(editable.getStringCache()).assertEqual('你好nni');
      expect(editable.getLeftIdxOfPreviewTextRange()).assertEqual(2);
      expect(editable.getRightIdxOfPreviewTextRange()).assertEqual(5);
    });

    it('preview update preserves suffix text after span', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao def');
      editable.updatePreviewTextRange(2, 7);
      editable.setPreviewText('nihao');

      const ctx = new PreviewEditingState();
      ctx.imeText = 'nni';
      ctx.effectiveText = 'nni';
      ctx.hadActivePreview = true;
      ctx.prevPreview = 'nihao';
      ctx.prevLen = 5;

      ctx.applyImePreviewStringCacheAndRange(makeRange(3, 7), editable);
      expect(editable.getStringCache()).assertEqual('你好nni def');
    });

    it('preview update with empty previous preview preserves suffix from right index', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('abOLDtail');
      editable.updatePreviewTextRange(2, 5);
      editable.setPreviewText('');

      const ctx = new PreviewEditingState();
      ctx.imeText = 'N';
      ctx.effectiveText = 'N';
      ctx.hadActivePreview = true;
      ctx.prevPreview = '';
      ctx.prevLen = 0;

      ctx.applyImePreviewStringCacheAndRange(makeRange(2, 5), editable);
      expect(editable.getStringCache()).assertEqual('abNtail');
      expect(editable.getLeftIdxOfPreviewTextRange()).assertEqual(2);
      expect(editable.getRightIdxOfPreviewTextRange()).assertEqual(3);
    });
  });

    // ==================== applyImePreviewCaretAfterMerge ====================

  describe('applyImePreviewCaretAfterMerge', () => {
    it('first preview sets caret at end of preview', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao');
      editable.updatePreviewTextRange(2, 7);

      const ctx = new PreviewEditingState();
      ctx.effectiveText = 'nihao';
      ctx.hadActivePreview = false;
      ctx.imeFullBodyMode = true;
      ctx.imeText = 'nihao';

      ctx.applyImePreviewCaretAfterMerge(makeRange(-1, -1), editable);
      expect(editable.getSelectionStart()).assertEqual(7);
      expect(editable.getSelectionEnd()).assertEqual(7);
    });

    it('full-body update sets caret at end of preview', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao');
      editable.updatePreviewTextRange(2, 7);

      const ctx = new PreviewEditingState();
      ctx.effectiveText = 'nihao';
      ctx.hadActivePreview = true;
      ctx.imeFullBodyMode = true;
      ctx.imeText = 'nihao';

      ctx.applyImePreviewCaretAfterMerge(makeRange(-1, -1), editable);
      expect(editable.getSelectionStart()).assertEqual(7);
      expect(editable.getSelectionEnd()).assertEqual(7);
    });

    it('splice mode sets caret at range.start + imeText.length', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nnao');
      editable.updatePreviewTextRange(2, 6);

      const ctx = new PreviewEditingState();
      ctx.effectiveText = 'nnao';
      ctx.hadActivePreview = true;
      ctx.imeFullBodyMode = false;
      ctx.imeText = 'n';

      ctx.applyImePreviewCaretAfterMerge(makeRange(3, 5), editable);
      expect(editable.getSelectionStart()).assertEqual(4);
      expect(editable.getSelectionEnd()).assertEqual(4);
    });
  });

    // ==================== composeDisplayState ====================

  describe('composeDisplayState', () => {
    it('returns inactive composing values when staging is inactive', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('hello');
      editable.setSelectionStart(5);
      editable.setSelectionEnd(5);

      const state = PreviewEditingState.composeDisplayState(editable);
      expect(state.text).assertEqual('hello');
      expect(state.selectionStart).assertEqual(5);
      expect(state.selectionEnd).assertEqual(5);
      expect(state.composingStart).assertEqual(-1);
      expect(state.composingEnd).assertEqual(-1);
      expect(editable.getComposingStart()).assertEqual(-1);
      expect(editable.getComposingEnd()).assertEqual(-1);
    });

    it('clamps selection to text length when staging inactive', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('abc');
      editable.setSelectionStart(100);
      editable.setSelectionEnd(100);

      const state = PreviewEditingState.composeDisplayState(editable);
      expect(state.selectionStart).assertEqual(3);
      expect(state.selectionEnd).assertEqual(3);
    });

    it('active preview returns clamped selection and composing range', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao');
      editable.setSelectionStart(100);
      editable.setSelectionEnd(-4);
      editable.updatePreviewTextRange(2, 7);
      editable.setPreviewText('nihao');

      const state = PreviewEditingState.composeDisplayState(editable);
      if (!isPreviewTextSupported()) {
        expect(state.text).assertEqual('你好nihao');
        expect(state.composingStart).assertEqual(-1);
        expect(state.composingEnd).assertEqual(-1);
        expect(editable.getComposingStart()).assertEqual(-1);
        expect(editable.getComposingEnd()).assertEqual(-1);
        return;
      }
      expect(state.text).assertEqual('你好nihao');
      expect(state.selectionStart).assertEqual(7);
      expect(state.selectionEnd).assertEqual(0);
      expect(state.composingStart).assertEqual(2);
      expect(state.composingEnd).assertEqual(7);
      expect(editable.getComposingStart()).assertEqual(2);
      expect(editable.getComposingEnd()).assertEqual(7);
    });

    it('keeps composing inactive when the preview text is empty', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao');
      editable.updatePreviewTextRange(2, 7);
      editable.setPreviewText('');
      editable.setSelectionStart(2);
      editable.setSelectionEnd(2);

      const state = PreviewEditingState.composeDisplayState(editable);
      expect(state.composingStart).assertEqual(-1);
      expect(state.composingEnd).assertEqual(-1);
    });
  });

  describe('syncEditingState', () => {
    it('syncs a shorter CJK candidate over the previous preview', Level.LEVEL0, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好h');
      editable.updatePreviewTextRange(0, 3);
      editable.setPreviewText('你好h');
      editable.setSelectionStart(3);
      editable.setSelectionEnd(3);
      editable.handleInsertPreviewTextEvent('您', makeRange(-1, -1));
      const recorder = new SyncRecorder();

      syncWithRecorder(editable, 9, null, recorder);

      expect(recorder.fullStateText).assertEqual('您');
      expect(recorder.notifyText).assertEqual('您');
    });

    it('sync preview sends full state and clears pending deltas', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('你好nihao');
      editable.setSelectionStart(4);
      editable.setSelectionEnd(4);
      editable.updatePreviewTextRange(2, 7);
      editable.setPreviewText('nihao');
      editable.replace(0, 0, 'stale', 0, 5);
      const recorder = new SyncRecorder();

      syncWithRecorder(editable, 17, makeConfiguration(true), recorder);

      if (!isPreviewTextSupported()) {
        expect(recorder.fullStateCalls).assertEqual(0);
        expect(recorder.deltaCalls).assertEqual(1);
        expect(recorder.notifyCalls).assertEqual(1);
        expect(editable.extractBatchTextEditingDeltas().length).assertEqual(0);
        return;
      }
      expect(recorder.fullStateCalls).assertEqual(1);
      expect(recorder.fullStateClientId).assertEqual(17);
      expect(recorder.fullStateText).assertEqual('你好nihao');
      expect(recorder.fullStateSelectionStart).assertEqual(4);
      expect(recorder.fullStateSelectionEnd).assertEqual(4);
      expect(recorder.fullStateComposingStart).assertEqual(2);
      expect(recorder.fullStateComposingEnd).assertEqual(7);
      expect(recorder.deltaCalls).assertEqual(0);
      expect(recorder.notifyCalls).assertEqual(1);
      expect(recorder.notifyText).assertEqual('你好nihao');
      expect(recorder.notifySelectionStart).assertEqual(4);
      expect(recorder.notifySelectionEnd).assertEqual(4);
      expect(editable.extractBatchTextEditingDeltas().length).assertEqual(0);
    });

    it('sync full state sends text selection and composing', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('hello');
      editable.setSelectionStart(1);
      editable.setSelectionEnd(4);
      editable.setComposingStart(0);
      editable.setComposingEnd(2);
      const recorder = new SyncRecorder();

      syncWithRecorder(editable, 18, null, recorder);

      expect(recorder.fullStateCalls).assertEqual(1);
      expect(recorder.fullStateClientId).assertEqual(18);
      expect(recorder.fullStateText).assertEqual('hello');
      expect(recorder.fullStateSelectionStart).assertEqual(1);
      expect(recorder.fullStateSelectionEnd).assertEqual(4);
      expect(recorder.fullStateComposingStart).assertEqual(0);
      expect(recorder.fullStateComposingEnd).assertEqual(2);
      expect(recorder.deltaCalls).assertEqual(0);
      expect(recorder.notifyCalls).assertEqual(1);
      expect(recorder.notifyText).assertEqual('hello');
      expect(recorder.notifySelectionStart).assertEqual(1);
      expect(recorder.notifySelectionEnd).assertEqual(4);
    });

    it('sync delta model sends extracted deltas and clears batch', Level.LEVEL1, () => {
      const editable = new ListenableEditingState(null, 0, undefined);
      editable.setStringCache('abc');
      editable.setSelectionStart(1);
      editable.setSelectionEnd(3);
      editable.replace(1, 3, 'XY', 0, 2);
      const recorder = new SyncRecorder();

      syncWithRecorder(editable, 19, makeConfiguration(true), recorder);

      expect(recorder.fullStateCalls).assertEqual(0);
      expect(recorder.deltaCalls).assertEqual(1);
      expect(recorder.deltaClientId).assertEqual(19);
      expect(recorder.deltaBatch).not().assertNull();
      expect(recorder.deltaBatch!.length).assertEqual(1);
      const delta: Any = recorder.deltaBatch![0].toJSON();
      expect(delta.oldText).assertEqual('abc');
      expect(delta.deltaText).assertEqual('XY');
      expect(delta.deltaStart).assertEqual(1);
      expect(delta.deltaEnd).assertEqual(3);
      expect(delta.selectionBase).assertEqual(3);
      expect(delta.selectionExtent).assertEqual(3);
      expect(recorder.notifyCalls).assertEqual(1);
      expect(recorder.notifyText).assertEqual('abc');
      expect(recorder.notifySelectionStart).assertEqual(1);
      expect(recorder.notifySelectionEnd).assertEqual(3);
      expect(editable.extractBatchTextEditingDeltas().length).assertEqual(0);
    });
  });
}