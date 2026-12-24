import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

export function runBatch5Performance() {
  preparePaths();
  const evidence = path.join(paths.artifacts, 'windows-batch5', 'performance');
  fs.mkdirSync(evidence, {recursive: true});
  const baseline = path.join(paths.artifacts, 'windows-batch5', 'baseline', 'Windows-batch4-workspace-Release');
  const current = path.join(paths.build, 'windows', 'x64', 'runner', 'Release');
  const runs = [];
  const destination = path.join(evidence, `runs-${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  const manifest = {
    startedAt: new Date().toISOString(),
    conditions: 'Sequential alternating Windows Release runs; same host, 1440x900, paper-dark, DPR 1, paused/no active track; no concurrent UI validation or build.',
    baseline: 'Preserved fourth-batch workspace Release with only raw FrameTiming instrumentation; initial production baseline retained.',
    method: 'Unchanged callback to endOfFrame; five warmups, 25 searches, 240 full-library scroll steps per page.',
    dataset: 'night-library-v2:5000-songs-5000-favorites-5000-members', seed: 1795000000000,
    artifacts: evidence, runtimeRoot: paths.testRuntime, runs,
  };
  for (let round = 1; round <= 2; round++) {
    for (const [state, bundle] of [['before', baseline], ['after', current]]) {
      const label = `batch5-${state}-${round}`;
      const logPath = path.join(evidence, `${label}-${new Date().toISOString().replace(/[:.]/g, '-')}.log`);
      const log = fs.openSync(logPath, 'w');
      console.log(`Batch5 performance: ${label}`);
      const startedAt = new Date().toISOString();
      let result;
      try {
        result = spawnSync(process.execPath, [path.join(root, 'scripts/workspace.mjs'), 'benchmark', 'windows',
          `--bundle=${bundle}`, `--label=${label}`, `--evidence-dir=${evidence}`, '--verification-audio-output=null'],
        {cwd: root, stdio: ['ignore', log, log], timeout: 210000});
      } finally { fs.closeSync(log); }
      const report = path.join(evidence, `windows-benchmark-${label}.json`);
      runs.push({label, bundle, startedAt, endedAt: new Date().toISOString(), exitCode: result.status, log: logPath, report, error: result.error?.message});
      fs.writeFileSync(destination, JSON.stringify(manifest, null, 2));
      if (result.error || result.status !== 0) throw result.error ?? new Error(`Performance run failed: ${logPath}`);
      const value = JSON.parse(fs.readFileSync(report, 'utf8'));
      if (value.theme !== 'paper-dark' || value.devicePixelRatio !== 1 || value.measurements.some(page => !page.rawFrameTimingUs?.length)) {
        throw new Error(`Performance conditions or raw FrameTiming are incomplete: ${report}`);
      }
      console.log(JSON.stringify({label, pages: value.measurements.map(page => ({page: page.page, search: page.search, scroll: page.scrollResponse, build: page.frameBuild, raster: page.frameRaster, rawFrames: page.rawFrameTimingUs.length}))}));
    }
  }
  manifest.endedAt = new Date().toISOString();
  fs.writeFileSync(destination, JSON.stringify(manifest, null, 2));
  console.log(`Performance run manifest: ${destination}`);
}
