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

import common from '@ohos.app.ability.common';
import bundleManager from '@ohos.bundle.bundleManager';
import fs from '@ohos.file.fs';
import FlutterLoader from '../../../../../../main/ets/embedding/engine/loader/FlutterLoader';
import ApplicationInfoLoader from '../../../../../../main/ets/embedding/engine/loader/ApplicationInfoLoader';
import FlutterApplicationInfo from '../../../../../../main/ets/embedding/engine/loader/FlutterApplicationInfo';
import { describe, expect, it } from '@ohos/hypium';
import FlutterNapi from '../../../../../../main/ets/embedding/engine/FlutterNapi';
import Any from '../../../../../../main/ets/plugin/common/Any';

const HCPP_SHELL_ARG = '--enable-ohos-hybrid-composition';
const BUILD_INFO_FILE_NAME = 'buildinfo.json5';
const KERNEL_BLOB = 'kernel_blob.bin';
const VM_SNAPSHOT_DATA = 'vm_snapshot_data';
const ISOLATE_SNAPSHOT_DATA = 'isolate_snapshot_data';
const TIMESTAMP_PREFIX = 'res_timestamp-';

class RecordingFlutterNapi {
  lastShellArgs: Array<string> = [];

  init(_context: Object, shellArgs: Array<string>, _kernelPath: string, _appStoragePath: string,
    _engineCachesPath: string, _initTimeMillis: number): void {
    this.lastShellArgs = shellArgs;
  }
}

function asciiBytes(value: string): Uint8Array {
  const bytes: Uint8Array = new Uint8Array(value.length);
  for (let index = 0; index < value.length; index++) {
    bytes[index] = value.charCodeAt(index);
  }
  return bytes;
}

class FakeLoaderResourceManager {
  rawFiles: Map<string, Uint8Array> = new Map<string, Uint8Array>();
  requestedPaths: Array<string> = new Array<string>();
  failurePath: string = '';

  setRawFile(path: string, content: string): void {
    this.rawFiles.set(path, asciiBytes(content));
  }

  getRawFileContentSync(path: string): Uint8Array {
    this.requestedPaths.push(path);
    if (path === this.failurePath) {
      throw new Error('raw file read failed: ' + path);
    }
    const content: Uint8Array | undefined = this.rawFiles.get(path);
    if (content == null) {
      throw new Error('raw file not found: ' + path);
    }
    return content;
  }
}

class FakeLoaderContext {
  filesDir: string;
  cacheDir: string;
  bundleCodeDir: string;
  resourceManager: FakeLoaderResourceManager;

  constructor(filesDir: string, cacheDir: string, resourceManager: FakeLoaderResourceManager) {
    this.filesDir = filesDir;
    this.cacheDir = cacheDir;
    this.bundleCodeDir = filesDir;
    this.resourceManager = resourceManager;
  }
}

class CopyResourceSetup {
  loader: FlutterLoader;
  context: FakeLoaderContext;
  resourceManager: FakeLoaderResourceManager;
  assetsDir: string;
  filePath: string;

  constructor(caseName: string) {
    const hostContext: common.Context = getContext();
    this.assetsDir = '__ut_flutter_assets_' + caseName;
    this.filePath = hostContext.filesDir + '/' + this.assetsDir;
    this.resourceManager = new FakeLoaderResourceManager();
    this.context = new FakeLoaderContext(hostContext.filesDir, hostContext.cacheDir, this.resourceManager);
    this.loader = new FlutterLoader(new FlutterNapi());
    this.loader.context = this.context as Any as common.Context;
    this.loader.flutterApplicationInfo = new FlutterApplicationInfo(null, null, null, this.assetsDir, null,
      this.context.bundleCodeDir + '/libs/arm64', true);
    this.resourceManager.setRawFile(this.assetsDir + '/' + KERNEL_BLOB, 'kernel-' + caseName);
    this.resourceManager.setRawFile(this.assetsDir + '/' + VM_SNAPSHOT_DATA, 'vm-' + caseName);
    this.resourceManager.setRawFile(this.assetsDir + '/' + ISOLATE_SNAPSHOT_DATA, 'isolate-' + caseName);
    this.resourceManager.setRawFile(BUILD_INFO_FILE_NAME, '{"string":[]}');
  }
}

function makeLoader(): FlutterLoader {
  return new FlutterLoader(new FlutterNapi());
}

function cleanupSandbox(path: string): void {
  if (fs.accessSync(path)) {
    fs.rmdirSync(path);
  }
}

function writeSandboxFile(path: string, content: string): void {
  const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, asciiBytes(content).buffer);
  } finally {
    fs.closeSync(file);
  }
}

function readSandboxFile(path: string): string {
  return fs.readTextSync(path);
}

function currentTimestamp(): string {
  const bundleInfo = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
  return TIMESTAMP_PREFIX + bundleInfo.versionCode + '-' + bundleInfo.updateTime;
}

export default function FlutterLoaderTest() {
  describe('FlutterLoaderTest', () => {
    it('initializationTest', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterLoader: FlutterLoader = new FlutterLoader(flutterNapi);
      expect(flutterLoader.initialized).assertFalse();
      done();
    })

    it('initResultTest', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterLoader: FlutterLoader = new FlutterLoader(flutterNapi);
      expect(flutterLoader.initResult).assertNull();
      done();
    })

    it('flutterNapiTest', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterLoader: FlutterLoader = new FlutterLoader(flutterNapi);
      expect(flutterLoader.flutterNapi).not().assertNull();
      done();
    })

    it('startInitializationTest', 0, async (done: Function) => {
      let flutterNapi: FlutterNapi = new FlutterNapi();
      let flutterLoader: FlutterLoader = new FlutterLoader(flutterNapi);
      let context: common.Context = getContext();
      expect(flutterLoader.initialized).assertFalse();
      flutterLoader.startInitialization(context);
      expect(flutterLoader.flutterApplicationInfo).not().assertNull();
      expect(flutterLoader.context).not().assertNull();
      done();
    })

    it('startInitialization_hcpp_false_when_buildinfo_omits_flag', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      expect(loader.isEnableHcpp).assertFalse();
    })

    it('startInitialization_hcpp_true_when_getBuildInfo_returns_true', 0, () => {
      const loader: FlutterLoader = makeLoader();
      const buildInfo: Map<string, string> = new Map();
      buildInfo.set('enable_impeller', 'true');
      buildInfo.set('enable_ohos_hybrid_composition', 'true');
      const anyLoader: Any = loader as Any;
      anyLoader.getBuildInfo = (_ctx: common.Context): Map<string, string> => buildInfo;
      loader.startInitialization(getContext());
      expect(loader.isEnableHcpp).assertTrue();
    })

    it('ensureInitializationComplete_pushes_hcpp_arg_when_enabled_via_code', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      loader.isEnableHcpp = true;
      loader.ensureInitializationComplete(null);
      expect(recording.lastShellArgs.indexOf(HCPP_SHELL_ARG) >= 0).assertTrue();
      expect(loader.initialized).assertTrue();
    })

    it('ensureInitializationComplete_omits_hcpp_arg_when_disabled', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      loader.isEnableHcpp = false;
      loader.ensureInitializationComplete(null);
      expect(recording.lastShellArgs.indexOf(HCPP_SHELL_ARG) >= 0).assertFalse();
    })

    it('getLookupKeyForAsset_without_package', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      const result: string = loader.getLookupKeyForAsset('fonts/foo.ttf');
      expect(result.indexOf('fonts/foo.ttf') >= 0).assertTrue();
      expect(result).assertEqual(loader.flutterApplicationInfo!.flutterAssetsDir + '/fonts/foo.ttf');
    })

    it('getLookupKeyForAsset_with_package', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      const result: string = loader.getLookupKeyForAsset('fonts/foo.ttf', 'my_pkg');
      expect(result.indexOf('packages/my_pkg/fonts/foo.ttf') >= 0).assertTrue();
    })

    it('fullAssetPathFrom_uninitialized_returns_empty', 0, () => {
      const loader: FlutterLoader = makeLoader();
      expect(loader.fullAssetPathFrom('fonts/foo.ttf')).assertEqual("");
    })

    it('fullAssetPathFrom_initialized_joins_assets_dir', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      const result: string = loader.fullAssetPathFrom('fonts/foo.ttf');
      expect(result).assertEqual(loader.flutterApplicationInfo!.flutterAssetsDir + '/fonts/foo.ttf');
    })

    it('ensureInitializationComplete_debug_mode_pushes_debug_args', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      loader.flutterApplicationInfo!.isDebugMode = true;
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      loader.ensureInitializationComplete(null);
      expect(recording.lastShellArgs.indexOf('--enable-checked-mode') >= 0).assertTrue();
    })

    it('ensureInitializationComplete_profile_mode_pushes_vmservice', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      // The vmservice arg is only pushed in the non-debug branch, so force that
      // path regardless of the HAP's actual build mode (test HAP is a debug build).
      loader.flutterApplicationInfo!.isDebugMode = false;
      loader.flutterApplicationInfo!.isProfile = true;
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      loader.ensureInitializationComplete(null);
      expect(recording.lastShellArgs.indexOf('--aot-vmservice-shared-library-name=libvmservice_snapshot.so') >= 0).assertTrue();
    })

    it('ensureInitializationComplete_domain_network_policy', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      loader.flutterApplicationInfo!.domainNetworkPolicy = 'example.com';
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      loader.ensureInitializationComplete(null);
      expect(recording.lastShellArgs.indexOf('--domain-network-policy=example.com') >= 0).assertTrue();
    })
    it('ensureInitializationComplete_merges_metadata_args', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      // Patch our own static as the metadata seam: the test bundle declares
      // no metadata, and the bundleManager namespace cannot be mocked.
      const fakeMetadata: Map<string, string> = new Map();
      fakeMetadata.set('flutter.engine.EnableDartProfiling', 'true');
      fakeMetadata.set('flutter.engine.EnableImpeller', 'false');
      fakeMetadata.set('flutter.engine.TestFlag', 'true');
      fakeMetadata.set('test.plain.key', 'x');
      const anyAIL: Any = ApplicationInfoLoader as Any;
      const orig: Any = anyAIL.getModuleMetadata;
      try {
        anyAIL.getModuleMetadata = (): Map<string, string> => fakeMetadata;
        loader.ensureInitializationComplete(null);
      } finally {
        anyAIL.getModuleMetadata = orig;
      }
      const args: Array<string> = recording.lastShellArgs;
      expect(args.indexOf('--enable-dart-profiling') >= 0).assertTrue();
      expect(args.indexOf('--enable-impeller=false') >= 0).assertTrue();
      // The test-only flag and non-engine keys are never forwarded.
      expect(args.indexOf('--test-flag') >= 0).assertFalse();
    })

    it('ensureInitializationComplete_filters_want_args_in_release_mode', 0, () => {
      const loader: FlutterLoader = makeLoader();
      loader.startInitialization(getContext());
      // Force the release configuration: neither debug mode nor profile.
      const anyInfo: Any = (loader as Any).flutterApplicationInfo as Any;
      const origDebugMode: Any = anyInfo.isDebugMode;
      const origProfile: Any = anyInfo.isProfile;
      anyInfo.isDebugMode = false;
      anyInfo.isProfile = false;
      const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
      loader.flutterNapi = recording as Any as FlutterNapi;
      loader.initialized = false;
      try {
        loader.ensureInitializationComplete(
          ['--trace-skia', '--enable-dart-profiling', '--unknown-want-flag']);
      } finally {
        anyInfo.isDebugMode = origDebugMode;
        anyInfo.isProfile = origProfile;
      }
      const args: Array<string> = recording.lastShellArgs;
      // Not allowed in release: dropped from the Want args.
      expect(args.indexOf('--trace-skia') >= 0).assertFalse();
      // Allowed and unknown args are passed through (flutter/flutter#182557).
      expect(args.indexOf('--enable-dart-profiling') >= 0).assertTrue();
      expect(args.indexOf('--unknown-want-flag') >= 0).assertTrue();
    })

    it('copyResource_writes_raw_files_and_timestamp', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('copy_success');
      const anyLoader: Any = setup.loader as Any;
      const originalCheckTimestamp: Any = anyLoader.checkTimestamp;
      const timestamp: string = TIMESTAMP_PREFIX + 'copy-success';
      try {
        cleanupSandbox(setup.filePath);
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + KERNEL_BLOB, 'new-kernel');
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + VM_SNAPSHOT_DATA, 'new-vm');
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + ISOLATE_SNAPSHOT_DATA, 'new-isolate');
        anyLoader.checkTimestamp = (_dataDir: string): string | null => timestamp;

        anyLoader.copyResource(setup.context as Any as common.Context);

        expect(readSandboxFile(setup.filePath + '/' + KERNEL_BLOB)).assertEqual('new-kernel');
        expect(readSandboxFile(setup.filePath + '/' + VM_SNAPSHOT_DATA)).assertEqual('new-vm');
        expect(readSandboxFile(setup.filePath + '/' + ISOLATE_SNAPSHOT_DATA)).assertEqual('new-isolate');
        expect(fs.accessSync(setup.filePath + '/' + timestamp)).assertEqual(true);
        expect(setup.resourceManager.requestedPaths.length).assertEqual(3);
        expect(setup.resourceManager.requestedPaths[0]).assertEqual(setup.assetsDir + '/' + KERNEL_BLOB);
        expect(setup.resourceManager.requestedPaths[1]).assertEqual(setup.assetsDir + '/' + VM_SNAPSHOT_DATA);
        expect(setup.resourceManager.requestedPaths[2]).assertEqual(setup.assetsDir + '/' + ISOLATE_SNAPSHOT_DATA);
      } finally {
        anyLoader.checkTimestamp = originalCheckTimestamp;
        cleanupSandbox(setup.filePath);
      }
    })

    it('copyResource_removes_stale_files_before_copy', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('copy_stale');
      const anyLoader: Any = setup.loader as Any;
      const originalCheckTimestamp: Any = anyLoader.checkTimestamp;
      const timestamp: string = TIMESTAMP_PREFIX + 'copy-current';
      const staleTimestamp: string = TIMESTAMP_PREFIX + 'copy-stale';
      try {
        cleanupSandbox(setup.filePath);
        fs.mkdirSync(setup.filePath);
        writeSandboxFile(setup.filePath + '/' + KERNEL_BLOB, 'stale-kernel');
        writeSandboxFile(setup.filePath + '/stale.txt', 'stale-data');
        writeSandboxFile(setup.filePath + '/' + staleTimestamp, 'stale-timestamp');
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + KERNEL_BLOB, 'fresh-kernel');
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + VM_SNAPSHOT_DATA, 'fresh-vm');
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + ISOLATE_SNAPSHOT_DATA, 'fresh-isolate');
        anyLoader.checkTimestamp = (_dataDir: string): string | null => timestamp;

        anyLoader.copyResource(setup.context as Any as common.Context);

        expect(fs.accessSync(setup.filePath + '/stale.txt')).assertEqual(false);
        expect(fs.accessSync(setup.filePath + '/' + staleTimestamp)).assertEqual(false);
        expect(readSandboxFile(setup.filePath + '/' + KERNEL_BLOB)).assertEqual('fresh-kernel');
        expect(readSandboxFile(setup.filePath + '/' + VM_SNAPSHOT_DATA)).assertEqual('fresh-vm');
        expect(readSandboxFile(setup.filePath + '/' + ISOLATE_SNAPSHOT_DATA)).assertEqual('fresh-isolate');
        expect(fs.accessSync(setup.filePath + '/' + timestamp)).assertEqual(true);
      } finally {
        anyLoader.checkTimestamp = originalCheckTimestamp;
        cleanupSandbox(setup.filePath);
      }
    })

    it('copyResource_handles_raw_file_read_failure', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('copy_read_failure');
      const anyLoader: Any = setup.loader as Any;
      const originalCheckTimestamp: Any = anyLoader.checkTimestamp;
      const timestamp: string = TIMESTAMP_PREFIX + 'copy-read-failure';
      try {
        cleanupSandbox(setup.filePath);
        setup.resourceManager.setRawFile(setup.assetsDir + '/' + KERNEL_BLOB, 'partial-kernel');
        setup.resourceManager.failurePath = setup.assetsDir + '/' + VM_SNAPSHOT_DATA;
        anyLoader.checkTimestamp = (_dataDir: string): string | null => timestamp;

        anyLoader.copyResource(setup.context as Any as common.Context);

        expect(readSandboxFile(setup.filePath + '/' + KERNEL_BLOB)).assertEqual('partial-kernel');
        expect(fs.accessSync(setup.filePath + '/' + VM_SNAPSHOT_DATA)).assertEqual(false);
        expect(fs.accessSync(setup.filePath + '/' + ISOLATE_SNAPSHOT_DATA)).assertEqual(false);
        expect(fs.accessSync(setup.filePath + '/' + timestamp)).assertEqual(false);
        expect(setup.resourceManager.requestedPaths.length).assertEqual(2);
        expect(setup.resourceManager.requestedPaths[0]).assertEqual(setup.assetsDir + '/' + KERNEL_BLOB);
        expect(setup.resourceManager.requestedPaths[1]).assertEqual(setup.assetsDir + '/' + VM_SNAPSHOT_DATA);
      } finally {
        anyLoader.checkTimestamp = originalCheckTimestamp;
        cleanupSandbox(setup.filePath);
      }
    })

    it('copyResource_returns_early_for_null_timestamp', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('copy_null_timestamp');
      const anyLoader: Any = setup.loader as Any;
      const originalCheckTimestamp: Any = anyLoader.checkTimestamp;
      try {
        cleanupSandbox(setup.filePath);
        anyLoader.checkTimestamp = (_dataDir: string): string | null => null;

        anyLoader.copyResource(setup.context as Any as common.Context);

        expect(setup.resourceManager.requestedPaths.length).assertEqual(0);
        expect(fs.accessSync(setup.filePath)).assertEqual(false);
      } finally {
        anyLoader.checkTimestamp = originalCheckTimestamp;
        cleanupSandbox(setup.filePath);
      }
    })

    it('copyResource_returns_early_for_null_context', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('copy_null_context');
      const anyLoader: Any = setup.loader as Any;
      const originalCheckTimestamp: Any = anyLoader.checkTimestamp;
      try {
        cleanupSandbox(setup.filePath);
        setup.loader.context = null;
        anyLoader.checkTimestamp = (_dataDir: string): string | null => TIMESTAMP_PREFIX + 'null-context';

        anyLoader.copyResource(setup.context as Any as common.Context);

        expect(setup.resourceManager.requestedPaths.length).assertEqual(0);
        expect(fs.accessSync(setup.filePath)).assertEqual(false);
      } finally {
        anyLoader.checkTimestamp = originalCheckTimestamp;
        cleanupSandbox(setup.filePath);
      }
    })

    it('checkTimestamp_returns_expected_for_missing_resources', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('timestamp_missing');
      const anyLoader: Any = setup.loader as Any;
      try {
        cleanupSandbox(setup.filePath);
        const expected: string = currentTimestamp();

        const actual: string | null = anyLoader.checkTimestamp(setup.filePath);

        expect(actual).assertEqual(expected);
      } finally {
        cleanupSandbox(setup.filePath);
      }
    })

    it('checkTimestamp_returns_null_for_current_timestamp', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('timestamp_current');
      const anyLoader: Any = setup.loader as Any;
      try {
        cleanupSandbox(setup.filePath);
        fs.mkdirSync(setup.filePath);
        const expected: string = currentTimestamp();
        writeSandboxFile(setup.filePath + '/' + expected, 'current');

        const actual: string | null = anyLoader.checkTimestamp(setup.filePath);

        expect(actual).assertNull();
        expect(fs.accessSync(setup.filePath + '/' + expected)).assertEqual(true);
      } finally {
        cleanupSandbox(setup.filePath);
      }
    })

    it('checkTimestamp_returns_expected_for_stale_timestamps', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('timestamp_stale');
      const anyLoader: Any = setup.loader as Any;
      try {
        cleanupSandbox(setup.filePath);
        fs.mkdirSync(setup.filePath);
        writeSandboxFile(setup.filePath + '/' + TIMESTAMP_PREFIX + 'stale-one', 'one');
        writeSandboxFile(setup.filePath + '/' + TIMESTAMP_PREFIX + 'stale-two', 'two');
        const expected: string = currentTimestamp();

        const actual: string | null = anyLoader.checkTimestamp(setup.filePath);

        expect(actual).assertEqual(expected);
      } finally {
        cleanupSandbox(setup.filePath);
      }
    })

    it('getExistingTimestamps_returns_empty_for_missing_directory', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('existing_missing');
      const anyLoader: Any = setup.loader as Any;
      try {
        cleanupSandbox(setup.filePath);

        const actual: Array<string> = anyLoader.getExistingTimestamps(setup.filePath);

        expect(actual.length).assertEqual(0);
      } finally {
        cleanupSandbox(setup.filePath);
      }
    })

    it('getExistingTimestamps_filters_non_timestamp_files', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('existing_filter');
      const anyLoader: Any = setup.loader as Any;
      try {
        cleanupSandbox(setup.filePath);
        fs.mkdirSync(setup.filePath);
        writeSandboxFile(setup.filePath + '/' + TIMESTAMP_PREFIX + 'one', 'one');
        writeSandboxFile(setup.filePath + '/' + TIMESTAMP_PREFIX + 'two', 'two');
        writeSandboxFile(setup.filePath + '/notes.txt', 'not-a-timestamp');

        const actual: Array<string> = anyLoader.getExistingTimestamps(setup.filePath);

        expect(actual.length).assertEqual(2);
        expect(actual.indexOf(TIMESTAMP_PREFIX + 'one') >= 0).assertEqual(true);
        expect(actual.indexOf(TIMESTAMP_PREFIX + 'two') >= 0).assertEqual(true);
        expect(actual.indexOf('notes.txt')).assertEqual(-1);
      } finally {
        cleanupSandbox(setup.filePath);
      }
    })

    it('isInitialized_reflects_initialized_flag', 0, () => {
      const loader: FlutterLoader = makeLoader();
      expect(loader.isInitialized()).assertEqual(false);
      loader.initialized = true;
      expect(loader.isInitialized()).assertEqual(true);
    })

    it('getBuildInfo_decodes_raw_string_entries', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('build_info_decode');
      const anyLoader: Any = setup.loader as Any;
      try {
        cleanupSandbox(setup.filePath);
        setup.resourceManager.setRawFile(BUILD_INFO_FILE_NAME,
          '{"string":[{"name":"enable_impeller","value":"false"},' +
          '{"name":"enable_ohos_hybrid_composition","value":"true"}]}');

        const buildInfo: Map<string, string> =
          anyLoader.getBuildInfo(setup.context as Any as common.Context);

        expect(buildInfo.size).assertEqual(2);
        expect(buildInfo.get('enable_impeller')).assertEqual('false');
        expect(buildInfo.get('enable_ohos_hybrid_composition')).assertEqual('true');
        expect(setup.resourceManager.requestedPaths.length).assertEqual(1);
        expect(setup.resourceManager.requestedPaths[0]).assertEqual(BUILD_INFO_FILE_NAME);
      } finally {
        cleanupSandbox(setup.filePath);
      }
    })

    it('startInitialization_debug_copies_sandbox_assets_and_reads_build_info', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('start_debug');
      const appInfo: FlutterApplicationInfo = setup.loader.flutterApplicationInfo!;
      appInfo.isDebugMode = true;
      appInfo.isProfile = false;
      const anyAIL: Any = ApplicationInfoLoader as Any;
      const originalLoad: Any = anyAIL.load;
      try {
        cleanupSandbox(setup.filePath);
        setup.resourceManager.setRawFile(BUILD_INFO_FILE_NAME,
          '{"string":[{"name":"enable_impeller","value":"false"},' +
          '{"name":"enable_ohos_hybrid_composition","value":"true"}]}');
        anyAIL.load = (_context: common.Context): FlutterApplicationInfo => appInfo;

        setup.loader.startInitialization(setup.context as Any as common.Context);

        expect(readSandboxFile(setup.filePath + '/' + KERNEL_BLOB)).assertEqual('kernel-start_debug');
        expect(readSandboxFile(setup.filePath + '/' + VM_SNAPSHOT_DATA)).assertEqual('vm-start_debug');
        expect(readSandboxFile(setup.filePath + '/' + ISOLATE_SNAPSHOT_DATA)).assertEqual('isolate-start_debug');
        expect(fs.accessSync(setup.filePath + '/' + currentTimestamp())).assertEqual(true);
        expect(setup.loader.isEnableImpeller).assertEqual(false);
        expect(setup.loader.isEnableHcpp).assertEqual(true);
        expect(setup.loader.initResult).not().assertNull();
        expect(setup.resourceManager.requestedPaths.length).assertEqual(4);
        expect(setup.resourceManager.requestedPaths[3]).assertEqual(BUILD_INFO_FILE_NAME);
      } finally {
        anyAIL.load = originalLoad;
        cleanupSandbox(setup.filePath);
      }
    })

    it('ensureInitializationComplete_omits_impeller_arg_when_disabled', 0, () => {
      const setup: CopyResourceSetup = new CopyResourceSetup('ensure_impeller_disabled');
      const appInfo: FlutterApplicationInfo = setup.loader.flutterApplicationInfo!;
      appInfo.isDebugMode = false;
      appInfo.isProfile = false;
      const anyAIL: Any = ApplicationInfoLoader as Any;
      const originalLoad: Any = anyAIL.load;
      try {
        cleanupSandbox(setup.filePath);
        setup.resourceManager.setRawFile(BUILD_INFO_FILE_NAME,
          '{"string":[{"name":"enable_impeller","value":"false"}]}');
        anyAIL.load = (_context: common.Context): FlutterApplicationInfo => appInfo;
        setup.loader.startInitialization(setup.context as Any as common.Context);
        const recording: RecordingFlutterNapi = new RecordingFlutterNapi();
        setup.loader.flutterNapi = recording as Any as FlutterNapi;

        setup.loader.ensureInitializationComplete(null);

        expect(recording.lastShellArgs.indexOf('--enable-impeller')).assertEqual(-1);
        expect(setup.loader.isEnableImpeller).assertEqual(false);
        expect(setup.loader.initialized).assertEqual(true);
        expect(fs.accessSync(setup.filePath)).assertEqual(false);
      } finally {
        anyAIL.load = originalLoad;
        cleanupSandbox(setup.filePath);
      }
    })
  })
}
