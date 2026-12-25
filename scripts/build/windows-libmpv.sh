#!/usr/bin/env bash
set -euo pipefail

work="$1"
output="$2"
target=x86_64-w64-mingw32
prefix="$work/prefix"
mpv_version=0.36.0
ffmpeg_version=6.1.4
patch_revision=4286f5557bdccc0747030e3c376ce5cd160a96a0

mkdir -p "$work" "$output"
cd "$work"
curl -fsSL --retry 3 \
  "https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz" \
  -o "ffmpeg-$ffmpeg_version.tar.xz"
curl -fsSL --retry 3 \
  "https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v$mpv_version" \
  -o "mpv-$mpv_version.tar.gz"
curl -fsSL --retry 3 \
  "https://raw.githubusercontent.com/media-kit/libmpv-darwin-build/$patch_revision/patches/mpv-remove-libass.patch" \
  -o mpv-remove-libass.patch
tar -xf "ffmpeg-$ffmpeg_version.tar.xz"
tar -xf "mpv-$mpv_version.tar.gz"
patch -d "mpv-$mpv_version" -p1 < mpv-remove-libass.patch

(
  cd "ffmpeg-$ffmpeg_version"
  ./configure --prefix="$prefix" --target-os=mingw32 --arch=x86_64 \
    --cross-prefix="$target-" --cc="$target-gcc-posix" \
    --enable-cross-compile --disable-autodetect --enable-schannel \
    --enable-static --disable-shared --enable-version3 --disable-gpl --disable-nonfree \
    --disable-programs --disable-doc --disable-debug --disable-avdevice --disable-postproc \
    --disable-x86asm --disable-decoder=h264
  make -j "$(nproc)"
  make install
)

cat > "$work/windows-cross.ini" <<EOF
[binaries]
c = '$target-gcc-posix'
ar = '$target-ar'
strip = '$target-strip'
windres = '$target-windres'
pkg-config = 'pkg-config'

[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'

[properties]
needs_exe_wrapper = true
pkg_config_libdir = '$prefix/lib/pkgconfig'

[built-in options]
c_link_args = ['-static', '-static-libgcc']
EOF

meson setup "$work/build" "$work/mpv-$mpv_version" \
  --cross-file "$work/windows-cross.ini" --buildtype=release \
  --auto-features=disabled --prefer-static \
  -Dlibmpv=true -Dcplayer=false -Dgpl=false -Dgl=disabled -Dlua=disabled \
  -Dstdatomic=enabled -Dwin32-internal-pthreads=enabled -Dwasapi=enabled
meson compile -C "$work/build"
test -s "$work/build/libmpv-2.dll"
"$target-strip" --strip-unneeded "$work/build/libmpv-2.dll"
"$target-objdump" -p "$work/build/libmpv-2.dll" > "$output/pe-imports.txt"
cp "$work/build/libmpv-2.dll" "$output/"
cp "$work/mpv-$mpv_version/LICENSE.LGPL" "$output/mpv-LGPL.txt"
cp "$work/ffmpeg-$ffmpeg_version/COPYING.LGPLv3" "$output/FFmpeg-LGPLv3.txt"
cp "$work/windows-cross.ini" "$output/"
tar -czf "$output/libmpv-corresponding-source.tar.gz" \
  "ffmpeg-$ffmpeg_version.tar.xz" "mpv-$mpv_version.tar.gz" mpv-remove-libass.patch
printf 'mpv %s (media-kit audio patch %s)\nFFmpeg %s (LGPLv3, Schannel)\n' \
  "$mpv_version" "$patch_revision" "$ffmpeg_version" > "$output/build-details.txt"
"$target-gcc-posix" --version >> "$output/build-details.txt"
