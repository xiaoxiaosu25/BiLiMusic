import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {test} from 'node:test';
import {benchmarkDataset, benchmarkReportError} from '../benchmark/benchmark-report.mjs';
import {browseReportIsCurrent, windowsVerificationPlan} from './verify-windows.mjs';
import {androidDefaultCommands, androidVerificationPlan, onlineAndroidVerificationDevice} from './verify-android.mjs';
import {androidStage2Checks, androidStage2ReportError, androidStage2Screenshots, androidSettingsReportError, androidSettingsScreenshots} from './android-report.mjs';
import {androidApkOutputs, androidApkPlan, deliverStandardApk, iosIpaPlan, removeRetiredYoutubeTools, standardApkFileName, standardIpaFileName} from '../build/build-outputs.mjs';
import {buildIosIpa} from '../build/build-ios-ipa.mjs';
import {playbackReportError} from './playback-report.mjs';
import {smokeReportError} from './smoke-report.mjs';

test('Anonymous startup needs exact stages, a real first advance and a controlled PCM check', () => {
  const steps = Object.fromEntries(['selection','search','match','metadata','tracks','address','prefix','open','progress'].map(name => [name,
    ['search','match'].includes(name) ? {status:'notReached', attempts:0, elapsedUs:0, requests:0,cache:'n/a'} :
      {status:'passed',attempts:1,elapsedUs:100,requests:0,cache:'n/a'}]));
  steps.prefix.http=206;
  const startup={id:1,steps,commitMs:80,totalMs:150,firstPositivePositionMs:150,parts:1,tracks:1,prefixBytes:4096};
  const sample={name:'anonymous-bilibili-metadata-cdn-and-native-playback',sample:'BV1k3411f7mX',account:'anonymous',status:'passed',startup,playedPositionMs:520,decodedDurationMs:5000};
  const report={credentialVault:'isolated-memory',hardwareAudioOutput:'not verified',checks:[
    {name:'native-pcm-decode-pause-seek-natural-next-sleep',status:'passed',progressMsBeforePause:600},sample]};
  assert.equal(smokeReportError(report),null);
  startup.firstPositivePositionMs=0;
  assert.ok(smokeReportError(report));
  startup.firstPositivePositionMs=150;
  sample.status='failed';
  steps.tracks={...steps.tracks,status:'failed',http:412,kind:'restricted'};
  assert.ok(smokeReportError(report));
  for(const key of ['address','prefix','open','progress']) steps[key]=steps.search;
  delete startup.firstPositivePositionMs;
  assert.equal(smokeReportError(report),null);
  delete steps.prefix;
  assert.ok(smokeReportError(report));
});
import {settingsChecks, settingsReportError} from './settings-report.mjs';
import {ownedLauncherProcesses} from '../dev/windows-launch.mjs';
import {paths, preparePaths, resolveWorkspacePaths, flutterExecutable, powerShellExecutable} from '../workspace-paths.mjs';

const defaults = ['analyze', 'test', 'build', 'smoke', 'settings-check', 'playback-check', 'browse-check', 'library-check', 'ui-check', 'playback-benchmark', 'benchmark'];

test('Settings validation rejects older UI bundles and incomplete isolated workflows', () => {
  const report = {platform: 'windows', mode: 'Release', phase: 'settings-ui', fixture: 'windows-settings-v1', checks: settingsChecks.map(name => ({name, status: 'passed'})), uiErrors: [], activeReadsAtEnd: 0, activePreparationsAtEnd: 0, screenshots: Array(10).fill('fixture.png')};
  assert.equal(settingsReportError(report), null);
  assert.notEqual(settingsReportError({...report, phase: 'ui-check'}), null);
  assert.notEqual(settingsReportError({...report, checks: report.checks.slice(1)}), null);
  assert.notEqual(settingsReportError({...report, activeReadsAtEnd: 1}), null);
});

function benchmarkReport() {
  const stats = samples => ({samples, medianMs: 10, p95Ms: 15, maxMs: 20});
  return {
    success: true,
    platform: 'windows',
    mode: 'Release',
    label: 'after',
    dataset: benchmarkDataset,
    seed: 1795000000000,
    measurements: ['playlist', 'favorites'].map(page => ({
      page,
      listExtent: 319400,
      viewport: 600,
      search: stats(25),
      scrollResponse: stats(240),
      frameBuild: stats(240),
      frameRaster: stats(240),
      rawSearchMs: Array(25).fill(10),
      rawScrollMs: Array(240).fill(10),
    })),
  };
}

test('Playback checks reject old UI bundles and incomplete native workflows', () => {
  assert.notEqual(playbackReportError({success: true, platform: 'windows', uiErrors: []}, 'playback-check'), null);
  const names = ['queue-occurrences-and-groups', 'long-playlist-native-window', 'background-media-state', 'quality-native-transitions', 'sleep-natural-and-manual-events', 'lyrics-picker-import-calibration', 'native-lyrics-window', 'playback-presentation-and-comparisons', 'render-errors'];
  const report = {success: true, platform: 'windows', uiErrors: [], phase: 'playback-ui', fixture: 'windows-playback-v1', checks: names.map(name => ({name, status: 'passed'})), activeReadsAtEnd: 0, activePreparationsAtEnd: 0};
  assert.equal(playbackReportError(report, 'playback-check'), null);
  assert.notEqual(playbackReportError({...report, activeReadsAtEnd: 1}, 'playback-check'), null);
  assert.notEqual(playbackReportError({...report, checks: report.checks.slice(1)}, 'playback-check'), null);
});

test('Playback timing evidence requires the right scene, samples and exact restored positions', () => {
  const stats = samples => ({samples, medianMs: 10, p95Ms: 20, maxMs: 25});
  const report = {success: true, platform: 'windows', uiErrors: [], phase: 'playback-benchmark', fixture: 'playback-lyrics-v1', label: 'after', calibrationResponse: stats(25), nativeReplacementResponse: stats(12), positionErrorMs: Array(15).fill(0), appNotificationsFor25CalibrationUpdates: 0};
  assert.equal(playbackReportError(report, 'playback-benchmark'), null);
  assert.notEqual(playbackReportError({...report, label: 'before'}, 'playback-benchmark'), null);
  assert.notEqual(playbackReportError({...report, positionErrorMs: [1]}, 'playback-benchmark'), null);
});

test('Windows verification runs all default checks without positional checks', () => {
  for (const args of [undefined, [], ['--verification-audio-output=null']]) {
    const plan = windowsVerificationPlan(args);
    assert.deepEqual(plan.commands, defaults);
    assert.deepEqual(plan.verificationArgs, args ?? []);
  }
});

test('Windows verification preserves explicit checks and separates their options', () => {
  assert.deepEqual(windowsVerificationPlan(['test', '--verification-audio-output=null', 'benchmark']), {
    commands: ['test', 'benchmark'],
    verificationArgs: ['--verification-audio-output=null'],
  });
});

test('Browse validation requires the current chart browsing and draw checks', () => {
  const names = [
    'chart-cache-collect-select-and-deferred-queue',
    'cached-chart-draw-and-search-operation-scope',
    'users-fans-author-collection-comments-and-return-context',
    'public-list-preview-duplicates-partial-write-and-rollback',
    'light-and-narrow-windows',
  ];
  const checks = names.map(name => ({name, status: 'passed'}));
  const report = {phase: 'browse-ui', fixture: 'windows-browse-v1', activeReadsAtEnd: 0, checks};
  assert.equal(browseReportIsCurrent(report), true);
  const previousChecks = [
    {name: 'charts-four-platforms-history-collect-select-and-deferred-queue', status: 'passed'},
    {name: 'recommendation-preview-save-change-batch-and-search-operation-scope', status: 'passed'},
    ...checks.slice(2),
  ];
  assert.equal(browseReportIsCurrent({...report, checks: previousChecks}), false);
  checks[1].status = 'failed';
  assert.equal(browseReportIsCurrent(report), false);
  assert.equal(browseReportIsCurrent({...report, checks: undefined}), false);
});

test('A complete benchmark report is accepted for the requested label', () => {
  assert.equal(benchmarkReportError(benchmarkReport(), 'after'), null);
  const before = benchmarkReport();
  before.label = 'before';
  assert.equal(benchmarkReportError(before, 'before'), null);
});

test('A successful UI report from a bundle that ignores benchmark flags is rejected', () => {
  assert.match(benchmarkReportError({success: true, platform: 'windows', checks: []}, 'after'), /benchmark label/);
});

test('Benchmark label and fixed dataset must match the requested measurement', () => {
  for (const [key, value] of [['label', 'before'], ['dataset', 'another-library'], ['seed', 42]]) {
    const report = benchmarkReport();
    report[key] = value;
    assert.notEqual(benchmarkReportError(report, 'after'), null);
  }
});

test('Benchmark evidence must come from Windows Release', () => {
  for (const [key, value] of [['platform', 'linux'], ['mode', 'Debug']]) {
    const report = benchmarkReport();
    report[key] = value;
    assert.notEqual(benchmarkReportError(report, 'after'), null);
  }
});

test('Both benchmark pages must contain measurements', () => {
  for (const measurements of [undefined, [], [benchmarkReport().measurements[0]], Array(2).fill(benchmarkReport().measurements[0])]) {
    const report = {...benchmarkReport(), measurements};
    assert.notEqual(benchmarkReportError(report, 'after'), null);
  }
});

test('Missing search, scrolling, frame timing or raw samples cannot pass', () => {
  for (const key of ['listExtent', 'viewport', 'search', 'scrollResponse', 'frameBuild', 'frameRaster', 'rawSearchMs', 'rawScrollMs']) {
    const report = benchmarkReport();
    delete report.measurements[1][key];
    assert.notEqual(benchmarkReportError(report, 'after'), null, key);
  }
});

test('Invalid numeric measurements and incomplete sample counts cannot pass', () => {
  for (const invalid of [NaN, Infinity, -1, '10']) {
    const report = benchmarkReport();
    report.measurements[0].search.medianMs = invalid;
    assert.notEqual(benchmarkReportError(report, 'after'), null);
  }
  for (const key of ['search', 'scrollResponse']) {
    const report = benchmarkReport();
    report.measurements[0][key].samples--;
    assert.notEqual(benchmarkReportError(report, 'after'), null);
  }
  const report = benchmarkReport();
  report.measurements[0].rawScrollMs.pop();
  assert.notEqual(benchmarkReportError(report, 'after'), null);
});

test('Android verification runs all default checks and separates options', () => {
  assert.deepEqual(androidVerificationPlan([]), {
    commands: androidDefaultCommands,
    verificationArgs: [],
  });
  assert.deepEqual(androidVerificationPlan(['stage2', '--avd=BiLiMusic_API36', '--no-boot']), {
    commands: ['stage2'],
    verificationArgs: ['--avd=BiLiMusic_API36', '--no-boot'],
  });
  assert.deepEqual(androidVerificationPlan(['settings', '--device=emulator-5558']), {
    commands: ['settings'],
    verificationArgs: ['--device=emulator-5558'],
  });
  assert.throws(() => androidVerificationPlan(['unknown-step']), /Unknown Android verification check/);
});

test('Android verification only chooses a physical device explicitly', () => {
  const phone = {serial: 'physical-device', state: 'device'};
  const otherEmulator = {serial: 'emulator-5554', state: 'device'};
  const preferred = {serial: 'emulator-5556', state: 'device'};
  const options = {
    preferredAvd: 'BiLiMusic_API36',
    avdName: serial => serial === preferred.serial ? 'BiLiMusic_API36' : 'Other',
  };
  assert.equal(onlineAndroidVerificationDevice([phone], options), undefined);
  assert.equal(onlineAndroidVerificationDevice([phone, otherEmulator], options), otherEmulator.serial);
  assert.equal(onlineAndroidVerificationDevice([phone, otherEmulator, preferred], options), preferred.serial);
  assert.equal(onlineAndroidVerificationDevice([phone], {...options, explicitDevice: phone.serial}), phone.serial);
  assert.throws(
    () => onlineAndroidVerificationDevice([{...phone, state: 'offline'}], {...options, explicitDevice: phone.serial}),
    /not online/,
  );
});

function buildFixture(t) {
  fs.mkdirSync(paths.testRuntime, {recursive: true});
  const base = fs.realpathSync(paths.testRuntime);
  const fixture = fs.mkdtempSync(path.join(base, 'build-outputs-test-'));
  t.after(() => {
    const resolved = fs.realpathSync(fixture);
    assert.equal(path.dirname(resolved), base);
    fs.rmSync(resolved, {recursive: true, force: true});
  });
  return fixture;
}

function checkoutFixture(parent, name = 'BiLiMusic checkout') {
  const checkout = path.join(parent, name);
  fs.mkdirSync(checkout, {recursive: true});
  fs.copyFileSync(new URL('../../workspace.paths.json', import.meta.url), path.join(checkout, 'workspace.paths.json'));
  return checkout;
}

function overridePaths(checkout, overrides) {
  fs.writeFileSync(path.join(checkout, 'workspace.paths.local.json'), JSON.stringify(overrides));
  return resolveWorkspacePaths(checkout);
}

test('Studio paths are selected only for projects inside the declared Studio layout', t => {
  const studio = buildFixture(t);
  const checkout = checkoutFixture(path.join(studio, 'projects'));
  const toolDir = path.join(studio, 'platform', 'scripts');
  fs.mkdirSync(toolDir, {recursive: true});
  fs.writeFileSync(path.join(toolDir, 'workspace.mjs'), '');
  assert.equal(resolveWorkspacePaths(checkout).studio, null);
  fs.writeFileSync(path.join(toolDir, 'workspace-layout.json'), '{}');

  const selected = resolveWorkspacePaths(checkout);
  assert.equal(selected.studio, studio);
  assert.equal(selected.platform, path.join(studio, 'platform'));
  assert.equal(selected.instance, path.join(studio, 'instances', 'BiLiMusic'));
  assert.equal(selected.build, path.join(studio, 'local', 'build', 'BiLiMusic'));
  assert.equal(selected.testRuntime, path.join(studio, 'local', 'runtime', 'BiLiMusic'));
  for (let run = 0; run < 2; run++) preparePaths(checkout, selected);
  assert.equal(fs.realpathSync(path.join(checkout, 'build')), fs.realpathSync(selected.build));
  assert.equal(fs.existsSync(selected.instance), false);

  const otherCheckout = checkoutFixture(path.join(studio, 'downloads'));
  assert.equal(resolveWorkspacePaths(otherCheckout).studio, null);
  assert.equal(resolveWorkspacePaths(otherCheckout).build, path.join(otherCheckout, 'build'));
});

test('Standalone preparation reuses a native build directory and leaves instance data alone', t => {
  const parent = buildFixture(t);
  const checkout = checkoutFixture(parent);
  const selected = resolveWorkspacePaths(checkout);
  assert.equal(selected.platform, null);
  assert.equal(selected.build, path.join(checkout, 'build'));
  assert.equal(selected.testRuntime, path.join(checkout, 'runtime', 'tests'));
  assert.equal(selected.instance, path.join(checkout, 'data'));
  assert.deepEqual(fs.readdirSync(checkout), ['workspace.paths.json']);

  preparePaths(checkout, selected);
  assert.equal(fs.existsSync(selected.instance), false);
  assert.equal(fs.lstatSync(selected.build).isSymbolicLink(), false);
  const output = path.join(selected.build, 'native-output');
  fs.writeFileSync(output, 'before');
  assert.throws(() => overridePaths(checkout, {testRuntime: 'data/tests'}), /instance and testRuntime must be separate/);
  assert.equal(fs.existsSync(selected.instance), false);
  preparePaths(checkout, selected);
  assert.equal(fs.readFileSync(output, 'utf8'), 'before');
  assert.deepEqual(fs.readdirSync(parent), [path.basename(checkout)]);
});

test('An external build override creates and reuses only its own link', t => {
  const parent = buildFixture(t);
  const checkout = checkoutFixture(parent);
  const external = path.join(parent, 'external build');
  const artifacts = path.join(checkout, 'release output');
  const selected = overridePaths(checkout, {build: external, artifacts: 'release output'});
  preparePaths(checkout, selected);
  assert.equal(selected.artifacts, artifacts);
  const native = path.join(checkout, 'build');
  assert.equal(fs.realpathSync(native), fs.realpathSync(external));
  assert.equal(fs.lstatSync(native).isSymbolicLink(), true);
  preparePaths(checkout, selected);

  const nextBuild = path.join(parent, 'different build');
  const changed = overridePaths(checkout, {build: nextBuild});
  assert.throws(() => preparePaths(checkout, changed), /existing output was left in place/);
  assert.equal(fs.existsSync(nextBuild), false);
  assert.equal(fs.realpathSync(native), fs.realpathSync(external));
});

test('Build output stays separate from test runs, artifacts, and cache', t => {
  const parent = buildFixture(t);
  const checkout = checkoutFixture(parent);
  for (const [overrides, message] of [
    [{testRuntime: 'build/tests'}, /build and testRuntime must be separate/],
    [{artifacts: 'build'}, /build and artifacts must be separate/],
    [{build: '.cache/bilimusic/output'}, /build and cache must be separate/],
  ]) {
    assert.throws(() => overridePaths(checkout, overrides), message);
    assert.equal(fs.existsSync(path.join(checkout, 'build')), false);
    assert.equal(fs.existsSync(path.join(checkout, '.cache')), false);
  }
  const build = path.join(checkout, 'build');
  fs.mkdirSync(build);
  fs.symlinkSync(build, path.join(checkout, 'output-alias'), process.platform === 'win32' ? 'junction' : 'dir');
  assert.throws(
    () => overridePaths(checkout, {artifacts: 'output-alias/artifacts'}),
    /build and artifacts must be separate/,
  );
  assert.deepEqual(fs.readdirSync(build), []);
});

test('Conflicting build paths and indirect writes outside the checkout are rejected', t => {
  const parent = buildFixture(t);
  const checkout = checkoutFixture(parent);
  const native = path.join(checkout, 'build');
  fs.mkdirSync(native);
  fs.writeFileSync(path.join(native, 'keep'), 'local content');
  const external = path.join(parent, 'external build');
  const selected = overridePaths(checkout, {build: external});
  assert.throws(() => preparePaths(checkout, selected), /existing output was left in place/);
  assert.equal(fs.readFileSync(path.join(native, 'keep'), 'utf8'), 'local content');
  assert.equal(fs.existsSync(external), false);

  const otherCheckout = checkoutFixture(parent, 'Another checkout');
  const outside = path.join(parent, 'elsewhere');
  fs.mkdirSync(outside);
  fs.symlinkSync(outside, path.join(otherCheckout, 'runtime'), process.platform === 'win32' ? 'junction' : 'dir');
  assert.throws(() => resolveWorkspacePaths(otherCheckout), /Default testRuntime path leaves the checkout/);
  assert.deepEqual(fs.readdirSync(outside), []);

  const invalid = path.join(otherCheckout, 'blocked');
  fs.writeFileSync(invalid, 'file');
  assert.throws(() => overridePaths(otherCheckout, {testRuntime: 'blocked'}), /Expected a directory/);
  assert.equal(fs.readFileSync(invalid, 'utf8'), 'file');
  assert.equal(fs.existsSync(path.join(otherCheckout, 'build')), false);
});

test('Flutter discovery supports SDK and PATH overrides for checkouts with spaces', t => {
  const parent = buildFixture(t);
  const file = process.platform === 'win32' ? 'flutter.bat' : 'flutter';
  const sdkExecutable = directory => {
    const bin = path.join(directory, 'bin');
    fs.mkdirSync(bin, {recursive: true});
    const executable = path.join(bin, file);
    fs.writeFileSync(executable, '', {mode: 0o755});
    return executable;
  };
  const studioFlutter = sdkExecutable(path.join(parent, 'local', 'tools', 'flutter-sdk'));
  const explicitSdk = path.join(parent, 'Explicit SDK');
  const explicitFlutter = sdkExecutable(explicitSdk);
  const pathFlutter = sdkExecutable(path.join(parent, 'PATH SDK'));
  const searchPath = path.dirname(pathFlutter);
  const env = {PATH: process.platform === 'win32' ? `"${searchPath}"` : searchPath};
  assert.equal(flutterExecutable({studio: null}, env), pathFlutter);
  assert.equal(flutterExecutable({studio: parent}, env), studioFlutter);
  assert.equal(flutterExecutable({studio: parent}, {...env, FLUTTER_SDK: explicitSdk}), explicitFlutter);
  assert.throws(() => flutterExecutable({studio: parent}, {...env, FLUTTER_SDK: parent}), /FLUTTER_SDK must point/);
  assert.throws(() => flutterExecutable({studio: null}, {PATH: ''}), /Flutter not found/);
});

test('PowerShell discovery handles Windows App Execution Alias EACCES and explicit overrides', t => {
  const parent = buildFixture(t);
  const aliasDir = path.join(parent, 'WindowsApps');
  const realDir = path.join(parent, 'PowerShell 7');
  fs.mkdirSync(aliasDir, {recursive: true});
  fs.mkdirSync(realDir, {recursive: true});
  const alias = path.join(aliasDir, 'pwsh.exe');
  const realPwsh = path.join(realDir, 'pwsh.exe');
  fs.writeFileSync(alias, '');
  fs.writeFileSync(realPwsh, '', {mode: 0o755});

  // Store PowerShell exposes a reparse-point alias in WindowsApps: statSync
  // fails with EACCES while lstatSync and process execution still succeed.
  const realStatSync = fs.statSync;
  t.mock.method(fs, 'statSync', (target, options) => {
    if (path.resolve(String(target)) === path.resolve(alias)) {
      const error = new Error(`EACCES: permission denied, stat '${alias}'`);
      error.code = 'EACCES';
      error.errno = -4092;
      error.syscall = 'stat';
      error.path = alias;
      throw error;
    }
    return realStatSync(target, options);
  });

  const env = {PATH: `${aliasDir}${path.delimiter}${realDir}`};
  assert.equal(powerShellExecutable(env), alias);
  const brokenDir = path.join(parent, 'broken');
  t.mock.method(fs, 'statSync', (target, options) => {
    if (path.resolve(String(target)).startsWith(brokenDir)) {
      const error = new Error(`UNKNOWN: unknown error, stat '${target}'`);
      error.code = 'UNKNOWN';
      error.errno = -4094;
      error.syscall = 'stat';
      throw error;
    }
    return realStatSync(target, options);
  });
  assert.equal(
    powerShellExecutable({PATH: `${brokenDir}${path.delimiter}${realDir}`}),
    realPwsh,
  );
  assert.throws(() => powerShellExecutable({PATH: path.join(parent, 'empty')}), /PowerShell 7/);

  assert.equal(powerShellExecutable({BILIMUSIC_PWSH: realPwsh, PATH: ''}), realPwsh);
  assert.throws(
    () => powerShellExecutable({BILIMUSIC_PWSH: path.join(parent, 'missing-pwsh.exe'), PATH: realDir}),
    /BILIMUSIC_PWSH/,
  );
});

test('Explicit ABI install selects the split artifact even when a stale universal APK exists', t => {
  const build = buildFixture(t);
  const output = path.join(build, 'app', 'outputs', 'flutter-apk');
  fs.mkdirSync(output, {recursive: true});
  fs.writeFileSync(path.join(output, 'app-release.apk'), 'old universal build');
  const plan = androidApkPlan('android-device', [
    '--install', '--split-per-abi', '--target-platform=android-arm64',
  ]);
  assert.equal(plan.install, true);
  assert.throws(() => androidApkOutputs(build, plan), /app-arm64-v8a-release\.apk/);
  const apk = path.join(output, 'app-arm64-v8a-release.apk');
  fs.writeFileSync(apk, 'current split build');
  assert.equal(androidApkOutputs(build, plan)[0].apk, apk);
  assert.deepEqual(
    androidApkPlan('apk', [
      '--debug', '--split-per-abi', '--target-platform', 'android-arm64,android-x64',
      '--flavor', 'verification',
    ]).outputs.map(output => output.fileName),
    ['app-arm64-v8a-verification-debug.apk', 'app-x86_64-verification-debug.apk'],
  );
});

test('Incremental Windows cleanup removes the retired tools inside the build bundle', t => {
  const bundle = buildFixture(t);
  const directory = path.join(bundle, 'tools', 'youtube');
  fs.mkdirSync(directory, {recursive: true});
  fs.writeFileSync(path.join(directory, 'yt-dlp.exe'), 'old tool');
  fs.writeFileSync(path.join(directory, 'deno.exe'), 'old tool');
  const app = path.join(bundle, 'bilimusic.exe');
  fs.writeFileSync(app, 'current executable');
  removeRetiredYoutubeTools(bundle);
  assert.equal(fs.existsSync(directory), false);
  assert.equal(fs.readFileSync(app, 'utf8'), 'current executable');
  removeRetiredYoutubeTools(bundle);
});

test('Windows launcher cleanup requires its own debug executable and session marker', () => {
  const executable = 'D:\\Build\\runner\\Debug\\bilimusic.exe';
  const cache = 'D:\\Project cache';
  const flutterScript = 'D:\\Project source\\scripts\\dev\\flutter.ps1';
  const legacyFlutterScript = 'D:\\Project source\\scripts\\flutter.ps1';
  const marker = path.win32.join(cache, 'windows-launch-12345678-abcd-abcd-abcd-123456789012.stop');
  const args = Buffer.from(JSON.stringify([
    'run', '--dart-entrypoint-args=--launcher-stop-file=' + marker,
  ])).toString('base64');
  const app = {Name: 'bilimusic.exe', ExecutablePath: executable, CreatedAt: 'fixture'};
  const found = ownedLauncherProcesses([
    {...app, ProcessId: 1, CommandLine: executable + ' --data-dir=D:\\unrelated'},
    {...app, ProcessId: 2, CommandLine: executable + ' "--launcher-stop-file=' + marker + '"'},
    {...app, ProcessId: 3, ExecutablePath: 'D:\\Other\\bilimusic.exe', CommandLine: '"--launcher-stop-file=' + marker + '"'},
    {...app, ProcessId: 4, CommandLine: '--launcher-stop-file="D:\\Project cache\\some-test.stop"'},
    {Name: 'pwsh.exe', ProcessId: 5, CommandLine: '-File "' + flutterScript + '" -EncodedFlutterArguments ' + args},
    {Name: 'dart.exe', ProcessId: 6, CommandLine: 'run --dart-entrypoint-args="--launcher-stop-file=' + marker + '"'},
    {Name: 'pwsh.exe', ProcessId: 7, CommandLine: '-File "' + legacyFlutterScript + '" -EncodedFlutterArguments ' + args},
    {Name: 'pwsh.exe', ProcessId: 8, CommandLine: '-File D:\\unrelated\\flutter.ps1 -EncodedFlutterArguments ' + args},
  ], {debugExePaths: [executable], cache, flutterScripts: [flutterScript, legacyFlutterScript]});
  assert.deepEqual(found.apps, [{pid: 2, stopFile: marker, createdAt: 'fixture'}]);
  assert.deepEqual(found.wrappers.map(process => process.pid), [5, 6, 7]);
});

test('Android settings evidence requires real IME insets, ordered routes and saved outcomes', () => {
  const report = {
    platform: 'android',
    phase: 'settings-navigation',
    verifiedThroughMusicApp: true,
    isolatedCredentials: true,
    categories: ['bilibili', 'playback', 'desktop-lyrics', 'appearance', 'welcome', 'local-data', 'about'],
    resumeSummaryUpdated: true,
    welcomeDiscardAndPersist: true,
    viewportDp: [320, 720],
    textScaleAt14: 1.5,
    keyboardPixels: 630,
    capturedScreenshots: [...androidSettingsScreenshots],
  };
  assert.equal(androidSettingsReportError(report), null);
  assert.notEqual(androidSettingsReportError({...report, keyboardPixels: 0}), null);
  assert.notEqual(androidSettingsReportError({...report, categories: [...report.categories].reverse()}), null);
  assert.notEqual(androidSettingsReportError({...report, welcomeDiscardAndPersist: false}), null);
  assert.notEqual(androidSettingsReportError({...report, capturedScreenshots: []}), null);
});

test('Android Stage 2 report validation requires all 5 checks, screenshots, and zero UI errors', () => {
  const report = {
    platform: 'android',
    phase: 'android-stage2-ui',
    checks: androidStage2Checks.map(name => ({name, status: 'passed'})),
    capturedScreenshots: [...androidStage2Screenshots],
    uiErrors: [],
  };
  assert.equal(androidStage2ReportError(report), null);
  assert.notEqual(androidStage2ReportError({...report, platform: 'windows'}), null);
  assert.notEqual(androidStage2ReportError({...report, checks: report.checks.slice(1)}), null);
  assert.notEqual(androidStage2ReportError({...report, capturedScreenshots: report.capturedScreenshots.slice(1)}), null);
  assert.notEqual(androidStage2ReportError({...report, uiErrors: ['Overflow']}), null);
  assert.equal(androidStage2ReportError({...report, capturedScreenshots: []}, {requireScreenshots: false}), null);
});

test('Standard APK naming distinguishes version, ABI, flavor, mode and build time', t => {
  assert.equal(
    standardApkFileName({
      version: '0.2.0-rc.2+7',
      abi: 'arm64-v8a',
      flavor: null,
      mode: 'release',
      timestamp: '20261129-130947',
    }),
    'BiLiMusic-0.2.0-rc.2-7-Android-arm64-v8a-release-20261129-130947.apk',
  );
  assert.equal(
    standardApkFileName({
      version: '0.2.0-rc.2+7',
      abi: 'configured',
      flavor: 'verification',
      mode: 'debug',
      timestamp: '20261129-130947',
    }),
    'BiLiMusic-0.2.0-rc.2-7-Android-universal-verification-debug-20261129-130947.apk',
  );

  const fixture = buildFixture(t);
  const sourceFile = path.join(fixture, 'app-arm64-v8a-release.apk');
  fs.writeFileSync(sourceFile, 'apk-bytes');
  const deliveryDir = path.join(fixture, 'delivered');
  const delivered = deliverStandardApk({
    sourceFile,
    deliveryDir,
    version: '0.2.0-rc.2+7',
    abi: 'arm64-v8a',
    flavor: null,
    mode: 'release',
    builtAt: new Date(2026, 10, 29, 13, 9, 47).toISOString(),
  });
  assert.equal(delivered.fileName, 'BiLiMusic-0.2.0-rc.2-7-Android-arm64-v8a-release-20261129-130947.apk');
  assert.equal(fs.readFileSync(delivered.deliveredPath, 'utf8'), 'apk-bytes');
});

test('iOS IPA naming, plan flags and CarPlay Xcode host wiring stay consistent', () => {
  assert.equal(
    standardIpaFileName({
      version: '0.2.0-rc.2+7',
      mode: 'release',
      carplay: true,
      unsigned: true,
      timestamp: '20261220-120000',
    }),
    'BiLiMusic-0.2.0-rc.2-7-iOS-arm64-release-unsigned-20261220-120000.ipa',
  );
  assert.equal(
    standardIpaFileName({
      version: '0.2.0-rc.2+7',
      mode: 'release',
      carplay: false,
      unsigned: false,
      timestamp: '20261220-120000',
    }),
    'BiLiMusic-0.2.0-rc.2-7-iOS-arm64-nocarplay-release-20261220-120000.ipa',
  );
  assert.deepEqual(iosIpaPlan([]), {
    mode: 'release',
    unsigned: true,
    carplay: true,
    adHoc: false,
    flags: ['--release'],
  });
  assert.deepEqual(iosIpaPlan(['--ad-hoc', '--no-carplay', '--debug']), {
    mode: 'debug',
    unsigned: false,
    carplay: false,
    adHoc: true,
    flags: ['--debug'],
  });
  assert.deepEqual(
    iosIpaPlan(['--release', '--mode=profile', '--output-name=test.ipa', '--no-pub']),
    {mode: 'profile', unsigned: true, carplay: true, adHoc: false,
      flags: ['--profile', '--no-pub'], outputName: 'test.ipa'},
  );

  const repoRoot = path.resolve(import.meta.dirname, '../..');
  const plist = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'Info.plist'), 'utf8');
  assert.match(plist, /<key>UIBackgroundModes<\/key>[\s\S]*?<string>audio<\/string>/);
  assert.match(plist, /<key>UIApplicationSupportsMultipleScenes<\/key>\s*<true\/>/);
  assert.match(plist, /CPTemplateApplicationSceneSessionRoleApplication/);
  assert.match(plist, /CarPlaySceneDelegate/);
  assert.equal(plist.includes('UIMainStoryboardFile'), false);

  const entitlements = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'Runner.entitlements'), 'utf8');
  assert.match(entitlements, /com\.apple\.developer\.carplay-audio/);

  const pbxproj = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner.xcodeproj', 'project.pbxproj'), 'utf8');
  for (const swiftFile of ['AppEngineHost.swift', 'CarPlayBridge.swift', 'CarPlaySceneDelegate.swift']) {
    assert.ok(fs.existsSync(path.join(repoRoot, 'ios', 'Runner', swiftFile)), `Missing ${swiftFile}`);
    assert.ok(pbxproj.includes(`/* ${swiftFile} */`), `Missing fileRef for ${swiftFile}`);
    assert.ok(pbxproj.includes(`/* ${swiftFile} in Sources */`), `Missing Sources buildFile for ${swiftFile}`);
  }
  assert.equal((pbxproj.match(/BILIMUSIC_IOS_ENTITLEMENTS = "Runner\/Runner-NoCarPlay\.entitlements";/g) ?? []).length, 3);
  assert.equal((pbxproj.match(/CODE_SIGN_ENTITLEMENTS = "\$\(BILIMUSIC_IOS_ENTITLEMENTS\)";/g) ?? []).length, 3);

  const buildScript = fs.readFileSync(path.join(repoRoot, 'scripts', 'build-ios-ipa.sh'), 'utf8');
  assert.equal(buildScript.includes('\r'), false, 'build-ios-ipa.sh must use LF line endings for macOS bash');
  assert.match(buildScript, /exec node "\$script_dir\/workspace\.mjs" build ios-ipa "\$@"/);

  const carPlayDelegate = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'CarPlaySceneDelegate.swift'), 'utf8');
  assert.equal(carPlayDelegate.includes('@objc(CarPlaySceneDelegate)'), false, 'CarPlaySceneDelegate must preserve module prefix to match Info.plist');

  const sceneDelegate = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'SceneDelegate.swift'), 'utf8');
  assert.match(sceneDelegate, /class SceneDelegate:\s*FlutterSceneDelegate/);
  assert.match(sceneDelegate, /registerSceneLifeCycle\(with:/);
});

test('iOS host configuration matches bundle, version, capabilities and CarPlay scope', () => {
  const repoRoot = path.resolve(import.meta.dirname, '../..');
  const pubspec = fs.readFileSync(path.join(repoRoot, 'pubspec.yaml'), 'utf8');
  const versionMatch = /^version:\s*(\S+)/m.exec(pubspec);
  assert.ok(versionMatch, 'pubspec version missing');
  const [versionName, buildNumber] = versionMatch[1].split('+');
  assert.ok(versionName && buildNumber, 'pubspec version must include build number');

  const androidGradle = fs.readFileSync(path.join(repoRoot, 'android', 'app', 'build.gradle.kts'), 'utf8');
  const androidId = /applicationId\s*=\s*"([^"]+)"/.exec(androidGradle)?.[1];
  assert.equal(androidId, 'app.bilimusic.bilimusic');

  const plist = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'Info.plist'), 'utf8');
  assert.match(plist, /<key>CFBundleIdentifier<\/key>\s*<string>\$\(PRODUCT_BUNDLE_IDENTIFIER\)<\/string>/);
  assert.match(plist, /<key>CFBundleShortVersionString<\/key>\s*<string>\$\(FLUTTER_BUILD_NAME\)<\/string>/);
  assert.match(plist, /<key>CFBundleVersion<\/key>\s*<string>\$\(FLUTTER_BUILD_NUMBER\)<\/string>/);
  assert.match(plist, /<key>LSSupportsOpeningDocumentsInPlace<\/key>\s*<true\/>/);
  assert.match(plist, /<key>UIFileSharingEnabled<\/key>\s*<true\/>/);
  for (const orientation of ['Portrait', 'LandscapeLeft', 'LandscapeRight']) {
    assert.match(plist, new RegExp(`<string>UIInterfaceOrientation${orientation}</string>`));
  }
  const ipadOrientations = /<key>UISupportedInterfaceOrientations~ipad<\/key>\s*<array>([\s\S]*?)<\/array>/.exec(plist)?.[1] ?? '';
  assert.match(ipadOrientations, /UIInterfaceOrientationPortraitUpsideDown/);

  const pbxproj = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner.xcodeproj', 'project.pbxproj'), 'utf8');
  assert.equal((pbxproj.match(/PRODUCT_BUNDLE_IDENTIFIER = app\.bilimusic\.bilimusic;/g) ?? []).length, 3);
  assert.equal((pbxproj.match(/CURRENT_PROJECT_VERSION = "\$\(FLUTTER_BUILD_NUMBER\)";/g) ?? []).length, 3);
  assert.equal((pbxproj.match(/IPHONEOS_DEPLOYMENT_TARGET = 15\.0;/g) ?? []).length, 3);
  assert.equal((pbxproj.match(/TARGETED_DEVICE_FAMILY = "1,2";/g) ?? []).length, 3);

  const entitlements = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'Runner.entitlements'), 'utf8');
  assert.equal((entitlements.match(/<key>/g) ?? []).length, 1);
  assert.match(entitlements, /<key>com\.apple\.developer\.carplay-audio<\/key>\s*<true\/>/);
  const noCarPlay = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'Runner-NoCarPlay.entitlements'), 'utf8');
  assert.match(noCarPlay, /<dict\/>/);
  assert.equal(noCarPlay.includes('<key>'), false);

  const appDelegate = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'AppDelegate.swift'), 'utf8');
  assert.match(appDelegate, /import CarPlay/);
  assert.match(appDelegate, /\.carTemplateApplication/);
  assert.match(appDelegate, /CarPlaySceneDelegate\.self/);
  const carPlayDelegate = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'CarPlaySceneDelegate.swift'), 'utf8');
  assert.match(carPlayDelegate, /import CarPlay/);
  assert.match(carPlayDelegate, /CPNowPlayingTemplate/);
  const engineHost = fs.readFileSync(path.join(repoRoot, 'ios', 'Runner', 'AppEngineHost.swift'), 'utf8');
  assert.match(engineHost, /private\(set\) var engine: FlutterEngine\?/);
  assert.match(engineHost, /allowHeadlessExecution: true/);

  assert.deepEqual(iosIpaPlan(['--signed']), {
    mode: 'release', unsigned: false, carplay: true, adHoc: false, flags: ['--release'],
  });
  assert.deepEqual(iosIpaPlan(['--ad-hoc']), {
    mode: 'release', unsigned: false, carplay: true, adHoc: true, flags: ['--release'],
  });
  assert.equal(
    standardIpaFileName({version: versionMatch[1], mode: 'release', carplay: true, unsigned: true, timestamp: '20261220-120000'}),
    `BiLiMusic-${versionName}-${buildNumber}-iOS-arm64-release-unsigned-20261220-120000.ipa`,
  );
});

test('Signed iOS IPA export fails before invoking Flutter without signing configuration', t => {
  fs.mkdirSync(paths.testRuntime, {recursive: true});
  const fixture = fs.mkdtempSync(path.join(paths.testRuntime, 'ios-signing-test-'));
  t.after(() => fs.rmSync(fixture, {recursive: true, force: true}));
  fs.mkdirSync(path.join(fixture, 'ios', 'Runner.xcodeproj'), {recursive: true});
  const projectFile = path.join(fixture, 'ios', 'Runner.xcodeproj', 'project.pbxproj');
  fs.writeFileSync(projectFile, '// no development team configured\n');
  fs.writeFileSync(path.join(fixture, 'pubspec.yaml'), 'name: bilimusic\nversion: 0.2.0-rc.2+7\n');
  const marker = path.join(fixture, 'flutter-ran');
  const base = {
    root: fixture,
    paths: {build: path.join(fixture, 'build'), artifacts: path.join(fixture, 'artifacts')},
  };
  fs.mkdirSync(base.paths.build, {recursive: true});
  const {XCODE_XCCONFIG_FILE, ...cleanEnv} = process.env;
  const invocation = (env, create) => args => ({
    program: process.execPath,
    parameters: ['--input-type=module', '--eval', `
      import fs from 'node:fs';
      import path from 'node:path';
      const [marker, exports, create] = process.argv.slice(1);
      fs.writeFileSync(marker, 'ran');
      const config = fs.readFileSync(process.env.XCODE_XCCONFIG_FILE, 'utf8');
      if (!config.includes('BILIMUSIC_IOS_ENTITLEMENTS = Runner/Runner.entitlements')) process.exit(3);
      if (create === 'true') {
        fs.mkdirSync(exports, {recursive: true});
        fs.writeFileSync(path.join(exports, 'Runner.ipa'), 'new export');
      }
    `, marker, path.join(base.paths.build, 'ios', 'ipa'), String(create)],
    options: {cwd: fixture, env: {...cleanEnv, ...env}},
  });

  assert.throws(
    () => buildIosIpa({...base, plan: iosIpaPlan(['--signed']), flutterInvocation: invocation({}, true)}),
    /requires an Apple development team/,
  );
  assert.equal(fs.existsSync(marker), false);
  assert.equal(fs.existsSync(path.join(base.paths.build, 'ios-ipa.lock')), false);

  assert.throws(
    () => buildIosIpa({...base, plan: iosIpaPlan(['--signed']), flutterInvocation: invocation({XCODE_XCCONFIG_FILE: 'missing.xcconfig'}, true)}),
    /XCODE_XCCONFIG_FILE does not exist/,
  );
  assert.equal(fs.existsSync(marker), false);

  fs.writeFileSync(projectFile, 'DEVELOPMENT_TEAM = ABCDE12345;\n');
  const delivered = buildIosIpa({
    ...base,
    plan: iosIpaPlan(['--signed', '--output-name=team.ipa']),
    flutterInvocation: invocation({}, true),
  });
  assert.equal(fs.existsSync(marker), true);
  assert.equal(fs.readFileSync(delivered, 'utf8'), 'new export');
  assert.equal(path.basename(delivered), 'team.ipa');
});

test('iOS IPA only delivers a fresh export, even when the archive command exits successfully', t => {
  fs.mkdirSync(paths.testRuntime, {recursive: true});
  const fixture = fs.mkdtempSync(path.join(paths.testRuntime, 'ios-ipa-test-'));
  t.after(() => fs.rmSync(fixture, {recursive: true, force: true}));
  const build = path.join(fixture, 'build');
  const artifacts = path.join(fixture, 'artifacts');
  const exports = path.join(build, 'ios', 'ipa');
  const ipa = path.join(exports, 'Runner.ipa');
  const delivered = path.join(artifacts, 'ios-ipa', 'current.ipa');
  fs.mkdirSync(exports, {recursive: true});
  fs.writeFileSync(ipa, 'previous export');
  const userConfig = path.join(fixture, 'User Signing.xcconfig');
  fs.writeFileSync(userConfig, 'DEVELOPMENT_TEAM = fixture-team\n');
  const root = path.resolve(import.meta.dirname, '../..');
  const options = {
    root,
    paths: {build, artifacts},
    plan: iosIpaPlan(['--signed', '--no-carplay', '--output-name=current.ipa']),
  };
  const flutterInvocation = (createsIpa) => args => {
    assert.deepEqual(args, ['build', 'ipa', '--release']);
    return {
      program: process.execPath,
      parameters: ['--input-type=module', '--eval', `
        import assert from 'node:assert/strict';
        import fs from 'node:fs';
        import path from 'node:path';
        const [exports, ipa, userConfig, create] = process.argv.slice(1);
        assert.equal(fs.existsSync(ipa), false);
        assert.equal(fs.readFileSync(process.env.XCODE_XCCONFIG_FILE, 'utf8'),
            '#include "' + userConfig + '"\\nBILIMUSIC_IOS_ENTITLEMENTS = Runner/Runner-NoCarPlay.entitlements\\n');
        if (create === 'true') {
          fs.mkdirSync(exports, {recursive: true});
          fs.writeFileSync(ipa, 'new export');
        }
      `, exports, ipa, userConfig, String(createsIpa)],
      options: {cwd: fixture, env: {...process.env, XCODE_XCCONFIG_FILE: userConfig}},
    };
  };

  assert.throws(
    () => buildIosIpa({...options, flutterInvocation: flutterInvocation(false)}),
    /Expected one newly exported signed IPA/,
  );
  assert.equal(fs.readFileSync(ipa, 'utf8'), 'previous export');
  assert.equal(fs.existsSync(delivered), false);

  assert.equal(buildIosIpa({...options, flutterInvocation: flutterInvocation(true)}), delivered);
  assert.equal(fs.readFileSync(delivered, 'utf8'), 'new export');
  assert.equal(fs.readFileSync(userConfig, 'utf8'), 'DEVELOPMENT_TEAM = fixture-team\n');
});
