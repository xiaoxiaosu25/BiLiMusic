import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths} from '../workspace-paths.mjs';

// Only the measurement is added to a git archive; the old fixed input stays old.
export function runBrowseBaseline() {
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const runtime = path.join(paths.testRuntime, `browse-baseline-${stamp}`);
  const checkout = path.join(runtime, 'source');
  const evidence = path.join(paths.artifacts, 'windows-batch3', 'verification', 'baseline');
  fs.mkdirSync(checkout, {recursive: true});
  fs.mkdirSync(evidence, {recursive: true});
  const archive = path.join(runtime, 'source.tar');
  for (const [program, args] of [['git', ['archive', '71a523c', `--output=${archive}`]],
    ['tar', ['-xf', archive, '-C', checkout]]]) {
    const result = spawnSync(program, args, {cwd: root, encoding: 'utf8'});
    if (result.error || result.status !== 0) throw result.error ?? new Error(result.stderr);
  }
  const declaration = JSON.parse(fs.readFileSync(path.join(root, 'workspace.paths.json'), 'utf8'));
  const isolatedPaths = {...paths, build: path.join(runtime, 'build'), testRuntime: path.join(runtime, 'runs')};
  declaration.paths = Object.fromEntries(Object.entries(isolatedPaths).map(([key, value]) => [key, path.relative(checkout, value)]));
  fs.writeFileSync(path.join(checkout, 'workspace.paths.json'), JSON.stringify(declaration, null, 2));
  fs.copyFileSync(path.join(root, 'scripts', 'benchmark', 'browse_source_benchmark.dart'), path.join(checkout, 'scripts', 'browse_source_benchmark.dart'));
  const manifest = {ref: '71a523c', fixture: 'browse-sources-v1', checkout, paths: isolatedPaths,
    measurement: 'scripts/browse_source_benchmark.dart', fixedSourcesVersion: '0.1.1'};
  fs.writeFileSync(path.join(evidence, 'manifest.json'), JSON.stringify(manifest, null, 2));
  const log = fs.openSync(path.join(evidence, 'run.log'), 'w');
  const output = path.join(evidence, 'sources-before.json');
  try {
    const get = spawnSync(process.execPath, ['scripts/workspace.mjs', 'get'], {cwd: checkout, stdio: ['ignore', log, log], timeout: 600000});
    if (get.error || get.status !== 0) throw get.error ?? new Error('Baseline dependency resolution failed');
    const dart = path.join(paths.studio, 'local', 'tools', 'flutter-sdk', 'bin', 'cache', 'dart-sdk', 'bin', 'dart.exe');
    const result = spawnSync(dart, ['run', 'scripts/browse_source_benchmark.dart', 'before', output],
      {cwd: checkout, stdio: ['ignore', log, log], timeout: 600000, env: {...process.env, PUB_CACHE: path.join(paths.cache, 'pub')}});
    if (result.error || result.status !== 0) throw result.error ?? new Error('Baseline measurement failed');
    fs.copyFileSync(output, path.join(paths.artifacts, 'windows-batch3', 'verification', 'sources-before-verified.json'));
  } finally { fs.closeSync(log); }
  console.log(JSON.stringify(manifest, null, 2));
}
if (process.argv.includes('--run')) runBrowseBaseline();
