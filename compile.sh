#!/usr/bin/env bash
set -euo pipefail

root_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
archive="$root_dir/airplay-esp32.tar.gz"
build_root="$root_dir/build"
source_dir="$build_root/sources"
build_dir="$build_root/output"
firmware_name=airplay-esp32s3-n16r8-beta-full-8mb.bin

usage() {
    cat <<'HELP'
用法：./compile.sh [extract|full|incremental|clean]
不加参数时自动选择全量或增量编译，源码不存在时自动解压。

  extract      解压 airplay-esp32.tar.gz，补齐 u8g2 并应用 src/*.patch
  full         保留源码，清空编译目录后全量编译
  incremental  复用已有编译缓存；首次运行自动配置和编译
  clean        只清空编译目录，保留源码和已下载的依赖

全局固件：build/output/airplay-esp32s3-n16r8-beta-full-8mb.bin
解压源码：build/sources/
编译日志：build/output/build.log
编译目标：ESP32-S3-N16R8（16 MB Flash，8 MB Octal PSRAM）
可用 JOBS 指定并行编译数，默认 4。
补丁按文件名排序应用；源码提交或补丁变化时自动全量重编。
HELP
}

select_archive() {
    if [[ ! -f "$archive" ]]; then
        printf '找不到源码包：%s\n' "$archive" >&2
        return 1
    fi
    archive_commit="$(python3 - "$archive" <<'PYCODE'
import re
import sys
import tarfile

with tarfile.open(sys.argv[1], 'r:gz') as archive:
    commit = archive.pax_headers.get('comment', '')
if not re.fullmatch(r'[0-9a-f]{40}', commit):
    sys.exit('源码包缺少 GitHub 提交号，无法确定依赖版本。')
print(commit)
PYCODE
)"
    local LC_ALL=C
    shopt -s nullglob
    patch_files=("$root_dir"/src/*.patch)
    shopt -u nullglob
    build_key="$archive_commit"
    if (( ${#patch_files[@]} )); then
        local patch_hash
        patch_hash="$(sha256sum -- "${patch_files[@]}" | cut -c1-64 | sha256sum)"
        build_key+="-${patch_hash%% *}"
    fi
}

cache_matches() {
    [[ -f "$1/.build-key" && "$(<"$1/.build-key")" == "$build_key" ]]
}

extract_source() {
    if cache_matches "$source_dir" &&
       [[ -f "$source_dir/components/u8g2/CMakeLists.txt" && -f "$source_dir/CMakeLists.txt" ]]; then
        printf '源码已就绪：%s\n' "$source_dir"
        return
    fi
    mkdir -p -- "$build_root"
    local staging_dir u8g2_dir
    staging_dir="$(mktemp -d "$build_root/.extract.XXXXXXXX")"
    u8g2_dir="$staging_dir/components/u8g2"
    (
        trap 'rm -rf -- "$staging_dir"' EXIT
        tar -xzf "$archive" --strip-components=1 -C "$staging_dir"
        if [[ ! -f "$u8g2_dir/CMakeLists.txt" ]]; then
            local u8g2_commit
            # GitHub source archives omit the submodule files and gitlink.
            # Look up the gitlink at the archived commit, since beta moves.
            u8g2_commit="$(python3 - "$archive_commit" <<'PYCODE'
import json
import re
import sys
import urllib.request

url = 'https://api.github.com/repos/rbouteiller/airplay-esp32/git/trees/' + sys.argv[1]
with urllib.request.urlopen(url + '?recursive=1', timeout=30) as response:
    entries = json.load(response)['tree']
for entry in entries:
    if entry['path'] == 'components/u8g2' and entry['type'] == 'commit':
        commit = entry['sha']
        if re.fullmatch(r'[0-9a-f]{40}', commit):
            print(commit)
            break
else:
    sys.exit('无法取得该 Beta 提交锁定的 u8g2 版本。')
PYCODE
)"
            git -C "$u8g2_dir" init -q
            git -C "$u8g2_dir" remote add origin https://github.com/olikraus/u8g2.git
            git -C "$u8g2_dir" sparse-checkout set csrc
            git -C "$u8g2_dir" fetch --depth 1 --filter=blob:none origin "$u8g2_commit"
            git -C "$u8g2_dir" checkout --detach FETCH_HEAD
        fi
        test -f "$u8g2_dir/CMakeLists.txt"
        local patch_file
        for patch_file in "${patch_files[@]}"; do
            printf '应用补丁：%s\n' "${patch_file##*/}"
            GIT_CEILING_DIRECTORIES="$build_root" \
                git -C "$staging_dir" apply --no-index "$patch_file"
        done
        printf '%s\n' "$build_key" > "$staging_dir/.build-key"
        rm -rf -- "$source_dir"
        mv -T -- "$staging_dir" "$source_dir"
    )
    printf '源码已解压：%s\n' "$source_dir"
}

clean_build() {
    rm -rf -- "$build_dir"
    printf '已清空编译目录：%s\n' "$build_dir"
}

setup_tools() {
    local packages="$HOME/.platformio/packages"
    sdk_python=""
    if [[ -n "${IDF_PATH:-}" ]]; then
        sdk_python="${IDF_PYTHON_ENV_PATH:+$IDF_PYTHON_ENV_PATH/bin/python}"
        if [[ -z "$sdk_python" ]]; then
            sdk_python="$(command -v python3)"
        fi
    elif [[ -f "$packages/framework-espidf/tools/cmake/project.cmake" && -x "$HOME/.platformio/penv/bin/python" ]]; then
        export IDF_PATH="$packages/framework-espidf"
        export ESP_ROM_ELF_DIR="$packages/tool-esp-rom-elfs"
        export PATH="$packages/toolchain-xtensa-esp-elf/bin:$packages/toolchain-esp32ulp/bin:$packages/toolchain-riscv32-esp/bin:$packages/tool-cmake/bin:$packages/tool-ninja:$PATH"
        sdk_python="$HOME/.platformio/penv/bin/python"
    else
        printf '请先激活 ESP-IDF 6.1 或更新版本的 ESP32-S3 编译环境。\n' >&2
        return 1
    fi

    if ! command -v cmake >/dev/null || ! command -v ninja >/dev/null ||
       ! command -v xtensa-esp32s3-elf-gcc >/dev/null ||
       ! "$sdk_python" -c 'import esptool, idf_component_manager, kconfiglib'; then
        printf 'ESP-IDF 工具链或 Python 构建依赖不完整。\n' >&2
        return 1
    fi
}

merge_firmware() (
    cd -- "$build_dir"
    local staging_dir
    staging_dir="$(mktemp -d "$build_dir/tmp/merge.XXXXXXXX")"
    trap 'rm -rf -- "$staging_dir"' EXIT
    "$sdk_python" -m esptool --chip esp32s3 merge-bin --pad-to-size 8MB \
        -o "$staging_dir/$firmware_name" @flash_args
    mv -f -- "$staging_dir/$firmware_name" "$firmware_name"
)

run_build() {
    local mode="$1" jobs="$2"
    if [[ "$mode" == full ]]; then
        printf '编译模式：全量\n'
    else
        printf '编译模式：增量\n'
    fi
    extract_source
    setup_tools
    export TMPDIR="$build_dir/tmp"
    if [[ ! -f "$build_dir/build.ninja" ]]; then
        cat > "$build_dir/sdkconfig.defaults.n16r8" <<'CONFIG'
CONFIG_ESPTOOLPY_FLASHSIZE_16MB=y
CONFIG_ESPTOOLPY_FLASHSIZE="16MB"
CONFIG
        cmake -S "$source_dir" -B "$build_dir" -G Ninja \
            -DIDF_TARGET=esp32s3 -DPYTHON="$sdk_python" -DPYTHON_DEPS_CHECKED=ON \
            -DSDKCONFIG="$build_dir/sdkconfig" \
            "-DSDKCONFIG_DEFAULTS=config/sdkconfig.defaults;config/sdkconfig.defaults.esp32s3;$build_dir/sdkconfig.defaults.n16r8" \
            -DFIRMWARE_BETA=ON
        printf '%s\n' "$build_key" > "$build_dir/.build-key"
    fi
    cmake --build "$build_dir" --parallel "$jobs"
    merge_firmware
    printf '应用镜像：%s/airplay2-receiver.bin\n网页镜像：%s/storage.bin\n' "$build_dir" "$build_dir"
    printf '全局固件：%s/%s（烧录地址 0x0）\n' "$build_dir" "$firmware_name"
}

build_firmware() {
    local mode="$1" jobs="${JOBS:-4}"
    if [[ ! "$jobs" =~ ^[1-9][0-9]*$ ]]; then
        printf 'JOBS 必须是正整数。\n' >&2
        return 1
    fi
    if [[ "$mode" == full ]] || ! cache_matches "$build_dir" ||
       ! cache_matches "$source_dir"; then
        mode=full
        clean_build
    fi
    mkdir -p -- "$build_dir/tmp"
    run_build "$mode" "$jobs" 2>&1 | tee "$build_dir/build.log"
}

if (( $# > 1 )); then
    usage >&2
    exit 2
fi

case "${1:-auto}" in
    -h|--help|help) usage; exit ;;
    auto|extract|full|incremental|clean) ;;
    *) usage >&2; exit 2 ;;
esac

mkdir -p -- "$build_root"
exec 9>"$build_root/.compile.lock"
flock -x 9
if [[ "${1:-auto}" == clean ]]; then
    clean_build
    exit
fi
select_archive

case "${1:-auto}" in
    auto) build_firmware incremental ;;
    extract) extract_source ;;
    full|incremental) build_firmware "$1" ;;
esac
