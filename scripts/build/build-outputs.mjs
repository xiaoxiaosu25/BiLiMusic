import fs from 'node:fs';
import path from 'node:path';

const androidAbis = {
  'android-arm': 'armeabi-v7a',
  'android-arm64': 'arm64-v8a',
  'android-x64': 'x86_64',
};
const buildModes = ['release', 'profile', 'debug'];

export function buildModeAndFlags(args) {
  const mode = buildModes.find(value => args.includes('--' + value));
  return {mode: mode ?? 'release', flags: mode ? args : ['--release', ...args]};
}

function optionValues(args, name) {
  return args.flatMap((arg, index) => {
    if (arg === name) return [args[index + 1] ?? ''];
    if (arg.startsWith(name + '=')) return [arg.slice(name.length + 1)];
    return [];
  });
}

export function androidApkPlan(target, args) {
  const deviceBuild = target === 'android-device';
  const install = deviceBuild && args.includes('--install');
  const {mode, flags} = buildModeAndFlags(args.filter(arg => arg !== '--install'));
  const targets = optionValues(flags, '--target-platform').flatMap(value => value.split(','));
  const useDeviceDefaults = deviceBuild && targets.length === 0;
  const split = flags.includes('--split-per-abi') || useDeviceDefaults;
  const platforms = targets.length > 0
    ? [...new Set(targets)]
    : useDeviceDefaults ? ['android-arm64'] : Object.keys(androidAbis);
  const abis = platforms.map(platform => {
    if (!Object.hasOwn(androidAbis, platform)) {
      throw new Error('Unknown Android target platform: ' + platform);
    }
    return androidAbis[platform];
  });
  const flavor = optionValues(flags, '--flavor').at(-1)?.toLowerCase();
  if (flavor && !/^[a-z0-9_-]+$/.test(flavor)) {
    throw new Error('Invalid Android flavor: ' + flavor);
  }
  const configOnly = flags.includes('--config-only');
  if (install && configOnly) {
    throw new Error('--install requires an APK build');
  }
  const outputs = split
    ? abis.map(abi => ({abi, fileName: ['app', abi, flavor, mode].filter(Boolean).join('-') + '.apk'}))
    : [{
        abi: abis.length === 1 ? abis[0] : 'configured',
        fileName: ['app', flavor, mode].filter(Boolean).join('-') + '.apk',
      }];
  return {
    mode,
    flavor: flavor ?? null,
    install,
    flags: [
      ...(useDeviceDefaults && !flags.includes('--split-per-abi') ? ['--split-per-abi'] : []),
      ...(useDeviceDefaults ? ['--target-platform=android-arm64'] : []),
      ...flags,
    ],
    outputs: configOnly ? [] : outputs,
  };
}

export function readAppVersion(rootDirectory) {
  const pubspecPath = path.join(rootDirectory, 'pubspec.yaml');
  const content = fs.readFileSync(pubspecPath, 'utf8');
  const match = /^version:\s*(\S+)/m.exec(content);
  if (!match) throw new Error('Application version missing in pubspec.yaml');
  return match[1];
}

export function formatApkTimestamp(date = new Date()) {
  const pad = value => String(value).padStart(2, '0');
  return `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}-${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}`;
}

export function standardApkFileName({version, abi, flavor, mode, timestamp}) {
  const normalizedVersion = version.replace(/\+/g, '-');
  const normalizedAbi = !abi || abi === 'configured' ? 'universal' : abi;
  const parts = ['BiLiMusic', normalizedVersion, 'Android', normalizedAbi];
  if (flavor) parts.push(flavor);
  parts.push(mode, timestamp);
  return parts.join('-') + '.apk';
}

export function deliverStandardApk({sourceFile, deliveryDir, version, abi, flavor, mode, builtAt}) {
  const stat = fs.statSync(sourceFile, {throwIfNoEntry: false});
  if (!stat?.isFile()) throw new Error('Expected Android APK not found: ' + sourceFile);
  const buildDate = builtAt ? new Date(builtAt) : new Date(stat.mtimeMs);
  const fileName = standardApkFileName({
    version,
    abi,
    flavor,
    mode,
    timestamp: formatApkTimestamp(buildDate),
  });
  fs.mkdirSync(deliveryDir, {recursive: true});
  const deliveredPath = path.join(deliveryDir, fileName);
  fs.copyFileSync(sourceFile, deliveredPath);
  return {
    fileName,
    deliveredPath,
    sizeBytes: stat.size,
    builtAt: buildDate.toISOString(),
  };
}

export function androidApkOutputs(buildDirectory, plan) {
  return plan.outputs.map(({abi, fileName}) => {
    const apk = path.join(buildDirectory, 'app', 'outputs', 'flutter-apk', fileName);
    const stat = fs.statSync(apk, {throwIfNoEntry: false});
    if (!stat?.isFile()) throw new Error('Expected Android APK not found after build: ' + apk);
    return {
      platform: 'android',
      configuration: plan.mode,
      abi,
      apk,
      sizeMB: Number((stat.size / (1024 * 1024)).toFixed(2)),
      builtAt: new Date().toISOString(),
    };
  });
}

export function standardIpaFileName({version, mode, carplay = true, unsigned = true, timestamp}) {
  const normalizedVersion = version.replace(/\+/g, '-');
  const parts = ['BiLiMusic', normalizedVersion, 'iOS', 'arm64'];
  if (!carplay) parts.push('nocarplay');
  parts.push(mode);
  if (unsigned) parts.push('unsigned');
  parts.push(timestamp);
  return parts.join('-') + '.ipa';
}

export function iosIpaPlan(args) {
  let mode = 'release';
  let signing = '--unsigned';
  let carplay = true;
  let outputDir;
  let outputName;
  const flags = [];
  for (const arg of args) {
    if (buildModes.includes(arg.slice(2)) && arg.startsWith('--')) {
      mode = arg.slice(2);
    } else if (arg.startsWith('--mode=')) {
      mode = arg.slice('--mode='.length);
    } else if (['--unsigned', '--signed', '--ad-hoc'].includes(arg)) {
      signing = arg;
    } else if (arg === '--carplay' || arg === '--no-carplay') {
      carplay = arg === '--carplay';
    } else if (arg.startsWith('--output-dir=')) {
      outputDir = arg.slice('--output-dir='.length);
    } else if (arg.startsWith('--output-name=')) {
      outputName = arg.slice('--output-name='.length);
    } else {
      flags.push(arg);
    }
  }
  if (!buildModes.includes(mode)) throw new Error('Unsupported iOS build mode: ' + mode);
  return {
    mode, unsigned: signing === '--unsigned', carplay, adHoc: signing === '--ad-hoc',
    flags: ['--' + mode, ...flags],
    ...(outputDir ? {outputDir} : {}),
    ...(outputName ? {outputName} : {}),
  };
}

const retiredToolFiles = [
  'yt-dlp.exe',
  'yt-dlp-LICENSE.txt',
  'yt-dlp-THIRD-PARTY-LICENSES.txt',
  'yt-dlp-source.tar.gz',
  'deno.exe',
  'deno-LICENSE.txt',
  'versions.json',
];

export function removeRetiredYoutubeTools(bundle) {
  const directory = path.join(bundle, 'tools', 'youtube');
  if (!fs.existsSync(directory)) return;
  const relative = path.relative(fs.realpathSync(bundle), fs.realpathSync(directory));
  if (relative !== path.join('tools', 'youtube')) {
    throw new Error('Retired YouTube tools directory resolves outside its build location: ' + directory);
  }
  for (const file of retiredToolFiles) {
    fs.rmSync(path.join(directory, file), {force: true});
  }
  if (fs.readdirSync(directory).length === 0) fs.rmdirSync(directory);
}
