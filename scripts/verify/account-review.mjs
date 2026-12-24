import fs from 'node:fs';
import path from 'node:path';
import {spawn} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

export async function prepareAccountReview(flags = []) {
  preparePaths();
  const reviewFlag = flags.find(flag => flag.startsWith('--evidence-dir='))?.slice(15);
  const review = reviewFlag ? path.resolve(root, reviewFlag) : path.join(paths.artifacts, 'windows-batch5', 'account-review');
  const reviewRelative = path.relative(paths.artifacts, review);
  if (!reviewRelative || reviewRelative.startsWith('..') || path.isAbsolute(reviewRelative)) {
    throw new Error('Account review evidence must remain within declared artifacts');
  }
  fs.mkdirSync(review, {recursive: true});
  const manifestPath = path.join(review, 'manifest.json');
  let manifest = !flags.includes('--new') && fs.existsSync(manifestPath)
    ? JSON.parse(fs.readFileSync(manifestPath, 'utf8')) : null;
  if (!manifest) {
    const stamp = new Date().toISOString().replace(/[:.]/g, '-').toLowerCase();
    const runtime = path.join(paths.testRuntime, `windows-batch5-account-review-${stamp}`);
    const bundleFlag = flags.find(flag => flag.startsWith('--bundle='))?.slice(9);
    const bundle = bundleFlag ? path.resolve(root, bundleFlag)
      : path.join(paths.artifacts, 'windows-batch5', 'Windows-x64-Release');
    const executable = path.join(bundle, 'bilimusic.exe');
    if (!fs.existsSync(executable)) throw new Error('Prepare the final Windows Release first');
    fs.mkdirSync(runtime, {recursive: true});
    manifest = {
      preparedAt: new Date().toISOString(), executable, runtime,
      credentialScope: `review-batch5-${stamp}`,
      stopFile: path.join(runtime, 'account-review.stop'),
      status: 'prepared; user login and real-account read/write validation pending',
      credentials: 'System secure storage, independent review namespace; not copied from the daily account or exported',
      initialLibrary: 'New isolated directory; no daily library or credentials copied',
      remotePolicy: 'Initial inspection is read-only. Every real remote change requires its exact folder/resource impact preview and confirmation.',
    };
    fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
  }
  const requestedBundle = flags.find(flag => flag.startsWith('--bundle='))?.slice(9);
  if (requestedBundle) {
    const requestedExecutable = path.join(path.resolve(root, requestedBundle), 'bilimusic.exe');
    if (!fs.existsSync(requestedExecutable)) throw new Error('Requested review Release executable is missing');
    if (requestedExecutable !== manifest.executable) {
      if (manifest.processId) {
        try {
          process.kill(manifest.processId, 0);
          throw new Error('Stop the isolated review before changing its Release; keep its runtime and credential namespace');
        } catch (error) { if (error.code !== 'ESRCH') throw error; }
      }
      manifest.previousExecutable = manifest.executable;
      manifest.executable = requestedExecutable;
      manifest.bundleUpdatedAt = new Date().toISOString();
      delete manifest.processId;
    }
  }
  const relative = path.relative(paths.testRuntime, path.resolve(manifest.runtime));
  if (!relative || relative.startsWith('..') || path.isAbsolute(relative) ||
      !/^review-[a-z0-9-]{6,64}$/.test(manifest.credentialScope)) {
    throw new Error('Account review must use declared testRuntime and its independent review credential scope');
  }
  const stopRelative = path.relative(manifest.runtime, path.resolve(manifest.stopFile));
  if (!stopRelative || stopRelative.startsWith('..') || path.isAbsolute(stopRelative)) {
    throw new Error('Account review stop marker must stay in its isolated directory');
  }
  const args = [
    `--data-dir=${manifest.runtime}`, `--credential-scope=${manifest.credentialScope}`,
    `--launcher-stop-file=${manifest.stopFile}`,
  ];
  manifest.launchArguments = args;
  fs.writeFileSync(path.join(review, 'launch.cmd'),
    `@echo off\r\nstart "" "${manifest.executable}" ${args.map(value => `"${value}"`).join(' ')}\r\n`);
  if (flags.includes('--stop')) {
    fs.writeFileSync(manifest.stopFile, 'Stop only this isolated account-review host.\n');
    manifest.stopRequestedAt = new Date().toISOString();
  } else if (flags.includes('--launch')) {
    if (manifest.processId) {
      try {
        process.kill(manifest.processId, 0);
        throw new Error('The prior review process still exists; close it before relaunching this review');
      } catch (error) { if (error.code !== 'ESRCH') throw error; }
    }
    if (fs.existsSync(manifest.stopFile)) fs.unlinkSync(manifest.stopFile);
    const logPath = path.join(review, `host-${new Date().toISOString().replace(/[:.]/g, '-')}.log`);
    const log = fs.openSync(logPath, 'w');
    let child;
    try {
      child = spawn(manifest.executable, args, {
        cwd: path.dirname(manifest.executable), detached: true,
        windowsHide: false, stdio: ['ignore', log, log],
      });
      await new Promise((resolve, reject) => { child.once('spawn', resolve); child.once('error', reject); });
    } finally { fs.closeSync(log); }
    child.unref();
    manifest.processId = child.pid;
    manifest.launchedAt = new Date().toISOString();
    manifest.hostLog = logPath;
    manifest.status = 'isolated review host launched; human login pending';
  }
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
  console.log(JSON.stringify({manifest: manifestPath, ...manifest}, null, 2));
  return manifest;
}
