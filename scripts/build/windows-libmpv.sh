#!/usr/bin/env bash
set -euo pipefail

work="$1"
output="$2"
target=x86_64-w64-mingw32
prefix="$work/prefix"
mpv_version=0.36.0
ffmpeg_version=6.1.4
freetype_version=2.13.3
fribidi_version=1.0.16
harfbuzz_version=10.4.0
libass_version=0.17.4

mkdir -p "$work" "$output"
cd "$work"
curl -fsSL --retry 3 \
  "https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz" \
  -o "ffmpeg-$ffmpeg_version.tar.xz"
curl -fsSL --retry 3 \
  "https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v$mpv_version" \
  -o "mpv-$mpv_version.tar.gz"
download_source() {
  local project="$1" tag="$2" archive="$3"
  curl -fsSL --retry 3 "https://codeload.github.com/$project/tar.gz/refs/tags/$tag" \
    -o "$archive.tar.gz"
  tar -xf "$archive.tar.gz"
}

download_source freetype/freetype "VER-${freetype_version//./-}" "freetype-$freetype_version"
download_source fribidi/fribidi "v$fribidi_version" "fribidi-$fribidi_version"
download_source harfbuzz/harfbuzz "$harfbuzz_version" "harfbuzz-$harfbuzz_version"
download_source libass/libass "$libass_version" "libass-$libass_version"
tar -xf "ffmpeg-$ffmpeg_version.tar.xz"
tar -xf "mpv-$mpv_version.tar.gz"

cat > "$work/windows-cross.ini" <<EOF
[binaries]
c = '$target-gcc-posix'
cpp = '$target-g++-posix'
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
cpp_link_args = ['-static', '-static-libgcc']
EOF

install_static_dependency() {
  local source="$1"
  shift
  meson setup "$work/build-$source" "$work/$source" \
    --cross-file "$work/windows-cross.ini" --buildtype=release \
    --prefix="$prefix" --libdir=lib --default-library=static \
    --auto-features=disabled --prefer-static --wrap-mode=nodownload "$@"
  meson compile -C "$work/build-$source"
  meson install -C "$work/build-$source" --no-rebuild
}

install_static_dependency "freetype-VER-${freetype_version//./-}" -Dzlib=none
install_static_dependency "fribidi-$fribidi_version" -Ddocs=false -Dbin=false -Dtests=false
install_static_dependency "harfbuzz-$harfbuzz_version" -Dtests=disabled -Dutilities=disabled -Dfreetype=enabled
install_static_dependency "libass-$libass_version" -Drequire-system-font-provider=false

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
  "ffmpeg-$ffmpeg_version.tar.xz" "mpv-$mpv_version.tar.gz" \
  "freetype-$freetype_version.tar.gz" "fribidi-$fribidi_version.tar.gz" \
  "harfbuzz-$harfbuzz_version.tar.gz" "libass-$libass_version.tar.gz"
printf 'mpv %s\nFFmpeg %s (LGPLv3, Schannel)\nFreeType %s\nFriBidi %s\nHarfBuzz %s\nlibass %s\n' \
  "$mpv_version" "$ffmpeg_version" "$freetype_version" "$fribidi_version" \
  "$harfbuzz_version" "$libass_version" > "$output/build-details.txt"
"$target-gcc-posix" --version >> "$output/build-details.txt"
