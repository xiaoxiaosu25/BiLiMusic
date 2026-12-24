const stages = ['selection', 'search', 'match', 'metadata', 'tracks', 'address', 'prefix', 'open', 'progress'];

export function smokeReportError(report) {
  const pcm = report.checks?.find(row => row.name === 'native-pcm-decode-pause-seek-natural-next-sleep');
  const remote = report.checks?.find(row => row.name === 'anonymous-bilibili-metadata-cdn-and-native-playback');
  if (report.credentialVault !== 'isolated-memory' || !report.hardwareAudioOutput?.startsWith('not verified') ||
      pcm?.status !== 'passed' || !(pcm.progressMsBeforePause >= 500) ||
      remote?.sample !== 'BV1k3411f7mX' || remote.account !== 'anonymous') return 'Missing isolated PCM or anonymous sample';
  for (const trial of [remote, ...report.checks.filter(row => row.name === 'anonymous-control')]) {
    const trace = trial.startup;
    if (!trace?.id || !(trace.totalMs >= 0)) return 'Missing startup trace';
    let failed = false;
    for (const key of stages) {
      const step = trace.steps?.[key];
      if (!step || !(step.elapsedUs >= 0) || !(step.requests >= 0) || !step.cache) return 'Missing startup stage ' + key;
      if (failed || ['search','match'].includes(key)) {
        if (step.status !== 'notReached' || step.attempts !== 0) return 'Unexpected startup stage ' + key;
      } else {
        if (!(step.attempts > 0)) return 'Missing attempts';
        if (step.status === 'failed' || step.status === 'cancelled') {
          if (!step.kind) return 'Missing failure class';
          failed = true;
        } else if (step.status !== 'passed') return 'Incomplete startup stage ' + key;
      }
    }
    if (trial.status !== 'passed' && trial.status !== 'failed' ||
        trial.status === 'failed' && report.success) return 'Contradictory result';
    if (trial.status === 'passed' && (failed || !(trace.parts > 0 && trace.tracks > 0 && trace.prefixBytes >= 1024) ||
        ![200,206].includes(trace.steps.prefix.http) || !(trace.firstPositivePositionMs > 0 &&
        trace.firstPositivePositionMs >= trace.commitMs && trace.firstPositivePositionMs <= trace.totalMs &&
        trial.playedPositionMs >= 500 && trial.decodedDurationMs > 1000))) return 'Insufficient remote decoding evidence';
  }
  return null;
}
