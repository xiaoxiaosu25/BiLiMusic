import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths, flutterExecutable, powerShellExecutable, verificationFfmpeg} from './workspace-paths.mjs';
import {androidApkOutputs, androidApkPlan, buildModeAndFlags, deliverStandardApk, iosIpaPlan, readAppVersion, removeRetiredYoutubeTools} from './build/build-outputs.mjs';
import {benchmarkReportError} from './benchmark/benchmark-report.mjs';
import {playbackReportError} from './verify/playback-report.mjs';
import {smokeReportError} from './verify/smoke-report.mjs';
import {settingsReportError} from './verify/settings-report.mjs';
import {browseReportIsCurrent, verifyWindows} from './verify/verify-windows.mjs';

const [command = 'help', target = 'windows', ...flags] = process.argv.slice(2);
const usage = 'node scripts/workspace.mjs doctor|get|format [files]|analyze|test|verify windows [checks] [options]|verify android [checks] [options]|android-check [checks] [options]|launch windows|run [platform]|build [platform|android-device [--install]|ios-ipa [--signed|--ad-hoc] [--no-carplay]]|smoke windows|bilibili-search-check windows|ui-check windows [--local-ui-fixture]|settings-check windows|stability-check windows [--minutes=15] [--remote-audio] [--await-natural-expiry]|recovery-check windows --source-data-dir=<failed isolated run>|device-probe windows|audio-output-probe windows|catalogue-probe windows|sources-probe windows|pcm-probe windows|gpu-recovery-check windows|startup-review windows [--case=failed|fresh|independent] [--launch|--duplicate|--stop]|account-review windows [--launch|--stop|--new]|browse-check windows|library-check windows|playback-check windows|playback-benchmark windows|benchmark windows [--label=before|after]|benchmark-baseline windows|final-performance windows|batch5-performance windows|batch5-evidence windows|paths';
if (command === 'help') { console.log(usage); process.exit(0); }
if (command === 'paths') { console.log(JSON.stringify({root, ...paths}, null, 2)); process.exit(0); }
preparePaths();

function flutterInvocation(args) {
  const executable = flutterExecutable();
  const env = {...process.env, PUB_CACHE: path.join(paths.cache, 'pub'), BILIMUSIC_TEST_RUNTIME: paths.testRuntime, PATH: `${path.dirname(executable)}${path.delimiter}${process.env.PATH ?? ''}`};
  const program = process.platform === 'win32' ? powerShellExecutable() : executable;
  const parameters = process.platform === 'win32' ? [
    '-NoProfile', '-File', path.join(root, 'scripts', 'dev', 'flutter.ps1'),
    '-FlutterExecutable', executable,
    '-EncodedFlutterArguments', Buffer.from(JSON.stringify(args)).toString('base64'),
    '-BuildDirectory', paths.build,
  ] : args;
  return {program, parameters, options: {cwd: root, env}};
}

function flutter(args) {
  const {program, parameters, options} = flutterInvocation(args);
  const outcome = spawnSync(program, parameters, {...options, stdio: 'inherit'});
  if (outcome.error) throw outcome.error;
  if (outcome.status !== 0) process.exit(outcome.status ?? 1);
}

if (command === 'verify' && target === 'windows') {
  verifyWindows(flags);
} else if (command === 'verify' && target === 'android') {
  const {verifyAndroid} = await import('./verify/verify-android.mjs');
  await verifyAndroid(flags);
} else if (command === 'android-check') {
  const {verifyAndroid} = await import('./verify/verify-android.mjs');
  const rawArgs = process.argv.slice(3);
  const androidArgs = rawArgs[0] === 'android' ? rawArgs.slice(1) : rawArgs;
  await verifyAndroid(androidArgs);
} else if (command === 'startup-review' && target === 'windows') {
  const {startupReview} = await import('./verify/windows-startup-review.mjs');
  await startupReview(flags);
} else if (command === 'final-performance' && target === 'windows') {
  const {finalPerformance} = await import('./benchmark/windows-final-performance.mjs');
  finalPerformance(flags);
} else if (command === 'batch5-performance' && target === 'windows') {
  const {runBatch5Performance} = await import('./benchmark/batch5-performance.mjs');
  runBatch5Performance();
} else if (command === 'batch5-evidence' && target === 'windows') {
  const {collectBatch5Evidence} = await import('./benchmark/batch5-evidence.mjs');
  collectBatch5Evidence();
} else if (command === 'account-review' && target === 'windows') {
  const {prepareAccountReview} = await import('./verify/account-review.mjs');
  await prepareAccountReview(flags);
} else if (command === 'benchmark-baseline' && target === 'windows') {
  const {runBenchmarkBaseline} = await import('./benchmark/benchmark-baseline.mjs');
  runBenchmarkBaseline();
} else if (command === 'doctor') flutter(['doctor', '-v']);
else if (['device-probe', 'audio-output-probe', 'catalogue-probe', 'sources-probe'].includes(command) && target === 'windows') {
  const evidenceFlag = flags.find(flag => flag.startsWith('--evidence-dir='))?.slice(15);
  const evidence = evidenceFlag ? path.resolve(root, evidenceFlag) : path.join(paths.artifacts, 'windows-batch5', 'verification');
  const relative = path.relative(paths.artifacts, evidence);
  if (relative.startsWith('..') || path.isAbsolute(relative) || !relative) throw new Error('Probe evidence must stay within declared artifacts');
  fs.mkdirSync(evidence, {recursive: true});
  let parameters;
  if (command === 'device-probe') parameters = ['-NoProfile', '-File', path.join(root, 'scripts', 'probes', 'windows-device-probe.ps1'), '-EvidenceDirectory', evidence];
  else {
    const dart = path.join(path.dirname(flutterExecutable()), 'dart.bat');
    const argumentsList = [
      `--packages=${path.join(root, '.dart_tool', 'package_config.json')}`,
      path.join(root, 'scripts', 'probes', command === 'sources-probe' ? 'windows_sources_probe.dart' : command === 'catalogue-probe' ? 'catalogue_probe.dart' : 'audio_output_probe.dart'),
      `--evidence-dir=${evidence}`,
    ];
    if (command === 'audio-output-probe') {
      const bundle = flags.find(flag => flag.startsWith('--bundle='))?.slice(9);
      const library = path.join(bundle ? path.resolve(root, bundle) : path.join(paths.build, 'windows', 'x64', 'runner', 'Release'), 'libmpv-2.dll');
      if (!fs.existsSync(library)) throw new Error('Build Windows Release before the output probe');
      argumentsList.push(`--libmpv=${library}`);
    }
    parameters = ['-NoProfile', '-File', path.join(root, 'scripts', 'dev', 'flutter.ps1'), '-FlutterExecutable', dart, '-EncodedFlutterArguments', Buffer.from(JSON.stringify(argumentsList)).toString('base64')];
  }
  const result = spawnSync(powerShellExecutable(), parameters, {cwd: root, stdio: 'inherit', env: {...process.env, PUB_CACHE: path.join(paths.cache, 'pub')}, timeout: command === 'sources-probe' ? 300000 : 90000});
  if (result.error) throw result.error;
  process.exitCode = result.status ?? 1;
}
else if (command === 'format' || command === 'fix') {
  const executable = path.join(path.dirname(flutterExecutable()), process.platform === 'win32' ? 'dart.bat' : 'dart');
  const args = command === 'fix'
    ? ['fix', '--apply', '--code=curly_braces_in_flow_control_structures', target === 'windows' ? 'lib' : target]
    : ['format', ...(target === 'windows' ? ['lib', 'test'] : [target, ...flags])];
  const result = spawnSync(process.platform === 'win32' ? powerShellExecutable() : executable,
    process.platform === 'win32' ? ['-NoProfile', '-File', path.join(root, 'scripts', 'dev', 'flutter.ps1'),
      '-FlutterExecutable', executable, '-EncodedFlutterArguments', Buffer.from(JSON.stringify(args)).toString('base64')] : args,
    {cwd: root, stdio: 'inherit'});
  if (result.error) throw result.error;
  process.exitCode = result.status ?? 1;
}
else if (command === 'get') flutter(['pub', 'get']);
else if (command === 'analyze') flutter(['analyze']);
else if (command === 'test') {
  const result = spawnSync(process.execPath, ['--test', path.join(root, 'scripts', 'verify', 'verification.test.mjs')], {cwd: root, stdio: 'inherit'});
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status ?? 1);
  const testArgs = [...(target && target !== 'windows' ? [target] : []), ...flags];
  flutter(['test', '--reporter', 'expanded', ...testArgs]);
}
else if (command === 'launch' && target === 'windows' && process.platform === 'win32') {
  const {launchWindows} = await import('./dev/windows-launch.mjs');
  process.exitCode = await launchWindows(flutterInvocation);
} else if (command === 'run') {
  const desktopTargets = new Set(['windows', 'macos', 'linux']);
  if (desktopTargets.has(target)) {
    fs.mkdirSync(paths.instance, {recursive: true});
    flutter(['run', '-d', target, `--dart-entrypoint-args=--data-dir=${paths.instance}`, ...flags]);
  } else {
    flutter(['run', '-d', target, ...flags]);
  }
} else if (command === 'build') {
  if (['android', 'android-device', 'apk'].includes(target)) {
    const plan = androidApkPlan(target, flags);
    flutter(['build', 'apk', ...plan.flags]);
    const outputs = androidApkOutputs(paths.build, plan);
    if (outputs.length > 0) {
      const version = readAppVersion(root);
      const deliveryDir = path.join(paths.artifacts, 'android-apk');
      for (const output of outputs) {
        const delivered = deliverStandardApk({
          sourceFile: output.apk,
          deliveryDir,
          version,
          abi: output.abi,
          flavor: plan.flavor,
          mode: output.configuration,
          builtAt: output.builtAt,
        });
        output.version = version;
        output.deliveredApk = delivered.deliveredPath;
      }
      console.log(JSON.stringify(outputs.length === 1 ? outputs[0] : outputs, null, 2));
    }
    if (plan.install) {
      let selected = outputs[0];
      if (outputs.length > 1) {
        const device = spawnSync('adb', ['shell', 'getprop', 'ro.product.cpu.abilist'], {
          cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'],
        });
        if (device.error) throw device.error;
        if (device.status !== 0) process.exit(device.status ?? 1);
        const supportedAbis = device.stdout.trim().split(',');
        selected = supportedAbis
          .map(abi => outputs.find(output => output.abi === abi))
          .find(Boolean);
        if (!selected) throw new Error('The generated APKs do not support the connected device ABI');
      }
      const installed = spawnSync('adb', ['install', '-r', selected.apk], {cwd: root, stdio: 'inherit'});
      if (installed.error) throw installed.error;
      if (installed.status !== 0) process.exit(installed.status ?? 1);
    }
  } else if (['ios-ipa', 'ipa'].includes(target)) {
    if (process.platform !== 'darwin') {
      throw new Error('iOS IPA builds require macOS with Xcode installed');
    }
    const {buildIosIpa} = await import('./build/build-ios-ipa.mjs');
    const delivered = buildIosIpa({root, paths, plan: iosIpaPlan(flags), flutterInvocation});
    console.log(`[BiLiMusic iOS] IPA ready: ${delivered}`);
  } else {
    const build = buildModeAndFlags(flags);
    flutter(['build', target, ...build.flags]);
    if (target === 'windows' && !flags.includes('--config-only')) {
      const configurationDirectory = build.mode[0].toUpperCase() + build.mode.slice(1);
      const bundle = path.join(paths.build, 'windows', 'x64', 'runner', configurationDirectory);
      const executable = path.join(bundle, 'bilimusic.exe');
      if (!fs.existsSync(executable)) throw new Error('Windows executable missing after build');
      removeRetiredYoutubeTools(bundle);
      const manifest = {platform: target, configuration: build.mode, executable, bundle,
        builtAt: new Date().toISOString()};
      fs.writeFileSync(path.join(paths.build, 'build-manifest.json'), JSON.stringify(manifest, null, 2));
      console.log(JSON.stringify(manifest, null, 2));
    }
  }
} else if (['smoke', 'bilibili-search-check', 'pcm-probe', 'gpu-recovery-check', 'ui-check', 'settings-check', 'stability-check', 'recovery-check', 'browse-check', 'library-check', 'benchmark', 'playback-check', 'playback-benchmark'].includes(command) && target === 'windows') {
  const evidenceOverride = flags.find(flag => flag.startsWith('--evidence-dir='))?.slice(15);
  const evidenceRoot = evidenceOverride ? path.resolve(root, evidenceOverride) : paths.artifacts;
  const evidenceRelative = path.relative(paths.artifacts, evidenceRoot);
  if (evidenceRelative.startsWith('..') || path.isAbsolute(evidenceRelative)) throw new Error('Evidence must stay within declared artifacts');
  fs.mkdirSync(evidenceRoot, {recursive: true});
  const bundleOverride = flags.find(flag => flag.startsWith('--bundle='))?.slice(9);
  const executable = path.join(bundleOverride ? path.resolve(root, bundleOverride) : path.join(paths.build, 'windows', 'x64', 'runner', 'Release'), 'bilimusic.exe');
  if (!fs.existsSync(executable)) throw new Error('Build Windows first');
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const runtime = path.join(paths.testRuntime, `windows-${command}-${stamp}`);
  fs.mkdirSync(runtime, {recursive: true});
  if (command === 'recovery-check') {
    const sourceFlag = flags.find(flag => flag.startsWith('--source-data-dir='))?.slice(18);
    if (!sourceFlag) throw new Error('Recovery requires the stopped isolated failure data directory');
    const sourceData = path.resolve(root, sourceFlag);
    const sourceRelative = path.relative(paths.testRuntime, sourceData);
    if (sourceRelative.startsWith('..') || path.isAbsolute(sourceRelative) || !sourceRelative) throw new Error('Recovery source must be within declared testRuntime');
    for (const suffix of ['', '-wal', '-shm']) {
      const database = path.join(sourceData, `library.sqlite${suffix}`);
      if (fs.existsSync(database)) fs.copyFileSync(database, path.join(runtime, `library.sqlite${suffix}`));
      else if (!suffix) throw new Error('Failed-run SQLite database is missing');
    }
  }
  const report = path.join(runtime, 'report.json');
  const label = flags.find(flag => flag.startsWith('--label='))?.slice(8) ?? 'after';
  if (!/^[a-z0-9-]{1,40}$/.test(label)) throw new Error('Invalid benchmark label');
  const pcmVisual = command === 'pcm-probe' && flags.includes('--visual');
  const modeFlag = command === 'bilibili-search-check' ? 'bilibili-search-check' : ['smoke', 'pcm-probe'].includes(command) && !pcmVisual ? 'smoke' : 'ui-check';
  const args = [`--${modeFlag}`, `--data-dir=${runtime}`, `--report=${report}`];
  if (command === 'pcm-probe') args.push('--pcm-probe');
  const audioOutput = flags.find(flag => flag.startsWith('--verification-audio-output=')) ??
    (process.env.BILIMUSIC_VERIFICATION_AUDIO_OUTPUT ? `--verification-audio-output=${process.env.BILIMUSIC_VERIFICATION_AUDIO_OUTPUT}` : null);
  if (audioOutput) args.push(audioOutput);
  if (command === 'benchmark') args.push('--library-benchmark', `--benchmark-label=${label}`);
  if (command === 'library-check') args.push('--library-check');
  if (command === 'browse-check') args.push('--browse-check');
  if (command === 'playback-check') args.push('--playback-check');
  if (command === 'playback-benchmark') args.push('--playback-benchmark', `--benchmark-label=${label}`);
  if (['settings-check', 'stability-check', 'recovery-check', 'gpu-recovery-check'].includes(command)) args.push(`--${command}`);
  if (!['smoke', 'pcm-probe', 'bilibili-search-check'].includes(command) || pcmVisual) {
    const screenshots = ['library-check', 'browse-check'].includes(command)
      ? path.join(evidenceRoot, command === 'browse-check' ? 'windows-batch3' : 'windows-batch2', 'screenshots', stamp)
      : command.startsWith('playback-') ? path.join(evidenceRoot, 'windows-batch4', 'flows', stamp)
        : ['settings-check', 'stability-check', 'recovery-check'].includes(command) ? path.join(evidenceRoot, 'windows-batch5', command, stamp) : path.join(evidenceRoot, 'windows-screenshots', stamp);
    args.push(`--screenshots=${screenshots}`);
  }
  const nativeReview = command === 'playback-check' && flags.includes('--review-native-input');
  const manualFocus = command === 'playback-benchmark' && flags.includes('--manual-focus');
  const localUiFixture = command === 'ui-check' && flags.includes('--local-ui-fixture');
  if (flags.includes('--await-natural-expiry') && (command !== 'stability-check' || !flags.includes('--remote-audio'))) {
    throw new Error('Natural expiry requires stability-check --remote-audio');
  }
  const stabilityBudget = flags.includes('--await-natural-expiry') ? 32400000 : 1920000;
  if (nativeReview) console.log(JSON.stringify({reviewState: path.join(runtime, 'review-state.json'), reviewStop: path.join(runtime, 'review.stop')}));
  if (command === 'gpu-recovery-check') console.log(JSON.stringify({reviewState: path.join(runtime, 'gpu-review-state.json'), clearCommand: path.join(runtime, 'gpu-review-command'), report, runtime}));
  if (manualFocus) console.log(JSON.stringify({focusReady: path.join(runtime, 'benchmark-ready.json'), focusStart: path.join(runtime, 'benchmark-start')}));
  const result = spawnSync(executable, args, {
    cwd: path.dirname(executable),
    stdio: 'inherit',
    timeout: nativeReview ? 3720000 : command === 'gpu-recovery-check' ? 3900000 : command === 'stability-check' ? stabilityBudget : command === 'settings-check' ? 600000 : command === 'smoke' ? 90000 : command === 'playback-check' ? 480000 : command === 'browse-check' ? 300000 : 180000,
    env: {...process.env,
      BILIMUSIC_LOCAL_UI_FIXTURE: localUiFixture ? '1' : '',
      BILIMUSIC_UI_COMPARISON_ARTWORK: localUiFixture
        ? path.join(root, 'assets', 'welcome-listening-desk.png')
        : process.env.BILIMUSIC_UI_COMPARISON_ARTWORK,
      BILIMUSIC_VERIFICATION_FFMPEG: command.startsWith('playback-') ? verificationFfmpeg() : undefined,
      BILIMUSIC_VERIFICATION_NATIVE_SCRIPT: path.join(root, 'scripts', 'verify', 'windows-lyrics-input.ps1'),
      BILIMUSIC_VERIFICATION_REVIEW: nativeReview ? '1' : '',
      BILIMUSIC_BENCHMARK_MANUAL_FOCUS: manualFocus ? '1' : '',
      BILIMUSIC_STABILITY_MINUTES: flags.find(flag => flag.startsWith('--minutes='))?.slice(10) ?? process.env.BILIMUSIC_STABILITY_MINUTES ?? '2',
      BILIMUSIC_STABILITY_REMOTE: flags.includes('--remote-audio') ? '1' : '',
      BILIMUSIC_REMOTE_EXPIRY_WAIT: flags.includes('--await-natural-expiry') ? '1' : '',
    },
  });
  if (command === 'gpu-recovery-check' && result.status === 0) {
    const reopenedDeadline = Date.now() + 90000;
    while (!fs.existsSync(report) && Date.now() < reopenedDeadline) {
      await new Promise(resolve => setTimeout(resolve, 250));
    }
  }
  const hasReport = fs.existsSync(report);
  const evidence = hasReport ? JSON.parse(fs.readFileSync(report, 'utf8')) : {
    platform: target,
    phase: 'native-process',
    reason: 'Native run did not produce a report',
  };
  evidence.nativeExitCode = result.status;
  if (localUiFixture && evidence.localFixture !== true) {
    evidence.success = false;
    evidence.reason = 'This bundle did not complete the local UI fixture; rebuild Windows Release';
  }
  if (command === 'library-check' && hasReport && evidence.phase !== 'library-ui') {
    evidence.success = false;
    evidence.reason = 'This bundle does not contain the library verification entry point; rebuild Windows Release';
  }
  if (!hasReport && result.status !== 0) {
    evidence.reason = 'Native process exited before verification completed; inspect its log and exit code';
  }
  if (command === 'browse-check' && !browseReportIsCurrent(evidence)) {
    evidence.success = false;
    evidence.reason = 'This bundle did not complete the isolated browse verification; rebuild Windows Release';
  }
  if (command === 'benchmark' && evidence.success === true) {
    const reportError = benchmarkReportError(evidence, label);
    if (reportError) {
      evidence.success = false;
      evidence.reason = reportError;
    }
  }
  if (command.startsWith('playback-')) {
    const error = playbackReportError(evidence, command, label);
    if (error) { evidence.success = false; evidence.validationError = error; evidence.reason ??= error; }
  }
  if(command==='smoke') {
    const error=smokeReportError(evidence);
    if(error) { evidence.success=false; evidence.validationError=error; }
  }
  if (command === 'settings-check') {
    const error = settingsReportError(evidence);
    if (error) { evidence.success = false; evidence.validationError = error; evidence.reason ??= error; }
  }
  if (['stability-check', 'recovery-check', 'gpu-recovery-check'].includes(command) && evidence.phase !== command) {
    evidence.success = false;
    evidence.validationError = 'The requested fifth-batch verification did not complete';
    evidence.reason ??= evidence.phase === 'verification'
      ? `Native verification failed at ${evidence.startupPhase ?? 'startup'}; inspect the isolated logs`
      : 'This bundle does not contain the requested verification entry point; rebuild Windows Release';
  }
  if (result.error) evidence.processError = result.error.message;
  evidence.executable = executable;
  if (command === 'recovery-check') evidence.recoverySource = flags.find(flag => flag.startsWith('--source-data-dir='))?.slice(18);
  evidence.success = evidence.success === true && result.status === 0 && !result.error;
  console.log(JSON.stringify({...evidence, rawFrameTiming: evidence.rawFrameTiming ? `${evidence.rawFrameTiming.length} raw frames in report` : undefined, rawEvents: evidence.rawEvents ? `${evidence.rawEvents.length} raw events in report` : undefined, measurements: evidence.measurements?.map(measurement => ({...measurement, rawFrameTiming: measurement.rawFrameTiming ? `${measurement.rawFrameTiming.length} raw frames in report` : undefined}))}, null, 2));
  fs.writeFileSync(path.join(evidenceRoot, `windows-${command}-latest.json`), JSON.stringify({...evidence, runtime, report: hasReport ? report : null}, null, 2));
  if (command === 'benchmark') fs.writeFileSync(path.join(evidenceRoot, `windows-benchmark-${label}.json`), JSON.stringify({...evidence, runtime, report: hasReport ? report : null}, null, 2));
  if (!evidence.success) process.exit(1);
} else throw new Error(usage);
