#!/usr/bin/env bash
set -euo pipefail

# Unified native static FFmpeg 9.1 + dav1d 1.5.5 + SVT-AV1 4.3.0 + zlib 1.4 build script.
# Working & artifact root: <script_dir>/build/
#   - downloads/  : Verified dependency source archives + .sha256 sidecars (retained on --clean)
#   - work/<abi>/ : Extracted sources, out-of-tree build files, and per-step logs
#   - output/<abi>: Final static libraries (lib/*.a) & headers (include/)
#
# License posture: LGPL-2.1+/3.0 FFmpeg (--enable-version3, NO --enable-gpl, NO --enable-nonfree)
#                  + BSD-3-Clause Clear SVT-AV1 + BSD-2-Clause dav1d + Zlib.
# No CLI executables (--disable-programs) and no docs (--disable-doc) are produced.

SCRIPT_START_EPOCH="$(date +%s)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_ROOT="${SCRIPT_DIR}/build"
DOWNLOAD_DIR="${BUILD_ROOT}/downloads"
WORK_BASE="${BUILD_ROOT}/work"
OUTPUT_BASE="${BUILD_ROOT}/output"
PREBUILT_BASE="${ROOT_DIR}/packages/aurampv_ffmpeg/prebuilt"

# Default latest stable versions & verified upstream SHA-256 checksums
DEFAULT_ZLIB_VERSION="1.4"
DEFAULT_ZLIB_SHA256="02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584"

DEFAULT_DAV1D_VERSION="1.5.5"
DEFAULT_DAV1D_SHA256="76ad07ab121d68407b64a6f50f540c90ca0b066d178bdc9adbea14acf4ce25a9"

DEFAULT_SVT_AV1_VERSION="4.3.0"
DEFAULT_SVT_AV1_SHA256="95ce8fc2381ba707e65ac8b9b2e165915bfbe9cd4d2f7b0f58d64ce31bd98f6d"

DEFAULT_FFMPEG_VERSION="9.1"
DEFAULT_FFMPEG_SHA256="a7a5c7219a9232e2017f7584922b50e96c1d6d7b55737184f94e394a229d13c7"

ZLIB_VERSION="${ZLIB_VERSION:-${DEFAULT_ZLIB_VERSION}}"
DAV1D_VERSION="${DAV1D_VERSION:-${DEFAULT_DAV1D_VERSION}}"
SVT_AV1_VERSION="${SVT_AV1_VERSION:-${DEFAULT_SVT_AV1_VERSION}}"
FFMPEG_VERSION="${FFMPEG_VERSION:-${DEFAULT_FFMPEG_VERSION}}"

API_LEVEL="${ANDROID_API_LEVEL:-21}"
ANDROID_ABIS="${ABIS:-arm64-v8a x86_64}"
JOBS="${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

BUILD_LINUX=0
BUILD_ANDROID=0
TARGET_SUMMARY=""
OPT_CLEAN=0
OPT_CONTINUE=0
OPT_QUIET=0

# Script's own messages ALWAYS print (unaffected by --quiet)
log_info() {
  printf '%s\n' "$*"
}

log_warn() {
  printf '[WARN] %s\n' "$*" >&2
}

log_error() {
  printf '[ERROR] %s\n' "$*" >&2
}

print_help() {
  cat <<EOF
AuraMPV 静态 FFmpeg 统一编译脚本 (Native Host Build)

用法:
  $(basename "$0") <TARGET...> [OPTIONS]

构建目标 (TARGET，必选，可指定一个或多个):
  linux       构建 Linux x86_64 静态库
  android     构建 Android 静态库 (ABI: ${ANDROID_ABIS}, NDK API ${API_LEVEL}+)
  all         构建 Linux x86_64 与 Android 全目标静态库

常用选项 (OPTIONS):
  --clean     编译前先清理工作目录与构建产物 (包含依赖的 .a 静态库)，
              但保留 downloads/ 下已下载的依赖压缩包与 .sha256 校验文件。
  --continue  继续上一次的编译，不清理编译中间目录与已生成的 .a 文件，
              适用于编译失败后修改脚本并快速恢复编译。
              [默认行为] 若未传入 --continue，脚本会自动启用 --clean 从头干净编译。
  --quiet, -q 静默第三方的下载进度与编译细节输出 (configure/cmake/meson/ninja/make)，
              将其保存至日志文件；脚本自身的状态提示、清理说明与复制提醒不受影响。
  --help, -h  显示本帮助信息并退出。

默认版本组合:
  - FFmpeg  : ${DEFAULT_FFMPEG_VERSION} (LGPL-2.1+/3.0, --enable-version3, 无 GPL/nonfree/programs/doc)
  - SVT-AV1 : ${DEFAULT_SVT_AV1_VERSION} (BSD-3-Clause Clear)
  - dav1d   : ${DEFAULT_DAV1D_VERSION} (BSD-2-Clause)
  - zlib    : ${DEFAULT_ZLIB_VERSION} (Zlib License)

工作与产物目录 (位于脚本同目录 build/ 下):
  - 下载缓存与 SHA-256 : ${DOWNLOAD_DIR}
  - 中间编译目录与日志 : ${WORK_BASE}/<abi>
  - 最终静态库产物输出 : ${OUTPUT_BASE}/<abi>/{include,lib}

环境变量:
  ANDROID_NDK_HOME / ANDROID_NDK_ROOT  Android NDK r25+ 路径 (构建 android 时必需)
  ANDROID_API_LEVEL                    Android 最低 API 级别 (默认: 21)
  ABIS                                 Android 目标 ABI 列表 (默认: "arm64-v8a x86_64")
  JOBS                                 并行编译线程数 (默认: ${JOBS})
  FFMPEG_VERSION / SVT_AV1_VERSION / DAV1D_VERSION / ZLIB_VERSION  覆盖依赖版本

示例:
  ./scripts/build_ffmpeg.sh linux
  ./scripts/build_ffmpeg.sh android --quiet
  ./scripts/build_ffmpeg.sh linux android
  ./scripts/build_ffmpeg.sh all --continue
  ./scripts/build_ffmpeg.sh linux --clean --quiet
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    linux)
      BUILD_LINUX=1
      shift
      ;;
    android)
      BUILD_ANDROID=1
      shift
      ;;
    all)
      BUILD_LINUX=1
      BUILD_ANDROID=1
      shift
      ;;
    --clean)
      OPT_CLEAN=1
      shift
      ;;
    --continue)
      OPT_CONTINUE=1
      shift
      ;;
    --quiet|-q)
      OPT_QUIET=1
      shift
      ;;
    --help|-h)
      print_help
      exit 0
      ;;
    *)
      log_error "未知参数: '$1'"
      log_info "请运行 $(basename "$0") --help 查看支持的选项。"
      exit 1
      ;;
  esac
done

if [ "${BUILD_LINUX}" -eq 0 ] && [ "${BUILD_ANDROID}" -eq 0 ]; then
  log_error "未指定构建平台！执行时必须指定一个或多个构建平台（linux、android 或 all）。"
  log_info "示例:"
  log_info "  $(basename "$0") linux"
  log_info "  $(basename "$0") android"
  log_info "  $(basename "$0") linux android"
  log_info "  $(basename "$0") all"
  log_info "请运行 $(basename "$0") --help 查看完整参数说明。"
  exit 1
fi

if [ "${OPT_CLEAN}" -eq 1 ] && [ "${OPT_CONTINUE}" -eq 1 ]; then
  log_error "--clean 与 --continue 不能同时使用。"
  exit 1
fi

# Default rule: if --continue is NOT specified, automatically enable --clean.
AUTO_CLEAN_APPLIED=0
if [ "${OPT_CONTINUE}" -eq 0 ]; then
  if [ "${OPT_CLEAN}" -eq 0 ]; then
    AUTO_CLEAN_APPLIED=1
  fi
  OPT_CLEAN=1
fi

compute_sha256() {
  local file_path="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${file_path}" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${file_path}" | awk '{print $1}'
  else
    log_error "未找到 sha256sum 或 shasum 工具，无法校验依赖压缩包。"
    exit 1
  fi
}

verify_tools() {
  local missing=()
  for tool in "$@"; do
    if ! command -v "${tool}" >/dev/null 2>&1; then
      missing+=("${tool}")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    log_error "缺少必要构建工具: ${missing[*]}"
    exit 1
  fi
}

run_step() {
  local abi_key="$1"
  local step_name="$2"
  shift 2
  local log_dir="${WORK_BASE}/${abi_key}/logs"
  local log_file="${log_dir}/${step_name}.log"
  mkdir -p "${log_dir}"

  if [ "${OPT_QUIET}" -eq 1 ]; then
    if ! "$@" >"${log_file}" 2>&1; then
      log_error "[${abi_key}] 步骤 '${step_name}' 执行失败！详细日志: ${log_file}"
      log_error "----- ${step_name} 最后 40 行日志 -----"
      tail -n 40 "${log_file}" >&2 || true
      log_error "---------------------------------------"
      exit 1
    fi
  else
    if ! "$@" 2>&1 | tee "${log_file}"; then
      log_error "[${abi_key}] 步骤 '${step_name}' 执行失败！完整日志已保存至: ${log_file}"
      exit 1
    fi
  fi
}

# Verify SHA-256 against expected/recorded hash; skip download on cache hit.
declare -A ARCHIVE_SHA256_MAP=()

ensure_download() {
  local pkg_key="$1"
  local archive_name="$2"
  local url="$3"
  local pinned_sha="$4"

  mkdir -p "${DOWNLOAD_DIR}"
  local archive="${DOWNLOAD_DIR}/${archive_name}"
  local sha_file="${archive}.sha256"
  local expected_sha="${pinned_sha}"

  # Allow reusing recorded .sha256 when the user overrides package versions via env vars
  if [ -z "${expected_sha}" ] && [ -f "${sha_file}" ]; then
    expected_sha="$(awk 'NF>=1 {print $1; exit}' "${sha_file}")"
  fi

  if [ -f "${archive}" ]; then
    local local_sha
    local_sha="$(compute_sha256 "${archive}")"
    if [ -n "${expected_sha}" ] && [ "${local_sha}" = "${expected_sha}" ]; then
      if [ ! -f "${sha_file}" ] || [ "$(awk 'NF>=1 {print $1; exit}' "${sha_file}")" != "${local_sha}" ]; then
        printf '%s  %s\n' "${local_sha}" "${archive_name}" > "${sha_file}"
      fi
      log_info "[CACHE HIT] ${archive_name} SHA-256 校验通过 (${local_sha:0:12}...)，跳过下载。"
      ARCHIVE_SHA256_MAP["${pkg_key}"]="${local_sha}"
      return 0
    elif [ -n "${expected_sha}" ]; then
      log_warn "${archive_name} 本地文件 SHA-256 不匹配（期望 ${expected_sha:0:12}...，实际 ${local_sha:0:12}...），将重新下载。"
      rm -f "${archive}"
    else
      log_warn "${archive_name} 存在但缺少可用的 .sha256 校验记录，将重新下载并记录 SHA-256。"
      rm -f "${archive}"
    fi
  fi

  log_info "[DOWNLOAD] 正在下载 ${archive_name} <- ${url}"
  local tmp_archive="${archive}.part"
  rm -f "${tmp_archive}"
  local curl_flags=(-fL --retry 3 --retry-delay 2)
  if [ "${OPT_QUIET}" -eq 1 ]; then
    curl_flags+=(-sS)
  else
    curl_flags+=(-#)
  fi
  if ! curl "${curl_flags[@]}" "${url}" -o "${tmp_archive}"; then
    rm -f "${tmp_archive}"
    log_error "下载失败: ${url}"
    exit 1
  fi

  local downloaded_sha
  downloaded_sha="$(compute_sha256 "${tmp_archive}")"
  if [ -n "${pinned_sha}" ] && [ "${downloaded_sha}" != "${pinned_sha}" ]; then
    rm -f "${tmp_archive}"
    log_error "${archive_name} 下载后 SHA-256 校验失败！期望: ${pinned_sha}，实际: ${downloaded_sha}"
    exit 1
  fi

  mv -f "${tmp_archive}" "${archive}"
  printf '%s  %s\n' "${downloaded_sha}" "${archive_name}" > "${sha_file}"
  ARCHIVE_SHA256_MAP["${pkg_key}"]="${downloaded_sha}"
  log_info "[SHA-256] ${archive_name} 校验通过并已记录: ${downloaded_sha}"
}

extract_source() {
  local abi_key="$1"
  local pkg_key="$2"
  local archive_name="$3"
  local dir_name="$4"

  local src_root="${WORK_BASE}/${abi_key}/src"
  local target_dir="${src_root}/${dir_name}"
  local sentinel="${target_dir}/.aurampv_src_sha256"
  local archive="${DOWNLOAD_DIR}/${archive_name}"
  local expected_sha="${ARCHIVE_SHA256_MAP[${pkg_key}]}"

  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${sentinel}" ] && [ "$(cat "${sentinel}")" = "${expected_sha}" ]; then
    return 0
  fi

  rm -rf "${target_dir}"
  mkdir -p "${target_dir}"
  tar -xf "${archive}" -C "${target_dir}" --strip-components=1
  printf '%s\n' "${expected_sha}" > "${sentinel}"
}

clean_target_artifacts() {
  local abi_key="$1"
  rm -rf "${WORK_BASE}/${abi_key}" "${OUTPUT_BASE}/${abi_key}"
}

verify_abi_outputs() {
  local abi_key="$1"
  local out_dir="${OUTPUT_BASE}/${abi_key}"
  local required_libs=(
    libavcodec.a
    libavfilter.a
    libavformat.a
    libavutil.a
    libswresample.a
    libswscale.a
    libSvtAv1Enc.a
    libdav1d.a
    libz.a
  )

  for lib_name in "${required_libs[@]}"; do
    if [ ! -f "${out_dir}/lib/${lib_name}" ]; then
      log_error "[${abi_key}] 缺少预期输出静态库: ${out_dir}/lib/${lib_name}"
      exit 1
    fi
  done

  log_info "==> [${abi_key}] 静态库产物已生成至: ${out_dir}"
  ls -lh "${out_dir}/lib"/*.a
}

build_linux_x86_64() {
  local abi_key="linux-x86_64"
  local work_dir="${WORK_BASE}/${abi_key}"
  local src_dir="${work_dir}/src"
  local build_dir="${work_dir}/obj"
  local out_dir="${OUTPUT_BASE}/${abi_key}"

  mkdir -p "${src_dir}" "${build_dir}" "${out_dir}/lib" "${out_dir}/include"

  extract_source "${abi_key}" "zlib" "zlib-${ZLIB_VERSION}.tar.gz" "zlib-${ZLIB_VERSION}"
  extract_source "${abi_key}" "dav1d" "dav1d-${DAV1D_VERSION}.tar.gz" "dav1d-${DAV1D_VERSION}"
  extract_source "${abi_key}" "svtav1" "SVT-AV1-v${SVT_AV1_VERSION}.tar.gz" "SVT-AV1-v${SVT_AV1_VERSION}"
  extract_source "${abi_key}" "ffmpeg" "ffmpeg-${FFMPEG_VERSION}.tar.gz" "ffmpeg-${FFMPEG_VERSION}"

  export PKG_CONFIG_PATH="${out_dir}/lib/pkgconfig:${out_dir}/lib64/pkgconfig:${out_dir}/lib/x86_64-linux-gnu/pkgconfig:${PKG_CONFIG_PATH:-}"

  # 1. zlib
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${out_dir}/lib/libz.a" ]; then
    log_info "[RESUME] [${abi_key}] 已存在 libz.a，跳过 zlib 编译。"
  else
    log_info "==> [${abi_key}] 编译静态 zlib ${ZLIB_VERSION}"
    rm -rf "${build_dir}/zlib"
    cp -a "${src_dir}/zlib-${ZLIB_VERSION}" "${build_dir}/zlib"
    run_step "${abi_key}" "01_zlib" bash -c "
      set -euo pipefail
      cd '${build_dir}/zlib'
      CFLAGS='-O2 -fPIC' ./configure --static --prefix='${out_dir}'
      make -j'${JOBS}'
      make install
    "
  fi

  # 2. dav1d
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${out_dir}/lib/libdav1d.a" ]; then
    log_info "[RESUME] [${abi_key}] 已存在 libdav1d.a，跳过 dav1d 编译。"
  else
    log_info "==> [${abi_key}] 编译静态 dav1d ${DAV1D_VERSION}"
    rm -rf "${build_dir}/dav1d"
    run_step "${abi_key}" "02_dav1d" bash -c "
      set -euo pipefail
      CFLAGS='-O2 -fPIC' CXXFLAGS='-O2 -fPIC' meson setup '${build_dir}/dav1d' '${src_dir}/dav1d-${DAV1D_VERSION}' \
        --prefix='${out_dir}' \
        --libdir=lib \
        --buildtype=release \
        --default-library=static \
        -Db_staticpic=true \
        -Denable_tools=false \
        -Denable_tests=false \
        -Denable_docs=false
      ninja -C '${build_dir}/dav1d' -j'${JOBS}'
      ninja -C '${build_dir}/dav1d' install
    "
  fi

  # 3. SVT-AV1
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${out_dir}/lib/libSvtAv1Enc.a" ]; then
    log_info "[RESUME] [${abi_key}] 已存在 libSvtAv1Enc.a，跳过 SVT-AV1 编译。"
  else
    log_info "==> [${abi_key}] 编译静态 SVT-AV1 v${SVT_AV1_VERSION}"
    rm -rf "${build_dir}/svtav1"
    run_step "${abi_key}" "03_svtav1" bash -c "
      set -euo pipefail
      cmake -S '${src_dir}/SVT-AV1-v${SVT_AV1_VERSION}' -B '${build_dir}/svtav1' -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX='${out_dir}' \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_APPS=OFF \
        -DBUILD_TESTING=OFF
      ninja -C '${build_dir}/svtav1' -j'${JOBS}'
      ninja -C '${build_dir}/svtav1' install
    "
  fi

  # 4. FFmpeg 9.1 (no --disable-postproc as libpostproc was removed in FFmpeg 8/9)
  log_info "==> [${abi_key}] 编译静态 FFmpeg ${FFMPEG_VERSION}"
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${build_dir}/ffmpeg/config.mak" ] && [ -f "${build_dir}/ffmpeg/Makefile" ]; then
    log_info "[RESUME] [${abi_key}] 检测到上次 FFmpeg 配置，跳过 configure 直接继续 make..."
    run_step "${abi_key}" "04_ffmpeg_make" bash -c "
      set -euo pipefail
      cd '${build_dir}/ffmpeg'
      make -j'${JOBS}'
      make install
    "
  else
    rm -rf "${build_dir}/ffmpeg"
    mkdir -p "${build_dir}/ffmpeg"
    run_step "${abi_key}" "04_ffmpeg" bash -c "
      set -euo pipefail
      cd '${build_dir}/ffmpeg'
      PKG_CONFIG_PATH='${out_dir}/lib/pkgconfig' \
      '${src_dir}/ffmpeg-${FFMPEG_VERSION}/configure' \
        --prefix='${out_dir}' \
        --enable-static \
        --disable-shared \
        --enable-pic \
        --disable-programs \
        --disable-doc \
        --disable-htmlpages \
        --disable-manpages \
        --disable-podpages \
        --disable-txtpages \
        --disable-debug \
        --disable-avdevice \
        --enable-version3 \
        --enable-libdav1d \
        --enable-libsvtav1 \
        --enable-zlib \
        --disable-bzlib \
        --disable-lzma \
        --disable-iconv \
        --disable-libxcb \
        --disable-sdl2 \
        --disable-vaapi \
        --disable-vdpau \
        --disable-vulkan \
        --pkg-config-flags='--static' \
        --extra-cflags='-O2 -fPIC -I${out_dir}/include' \
        --extra-ldflags='-L${out_dir}/lib'
      make -j'${JOBS}'
      make install
    "
  fi

  verify_abi_outputs "${abi_key}"
}

build_android_abi() {
  local abi="$1"
  local abi_key="android-${abi}"
  local work_dir="${WORK_BASE}/${abi_key}"
  local src_dir="${work_dir}/src"
  local build_dir="${work_dir}/obj"
  local out_dir="${OUTPUT_BASE}/${abi_key}"

  mkdir -p "${src_dir}" "${build_dir}" "${out_dir}/lib" "${out_dir}/include"

  extract_source "${abi_key}" "zlib" "zlib-${ZLIB_VERSION}.tar.gz" "zlib-${ZLIB_VERSION}"
  extract_source "${abi_key}" "dav1d" "dav1d-${DAV1D_VERSION}.tar.gz" "dav1d-${DAV1D_VERSION}"
  extract_source "${abi_key}" "svtav1" "SVT-AV1-v${SVT_AV1_VERSION}.tar.gz" "SVT-AV1-v${SVT_AV1_VERSION}"
  extract_source "${abi_key}" "ffmpeg" "ffmpeg-${FFMPEG_VERSION}.tar.gz" "ffmpeg-${FFMPEG_VERSION}"

  local clang_triple=""
  local ff_arch=""
  local ff_cpu=""
  local meson_cpu_family=""
  local meson_cpu=""
  local extra_ff_flags=""

  case "${abi}" in
    arm64-v8a)
      clang_triple="aarch64-linux-android"
      ff_arch="aarch64"
      ff_cpu="armv8-a"
      meson_cpu_family="aarch64"
      meson_cpu="aarch64"
      ;;
    x86_64)
      clang_triple="x86_64-linux-android"
      ff_arch="x86_64"
      ff_cpu="x86-64"
      meson_cpu_family="x86_64"
      meson_cpu="x86_64"
      if ! command -v nasm >/dev/null 2>&1; then
        extra_ff_flags="--disable-x86asm"
      fi
      ;;
    *)
      log_error "不支持的 Android ABI: '${abi}'"
      exit 1
      ;;
  esac

  local cc="${ANDROID_TOOLCHAIN}/bin/${clang_triple}${API_LEVEL}-clang"
  local cxx="${ANDROID_TOOLCHAIN}/bin/${clang_triple}${API_LEVEL}-clang++"
  local ar="${ANDROID_TOOLCHAIN}/bin/llvm-ar"
  local ranlib="${ANDROID_TOOLCHAIN}/bin/llvm-ranlib"
  local strip="${ANDROID_TOOLCHAIN}/bin/llvm-strip"
  local nm="${ANDROID_TOOLCHAIN}/bin/llvm-nm"

  if [ ! -x "${cc}" ]; then
    log_error "未找到 NDK 编译器: ${cc}"
    exit 1
  fi

  export PKG_CONFIG_PATH="${out_dir}/lib/pkgconfig"

  # 1. zlib
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${out_dir}/lib/libz.a" ]; then
    log_info "[RESUME] [${abi_key}] 已存在 libz.a，跳过 zlib 编译。"
  else
    log_info "==> [${abi_key}] 编译静态 zlib ${ZLIB_VERSION}"
    rm -rf "${build_dir}/zlib"
    cp -a "${src_dir}/zlib-${ZLIB_VERSION}" "${build_dir}/zlib"
    run_step "${abi_key}" "01_zlib" bash -c "
      set -euo pipefail
      cd '${build_dir}/zlib'
      CC='${cc}' AR='${ar}' RANLIB='${ranlib}' CFLAGS='-O2 -fPIC' \
        ./configure --static --prefix='${out_dir}'
      make -j'${JOBS}'
      make install
    "
  fi

  # 2. dav1d
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${out_dir}/lib/libdav1d.a" ]; then
    log_info "[RESUME] [${abi_key}] 已存在 libdav1d.a，跳过 dav1d 编译。"
  else
    log_info "==> [${abi_key}] 编译静态 dav1d ${DAV1D_VERSION}"
    local cross_file="${build_dir}/meson-${abi}.txt"
    cat > "${cross_file}" <<EOF
[binaries]
c = '${cc}'
cpp = '${cxx}'
ar = '${ar}'
strip = '${strip}'
pkg-config = 'pkg-config'

[host_machine]
system = 'android'
cpu_family = '${meson_cpu_family}'
cpu = '${meson_cpu}'
endian = 'little'
EOF
    rm -rf "${build_dir}/dav1d"
    run_step "${abi_key}" "02_dav1d" bash -c "
      set -euo pipefail
      meson setup '${build_dir}/dav1d' '${src_dir}/dav1d-${DAV1D_VERSION}' \
        --cross-file '${cross_file}' \
        --prefix='${out_dir}' \
        --libdir=lib \
        --buildtype=release \
        --default-library=static \
        -Db_staticpic=true \
        -Denable_tools=false \
        -Denable_tests=false \
        -Denable_docs=false
      ninja -C '${build_dir}/dav1d' -j'${JOBS}'
      ninja -C '${build_dir}/dav1d' install
    "
  fi

  # 3. SVT-AV1
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${out_dir}/lib/libSvtAv1Enc.a" ]; then
    log_info "[RESUME] [${abi_key}] 已存在 libSvtAv1Enc.a，跳过 SVT-AV1 编译。"
  else
    log_info "==> [${abi_key}] 编译静态 SVT-AV1 v${SVT_AV1_VERSION}"
    rm -rf "${build_dir}/svtav1"
    run_step "${abi_key}" "03_svtav1" bash -c "
      set -euo pipefail
      cmake -S '${src_dir}/SVT-AV1-v${SVT_AV1_VERSION}' -B '${build_dir}/svtav1' -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE='${NDK_HOME}/build/cmake/android.toolchain.cmake' \
        -DANDROID_ABI='${abi}' \
        -DANDROID_PLATFORM='android-${API_LEVEL}' \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX='${out_dir}' \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_APPS=OFF \
        -DBUILD_TESTING=OFF
      ninja -C '${build_dir}/svtav1' -j'${JOBS}'
      ninja -C '${build_dir}/svtav1' install
    "
  fi

  # 4. FFmpeg 9.1
  log_info "==> [${abi_key}] 编译静态 FFmpeg ${FFMPEG_VERSION}"
  if [ "${OPT_CONTINUE}" -eq 1 ] && [ -f "${build_dir}/ffmpeg/config.mak" ] && [ -f "${build_dir}/ffmpeg/Makefile" ]; then
    log_info "[RESUME] [${abi_key}] 检测到上次 FFmpeg 配置，跳过 configure 直接继续 make..."
    run_step "${abi_key}" "04_ffmpeg_make" bash -c "
      set -euo pipefail
      cd '${build_dir}/ffmpeg'
      make -j'${JOBS}'
      make install
    "
  else
    rm -rf "${build_dir}/ffmpeg"
    mkdir -p "${build_dir}/ffmpeg"
    run_step "${abi_key}" "04_ffmpeg" bash -c "
      set -euo pipefail
      cd '${build_dir}/ffmpeg'
      PKG_CONFIG_PATH='${out_dir}/lib/pkgconfig' \
      '${src_dir}/ffmpeg-${FFMPEG_VERSION}/configure' \
        --prefix='${out_dir}' \
        --target-os=android \
        --arch='${ff_arch}' \
        --cpu='${ff_cpu}' \
        --enable-cross-compile \
        --cc='${cc}' \
        --cxx='${cxx}' \
        --ar='${ar}' \
        --ranlib='${ranlib}' \
        --strip='${strip}' \
        --nm='${nm}' \
        --enable-static \
        --disable-shared \
        --enable-pic \
        --disable-programs \
        --disable-doc \
        --disable-htmlpages \
        --disable-manpages \
        --disable-podpages \
        --disable-txtpages \
        --disable-debug \
        --disable-avdevice \
        --enable-version3 \
        --enable-libdav1d \
        --enable-libsvtav1 \
        --enable-zlib \
        --disable-bzlib \
        --disable-lzma \
        --disable-iconv \
        --disable-vulkan \
        --pkg-config-flags='--static' \
        ${extra_ff_flags} \
        --extra-cflags='-O2 -fPIC -I${out_dir}/include' \
        --extra-ldflags='-L${out_dir}/lib -Wl,-z,max-page-size=16384'
      make -j'${JOBS}'
      make install
    "
  fi

  verify_abi_outputs "${abi_key}"
}

format_duration() {
  local total_secs="$1"
  local hours=$((total_secs / 3600))
  local mins=$(((total_secs % 3600) / 60))
  local secs=$((total_secs % 60))
  if [ "${hours}" -gt 0 ]; then
    printf '%dh %02dm %02ds (%ds)' "${hours}" "${mins}" "${secs}" "${total_secs}"
  elif [ "${mins}" -gt 0 ]; then
    printf '%dm %02ds (%ds)' "${mins}" "${secs}" "${total_secs}"
  else
    printf '%ds' "${total_secs}"
  fi
}

print_copy_reminder() {
  local -a built_abis=("$@")
  local total_elapsed=$(( $(date +%s) - SCRIPT_START_EPOCH ))
  local duration_str
  duration_str="$(format_duration "${total_elapsed}")"

  log_info ""
  log_info "=========================================================================="
  log_info "FFmpeg ${FFMPEG_VERSION} 静态依赖编译完成！"
  log_info "总计耗时: ${duration_str}"
  log_info "编译产物位于: ${OUTPUT_BASE}"
  log_info "请手动将编译产物复制到 ${PREBUILT_BASE} 目录中。"
  log_info ""
  log_info "复制后目录结构示例:"
  log_info "packages/aurampv_ffmpeg/prebuilt/"
  log_info "└── linux-x86_64/"
  log_info "    ├── include/"
  log_info "    └── lib/"
  log_info ""
  log_info "放置完成后，即可正常执行 flutter build / flutter run 编译并链接原生插件。"
  log_info "=========================================================================="
}

# --- Main Execution ---
declare -a TARGET_ABI_KEYS=()
declare -a SELECTED_PLATFORMS=()

if [ "${BUILD_LINUX}" -eq 1 ] && [ "${BUILD_ANDROID}" -eq 1 ]; then
  verify_tools curl tar make cmake ninja meson pkg-config gcc g++ ar ranlib
elif [ "${BUILD_LINUX}" -eq 1 ]; then
  verify_tools curl tar make cmake ninja meson pkg-config gcc g++ ar ranlib
else
  verify_tools curl tar make cmake ninja meson pkg-config
fi

if [ "${BUILD_LINUX}" -eq 1 ]; then
  SELECTED_PLATFORMS+=("linux")
  TARGET_ABI_KEYS+=("linux-x86_64")
fi

if [ "${BUILD_ANDROID}" -eq 1 ]; then
  SELECTED_PLATFORMS+=("android")
  NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
  if [ -z "${NDK_HOME}" ] || [ ! -d "${NDK_HOME}" ]; then
    log_error "未设置有效的 ANDROID_NDK_HOME（或 ANDROID_NDK_ROOT）环境变量。"
    exit 1
  fi
  for abi in ${ANDROID_ABIS}; do
    TARGET_ABI_KEYS+=("android-${abi}")
  done

  HOST_TAG="linux-x86_64"
  if [ -d "${NDK_HOME}/toolchains/llvm/prebuilt/darwin-arm64" ]; then
    HOST_TAG="darwin-arm64"
  elif [ -d "${NDK_HOME}/toolchains/llvm/prebuilt/darwin-x86_64" ]; then
    HOST_TAG="darwin-x86_64"
  fi
  ANDROID_TOOLCHAIN="${NDK_HOME}/toolchains/llvm/prebuilt/${HOST_TAG}"
  if [ ! -d "${ANDROID_TOOLCHAIN}" ]; then
    log_error "未在 NDK 中找到 LLVM 工具链目录: ${ANDROID_TOOLCHAIN}"
    exit 1
  fi
fi

TARGET_SUMMARY="${SELECTED_PLATFORMS[*]}"

log_info "=========================================================================="
log_info "AuraMPV FFmpeg 构建配置"
log_info "  目标平台 : ${TARGET_SUMMARY} (${TARGET_ABI_KEYS[*]})"
log_info "  组件版本 : FFmpeg ${FFMPEG_VERSION} | SVT-AV1 ${SVT_AV1_VERSION} | dav1d ${DAV1D_VERSION} | zlib ${ZLIB_VERSION}"
log_info "  工作目录 : ${BUILD_ROOT}"
log_info "  静默模式 : $([ "${OPT_QUIET}" -eq 1 ] && echo '开启 (--quiet，详情写入 logs/)' || echo '关闭')"
log_info "=========================================================================="

if [ "${OPT_CLEAN}" -eq 1 ]; then
  if [ "${AUTO_CLEAN_APPLIED}" -eq 1 ]; then
    log_info "[CLEAN] 未传入 --continue，已默认启用 --clean：正在清理目标编译中间目录与 .a 产物（保留 downloads/ 压缩包与 .sha256）..."
  else
    log_info "[CLEAN] 已指定 --clean：正在清理目标编译中间目录与 .a 产物（保留 downloads/ 压缩包与 .sha256）..."
  fi
  for abi_key in "${TARGET_ABI_KEYS[@]}"; do
    clean_target_artifacts "${abi_key}"
  done
  log_info "[CLEAN] 清理完成，将从头执行干净编译。"
else
  log_info "[CONTINUE] 已指定 --continue：未清理编译中间目录与已有 .a 文件，将基于上次进度继续编译。"
fi

# Determine pinned hashes (only enforce pinned hash when version matches default)
ZLIB_PINNED=""
DAV1D_PINNED=""
SVT_AV1_PINNED=""
FFMPEG_PINNED=""
[ "${ZLIB_VERSION}" = "${DEFAULT_ZLIB_VERSION}" ] && ZLIB_PINNED="${DEFAULT_ZLIB_SHA256}"
[ "${DAV1D_VERSION}" = "${DEFAULT_DAV1D_VERSION}" ] && DAV1D_PINNED="${DEFAULT_DAV1D_SHA256}"
[ "${SVT_AV1_VERSION}" = "${DEFAULT_SVT_AV1_VERSION}" ] && SVT_AV1_PINNED="${DEFAULT_SVT_AV1_SHA256}"
[ "${FFMPEG_VERSION}" = "${DEFAULT_FFMPEG_VERSION}" ] && FFMPEG_PINNED="${DEFAULT_FFMPEG_SHA256}"

ensure_download "zlib" "zlib-${ZLIB_VERSION}.tar.gz" \
  "https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/zlib-${ZLIB_VERSION}.tar.gz" \
  "${ZLIB_PINNED}"

ensure_download "dav1d" "dav1d-${DAV1D_VERSION}.tar.gz" \
  "https://code.videolan.org/videolan/dav1d/-/archive/${DAV1D_VERSION}/dav1d-${DAV1D_VERSION}.tar.gz" \
  "${DAV1D_PINNED}"

ensure_download "svtav1" "SVT-AV1-v${SVT_AV1_VERSION}.tar.gz" \
  "https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v${SVT_AV1_VERSION}/SVT-AV1-v${SVT_AV1_VERSION}.tar.gz" \
  "${SVT_AV1_PINNED}"

ensure_download "ffmpeg" "ffmpeg-${FFMPEG_VERSION}.tar.gz" \
  "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.gz" \
  "${FFMPEG_PINNED}"

if [ "${BUILD_LINUX}" -eq 1 ]; then
  build_linux_x86_64
fi

if [ "${BUILD_ANDROID}" -eq 1 ]; then
  for abi in ${ANDROID_ABIS}; do
    build_android_abi "${abi}"
  done
fi

print_copy_reminder "${TARGET_ABI_KEYS[@]}"
