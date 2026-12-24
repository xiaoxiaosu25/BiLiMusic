import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

const nativeCommands = ['smoke', 'pcm-probe', 'gpu-recovery-check', 'settings-check', 'stability-check', 'recovery-check', 'device-probe', 'audio-output-probe', 'catalogue-probe', 'playback-check', 'browse-check', 'library-check', 'ui-check', 'playback-benchmark', 'benchmark'];
const defaultCommands = ['analyze', 'test', 'build', 'smoke', 'settings-check', 'playback-check', 'browse-check', 'library-check', 'ui-check', 'playback-benchmark', 'benchmark'];

export function browseReportIsCurrent(report) {
  return report.phase === 'browse-ui' && report.fixture === 'windows-browse-v1' &&
    report.activeReadsAtEnd === 0 && Array.isArray(report.checks) && report.checks.length >= 5 &&
    ['chart-cache-collect-select-and-deferred-queue', 'cached-chart-draw-and-search-operation-scope']
      .every(name => report.checks.some(check => check?.name === name && check.status === 'passed'));
}

export function windowsVerificationPlan(args = []) {
  const verificationArgs = args.filter(argument => argument.startsWith('--'));
  const commands = args.filter(argument => !argument.startsWith('--'));
  return {commands: commands.length ? commands : [...defaultCommands], verificationArgs};
}

export function verifyWindows(args = []) {
  const {commands, verificationArgs} = windowsVerificationPlan(args);
  preparePaths();
  const batch = path.join(paths.artifacts, 'windows-final');
  const override = verificationArgs.find(argument => argument.startsWith('--evidence-dir='))?.slice(15);
  const evidence = override ? path.resolve(root, override) : path.join(batch, 'verification');
  const relative = path.relative(paths.artifacts, evidence);
  if (relative.startsWith('..') || path.isAbsolute(relative)) throw new Error('Evidence must stay within declared artifacts');
  const deliveryOverride = verificationArgs.find(argument => argument.startsWith('--delivery-dir='))?.slice(15);
  const bundleOverride = verificationArgs.find(argument => argument.startsWith('--bundle='))?.slice(9);
  const delivery = path.resolve(root, deliveryOverride ?? bundleOverride ?? path.join(batch, 'Windows-x64-Release'));
  const deliveryRelative = path.relative(paths.artifacts, delivery);
  if (commands.includes('build') && (!deliveryRelative || deliveryRelative.startsWith('..') || path.isAbsolute(deliveryRelative))) throw new Error('Release delivery must stay within declared artifacts');
  if (commands.includes('build') && deliveryOverride && bundleOverride && path.resolve(root, bundleOverride) !== delivery) throw new Error('The verified bundle must be the Release delivered by this build');
  const nativeArgs = verificationArgs.filter(argument => !argument.startsWith('--evidence-dir=') && !argument.startsWith('--delivery-dir=') && !argument.startsWith('--bundle='));
  if (commands.includes('build') || bundleOverride) nativeArgs.push(`--bundle=${commands.includes('build') ? delivery : path.resolve(root, bundleOverride)}`);
  fs.mkdirSync(evidence, {recursive: true});
  const runsPath = path.join(evidence, 'verification-runs.json');
  const results = fs.existsSync(runsPath) ? JSON.parse(fs.readFileSync(runsPath, 'utf8')) : [];
  const firstRun = results.length;
  const referenceArtwork = path.resolve(root, '..', 'slowtune', 'public', 'assets', 'coast.png');
  const env = {...process.env};
  if (!env.BILIMUSIC_UI_COMPARISON_ARTWORK && fs.existsSync(referenceArtwork)) env.BILIMUSIC_UI_COMPARISON_ARTWORK = referenceArtwork;
  for (const command of commands) {
    const args = ['scripts/workspace.mjs', command];
    if (command === 'build' || nativeCommands.includes(command)) args.push('windows');
    if (command === 'benchmark') args.push('--label=after');
    if (nativeCommands.includes(command)) args.push(...nativeArgs, `--evidence-dir=${evidence}`);
    const stamp = new Date().toISOString().replace(/[:.]/g, '-');
    const logPath = path.join(evidence, `${command}-${stamp}.log`);
    const log = fs.openSync(logPath, 'w');
    const startedAt = new Date().toISOString();
    console.log(`Windows verification: ${command} (${logPath})`);
    let result;
    try {
      const timeout = command === 'stability-check' ? nativeArgs.includes('--await-natural-expiry') ? 33000000 : 2000000 : command === 'gpu-recovery-check' ? 4020000 :
        command === 'playback-check' && nativeArgs.includes('--review-native-input') ? 3840000 : 600000;
      result = spawnSync(process.execPath, args, {cwd: root, env, stdio: ['ignore', log, log], timeout});
    } finally { fs.closeSync(log); }
    fs.copyFileSync(logPath, path.join(evidence, `${command}.log`));
    const entry = {command, startedAt, finishedAt: new Date().toISOString(), exitCode: result.status, log: logPath};
    if (result.error) entry.error = result.error.message;
    results.push(entry);
    fs.writeFileSync(runsPath, JSON.stringify(results, null, 2));
    if (result.error || result.status !== 0) throw result.error ?? new Error(`${command} failed; see ${logPath}`);
    if (command === 'build') {
      const manifest = JSON.parse(fs.readFileSync(path.join(paths.build, 'build-manifest.json'), 'utf8'));
      fs.copyFileSync(path.join(paths.build, 'build-manifest.json'), path.join(evidence, 'build-manifest.json'));
      fs.cpSync(manifest.bundle, delivery, {recursive: true});
      fs.writeFileSync(path.join(evidence, 'delivery-manifest.json'), JSON.stringify({
        sourceBundle: manifest.bundle, directory: delivery, builtAt: manifest.builtAt,
        copiedAt: new Date().toISOString(), method: 'Copied immediately after successful build, before following verification commands; no hashes',
      }, null, 2));
      console.log(`Release delivery prepared after build: ${delivery}`);
    }
  }
  for (const label of ['before', 'after']) {
    const report = path.join(evidence, `windows-benchmark-${label}.json`);
    if (fs.existsSync(report)) console.log(`Benchmark evidence: ${report}`);
  }
  console.log(JSON.stringify({batch, verification: results.slice(firstRun)}, null, 2));
}
