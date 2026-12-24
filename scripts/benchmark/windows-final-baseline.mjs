import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {root, paths, preparePaths} from '../workspace-paths.mjs';

preparePaths();
const directory = path.join(paths.artifacts, 'windows-final', 'baseline');
if (fs.existsSync(path.join(directory, 'manifest.json'))) throw new Error('Baseline already preserved');
fs.mkdirSync(directory, {recursive: true});
function git(cwd, args) {
  const result = spawnSync('git', args, {cwd, encoding: 'utf8'});
  if (result.status !== 0) throw new Error(result.stderr || `git ${args[0]} failed`);
  return result.stdout.trim();
}
const revision = git(root, ['rev-parse', 'HEAD']);
const status = git(root, ['status', '--porcelain']);
git(root, ['archive', '--format=zip', `--output=${path.join(directory, 'BiLiMusic-source.zip')}`, revision]);
git(root, ['bundle', 'create', path.join(directory, 'BiLiMusic-history.bundle'), '--all']);
fs.writeFileSync(path.join(directory, 'BiLiMusic-working.patch'), git(root, ['diff', '--binary', 'HEAD']));
fs.writeFileSync(path.join(directory, 'platform-working.patch'), git(paths.platform, ['diff', '--binary', 'HEAD']));
const fixed = JSON.parse(fs.readFileSync(path.join(root, 'vendor', 'manifest.json'), 'utf8'));
for (const entry of fixed.packages) {
  const source = path.join(paths.studio, entry.source);
  const destination = path.join(directory, 'public-source', entry.name);
  fs.mkdirSync(destination, {recursive: true});
  for (const name of ['lib', 'test', 'pubspec.yaml', 'pubspec.lock', 'README.md']) {
    if (fs.existsSync(path.join(source, name))) fs.cpSync(path.join(source, name), path.join(destination, name), {recursive: true});
  }
}
const previous = path.join(paths.artifacts, 'windows-batch5', 'Windows-x64-Release');
const current = path.join(paths.build, 'windows', 'x64', 'runner', 'Release');
for (const [source, name] of [[previous, 'batch5-Release'], [current, 'review-Release']]) {
  if (!fs.existsSync(path.join(source, 'bilimusic.exe'))) throw new Error(`Missing baseline Release: ${source}`);
  fs.cpSync(source, path.join(directory, name), {recursive: true});
}
const manifest = {
  preservedAt: new Date().toISOString(), revision, branch: git(root, ['branch', '--show-current']),
  productWorkingStatus: status, platformRevision: git(paths.platform, ['rev-parse', 'HEAD']),
  platformWorkingStatus: git(paths.platform, ['status', '--porcelain']), fixedPublicInputs: fixed,
  reviewedBuild: JSON.parse(fs.readFileSync(path.join(paths.build, 'build-manifest.json'), 'utf8')),
  previousBuild: JSON.parse(fs.readFileSync(path.join(paths.artifacts, 'windows-batch5', 'verification', 'build-manifest.json'), 'utf8')),
  note: 'Source history, existing working changes, fixed public sources and both actual Release directories preserved. Build timestamps establish provenance; no hashes or byte comparison performed.',
};
fs.writeFileSync(path.join(directory, 'manifest.json'), JSON.stringify(manifest, null, 2));
console.log(JSON.stringify({directory, revision, fixedPublicInputs: fixed.packages, reviewedBuild: manifest.reviewedBuild}, null, 2));
