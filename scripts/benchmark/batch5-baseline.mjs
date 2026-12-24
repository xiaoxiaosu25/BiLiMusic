import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

preparePaths();
const evidence = path.join(paths.artifacts, 'windows-batch5', 'baseline');
fs.mkdirSync(evidence, {recursive: true});
const initial = path.join(evidence, 'initial-state.json');
if (!fs.existsSync(initial)) {
  const repos = [root, paths.platform].map(cwd => {
    const status = spawnSync('git', ['-c', 'core.quotepath=false', 'status', '--short'], {cwd, encoding: 'utf8'});
    const diff = spawnSync('git', ['diff', '--binary'], {cwd, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024});
    fs.writeFileSync(path.join(evidence, cwd === root ? 'BiLiMusic-before.patch' : 'platform-before.patch'), diff.stdout);
    return {root: cwd, status: status.stdout, statusExit: status.status, diffExit: diff.status};
  });
  fs.cpSync(path.join(paths.platform, 'packages/audio-video/music-sources/dart'), path.join(evidence, 'platform-sources-before'), {
    recursive: true, filter: item => !item.includes('.dart_tool') && !item.endsWith('pubspec.lock'),
  });
  fs.writeFileSync(initial, JSON.stringify({recordedAt: new Date().toISOString(), paths, repos, note: 'No hashes; existing platform edits preserved. Product production files unchanged before baseline.'}, null, 2));
}
const runs = [];
for (let round = 1; round <= 2; round++) {
  for (const batch of [2, 4]) {
    const label = `batch${batch}-same-session-${round}`;
    const bundle = path.join(paths.artifacts, `windows-batch${batch}`, 'Windows-x64-Release');
    const startedAt = new Date().toISOString();
    const result = spawnSync(process.execPath, [path.join(root, 'scripts/workspace.mjs'), 'benchmark', 'windows',
      `--bundle=${bundle}`, `--label=${label}`, `--evidence-dir=${evidence}`, '--verification-audio-output=null'],
      {cwd: root, encoding: 'utf8', timeout: 210000, maxBuffer: 8 * 1024 * 1024});
    fs.writeFileSync(path.join(evidence, `${label}.log`), `${result.stdout ?? ''}\n${result.stderr ?? ''}`);
    runs.push({label, bundle, startedAt, endedAt: new Date().toISOString(), exitCode: result.status, processError: result.error?.message});
    fs.writeFileSync(path.join(evidence, 'runs.json'), JSON.stringify(runs, null, 2));
    console.log(JSON.stringify(runs.at(-1)));
  }
}
for (let round = 1; round <= 2; round++) {
  const name = `batch4-gpu-cover-repeat-${round}`;
  const destination = path.join(evidence, name);
  const result = spawnSync(process.execPath, [path.join(root, 'scripts/workspace.mjs'), 'library-check', 'windows',
    `--bundle=${path.join(paths.artifacts, 'windows-batch4', 'Windows-x64-Release')}`,
    `--evidence-dir=${destination}`, '--verification-audio-output=null'],
    {cwd: root, encoding: 'utf8', timeout: 210000, maxBuffer: 8 * 1024 * 1024});
  fs.writeFileSync(path.join(evidence, `${name}.log`), `${result.stdout ?? ''}\n${result.stderr ?? ''}`);
  const run = {name, exitCode: result.status, processError: result.error?.message, endedAt: new Date().toISOString()};
  runs.push(run);
  fs.writeFileSync(path.join(evidence, 'runs.json'), JSON.stringify(runs, null, 2));
  console.log(JSON.stringify(run));
}
