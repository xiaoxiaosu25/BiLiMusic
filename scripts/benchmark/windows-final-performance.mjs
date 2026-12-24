import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

export function finalPerformance(flags) {
  preparePaths();
  const value = name => flags.find(flag => flag.startsWith(`--${name}=`))?.slice(name.length + 3);
  const evidence = path.resolve(root, value('evidence-dir') ?? path.join(paths.artifacts, 'windows-final', 'performance'));
  const relative = path.relative(paths.artifacts, evidence);
  if (!relative || relative.startsWith('..') || path.isAbsolute(relative)) throw new Error('Performance evidence must stay within declared artifacts');
  fs.mkdirSync(evidence, {recursive: true});
  const baseline = path.join(paths.artifacts, 'windows-final', 'baseline', 'review-Release');
  const current = path.resolve(root, value('bundle') ?? path.join(paths.artifacts, 'windows-final', 'Windows-x64-Release'));
  for (const bundle of [baseline, current]) if (!fs.existsSync(path.join(bundle, 'bilimusic.exe'))) throw new Error('Performance Release is missing');
  const manifest = {startedAt: new Date().toISOString(), baseline, current,
    conditions: 'Sequential alternating Windows x64 Release; same machine, 1440x900, paper-dark, the same measured display scale, paused/no active track; no concurrent build or UI validation.',
    method: 'Original callback to endOfFrame, five warmups, 25 searches and 240 full-library scroll steps per page.',
    dataset: 'night-library-v2:5000-songs-5000-favorites-5000-members', seed: 1795000000000,
    runs: []};
  const manifestPath = path.join(evidence, `runs-${manifest.startedAt.replace(/[:.]/g, '-')}.json`);
  for (let round = 1; round <= 2; round++) {
    const order = round === 1 ? [['before', baseline], ['after', current]] : [['after', current], ['before', baseline]];
    for (const [state, bundle] of order) {
      const label = `final-${state}-${round}`;
      const logPath = path.join(evidence, `${label}-${Date.now()}.log`);
      const fd = fs.openSync(logPath, 'w');
      const startedAt = new Date().toISOString();
      let result;
      console.log(`Final performance: ${label}`);
      try {
        result = spawnSync(process.execPath, [path.join(root, 'scripts', 'workspace.mjs'), 'benchmark', 'windows',
          `--bundle=${bundle}`, `--label=${label}`, `--evidence-dir=${evidence}`, '--verification-audio-output=null'],
          {cwd: root, stdio: ['ignore', fd, fd], timeout: 210000});
      } finally { fs.closeSync(fd); }
      const report = path.join(evidence, `windows-benchmark-${label}.json`);
      manifest.runs.push({round, state, label, bundle, startedAt, finishedAt: new Date().toISOString(), exitCode: result.status, report, log: logPath, processError: result.error?.message});
      fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
      if (result.error || result.status !== 0) throw result.error ?? new Error(`Performance failed; see ${logPath}`);
      const measurement = JSON.parse(fs.readFileSync(report, 'utf8'));
      const conditions = Object.fromEntries(['computer', 'operatingSystemVersion', 'dart', 'window', 'theme', 'devicePixelRatio', 'mode', 'method'].map(key => [key, measurement[key]]));
      if (measurement.dataset !== manifest.dataset || measurement.seed !== manifest.seed || measurement.theme !== 'paper-dark' ||
          measurement.window !== '1440x900' || measurement.mode !== 'Release' || !(measurement.devicePixelRatio > 0) ||
          measurement.measurements.some(page => !(page.rawFrameTimingUs?.length >= 240))) throw new Error(`Performance measurement conditions or raw frames are incomplete: ${report}`);
      if (manifest.measurementConditions && JSON.stringify(conditions) !== JSON.stringify(manifest.measurementConditions)) {
        throw new Error(`Performance environment changed between runs: ${report}`);
      }
      manifest.measurementConditions = conditions;
      fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
      console.log(JSON.stringify({label, pages: measurement.measurements.map(page => ({page: page.page, search: page.search, scroll: page.scrollResponse, build: page.frameBuild, raster: page.frameRaster}))}));
    }
  }
  manifest.finishedAt = new Date().toISOString();
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
  console.log(`Performance manifest: ${manifestPath}`);
}
