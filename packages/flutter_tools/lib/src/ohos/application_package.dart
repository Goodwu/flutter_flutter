// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';

import 'package:json5/json5.dart';
import 'package:process/process.dart';

import '../application_package.dart';
import '../base/common.dart';
import '../base/file_system.dart';
import '../base/logger.dart';
import '../base/process.dart';
import '../base/user_messages.dart';
import '../build_info.dart';
import '../globals.dart' as globals;
import '../project.dart';
import 'hvigor_utils.dart';
import 'ohos_sdk.dart';

const String OHOS_ENTRY_DEFAULT = 'entry';
const int OHOS_SDK_INT_DEFAULT = 11;

/// An application package created from an already built Ohos HAP.
class OhosHap extends ApplicationPackage implements PrebuiltApplicationPackage {
  OhosHap({required super.id, required this.applicationPackage, required this.ohosBuildData});

  @override
  final FileSystemEntity applicationPackage;

  OhosBuildData ohosBuildData;

  @override
  String? get name => applicationPackage.basename;

  /// Creates a new OhosHap based on the information in the Ohos build-profile.
  static Future<OhosHap?> fromOhosProject(
    OhosProject ohosProject, {
    required HarmonySdk? ohosSdk,
    required ProcessManager processManager,
    required UserMessages userMessages,
    required ProcessUtils processUtils,
    required Logger logger,
    required FileSystem fileSystem,
    BuildInfo? buildInfo,
  }) async {
    /// parse the build data
    final OhosBuildData ohosBuildData = OhosBuildData.parseOhosBuildData(ohosProject, logger);
    final String flavor = getFlavor(ohosProject.getBuildProfileFile(), buildInfo?.flavor);
    String bundleName = ohosBuildData.appInfo!.bundleName;
    final List<dynamic>? products = ohosBuildData.products;
    if (products != null) {
      // ignore: specify_nonobvious_local_variable_types
      for (final item in products) {
        final productItem = item as Map<String, dynamic>;
        if (flavor == productItem['name'] && productItem['bundleName'] != null) {
          bundleName = productItem['bundleName'] as String;
          ohosBuildData.appInfo!.bundleName = bundleName;
          break;
        }
      }
    }
    for (final OhosModule element in ohosBuildData.moduleInfo.moduleList) {
      element.flavor = flavor;
    }
    return OhosHap(
      id: bundleName,
      applicationPackage: ohosProject.getSignedHapFile(flavor),
      ohosBuildData: ohosBuildData,
    );
  }

  static Future<OhosHap?> fromHap(
    File hap, {
    required HarmonySdk ohosSdk,
    required ProcessManager processManager,
    required UserMessages userMessages,
    required Logger logger,
    required ProcessUtils processUtils,
  }) async {
    // TODO(xc):  parse build data from hap file
    return null;
  }
}

/// OpenHarmony的构建信息
class OhosBuildData {
  OhosBuildData(this.appInfo, this.moduleInfo, this.apiVersion, this.products, {this.ohosRoot});

  late AppInfo? appInfo;
  late ModuleInfo moduleInfo;
  late int apiVersion;
  List<dynamic>? products;
  final Directory? ohosRoot;

  bool get hasEntryModule => false;

  List<OhosModule> get harModules {
    return moduleInfo.moduleList.where((OhosModule e) => e.type == OhosModuleType.har).toList();
  }

  List<OhosModule> get hspModules {
    return moduleInfo.moduleList.where((OhosModule e) => e.type == OhosModuleType.shared).toList();
  }

  List<File> findDependentHspFiles({required File hapFile}) {
    final OhosModule? entryModule = moduleInfo.entryModule;
    if (entryModule == null) {
      return const <File>[];
    }

    final List<File>? metadataFiles = _readMetadataDependentHspFiles(entryModule, hapFile);
    final String flavor = entryModule.flavor;
    final registeredModuleNames = <String>{for (final OhosModule module in hspModules) module.name};
    final Set<String> moduleDependencyNames = _parseModuleJsonDependencyNames(
      _processedModuleJson(entryModule),
    );
    final sharedNames = <String>{
      ...moduleDependencyNames,
      ..._parsePackInfoSharedNames(hapFile.parent.childFile('pack.info')),
      ..._parsePackInfoSharedNames(_entryOutputsPackInfo(entryModule)),
    };
    bool isRegistered(String name) {
      return registeredModuleNames.contains(name) ||
          registeredModuleNames.any((String moduleName) => name == '$moduleName-$flavor');
    }

    moduleDependencyNames.removeWhere(isRegistered);
    sharedNames.removeWhere(isRegistered);
    if (sharedNames.isEmpty) {
      return metadataFiles ?? const <File>[];
    }
    final requiredNames = moduleDependencyNames.isEmpty ? sharedNames : moduleDependencyNames;
    if (metadataFiles != null &&
        _metadataCoversDependencies(metadataFiles, requiredNames, flavor)) {
      return metadataFiles;
    }

    final Directory? root = ohosRoot;
    if (root == null) {
      throwToolExit('Cannot locate ohpm HSP dependencies without the OHOS project root.');
    }
    final Directory remoteHspDirectory = root
        .childDirectory('build')
        .childDirectory('cache')
        .childDirectory(flavor)
        .childDirectory('remote_hsp');
    final scanDirectories = <Directory>[
      remoteHspDirectory,
      root.childDirectory('oh_modules'),
      globals.fs.directory(entryModule.srcPath).childDirectory('oh_modules'),
    ];
    final rawCandidates = <String, Set<File>>{
      for (final String name in sharedNames) name: <File>{},
    };
    final expectedFileNames = <String, Set<String>>{
      for (final String name in sharedNames) name: _hspFileNames(name, flavor),
    };
    for (final directory in scanDirectories) {
      if (!directory.existsSync()) {
        continue;
      }
      for (final FileSystemEntity entity in directory.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File || !entity.path.endsWith('.hsp')) {
          continue;
        }
        final String basename = globals.fs.path.basename(entity.path);
        for (final name in sharedNames) {
          if (expectedFileNames[name]!.contains(basename)) {
            rawCandidates[name]!.add(entity);
          }
        }
      }
    }

    final Map<String, Set<String>> lockedVersions = _readLockedPackageVersions(entryModule, root);
    final Map<String, _HspPackageIdentity> remoteIdentities = _readRemoteHspIdentities(
      remoteHspDirectory,
      root,
    );
    final candidates = <String, Set<File>>{for (final String name in sharedNames) name: <File>{}};
    final rejectedCandidates = <String>{};
    for (final name in sharedNames) {
      for (final File file in rawCandidates[name]!) {
        final String? issue = _candidateVersionIssue(file, lockedVersions, remoteIdentities);
        if (issue == null) {
          candidates[name]!.add(file);
        } else {
          rejectedCandidates.add('${file.path} ($issue)');
        }
      }
    }

    final List<String> missing =
        sharedNames.where((String name) => candidates[name]!.isEmpty).toList()..sort();
    if (missing.isNotEmpty) {
      throwToolExit(
        'The built hap depends on shared module(s) ${missing.join(', ')}, but no matching '
        '.hsp file for the current ohpm resolution was found. Ensure the ohpm package contains '
        'a prebuilt .hsp, then run `ohpm install --all` and rebuild. Searched: '
        '${scanDirectories.map((Directory directory) => directory.path).join(', ')}.'
        '${rejectedCandidates.isEmpty ? '' : ' Rejected artifact(s): ${(rejectedCandidates.toList()..sort()).join(', ')}.'}',
      );
    }

    final selected = <File>{};
    for (final name in sharedNames) {
      final List<File> ranked = candidates[name]!.toList()
        ..sort((File a, File b) {
          final int scoreComparison = _hspCandidateScore(
            b,
            remoteHspDirectory,
          ).compareTo(_hspCandidateScore(a, remoteHspDirectory));
          return scoreComparison != 0 ? scoreComparison : a.path.compareTo(b.path);
        });
      final int bestScore = _hspCandidateScore(ranked.first, remoteHspDirectory);
      final List<File> best = ranked
          .where((File file) => _hspCandidateScore(file, remoteHspDirectory) == bestScore)
          .toList();
      if (best.length > 1) {
        throwToolExit(
          'Multiple .hsp files match shared module $name for flavor $flavor: '
          '${best.map((File file) => file.path).join(', ')}. '
          'Remove stale ohpm/build outputs and rebuild.',
        );
      }
      selected.add(best.single);
    }
    return selected.toList()..sort((File a, File b) => a.path.compareTo(b.path));
  }

  List<File>? _readMetadataDependentHspFiles(OhosModule entryModule, File hapFile) {
    final File metadataFile = globals.fs
        .directory(entryModule.srcPath)
        .childDirectory('build')
        .childDirectory(entryModule.flavor)
        .childDirectory('intermediates')
        .childDirectory('hap_metadata')
        .childDirectory(entryModule.flavor)
        .childFile('output_metadata.json');
    if (!metadataFile.existsSync()) {
      return null;
    }
    final Object? metadata = _decodeJsonFile(metadataFile);
    if (metadata is! List<dynamic>) {
      return null;
    }
    for (final Object? item in metadata) {
      if (item is! Map<String, dynamic> || item['hapName'] != hapFile.basename) {
        continue;
      }
      final dynamic dependencies = item['dependRemoteHsps'];
      if (dependencies is! List<dynamic>) {
        return null;
      }
      final files = <File>{};
      for (final Object? dependency in dependencies) {
        if (dependency is! Map<String, dynamic>) {
          return null;
        }
        final dynamic hspPath = dependency['hspPath'];
        if (hspPath is! String || hspPath.isEmpty) {
          return null;
        }
        final Directory? root = ohosRoot;
        if (!globals.fs.path.isAbsolute(hspPath) && root == null) {
          throwToolExit('Cannot resolve relative ohpm HSP path without the OHOS project root.');
        }
        final File file = globals.fs.file(
          globals.fs.path.isAbsolute(hspPath) ? hspPath : globals.fs.path.join(root!.path, hspPath),
        );
        if (!file.existsSync() || !file.path.endsWith('.hsp')) {
          return null;
        }
        files.add(file);
      }
      return files.toList()..sort((File a, File b) => a.path.compareTo(b.path));
    }
    return null;
  }

  File _processedModuleJson(OhosModule entryModule) {
    return globals.fs
        .directory(entryModule.srcPath)
        .childDirectory('build')
        .childDirectory(entryModule.flavor)
        .childDirectory('intermediates')
        .childDirectory('process_profile')
        .childDirectory(entryModule.flavor)
        .childFile('module.json');
  }

  File _entryOutputsPackInfo(OhosModule entryModule) {
    return globals.fs
        .directory(entryModule.srcPath)
        .childDirectory('build')
        .childDirectory(entryModule.flavor)
        .childDirectory('outputs')
        .childDirectory(entryModule.flavor)
        .childFile('pack.info');
  }

  static OhosBuildData parseOhosBuildData(OhosProject ohosProject, Logger? logger) {
    late AppInfo appInfo;
    late ModuleInfo moduleInfo;
    late int apiVersion;
    List<dynamic>? products;
    try {
      final File appJson = ohosProject.getAppJsonFile();
      if (appJson.existsSync()) {
        final String json = appJson.readAsStringSync();
        final dynamic obj = JSON5.parse(json);
        appInfo = AppInfo.getAppInfo(obj);
      } else {
        appInfo = AppInfo('', 1, '');
      }
    } on Exception catch (err) {
      throwToolExit('Parse ohos app.json5 error: $err');
    }

    try {
      moduleInfo = ModuleInfo.getModuleInfo(ohosProject);
    } on Exception catch (err) {
      throwToolExit('Parse ohos module.json5 error: $err');
    }

    try {
      final File buildProfileFile = ohosProject.getBuildProfileFile();
      if (buildProfileFile.existsSync()) {
        final String buildProfileConfig = buildProfileFile.readAsStringSync();
        final dynamic obj = JSON5.parse(buildProfileConfig);
        apiVersion = getApiVersion(obj);
        // ignore: avoid_dynamic_calls
        if (obj['app'] != null && obj['app']['products'] != null) {
          // ignore: avoid_dynamic_calls
          products = obj['app']['products'] as List<dynamic>;
        }
      } else {
        apiVersion = OHOS_SDK_INT_DEFAULT;
      }
    } on Exception catch (err) {
      throwToolExit('Parse ohos build-profile.json5 error: $err');
    }
    return OhosBuildData(appInfo, moduleInfo, apiVersion, products, ohosRoot: ohosProject.ohosRoot);
  }
}

Object? _decodeJsonFile(File file) {
  try {
    return jsonDecode(file.readAsStringSync());
  } on Exception catch (error) {
    throwToolExit('Failed to parse ${file.path}: $error');
  }
}

Set<String> _parsePackInfoSharedNames(File packInfoFile) {
  if (!packInfoFile.existsSync()) {
    return <String>{};
  }
  final Object? packInfo = _decodeJsonFile(packInfoFile);
  final names = <String>{};
  if (packInfo is! Map<String, dynamic>) {
    return names;
  }
  final dynamic summary = packInfo['summary'];
  if (summary is Map<String, dynamic>) {
    final dynamic modules = summary['modules'];
    if (modules is List<dynamic>) {
      for (final Object? module in modules) {
        if (module is! Map<String, dynamic>) {
          continue;
        }
        final dynamic distro = module['distro'];
        if (distro is Map<String, dynamic> &&
            distro['moduleType'] == 'shared' &&
            distro['moduleName'] is String) {
          names.add(distro['moduleName'] as String);
        }
      }
    }
  }
  final dynamic packages = packInfo['packages'];
  if (packages is List<dynamic>) {
    for (final Object? package in packages) {
      if (package is Map<String, dynamic> &&
          package['moduleType'] == 'shared' &&
          package['name'] is String) {
        names.add(package['name'] as String);
      }
    }
  }
  return names;
}

Set<String> _parseModuleJsonDependencyNames(File moduleJsonFile) {
  if (!moduleJsonFile.existsSync()) {
    return <String>{};
  }
  final Object? moduleJson = _decodeJsonFile(moduleJsonFile);
  final names = <String>{};
  if (moduleJson is! Map<String, dynamic>) {
    return names;
  }
  final dynamic module = moduleJson['module'];
  if (module is! Map<String, dynamic>) {
    return names;
  }
  final dynamic dependencies = module['dependencies'];
  if (dependencies is! List<dynamic>) {
    return names;
  }
  for (final Object? dependency in dependencies) {
    if (dependency is Map<String, dynamic> && dependency['moduleName'] is String) {
      names.add(dependency['moduleName'] as String);
    }
  }
  return names;
}

bool _metadataCoversDependencies(
  List<File> metadataFiles,
  Set<String> requiredNames,
  String flavor,
) {
  for (final name in requiredNames) {
    final Set<String> expectedNames = _hspFileNames(name, flavor);
    final bool covered = metadataFiles.any((File file) {
      return expectedNames.contains(globals.fs.path.basename(file.path));
    });
    if (!covered) {
      return false;
    }
  }
  return true;
}

Map<String, Set<String>> _readLockedPackageVersions(OhosModule entryModule, Directory root) {
  final Map<String, Set<String>> versions = _readLockedPackageVersionsFromFile(
    root.childFile('oh-package-lock.json5'),
  );
  final File entryLockFile = globals.fs
      .directory(entryModule.srcPath)
      .childFile('oh-package-lock.json5');
  versions.addAll(_readLockedPackageVersionsFromFile(entryLockFile));
  return versions;
}

Map<String, Set<String>> _readLockedPackageVersionsFromFile(File lockFile) {
  final versions = <String, Set<String>>{};
  if (!lockFile.existsSync()) {
    return versions;
  }
  final Object? lockData = _decodeJson5File(lockFile);
  if (lockData is! Map<String, dynamic>) {
    return versions;
  }
  final dynamic packages = lockData['packages'];
  if (packages is! Map<String, dynamic>) {
    return versions;
  }
  for (final Object? package in packages.values) {
    if (package is! Map<String, dynamic>) {
      continue;
    }
    final dynamic name = package['name'];
    final dynamic version = package['version'];
    if (name is String && version is String) {
      versions.putIfAbsent(name, () => <String>{}).add(version);
    }
  }
  return versions;
}

Map<String, _HspPackageIdentity> _readRemoteHspIdentities(
  Directory remoteHspDirectory,
  Directory root,
) {
  final identities = <String, _HspPackageIdentity>{};
  final File cacheFile = remoteHspDirectory.childFile('remoteHspCache.json');
  if (!cacheFile.existsSync()) {
    return identities;
  }
  final Object? cache = _decodeJsonFile(cacheFile);
  if (cache is! Map<String, dynamic>) {
    return identities;
  }
  final dynamic remoteHsps = cache['signedRemoteHsps'];
  if (remoteHsps is! Map<String, dynamic>) {
    return identities;
  }
  for (final MapEntry<String, dynamic> entry in remoteHsps.entries) {
    final dynamic value = entry.value;
    final dynamic signedHspPath = value is Map<String, dynamic> ? value['signedHspPath'] : null;
    final dynamic version = value is Map<String, dynamic> ? value['version'] : null;
    final int separator = entry.key.lastIndexOf('@');
    if (separator <= 0 || signedHspPath is! String || version is! String) {
      continue;
    }
    final String path = globals.fs.path.isAbsolute(signedHspPath)
        ? signedHspPath
        : globals.fs.path.join(root.path, signedHspPath);
    identities[globals.fs.path.normalize(path)] = _HspPackageIdentity(
      entry.key.substring(0, separator),
      version,
    );
  }
  return identities;
}

String? _candidateVersionIssue(
  File file,
  Map<String, Set<String>> lockedVersions,
  Map<String, _HspPackageIdentity> remoteIdentities,
) {
  final String path = globals.fs.path.normalize(file.path);
  final _HspPackageIdentity? identity =
      remoteIdentities[path] ?? _readPackageIdentity(file.parent.childFile('oh-package.json5'));
  if (identity == null) {
    return 'package name/version could not be determined';
  }
  final Set<String>? expectedVersions = lockedVersions[identity.name];
  if (expectedVersions == null || expectedVersions.isEmpty) {
    return '${identity.name} is not resolved by the ohpm lockfile';
  }
  if (!expectedVersions.contains(identity.version)) {
    return 'artifact version ${identity.version}, expected ${expectedVersions.join(' or ')}';
  }
  return null;
}

_HspPackageIdentity? _readPackageIdentity(File packageFile) {
  if (!packageFile.existsSync()) {
    return null;
  }
  final Object? package = _decodeJson5File(packageFile);
  if (package is! Map<String, dynamic>) {
    return null;
  }
  final dynamic name = package['name'];
  final dynamic version = package['version'];
  if (name is! String || version is! String) {
    return null;
  }
  return _HspPackageIdentity(name, version);
}

Object? _decodeJson5File(File file) {
  try {
    return JSON5.parse(file.readAsStringSync());
  } on Exception catch (error) {
    throwToolExit('Failed to parse ${file.path}: $error');
  }
}

class _HspPackageIdentity {
  const _HspPackageIdentity(this.name, this.version);

  final String name;
  final String version;
}

Set<String> _hspFileNames(String moduleName, String flavor) {
  return <String>{
    '$moduleName.hsp',
    '$moduleName-signed.hsp',
    '$moduleName-unsigned.hsp',
    '$moduleName-$flavor.hsp',
    '$moduleName-$flavor-signed.hsp',
    '$moduleName-$flavor-unsigned.hsp',
  };
}

int _hspCandidateScore(File file, Directory remoteHspDirectory) {
  final String path = globals.fs.path.normalize(file.path);
  final bool signed = globals.fs.path.basename(path).endsWith('-signed.hsp');
  final bool remote = globals.fs.path.isWithin(remoteHspDirectory.path, path);
  return (signed ? 2 : 0) + (remote ? 1 : 0);
}

int getApiVersion(dynamic obj) {
  // ignore: avoid_dynamic_calls
  dynamic sdkObj = obj['app']?['compatibleSdkVersion'];
  // ignore: avoid_dynamic_calls
  sdkObj ??= obj['app']?['products'][0]['compatibleSdkVersion'];
  if (sdkObj is int) {
    return sdkObj;
  } else if (sdkObj is String) {
    // 4.1.0(11)
    String? str = RegExp(r'\(\d+\)').stringMatch(sdkObj);
    if (str != null) {
      str = str.substring(1, str.length - 1);
      return int.parse(str);
    }
  }
  return OHOS_SDK_INT_DEFAULT;
}

class AppInfo {
  AppInfo(this.bundleName, this.versionCode, this.versionName);

  late String bundleName;
  late int versionCode;
  late String versionName;

  static AppInfo getAppInfo(dynamic app) {
    // ignore: avoid_dynamic_calls
    final bundleName = app['app']['bundleName'] as String;
    // ignore: avoid_dynamic_calls
    final versionCode = app['app']['versionCode'] as int;
    // ignore: avoid_dynamic_calls
    final versionName = app['app']['versionName'] as String;
    return AppInfo(bundleName, versionCode, versionName);
  }
}

class ModuleInfo {
  ModuleInfo(this.moduleList);

  List<OhosModule> moduleList;

  bool get hasEntryModule => moduleList.any((OhosModule element) => element.isEntry);

  OhosModule? get entryModule =>
      hasEntryModule ? moduleList.firstWhere((OhosModule element) => element.isEntry) : null;

  String? get mainElement => entryModule?.mainElement;

  /// 获取主要的module名，如果存在entry，返回entry类型的module，否则返回第一个module
  String get mainModuleName =>
      entryModule?.name ?? (moduleList.isNotEmpty ? moduleList.first.name : OHOS_ENTRY_DEFAULT);

  /// 获取主要的module路径，如果存在entry，返回entry类型的module，否则返回第一个module
  String get mainModuleSrcPath =>
      entryModule?.srcPath ??
      (moduleList.isNotEmpty ? moduleList.first.srcPath : OHOS_ENTRY_DEFAULT);

  static ModuleInfo getModuleInfo(OhosProject ohosProject) {
    return ModuleInfo(OhosModule.fromOhosProject(ohosProject));
  }
}

enum OhosModuleType {
  entry,
  har,
  shared,
  unknown;

  static OhosModuleType fromName(String name) {
    return OhosModuleType.values.firstWhere(
      (OhosModuleType element) => element.name == name,
      orElse: () => OhosModuleType.unknown,
    );
  }
}

class OhosModule {
  OhosModule({
    required this.name,
    required this.srcPath,
    required this.isEntry,
    required this.mainElement,
    required this.type,
    required this.flavor,
  });

  final String name;
  final bool isEntry;
  final String? mainElement;
  final OhosModuleType type;
  final String srcPath;
  String flavor;

  static List<OhosModule> fromOhosProject(OhosProject ohosProject) {
    final modulePathSet = <String>{};
    // build-profile.json5:modules
    final File buildProfileFile = ohosProject.ohosRoot.childFile('build-profile.json5');
    if (!buildProfileFile.existsSync()) {
      return [];
    }
    final buildProfile = JSON5.parse(buildProfileFile.readAsStringSync()) as Map<String, dynamic>;
    for (final dynamic e in buildProfile['modules'] as List<dynamic>) {
      final module = e as Map<String, dynamic>;
      final srcPath = module['srcPath'] as String;
      modulePathSet.add(globals.fs.path.join(ohosProject.ohosRoot.path, srcPath));
    }
    // flutter plugin
    final File flutterPluginsDependenciesFile = ohosProject.parent.flutterPluginsDependenciesFile;
    if (flutterPluginsDependenciesFile.existsSync()) {
      final String pluginFileContent = flutterPluginsDependenciesFile.readAsStringSync();
      final pluginInfo = jsonDecode(pluginFileContent) as Map<String, dynamic>?;
      final platformPlugins = pluginInfo?['plugins'] as Map<String, dynamic>?;
      (platformPlugins?['ohos'] as List<dynamic>?)
          ?.whereType<Map<String, dynamic>>()
          .where((Map<String, dynamic> plugin) => plugin['native_build'] != false)
          .forEach((Map<String, dynamic> plugin) {
            modulePathSet.add(globals.fs.path.join('${plugin['path']}', 'ohos'));
          });
    }
    // flutter_module
    if (ohosProject.isModule) {
      modulePathSet.add(ohosProject.ephemeralDirectory.childDirectory('flutter_module').path);
    }
    return modulePathSet.map((String path) => OhosModule.fromModulePath(modulePath: path)).toList();
  }

  static OhosModule fromModulePath({required String modulePath, String? flavor}) {
    modulePath = globals.fs.path.normalize(globals.fs.file(modulePath).resolveSymbolicLinksSync());
    final String moduleJsonPath = globals.fs.path.join(modulePath, 'src', 'main', 'module.json5');
    final File moduleJsonFile = globals.fs.file(moduleJsonPath);
    if (!moduleJsonFile.existsSync()) {
      throwToolExit(
        'Can not found module.json5 at $moduleJsonPath . \n'
        '  You need to update the Flutter plugin project structure. \n'
        '  See https://gitcode.com/openharmony-tpc/flutter_samples/tree/master/ohos/docs/09_specifications/update_flutter_plugin_structure.md',
      );
    }
    try {
      final moduleJson = JSON5.parse(moduleJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final Map<String, dynamic> module = (moduleJson['module'] as Map<dynamic, dynamic>).cast();
      final name = module['name'] as String;
      final type = module['type'] as String;
      final isEntry = type == OhosModuleType.entry.name;
      return OhosModule(
        name: name,
        srcPath: modulePath,
        isEntry: isEntry,
        mainElement: isEntry ? module['mainElement'] as String : null,
        type: OhosModuleType.fromName(type),
        flavor: flavor ?? FLAVOR_DEFAULT,
      );
    } on Exception catch (e) {
      throwToolExit('parse module.json5 error , $moduleJsonPath . error: $e');
    }
  }
}
