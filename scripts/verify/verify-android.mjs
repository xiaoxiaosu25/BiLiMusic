import fs from 'node:fs';
import path from 'node:path';
import {spawn, spawnSync} from 'node:child_process';
import {root, paths, preparePaths, flutterExecutable, powerShellExecutable} from '../workspace-paths.mjs';
import {androidStage2ReportError, androidStage2Screenshots, androidSettingsReportError, androidSettingsScreenshots} from './android-report.mjs';
import {deliverStandardApk, readAppVersion} from '../build/build-outputs.mjs';

export const androidDefaultCommands = ['analyze', 'test', 'build-debug', 'build-release', 'stage1', 'stage2'];
const knownCommands = new Set([...androidDefaultCommands, 'settings']);

export function androidVerificationPlan(args = []) {
  const verificationArgs = args.filter(argument => argument.startsWith('--'));
  const commands = args.filter(argument => !argument.startsWith('--'));
  for (const command of commands) {
    if (!knownCommands.has(command)) {
      throw new Error(`Unknown Android verification check: ${command} (expected one of: ${[...knownCommands].join(', ')})`);
    }
  }
  return {commands: commands.length ? commands : [...androidDefaultCommands], verificationArgs};
}

function resolveOption(args, prefix) {
  return args.find(argument => argument.startsWith(prefix))?.slice(prefix.length) ?? null;
}

function assertWithin(baseDir, candidate, label) {
  const relative = path.relative(baseDir, candidate);
  if (relative.startsWith('..') || path.isAbsolute(relative)) {
    throw new Error(`${label} must stay within declared artifacts (${baseDir}): ${candidate}`);
  }
}

function resolveAndroidSdk() {
  const candidates = [];
  if (process.env.ANDROID_SDK_ROOT) candidates.push(process.env.ANDROID_SDK_ROOT);
  if (process.env.ANDROID_HOME) candidates.push(process.env.ANDROID_HOME);
  const localProperties = path.join(root, 'android', 'local.properties');
  if (fs.existsSync(localProperties)) {
    const line = fs.readFileSync(localProperties, 'utf8').split(/\r?\n/).find(entry => entry.startsWith('sdk.dir='));
    if (line) {
      const raw = line.slice('sdk.dir='.length).trim().replace(/\\:/g, ':').replace(/\\\\/g, '\\');
      if (raw) candidates.push(raw);
    }
  }
  if (process.env.LOCALAPPDATA) candidates.push(path.join(process.env.LOCALAPPDATA, 'Android', 'Sdk'));
  for (const dir of candidates) {
    const adb = path.join(dir, 'platform-tools', process.platform === 'win32' ? 'adb.exe' : 'adb');
    if (fs.existsSync(adb)) {
      const emulator = path.join(dir, 'emulator', process.platform === 'win32' ? 'emulator.exe' : 'emulator');
      return {sdkRoot: dir, adb, emulator: fs.existsSync(emulator) ? emulator : null};
    }
  }
  throw new Error('Android SDK platform-tools/adb not found; configure ANDROID_SDK_ROOT or android/local.properties');
}

function adbRun(adb, args, {timeout = 15000} = {}) {
  const result = spawnSync(adb, args, {cwd: root, encoding: 'utf8', timeout});
  if (result.error) throw result.error;
  return result;
}

function listAdbDevices(adb) {
  const res = adbRun(adb, ['devices']);
  if (res.status !== 0) return [];
  return res.stdout.split(/\r?\n/).slice(1).map(line => line.trim()).filter(Boolean).map(line => {
    const [serial, state] = line.split(/\s+/);
    return {serial, state};
  });
}

function queryEmulatorAvd(adb, serial) {
  const prop = adbRun(adb, ['-s', serial, 'shell', 'getprop', 'ro.boot.qemu.avd_name']);
  const name = prop.stdout?.trim();
  if (name) return name;
  const emu = adbRun(adb, ['-s', serial, 'emu', 'avd', 'name']);
  return emu.stdout?.split(/\r?\n/)[0]?.trim() || null;
}

export function onlineAndroidVerificationDevice(devices, {explicitDevice, preferredAvd, avdName}) {
  const online = devices.filter(device => device.state === 'device');
  if (explicitDevice) {
    if (!online.some(device => device.serial === explicitDevice)) {
      throw new Error(`Requested Android device "${explicitDevice}" is not online in adb devices`);
    }
    return explicitDevice;
  }
  const emulators = online.filter(device => device.serial.startsWith('emulator-'));
  const preferred = emulators.find(device => avdName(device.serial) === preferredAvd);
  return (preferred ?? emulators[0])?.serial;
}

async function ensureAndroidDevice(sdk, {explicitDevice, preferredAvd, noBoot, headless, evidenceDir}) {
  const onlineSerial = onlineAndroidVerificationDevice(listAdbDevices(sdk.adb), {
    explicitDevice,
    preferredAvd,
    avdName: serial => queryEmulatorAvd(sdk.adb, serial),
  });
  if (onlineSerial) return {serial: onlineSerial, startedByUs: false};
  if (noBoot) throw new Error('No online Android emulator found. Use --device=<serial> to select a device explicitly.');
  if (!sdk.emulator) throw new Error('Android emulator binary not found under SDK');

  const avdList = spawnSync(sdk.emulator, ['-list-avds'], {cwd: root, encoding: 'utf8'});
  const avds = (avdList.stdout ?? '').split(/\r?\n/).map(s => s.trim()).filter(Boolean);
  if (avds.length === 0) throw new Error('No Android AVDs configured; create an AVD such as BiLiMusic_API36 first');
  const avd = avds.includes(preferredAvd) ? preferredAvd : avds[0];

  const usedPorts = new Set(listAdbDevices(sdk.adb).map(d => d.serial.match(/^emulator-(\d+)$/)?.[1]).filter(Boolean).map(Number));
  let port = 5556;
  while (usedPorts.has(port)) port += 2;
  const serial = `emulator-${port}`;

  const emulatorLogPath = path.join(evidenceDir, 'emulator-boot.log');
  const logFd = fs.openSync(emulatorLogPath, 'w');
  const emuArgs = [
    '-avd', avd, '-port', String(port), '-no-snapshot-load', '-no-boot-anim',
    ...(headless ? ['-no-window', '-gpu', 'swiftshader_indirect', '-feature', '-Vulkan'] : []),
  ];
  console.log(`Starting Android emulator ${avd} on ${serial} (${emuArgs.join(' ')})...`);
  const child = spawn(sdk.emulator, emuArgs, {cwd: root, detached: true, stdio: ['ignore', logFd, logFd]});
  let launchError;
  child.once('error', error => { launchError = error.message; });
  child.once('exit', (code, signal) => {
    if (code !== 0) launchError = signal ?? 'exit code ' + code;
  });
  child.unref();
  fs.closeSync(logFd);

  const deadline = Date.now() + 180000;
  let booted = false;
  while (Date.now() < deadline) {
    if (launchError) {
      throw new Error(`Android emulator ${avd} (${serial}) could not start: ${launchError}; see ${emulatorLogPath}`);
    }
    const devices = listAdbDevices(sdk.adb);
    const dev = devices.find(d => d.serial === serial && d.state === 'device');
    if (dev) {
      const bootProp = adbRun(sdk.adb, ['-s', serial, 'shell', 'getprop', 'sys.boot_completed']);
      if (bootProp.stdout?.trim() === '1') {
        const pmProp = adbRun(sdk.adb, ['-s', serial, 'shell', 'pm', 'path', 'android']);
        if (pmProp.status === 0 && pmProp.stdout?.includes('package:')) {
          booted = true;
          break;
        }
      }
    }
    await new Promise(resolve => setTimeout(resolve, 2500));
  }
  if (!booted) {
    try { adbRun(sdk.adb, ['-s', serial, 'emu', 'kill']); } catch {}
    throw new Error(`Android emulator ${avd} (${serial}) failed to boot within 180s; see ${emulatorLogPath}`);
  }
  await new Promise(resolve => setTimeout(resolve, 3000));
  return {serial, startedByUs: true, avd};
}

function collectDeviceInfo(sdk, serial) {
  const prop = key => adbRun(sdk.adb, ['-s', serial, 'shell', 'getprop', key]).stdout?.trim() ?? '';
  return {
    serial,
    avdName: queryEmulatorAvd(sdk.adb, serial),
    model: prop('ro.product.model'),
    manufacturer: prop('ro.product.manufacturer'),
    abi: prop('ro.product.cpu.abi'),
    androidVersion: prop('ro.build.version.release'),
    sdkInt: Number.parseInt(prop('ro.build.version.sdk'), 10) || null,
    capturedAt: new Date().toISOString(),
  };
}

function runStep({title, program, args, env, logPath, timeout = 900000}) {
  const log = fs.openSync(logPath, 'w');
  const startedAt = new Date().toISOString();
  console.log(`Android verification: ${title} (${logPath})`);
  let result;
  try {
    result = spawnSync(program, args, {cwd: root, env, stdio: ['ignore', log, log], timeout});
  } finally {
    fs.closeSync(log);
  }
  return {
    startedAt,
    finishedAt: new Date().toISOString(),
    exitCode: result.status,
    error: result.error?.message,
    result,
  };
}

function archiveApk({mode, sourceFile, deliveryDir}) {
  if (!fs.existsSync(sourceFile)) {
    throw new Error(`Expected ${mode} APK not found at ${sourceFile}`);
  }
  const delivered = deliverStandardApk({
    sourceFile,
    deliveryDir,
    version: readAppVersion(root),
    abi: 'universal',
    mode,
  });
  return {
    mode,
    sourcePath: sourceFile,
    archivedPath: delivered.deliveredPath,
    fileName: delivered.fileName,
    sizeBytes: delivered.sizeBytes,
    archivedAt: new Date().toISOString(),
  };
}

export async function verifyAndroid(args = []) {
  const {commands, verificationArgs} = androidVerificationPlan(args);
  preparePaths();

  const batch = path.join(paths.artifacts, 'android-stage2');
  const evidenceOverride = resolveOption(verificationArgs, '--evidence-dir=');
  const deliveryOverride = resolveOption(verificationArgs, '--delivery-dir=');
  const screenshotsOverride = resolveOption(verificationArgs, '--screenshots-dir=');
  const evidence = evidenceOverride ? path.resolve(root, evidenceOverride) : path.join(batch, 'verification');
  const delivery = deliveryOverride ? path.resolve(root, deliveryOverride) : path.join(batch, 'apk');
  const screenshots = screenshotsOverride ? path.resolve(root, screenshotsOverride) : path.join(batch, 'screenshots');

  assertWithin(paths.artifacts, evidence, 'Evidence directory');
  assertWithin(paths.artifacts, delivery, 'APK delivery directory');
  assertWithin(paths.artifacts, screenshots, 'Screenshots directory');

  fs.mkdirSync(evidence, {recursive: true});
  fs.mkdirSync(delivery, {recursive: true});
  fs.mkdirSync(screenshots, {recursive: true});

  const runsPath = path.join(evidence, 'verification-runs.json');
  const results = fs.existsSync(runsPath) ? JSON.parse(fs.readFileSync(runsPath, 'utf8')) : [];
  const firstRun = results.length;

  const explicitDevice = resolveOption(verificationArgs, '--device=');
  const preferredAvd = resolveOption(verificationArgs, '--avd=') ?? 'BiLiMusic_API36';
  const noBoot = verificationArgs.includes('--no-boot');
  const keepEmulator = verificationArgs.includes('--keep-emulator');
  const headless = !verificationArgs.includes('--window');

  const needsEmulator = commands.some(c => ['stage1', 'stage2', 'settings'].includes(c));
  let sdk = null;
  let deviceSession = null;
  let deviceInfo = null;

  const baseEnv = {
    ...process.env,
    BILIMUSIC_ANDROID_VERIFICATION: 'false',
    PUB_CACHE: path.join(paths.cache, 'pub'),
    BILIMUSIC_TEST_RUNTIME: paths.testRuntime,
  };
  const verificationEnv = {...baseEnv, BILIMUSIC_ANDROID_VERIFICATION: 'true'};
  // Package selection stays explicit even if the environment flag is lost.
  const verificationFlavor = ['--flavor', 'verification'];

  try {
    if (needsEmulator) {
      sdk = resolveAndroidSdk();
      deviceSession = await ensureAndroidDevice(sdk, {explicitDevice, preferredAvd, noBoot, headless, evidenceDir: evidence});
      deviceInfo = collectDeviceInfo(sdk, deviceSession.serial);
      fs.writeFileSync(path.join(evidence, 'device-info.json'), JSON.stringify(deviceInfo, null, 2));
      console.log(`Using Android device: ${deviceInfo.serial} (${deviceInfo.avdName ?? deviceInfo.model}, Android ${deviceInfo.androidVersion} API ${deviceInfo.sdkInt})`);
    }

    const apkManifestPath = path.join(evidence, 'apk-manifest.json');
    const apkManifest = fs.existsSync(apkManifestPath) ? JSON.parse(fs.readFileSync(apkManifestPath, 'utf8')) : {artifacts: {}};

    for (const command of commands) {
      const stamp = new Date().toISOString().replace(/[:.]/g, '-');
      const logPath = path.join(evidence, `${command}-${stamp}.log`);
      const latestLogPath = path.join(evidence, `${command}.log`);
      let outcome;

      if (command === 'analyze' || command === 'test') {
        outcome = runStep({
          title: command,
          program: process.execPath,
          args: ['scripts/workspace.mjs', command],
          env: baseEnv,
          logPath,
          timeout: 600000,
        });
      } else if (command === 'build-debug' || command === 'build-release') {
        const mode = command === 'build-debug' ? 'debug' : 'release';
        outcome = runStep({
          title: command,
          program: process.execPath,
          args: ['scripts/workspace.mjs', 'build', 'apk', `--${mode}`],
          env: baseEnv,
          logPath,
          timeout: 900000,
        });
        fs.copyFileSync(logPath, latestLogPath);
        results.push({command, startedAt: outcome.startedAt, finishedAt: outcome.finishedAt, exitCode: outcome.exitCode, ...(outcome.error ? {error: outcome.error} : {}), log: logPath});
        fs.writeFileSync(runsPath, JSON.stringify(results, null, 2));
        if (outcome.error || outcome.exitCode !== 0) {
          throw new Error(outcome.error ?? `${command} failed; see ${logPath}`);
        }
        const apkPath = path.join(paths.build, 'app', 'outputs', 'flutter-apk', `app-${mode}.apk`);
        apkManifest.artifacts[mode] = archiveApk({mode, sourceFile: apkPath, deliveryDir: delivery});
        apkManifest.updatedAt = new Date().toISOString();
        fs.writeFileSync(apkManifestPath, JSON.stringify(apkManifest, null, 2));
        fs.writeFileSync(path.join(delivery, 'apk-manifest.json'), JSON.stringify(apkManifest, null, 2));
        continue;
      } else if (command === 'stage1') {
        const flutterArgs = ['test', 'integration_test/android_stage1_test.dart', ...verificationFlavor, '-d', deviceSession.serial, '--reporter', 'expanded'];
        const executable = flutterExecutable();
        const program = process.platform === 'win32' ? powerShellExecutable() : executable;
        const params = process.platform === 'win32' ? [
          '-NoProfile', '-File', path.join(root, 'scripts', 'dev', 'flutter.ps1'),
          '-FlutterExecutable', executable,
          '-EncodedFlutterArguments', Buffer.from(JSON.stringify(flutterArgs)).toString('base64'),
          '-BuildDirectory', paths.build,
        ] : flutterArgs;
        outcome = runStep({
          title: 'stage1 (Android audio/MediaSession smoke)',
          program,
          args: params,
          env: {...verificationEnv, PATH: `${path.dirname(executable)}${path.delimiter}${process.env.PATH ?? ''}`},
          logPath,
          timeout: 600000,
        });
      } else if (command === 'stage2' || command === 'settings') {
        const settings = command === 'settings';
        const reportPath = path.join(evidence, settings ? `android-settings-${stamp}.json` : 'android-stage2-latest.json');
        const flutterArgs = [
          'drive',
          '--driver=test_driver/integration_test.dart',
          settings ? '--target=integration_test/android_settings_navigation_test.dart' : '--target=integration_test/android_stage2_ui_test.dart',
          ...verificationFlavor,
          '--dart-define=BILIMUSIC_DRIVER_SCREENSHOTS=true',
          '-d',
          deviceSession.serial,
        ];
        const executable = flutterExecutable();
        const program = process.platform === 'win32' ? powerShellExecutable() : executable;
        const params = process.platform === 'win32' ? [
          '-NoProfile', '-File', path.join(root, 'scripts', 'dev', 'flutter.ps1'),
          '-FlutterExecutable', executable,
          '-EncodedFlutterArguments', Buffer.from(JSON.stringify(flutterArgs)).toString('base64'),
          '-BuildDirectory', paths.build,
        ] : flutterArgs;
        outcome = runStep({
          title: settings ? 'settings (Android offline navigation/IME)' : 'stage2 (Android UI/Handler/Lifecycle E2E)',
          program,
          args: params,
          env: {
            ...verificationEnv,
            PATH: `${path.dirname(executable)}${path.delimiter}${process.env.PATH ?? ''}`,
            BILIMUSIC_ANDROID_SCREENSHOTS_DIR: screenshots,
            BILIMUSIC_ANDROID_REPORT_PATH: reportPath,
          },
          logPath,
          timeout: 900000,
        });
        fs.copyFileSync(logPath, latestLogPath);
        results.push({command, startedAt: outcome.startedAt, finishedAt: outcome.finishedAt, exitCode: outcome.exitCode, ...(outcome.error ? {error: outcome.error} : {}), log: logPath});
        fs.writeFileSync(runsPath, JSON.stringify(results, null, 2));
        if (outcome.error || outcome.exitCode !== 0) {
          throw new Error(outcome.error ?? `${command} failed; see ${logPath}`);
        }
        if (!fs.existsSync(reportPath)) {
          throw new Error(`Android ${command} report was not generated at ${reportPath}`);
        }
        const report = JSON.parse(fs.readFileSync(reportPath, 'utf8'));
        const reportError = settings ? androidSettingsReportError(report) : androidStage2ReportError(report);
        if (reportError) {
          throw new Error(`${reportError} (see ${reportPath})`);
        }
        for (const shot of settings ? androidSettingsScreenshots : androidStage2Screenshots) {
          const shotPath = path.join(screenshots, `${shot}.png`);
          if (!fs.existsSync(shotPath)) {
            throw new Error(`Expected ${command} screenshot missing: ${shotPath}`);
          }
        }
        if (settings) fs.copyFileSync(reportPath, path.join(evidence, 'android-settings-latest.json'));
        continue;
      }

      fs.copyFileSync(logPath, latestLogPath);
      results.push({
        command,
        startedAt: outcome.startedAt,
        finishedAt: outcome.finishedAt,
        exitCode: outcome.exitCode,
        ...(outcome.error ? {error: outcome.error} : {}),
        log: logPath,
      });
      fs.writeFileSync(runsPath, JSON.stringify(results, null, 2));
      if (outcome.error || outcome.exitCode !== 0) {
        throw new Error(outcome.error ?? `${command} failed; see ${logPath}`);
      }
    }

    const summary = {
      batch,
      evidence,
      delivery,
      screenshots,
      device: deviceInfo,
      verification: results.slice(firstRun),
    };
    fs.writeFileSync(path.join(evidence, 'android-verification-summary.json'), JSON.stringify(summary, null, 2));
    console.log(JSON.stringify(summary, null, 2));
  } finally {
    if (deviceSession?.startedByUs && !keepEmulator && sdk) {
      try {
        console.log(`Shutting down emulator ${deviceSession.serial}...`);
        adbRun(sdk.adb, ['-s', deviceSession.serial, 'emu', 'kill']);
      } catch {}
    }
  }
}
