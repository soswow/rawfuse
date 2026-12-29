#!/bin/bash
# Builds the libraries of the Mac app that is given to others: dependencies.sh PREFIX
#
# Homebrew's OpenImageIO and Ceres bring in ffmpeg, x264, x265 and SuiteSparse. The app uses none
# of them, and their GPL would then apply to the whole download. These builds leave them out.
# The other libraries come from Homebrew:
#   brew install cmake ninja pkgconf libraw openexr opencolorio libtiff jpeg-turbo libpng fmt robin-map nlohmann-json
set -euo pipefail

mkdir -p "$1"
prefix=$(cd "$1" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
work="$prefix/work"
brew=$(brew --prefix)
jobs=${JOBS:-$(sysctl -n hw.ncpu)}
rawtoaces=$(sed -n 's/^ *RAWTOACES_COMMIT: //p' "$root/.github/workflows/ci.yml")

# A commit names its exact content, unlike a tag or an archive.
fetch() {  # NAME REPOSITORY COMMIT
    [ -d "$work/$1" ] || git init -q "$work/$1"
    git -C "$work/$1" fetch -q --depth 1 "$2" "$3"
    git -C "$work/$1" checkout -q --force FETCH_HEAD
    mkdir -p "$prefix/licenses/$1"
    cp "$work/$1"/{LICENSE,COPYING.MPL2,THIRD-PARTY}* "$prefix/licenses/$1/" 2>/dev/null || [ -n "$(ls "$prefix/licenses/$1")" ]
}

build() {  # NAME JOBS OPTIONS...
    local name=$1 jobs=$2
    shift 2
    cmake -S "$work/$name" -B "$work/$name-build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_PREFIX_PATH="$prefix;$brew" "$@"
    cmake --build "$work/$name-build" --parallel "$jobs"
    cmake --install "$work/$name-build" >/dev/null
}

fetch openimageio https://github.com/AcademySoftwareFoundation/OpenImageIO.git 3b65ccf4fcc1290e0c7d4088a1999491f2408fa5  # 3.2.3.0
fetch ceres-solver https://github.com/ceres-solver/ceres-solver.git 85331393dc0dff09f6fb9903ab0c4bfa3e134b01  # 2.2.0
fetch eigen https://gitlab.com/libeigen/eigen.git 3147391d946bb4b6c68edd901f2add6ac1f31f8c  # 3.4.0; Ceres 2.2.0 does not know 5
fetch rawtoaces https://github.com/AcademySoftwareFoundation/rawtoaces.git "$rawtoaces"

build eigen "$jobs" -DBUILD_TESTING=OFF -DEIGEN_BUILD_DOC=OFF -DEIGEN_BUILD_PKGCONFIG=OFF -DCMAKE_Fortran_COMPILER=NOTFOUND

# rawtoaces needs the reader for raw photos, so LibRaw stays.
without=()
for package in FFmpeg GIF Libheif WebP JXL OpenCV TBB Ptex OpenVDB DCMTK Freetype OpenJPEG openjph libuhdr R3DSDK Nuke; do
    without+=("-DUSE_$package=OFF")
done
build openimageio "$jobs" "${without[@]}" -DUSE_PYTHON=OFF -DOIIO_BUILD_TOOLS=OFF -DOIIO_BUILD_TESTS=OFF \
    -DBUILD_DOCS=OFF -DINSTALL_DOCS=OFF -DINSTALL_FONTS=OFF > "$work/openimageio.log" 2>&1 &
openimageio=$!
build ceres-solver "$jobs" -DMINIGLOG=ON -DGFLAGS=OFF -DSUITESPARSE=OFF -DACCELERATESPARSE=OFF -DLAPACK=OFF -DEIGENMETIS=OFF \
    -DUSE_CUDA=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF -DBUILD_BENCHMARKS=OFF -DPROVIDE_UNINSTALL_TARGET=OFF
wait $openimageio || { tail -50 "$work/openimageio.log"; exit 1; }

# rawtoaces looks in Homebrew's folder first, which may have another Ceres and glog.
build rawtoaces "$jobs" -DCMAKE_CXX_FLAGS="-iquote $prefix/include -iquote $prefix/include/ceres/internal/miniglog \
        --system-header-prefix=ceres/ --system-header-prefix=glog/" \
    -DRTA_BUILD_PYTHON_BINDINGS=OFF -DRTA_BUILD_TESTS=OFF -DRTA_ENABLE_LENSFUN=OFF -DRTA_INSTALL_DATABASE=ON
