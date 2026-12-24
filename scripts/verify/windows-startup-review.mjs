import fs from 'node:fs';
import path from 'node:path';
import {spawn} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

export async function startupReview(flags) {
  preparePaths();
  const value = name => flags.find(flag => flag.startsWith(`--${name}=`))?.slice(name.length + 3);
  const evidence = path.resolve(root, value('evidence-dir') ?? path.join(paths.artifacts, 'windows-final', 'startup-review'));
  const relative = path.relative(paths.artifacts, evidence);
  if (!relative || relative.startsWith('..') || path.isAbsolute(relative)) throw new Error('Startup evidence must stay within declared artifacts');
  fs.mkdirSync(evidence, {recursive: true});
  const manifestPath = path.join(evidence, 'manifest.json');
  let manifest = fs.existsSync(manifestPath) ? JSON.parse(fs.readFileSync(manifestPath, 'utf8')) : null;
  if (!manifest) {
    const stamp = new Date().toISOString().replace(/[:.]/g, '-').toLowerCase();
    const runtime = path.join(paths.testRuntime, `windows-startup-review-${stamp}`);
    fs.mkdirSync(runtime, {recursive: true});
    const cases = {};
    for (const name of ['failed', 'fresh', 'independent']) {
      const directory = path.join(runtime, name);
      fs.mkdirSync(directory);
      cases[name] = {directory, credentialScope: `review-startup-${name}-${stamp}`, stopFile: path.join(directory, 'review.stop')};
    }
    fs.writeFileSync(path.join(cases.failed.directory, 'library.sqlite'), 'Intentionally invalid isolated SQLite fixture. No private data.\n');
    const junction = path.join(runtime, 'fresh-alias');
    fs.symlinkSync(cases.fresh.directory, junction, 'junction');
    manifest = {preparedAt: new Date().toISOString(), runtime, junction, cases, observations: [], success: null,
      scope: 'Ordinary Windows startup with independent review credentials. Failed database is synthetic; daily data and credentials are not used.'};
  }
  const caseName = value('case') ?? 'failed';
  const selected = manifest.cases[caseName];
  if (!selected) throw new Error('Startup review case must be failed, fresh or independent');
  const runtimeRelative = path.relative(paths.testRuntime, path.resolve(selected.directory));
  if (!runtimeRelative || runtimeRelative.startsWith('..') || path.isAbsolute(runtimeRelative) ||
      !/^review-[a-z0-9-]{6,64}$/.test(selected.credentialScope) || !path.resolve(selected.stopFile).startsWith(`${path.resolve(selected.directory)}${path.sep}`)) {
    throw new Error('Startup review must retain declared testRuntime and independent review credentials');
  }
  if (flags.includes('--stop')) {
    fs.writeFileSync(selected.stopFile, 'Stop only the isolated startup review.\n');
  } else if (flags.includes('--launch') || flags.includes('--duplicate')) {
    let primaryRunning = false;
    if (selected.processId) {
      try { process.kill(selected.processId, 0); primaryRunning = true; }
      catch (error) { if (error.code !== 'ESRCH') throw error; }
    }
    if (flags.includes('--launch') && primaryRunning) throw new Error('Close this isolated startup case before relaunching; use --duplicate to test its existing instance');
    if (flags.includes('--duplicate') && !primaryRunning) throw new Error('A running isolated primary is required for duplicate-start validation');
    const bundle = path.resolve(root, value('bundle') ?? path.join(paths.artifacts, 'windows-final', 'Windows-x64-Release'));
    const executable = path.join(bundle, 'bilimusic.exe');
    if (!fs.existsSync(executable)) throw new Error('Startup review requires the requested Release executable');
    const alias = value('alias');
    if (alias && !['uppercase', 'junction'].includes(alias)) throw new Error('Startup alias must be uppercase or junction');
    if (alias === 'junction' && caseName !== 'fresh') throw new Error('The prepared junction targets only the fresh case');
    const directory = alias === 'uppercase' ? selected.directory.toUpperCase() : alias === 'junction' ? manifest.junction : selected.directory;
    if (fs.existsSync(selected.stopFile)) fs.unlinkSync(selected.stopFile);
    const log = path.join(evidence, `${caseName}-${alias ?? 'direct'}-${Date.now()}.log`);
    const fd = fs.openSync(log, 'w');
    let child;
    try {
      child = spawn(executable, [`--data-dir=${directory}`, `--credential-scope=${selected.credentialScope}`, `--launcher-stop-file=${selected.stopFile}`],
        {cwd: bundle, detached: true, windowsHide: true, stdio: ['ignore', fd, fd]});
      await new Promise((resolve, reject) => { child.once('spawn', resolve); child.once('error', reject); });
    } finally { fs.closeSync(fd); }
    const observation = {case: caseName, alias: alias ?? 'direct', executable, processId: child.pid, launchedAt: new Date().toISOString(), log};
    if (flags.includes('--duplicate')) {
      const exitCode = await new Promise(resolve => {
        child.once('exit', resolve);
        const timer = setTimeout(() => resolve(null), 12000);
        timer.unref();
      });
      observation.exitCode = exitCode;
      observation.exitedAsSecondary = exitCode === 0;
    } else {
      selected.processId = child.pid;
      selected.executable = executable;
    }
    child.unref();
    manifest.observations.push(observation);
  }
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
  console.log(JSON.stringify({manifest: manifestPath, ...manifest}, null, 2));
}
