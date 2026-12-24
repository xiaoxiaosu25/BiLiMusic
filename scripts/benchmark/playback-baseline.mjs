import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths} from '../workspace-paths.mjs';

const stamp = new Date().toISOString().replace(/[:.]/g, '-');
const manualFocus = process.argv.includes('--manual-focus');
const runtime = path.join(paths.testRuntime, `playback-baseline-${stamp}`);
const checkout = path.join(runtime, 'source');
const evidence = path.join(paths.artifacts, 'windows-batch4', 'verification', 'baseline');
fs.mkdirSync(checkout, {recursive: true});
fs.mkdirSync(evidence, {recursive: true});
function run(program, args, options = {}) {
  const result = spawnSync(program, args, {cwd: checkout, encoding: 'utf8', timeout: 600000, ...options});
  if (result.error || result.status !== 0) throw result.error ?? new Error(`${program} exited ${result.status}: ${result.stderr ?? ''}`);
  return result;
}
const archive = path.join(runtime, 'baseline.tar');
run('git', ['archive', 'a028f6a', `--output=${archive}`], {cwd: root});
run('tar', ['-xf', archive, '-C', checkout]);
const declaration = JSON.parse(fs.readFileSync(path.join(root, 'workspace.paths.json'), 'utf8'));
const baselinePaths = {...paths, build: path.join(paths.build, `playback-baseline-${stamp}`), artifacts: evidence, testRuntime: path.join(runtime, 'runs')};
declaration.paths = Object.fromEntries(Object.entries(baselinePaths).map(([key, value]) => [key, path.relative(checkout, value)]));
fs.writeFileSync(path.join(checkout, 'workspace.paths.json'), JSON.stringify(declaration, null, 2));
fs.copyFileSync(path.join(root, 'lib/validation/playback_benchmark.dart'), path.join(checkout, 'lib/validation/playback_benchmark.dart'));
const mainPath = path.join(checkout, 'lib/main.dart');
let main = fs.readFileSync(mainPath, 'utf8');
main = main.replace("import 'validation/library_benchmark.dart';", "import 'validation/library_benchmark.dart';\nimport 'validation/playback_benchmark.dart';");
main = main.replace('? await runLibraryBenchmark(', '? await runPlaybackBenchmark(');
fs.writeFileSync(mainPath, main);
const manifest = {ref: 'a028f6a', checkout, paths: baselinePaths, measurementSource: 'lib/validation/playback_benchmark.dart', mutation: 'Only add measurement entry point and redirect library-benchmark flag; production code stays baseline.'};
fs.writeFileSync(path.join(evidence, 'manifest.json'), JSON.stringify(manifest, null, 2));
const log = fs.openSync(path.join(evidence, 'build-and-benchmark.log'), 'w');
try {
  for (const command of [['get'], ['build', 'windows']]) {
    console.log(`Playback baseline: ${command.join(' ')}`);
    run(process.execPath, ['scripts/workspace.mjs', ...command], {stdio: ['ignore', log, log]});
  }
  const data = path.join(baselinePaths.testRuntime, 'before');
  fs.mkdirSync(data, {recursive: true});
  const report = path.join(data, 'report.json');
  const bundle = path.join(baselinePaths.build, 'windows/x64/runner/Release');
  if (manualFocus) console.log(JSON.stringify({focusReady: path.join(data, 'benchmark-ready.json'), focusStart: path.join(data, 'benchmark-start')}));
  run(path.join(bundle, 'bilimusic.exe'), ['--ui-check', '--library-benchmark', '--benchmark-label=before', '--verification-audio-output=null', `--data-dir=${data}`, `--report=${report}`, `--screenshots=${path.join(evidence, 'screenshots')}`], {cwd: bundle, env: {...process.env, BILIMUSIC_BENCHMARK_MANUAL_FOCUS: manualFocus ? '1' : ''}, stdio: ['ignore', log, log]});
  const measured = JSON.parse(fs.readFileSync(report, 'utf8'));
  if (measured.success !== true || measured.phase !== 'playback-benchmark' || measured.fixture !== 'playback-lyrics-v1') throw new Error('Incomplete playback baseline');
  fs.copyFileSync(report, path.join(evidence, 'playback-before.json'));
  console.log(JSON.stringify({evidence, manifest, measurements: measured}, null, 2));
} finally { fs.closeSync(log); }
