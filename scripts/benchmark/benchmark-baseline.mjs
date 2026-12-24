import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, flutterExecutable} from '../workspace-paths.mjs';

// Build the requested commit with the current measurement entry point only.
// The active checkout and its build remain available while this runs.
export function runBenchmarkBaseline() {
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const runtime = path.join(paths.testRuntime, `windows-baseline-${stamp}`);
  const checkout = path.join(runtime, 'source');
  const evidenceRoot = path.join(paths.artifacts, 'windows-batch2', 'baseline-validated');
  fs.mkdirSync(checkout, {recursive: true});
  fs.mkdirSync(evidenceRoot, {recursive: true});
  const archive = path.join(runtime, 'baseline.tar');
  const exported = spawnSync('git', ['archive', 'd391a97', `--output=${archive}`], {cwd: root, encoding: 'utf8'});
  if (exported.error || exported.status !== 0) throw exported.error ?? new Error(exported.stderr);
  const extracted = spawnSync('tar', ['-xf', archive, '-C', checkout], {encoding: 'utf8'});
  if (extracted.error || extracted.status !== 0) throw extracted.error ?? new Error(extracted.stderr);
  const baselinePaths = {
    build: path.join(paths.build, `baseline-${stamp}`),
    artifacts: evidenceRoot,
    testRuntime: path.join(runtime, 'runs'),
    cache: paths.cache,
    instance: path.join(runtime, 'data'),
  };
  fs.copyFileSync(path.join(root, 'workspace.paths.json'), path.join(checkout, 'workspace.paths.json'));
  fs.writeFileSync(path.join(checkout, 'workspace.paths.local.json'), JSON.stringify(baselinePaths, null, 2));
  // Overlay the current measurement and the scripts used by get, build and benchmark.
  for (const file of [
    'lib/validation/library_benchmark.dart',
    'scripts/workspace.mjs',
    'scripts/workspace-paths.mjs',
    'scripts/build/build-outputs.mjs',
    'scripts/dev/flutter.ps1',
    'scripts/dev/plugin-links.ps1',
    'scripts/verify/verify-windows.mjs',
    'scripts/verify/playback-report.mjs',
    'scripts/verify/smoke-report.mjs',
    'scripts/verify/settings-report.mjs',
    'scripts/benchmark/benchmark-report.mjs',
  ]) {
    const target = path.join(checkout, file);
    fs.mkdirSync(path.dirname(target), {recursive: true});
    fs.copyFileSync(path.join(root, file), target);
  }
  const mainPath = path.join(checkout, 'lib', 'main.dart');
  let entry = fs.readFileSync(mainPath, 'utf8').replace(/\r\n/g, '\n');
  const adapt = (before, after) => {
    if (!entry.includes(before)) throw new Error('Baseline measurement adapter no longer matches d391a97');
    entry = entry.replace(before, after);
  };
  adapt("import 'validation/ui_check.dart';", "import 'validation/ui_check.dart';\nimport 'validation/library_benchmark.dart';");
  adapt('    this.uiCheck = false,', "    this.uiCheck = false,\n    this.libraryBenchmark = false,\n    this.benchmarkLabel = 'before',");
  adapt('  final bool uiCheck;', '  final bool uiCheck;\n  final bool libraryBenchmark;\n  final String benchmarkLabel;');
  adapt("      uiCheck: args.contains('--ui-check'),", "      uiCheck: args.contains('--ui-check'),\n      libraryBenchmark: args.contains('--library-benchmark'),\n      benchmarkLabel: value('--benchmark-label=') ?? 'before',");
  adapt('await app.initialize(loadRemote: !options.smoke);', 'await app.initialize(loadRemote: !options.smoke && !options.libraryBenchmark);');
  adapt('if (options.uiCheck) await prepareUiCheck(app);', 'if (options.uiCheck && !options.libraryBenchmark) await prepareUiCheck(app);');
  adapt('final report = options.smoke', 'final report = options.libraryBenchmark\n          ? await runLibraryBenchmark(app, captureKey!, p.absolute(options.screenshots!), options.benchmarkLabel, uiErrors)\n          : options.smoke');
  fs.writeFileSync(mainPath, entry);
  const manifest = {ref: 'd391a97', checkout, ...baselinePaths, measurementSource: 'lib/validation/library_benchmark.dart'};
  fs.writeFileSync(path.join(evidenceRoot, 'baseline-manifest.json'), JSON.stringify(manifest, null, 2));
  const log = fs.openSync(path.join(evidenceRoot, 'build-and-benchmark.log'), 'w');
  try {
    const env = {...process.env, FLUTTER_SDK: path.dirname(path.dirname(flutterExecutable()))};
    for (const args of [['get'], ['build', 'windows'], ['benchmark', 'windows', '--label=before']]) {
      console.log(`Baseline: node scripts/workspace.mjs ${args.join(' ')}`);
      const result = spawnSync(process.execPath, ['scripts/workspace.mjs', ...args], {
        cwd: checkout, env, stdio: ['ignore', log, log], timeout: 600000,
      });
      if (result.error || result.status !== 0) throw result.error ?? new Error(`Baseline ${args[0]} exited ${result.status}; see ${evidenceRoot}`);
    }
  } finally { fs.closeSync(log); }
  fs.copyFileSync(path.join(evidenceRoot, 'windows-benchmark-before.json'), path.join(paths.artifacts, 'windows-benchmark-before.json'));
  fs.cpSync(path.join(baselinePaths.build, 'windows', 'x64', 'runner', 'Release'), path.join(evidenceRoot, 'Windows-x64-Release'), {recursive: true});
  console.log(JSON.stringify(manifest, null, 2));
}
