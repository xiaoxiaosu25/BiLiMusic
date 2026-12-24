export const benchmarkDataset = 'night-library-v2:5000-songs-5000-favorites-5000-members';
const benchmarkSeed = 1795000000000;

const nonNegativeNumber = value => typeof value === 'number' && Number.isFinite(value) && value >= 0;

function distribution(value, samples) {
  return value && Number.isSafeInteger(value.samples) && value.samples > 0 &&
    (samples === undefined || value.samples === samples) &&
    ['medianMs', 'p95Ms', 'maxMs'].every(key => nonNegativeNumber(value[key])) &&
    value.medianMs <= value.p95Ms && value.p95Ms <= value.maxMs;
}

function rawSamples(value, samples) {
  return Array.isArray(value) && value.length === samples && value.every(nonNegativeNumber);
}

export function benchmarkReportError(report, label) {
  if (report?.label !== label) {
    return `The bundle did not produce the requested library benchmark label (${label}); rebuild Windows Release`;
  }
  if (report.dataset !== benchmarkDataset || report.seed !== benchmarkSeed) {
    return 'The library benchmark report does not use the expected 5,000-song dataset';
  }
  if (report.platform !== 'windows' || report.mode !== 'Release') {
    return 'The library benchmark report is not from a Windows Release run';
  }
  const measurements = report.measurements;
  if (!Array.isArray(measurements) || measurements.length !== 2) {
    return 'The library benchmark report is missing playlist/favorites measurements; rebuild Windows Release';
  }
  for (const page of ['playlist', 'favorites']) {
    const measurement = measurements.find(value => value?.page === page);
    if (!measurement || !nonNegativeNumber(measurement.listExtent) || measurement.listExtent <= 100000 ||
        !nonNegativeNumber(measurement.viewport) || measurement.viewport === 0 ||
        !distribution(measurement.search, 25) || !distribution(measurement.scrollResponse, 240) ||
        !distribution(measurement.frameBuild) || !distribution(measurement.frameRaster) ||
        !rawSamples(measurement.rawSearchMs, 25) || !rawSamples(measurement.rawScrollMs, 240)) {
      return `The library benchmark report has incomplete or invalid ${page} measurements`;
    }
  }
  return null;
}
