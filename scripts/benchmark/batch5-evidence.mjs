import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

const rounded = number => Math.round(number * 1000) / 1000;
function stats(values) {
  const sorted = values.toSorted((a, b) => a - b);
  if (!sorted.length) return null;
  const middle = Math.floor(sorted.length / 2);
  return {
    samples: sorted.length,
    medianMs: rounded(sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2),
    p95Ms: rounded(sorted[Math.ceil(sorted.length * .95) - 1]), maxMs: rounded(sorted.at(-1)),
  };
}

export function collectBatch5Evidence() {
  preparePaths();
  const batch = path.join(paths.artifacts, 'windows-batch5');
  const read = relative => {
    const file = path.join(batch, relative);
    return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '')) : null;
  };
  const write = (relative, value) => fs.writeFileSync(path.join(batch, relative), JSON.stringify(value, null, 2));
  const commandNames = ['smoke', 'settings-check', 'youtube-check', 'playback-check', 'browse-check', 'library-check', 'ui-check', 'playback-benchmark', 'benchmark', 'recovery-check', 'stability-check'];
  const workflows = commandNames.map(command => {
    const relative = `verification/windows-${command}-latest.json`;
    const report = read(relative);
    return {
      command, status: report?.success === true ? 'passed' : report ? 'failed' : 'not verified',
      report: relative, phase: report?.phase, nativeExitCode: report?.nativeExitCode,
      executable: report?.executable,
      checks: report?.checks?.map(check => ({name: check.name, status: check.status, kind: check.kind, reason: check.reason})),
      screenshots: report?.screenshots?.length ?? 0,
      rawFrameTimingSamples: (report?.rawFrameTiming ?? report?.frameTiming ?? []).length,
      activeReadsAtEnd: report?.activeReadsAtEnd, activePreparationsAtEnd: report?.activePreparationsAtEnd,
    };
  });
  const verificationRuns = read('verification/verification-runs.json') ?? [];
  const latestCommands = Object.values(Object.fromEntries(verificationRuns.map(run => [run.command, run])));
  const packages = JSON.parse(fs.readFileSync(path.join(root, 'vendor', 'manifest.json'), 'utf8')).packages;
  const packageVerification = [
    {name: 'studio_music_sources', tests: 32, analyze: 'verification/public-music-sources-analyze.log', test: 'verification/public-music-sources-test.log'},
  ];
  const release = path.join(batch, 'Windows-x64-Release');
  const inventory = directory => fs.readdirSync(directory, {withFileTypes: true}).flatMap(entry => {
    const file = path.join(directory, entry.name);
    return entry.isDirectory() ? inventory(file) : [path.relative(release, file).replaceAll('\\', '/')];
  });
  const files = fs.existsSync(release) ? inventory(release).sort() : [];
  const forbidden = files.filter(file => /(?:\.sqlite(?:-(?:wal|shm))?|\.db|\.cookie|\.env)$|(?:^|\/)(?:cookies\.txt|credentials\.json)$/i.test(file));
  write('verification/release-inventory.json', {
    directory: release, files, fileCount: files.length,
    excludedPrivateRuntimeFiles: forbidden.length === 0, unexpectedPrivateFiles: forbidden,
    method: 'File inventory and declared runtime separation; no file, source or artifact hashes',
  });
  const performanceRows = [];
  for (const group of ['baseline', 'performance']) {
    const labels = group === 'baseline'
      ? ['batch2-same-session-1', 'batch4-same-session-1', 'batch2-same-session-2', 'batch4-same-session-2']
      : ['batch5-before-1', 'batch5-after-1', 'batch5-before-2', 'batch5-after-2'];
    for (const label of labels) {
      const reportPath = `${group}/windows-benchmark-${label}.json`;
      const report = read(reportPath);
      if (!report?.success) throw new Error(`Missing successful original performance evidence: ${reportPath}`);
      for (const measurement of report.measurements) {
        const frames = measurement.rawFrameTimingUs ?? [];
        performanceRows.push({
          label, page: measurement.page, report: reportPath,
          window: report.window, theme: report.theme ?? 'paper-dark: fixed by the original benchmark fixture',
          devicePixelRatio: report.devicePixelRatio ?? 'not emitted by the old Release',
          dataset: report.dataset, seed: report.seed, mode: report.mode,
          search: measurement.search, scroll: measurement.scrollResponse,
          build: measurement.frameBuild, raster: measurement.frameRaster,
          rawSearchSamples: measurement.rawSearchMs.length, rawScrollSamples: measurement.rawScrollMs.length,
          rawFrameTimingSamples: frames.length,
          vsyncToBuildStart: stats(frames.map(frame => (frame.buildStart - frame.vsyncStart) / 1000)),
          buildEndToRasterStart: stats(frames.map(frame => (frame.rasterStart - frame.buildFinish) / 1000)),
        });
      }
    }
  }
  const performance = {
    generatedAt: new Date().toISOString(), machine: 'ORANGE', rows: performanceRows,
    oldReleaseRuns: read('baseline/runs.json'),
    alternatingRuns: fs.readdirSync(path.join(batch, 'performance')).filter(file => /^runs-.*\.json$/.test(file)).sort().map(file => ({file: `performance/${file}`, ...read(`performance/${file}`)})),
    summaryQuantiles: 'Derived frame-stage summaries use the middle pair for even sample counts and ceil(n*0.95)-1 for P95. Original per-run measurements and all raw samples are retained.',
    conclusions: [
      'The second/fourth Release search medians are similar; fourth-batch playlist scrolling and build tails are slower in these same-session samples.',
      'The two before/after pairs do not support an overall fifth-batch speed improvement. Favorites build P95 rose by about 3 ms in both pairs.',
      'Callback-to-endOfFrame includes scheduling and display synchronization; it is not the same interval as FrameTiming build/raster.',
      'The old delivered Releases did not emit raw FrameTiming; their response arrays and reported frame statistics are preserved without reconstruction.',
      'No confirmed production-code cause for the older scrolling discrepancy was isolated. Two rounds on one machine do not establish causality.',
    ],
  };
  write('performance/comparison.json', performance);
  const stability = read('verification/windows-stability-check-latest.json');
  if (stability) {
    const events = stability.rawEvents ?? [];
    const continuous = events.filter(event => event.phase === 'continuous-playback');
    const memory = continuous.map(event => event.memory).filter(Boolean);
    const range = values => values.length ? {first: values[0], last: values.at(-1), min: Math.min(...values), max: Math.max(...values)} : null;
    const frames = stability.rawFrameTiming ?? [];
    write('gpu/stability-summary.json', {
      success: stability.success, report: 'verification/windows-stability-check-latest.json',
      coverCycles: stability.coverCycles, requestedMinutes: stability.continuousMinutesRequested,
      elapsedMs: stability.elapsedMs, continuousSamples: continuous.length,
      queueIdsObserved: [...new Set(continuous.map(event => event.queueId))],
      queueTransitionsObserved: continuous.slice(1).filter((event, index) => event.queueId !== continuous[index].queueId).length,
      everySamplePlaying: continuous.length > 0 && continuous.every(event => event.playing === true),
      workingSetBytes: range(memory.map(row => row.WorkingSet64)), privateBytes: range(memory.map(row => row.PrivateMemorySize64)),
      handles: range(memory.map(row => row.HandleCount)), rawFrameTimingSamples: frames.length,
      build: stats(frames.map(frame => frame.buildUs / 1000)), raster: stats(frames.map(frame => frame.rasterUs / 1000)),
      scope: stability.longRunScope, gpuRecovery: stability.gpuRecovery, actualHardwareReset: stability.actualHardwareReset,
    });
  }
  const codeDiff = spawnSync('git', ['diff', '71a523c', '20f15cc', '--', 'lib/ui/library_page.dart', 'lib/ui/widgets.dart'], {cwd: root, encoding: 'utf8'});
  if (codeDiff.status === 0) fs.writeFileSync(path.join(batch, 'performance', 'batch2-batch4-library-code.patch'), codeDiff.stdout);
  write('verification/final-evidence.json', {
    generatedAt: new Date().toISOString(), timezone: 'Asia/Hong_Kong',
    build: read('verification/build-manifest.json'), delivery: read('verification/delivery-manifest.json'), release, workflows, latestCommands,
    historicalFailedRuns: verificationRuns.filter(run => run.exitCode !== 0),
    fixedPublicInputs: packages, publicVerification: packageVerification,
    performance: 'performance/comparison.json', comparisons: 'comparison/comparison-manifest.json',
    review: {documentation: read('verification/documentation-review.json'), visual: read('verification/visual-review.json')},
    youtubeHistory: {earlierPassed: 'live/passed-20261122-0912/youtube-check.json', finalMixedPrefixFailure: 'live/final-release-mixed-prefix-20261122-1024/youtube-check.json'},
    deviceEvidence: 'verification/windows-devices.json', processAudioOutput: 'verification/audio-output.json',
    catalogueDiagnostic: {status: read('verification/catalogue-probe.json')?.success === true ? 'default GET passed in the diagnostic' : 'default GET failed in the diagnostic', report: 'verification/catalogue-probe.json', nativeUi: 'verification/windows-ui-check-latest.json'},
    gpuContextLost: {status: 'reproduced; in-process recovery remains unresolved', evidence: 'gpu/batch5-first-start-0655/settings-failed.log', reopenedOldData: 'gpu/batch4-failed-data-reopen.json', reopenedCurrentData: 'gpu/batch5-data-reopen/windows-recovery-check-latest.json'},
    boundedStabilitySummary: 'gpu/stability-summary.json',
    realAccount: {status: 'human login, real read/write and exact remote-write approval pending', preparation: 'account-review/manifest.json'},
    carriedLimitations: ['Third-batch Windows AXTree/screen-reader issue', 'Fourth-batch actual spectrum sampling unavailable', 'Physical speaker/headphone and hardware media key checks', 'Natural remote CDN expiry', 'Sleep/resume and runs beyond the bounded stability test'],
    releaseInventory: 'verification/release-inventory.json', noHashesPerformed: true,
  });
  console.log(JSON.stringify({
    evidence: path.join(batch, 'verification', 'final-evidence.json'),
    performance: path.join(batch, 'performance', 'comparison.json'),
    workflows: workflows.map(({command, status}) => ({command, status})),
    releaseFiles: files.length, unexpectedPrivateFiles: forbidden,
  }, null, 2));
}
