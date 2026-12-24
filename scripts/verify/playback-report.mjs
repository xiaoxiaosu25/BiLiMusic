export function playbackReportError(report, command, label = 'after') {
  if (report.platform !== 'windows' || report.success !== true || report.uiErrors?.length) return 'Playback verification did not pass on Windows';
  if (command === 'playback-check') {
    const names = ['queue-occurrences-and-groups', 'long-playlist-native-window', 'background-media-state', 'quality-native-transitions', 'sleep-natural-and-manual-events', 'lyrics-picker-import-calibration', 'native-lyrics-window', 'playback-presentation-and-comparisons', 'render-errors'];
    if (report.phase !== 'playback-ui' || report.fixture !== 'windows-playback-v1' || names.some(name => !report.checks?.some(check => check.name === name && check.status === 'passed')) || report.activeReadsAtEnd !== 0 || report.activePreparationsAtEnd !== 0) return 'Incomplete isolated playback workflow; rebuild the Windows Release';
  } else {
    if (report.phase !== 'playback-benchmark' || report.fixture !== 'playback-lyrics-v1' || report.label !== label) return 'Playback benchmark label or fixture does not match';
    for (const [key, count] of [['calibrationResponse', 25], ['nativeReplacementResponse', 12]]) {
      const values = report[key];
      if (values?.samples !== count || ['medianMs', 'p95Ms', 'maxMs'].some(key => !Number.isFinite(values[key]) || values[key] < 0)) return 'Incomplete playback timing measurement';
    }
    if (report.positionErrorMs?.length !== 15 || report.positionErrorMs.some(value => value !== 0) || !Number.isInteger(report.appNotificationsFor25CalibrationUpdates)) return 'Playback benchmark did not preserve position or record notification counts';
  }
  return null;
}
