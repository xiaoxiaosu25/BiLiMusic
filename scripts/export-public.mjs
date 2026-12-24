import fs from 'node:fs';
import path from 'node:path';
import {root, paths} from './workspace-paths.mjs';

const packages = {studio_music_sources: 'music-sources', studio_lyrics: 'lyrics', studio_player: 'player'};
const refresh = process.argv.includes('--refresh');
const selected = process.argv.find(value => value.startsWith('--package='))?.slice(10);
const matchOnly = process.argv.includes('--song-match-only');
const bilibiliOnly = process.argv.includes('--bilibili-only');
if (matchOnly && (!refresh || selected !== 'studio_music_sources')) {
  throw new Error('Use --refresh --package=studio_music_sources for a matching-only update');
}
if (bilibiliOnly && (!refresh || selected !== 'studio_music_sources' || matchOnly)) {
  throw new Error('Use --refresh --package=studio_music_sources --bilibili-only for the Bilibili update');
}
if (selected && !Object.hasOwn(packages, selected)) throw new Error('Unknown public package');
const manifest = selected && fs.existsSync(path.join(root, 'vendor', 'manifest.json'))
  ? JSON.parse(fs.readFileSync(path.join(root, 'vendor', 'manifest.json'), 'utf8'))
  : {format: 'studio-dart-inputs', version: 1, exportedAt: new Date().toISOString(), packages: []};
manifest.exportedAt = new Date().toISOString();
for (const [name, capability] of Object.entries(packages)) {
  if (selected && name !== selected) continue;
  const source = path.join(paths.platform, 'packages', 'audio-video', capability, 'dart');
  const destination = path.join(root, 'vendor', name);
  if (!fs.existsSync(path.join(source, 'pubspec.yaml'))) throw new Error(`Verified public package missing: ${source}`);
  if (fs.existsSync(destination) && !refresh) throw new Error(`${name} already fixed; use --refresh for an explicit input update`);
  const version = /^version:\s*(\S+)/m.exec(fs.readFileSync(path.join(source, 'pubspec.yaml'), 'utf8'))?.[1];
  if (!version) throw new Error(`Package version missing: ${name}`);
  fs.mkdirSync(destination, {recursive: true});
  const previous = manifest.packages.find(entry => entry.name === name);
  if (matchOnly) {
    // The fixed 0.4.8 already contains consumer fixes to gRPC and external
    // playlists. Do not replace those modules with the earlier platform copies.
    const leaf = 'lib/src/song_match.dart';
    const base = /^version:\s*(\S+)/m.exec(fs.readFileSync(path.join(destination, 'pubspec.yaml'), 'utf8'))?.[1];
    if (!['0.4.8', '0.4.9'].includes(base) || version !== '0.4.9' ||
        !fs.existsSync(path.join(destination, leaf))) {
      throw new Error('Matching-only update requires the fixed 0.4.8 base and 0.4.9 public rules');
    }
    fs.copyFileSync(path.join(source, leaf), path.join(destination, leaf));
  } else if (bilibiliOnly) {
    const leaf = 'lib/src/bilibili.dart';
    if (!['0.4.9', '0.4.10'].includes(previous?.version) || version !== '0.4.10' ||
        previous?.base !== '0.4.8' || !previous.modules?.includes('lib/src/song_match.dart') ||
        !fs.existsSync(path.join(destination, leaf))) {
      throw new Error('Bilibili-only update requires the recorded 0.4.9 base and 0.4.10 platform source');
    }
    fs.copyFileSync(path.join(source, leaf), path.join(destination, leaf));
  } else {
    fs.cpSync(path.join(source, 'lib'), path.join(destination, 'lib'), {recursive: true, force: true});
  }
  for (const file of ['pubspec.yaml', 'README.md']) fs.copyFileSync(path.join(source, file), path.join(destination, file));
  manifest.packages = manifest.packages.filter(entry => entry.name !== name);
  manifest.packages.push({name, version, source: `platform/packages/audio-video/${capability}/dart`, input: `vendor/${name}`,
    ...(matchOnly ? {base: '0.4.8', modules: ['lib/src/song_match.dart']} : {}),
    ...(bilibiliOnly ? {base: previous.base, modules: [...new Set([...previous.modules, 'lib/src/bilibili.dart'])]} : {})});
}
fs.writeFileSync(path.join(root, 'vendor', 'manifest.json'), JSON.stringify(manifest, null, 2));
console.log(JSON.stringify(manifest, null, 2));
