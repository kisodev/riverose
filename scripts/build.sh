#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VARIANT="riverose"
DEVICE="dipper"
KERNEL_DIR=""
BAKASU_DIR=""
ANYKERNEL_DIR=""
TOOLCHAIN_DIR=""
OUT_DIR=""
DIST_DIR="${REPO_ROOT}/dist"
JOBS=""
VERSION_TAG="$(date -u +%Y%m%d)"

VALID_DEVICES=(dipper beryllium equuleus perseus polaris ursa)

usage() {
	cat <<'EOF'
Usage: build.sh [options]

Options:
  --variant <riverose|riverosu>   Kernel variant (default: riverose)
  --device <codename>             Target mi845 device (default: dipper)
  --kernel-dir <path>             Path to kernel source checkout (required)
  --bakasu-dir <path>             Path to BakaSU checkout (required for riverosu unless KernelSU exists)
  --anykernel-dir <path>          Path to AnyKernel3 checkout (packages flashable zip if set)
  --toolchain-dir <path>          Path to Clang/LLVM toolchain root (prepends bin/ to PATH)
  --out-dir <path>                Kbuild output directory
  --dist-dir <path>               Output artifact directory (default: ./dist)
  --jobs <n>                      Parallel make jobs (default: nproc)
  --version-tag <tag>             Artifact version suffix (default: YYYYMMDD)
  -h, --help                      Show this help
EOF
}

die() {
	echo "error: $*" >&2
	exit 1
}

contains_item() {
	local needle="$1"
	shift
	local item
	for item in "$@"; do
		[[ "$item" == "$needle" ]] && return 0
	done
	return 1
}

while [[ $# -gt 0 ]]; do
	case "$1" in
	--variant)
		VARIANT="${2:-}"
		shift 2
		;;
	--device)
		DEVICE="${2:-}"
		shift 2
		;;
	--kernel-dir)
		KERNEL_DIR="${2:-}"
		shift 2
		;;
	--bakasu-dir)
		BAKASU_DIR="${2:-}"
		shift 2
		;;
	--anykernel-dir)
		ANYKERNEL_DIR="${2:-}"
		shift 2
		;;
	--toolchain-dir)
		TOOLCHAIN_DIR="${2:-}"
		shift 2
		;;
	--out-dir)
		OUT_DIR="${2:-}"
		shift 2
		;;
	--dist-dir)
		DIST_DIR="${2:-}"
		shift 2
		;;
	--jobs)
		JOBS="${2:-}"
		shift 2
		;;
	--version-tag)
		VERSION_TAG="${2:-}"
		shift 2
		;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		die "unknown argument: $1"
		;;
	esac
done

case "$VARIANT" in
riverose | riverosu) ;;
*) die "unsupported variant '$VARIANT' (expected riverose or riverosu)" ;;
esac

contains_item "$DEVICE" "${VALID_DEVICES[@]}" || die "unsupported device '$DEVICE' (expected one of: ${VALID_DEVICES[*]})"
[[ -n "$KERNEL_DIR" ]] || die "--kernel-dir is required"
[[ -d "$KERNEL_DIR" ]] || die "kernel directory not found: $KERNEL_DIR"

KERNEL_DIR="$(cd "$KERNEL_DIR" && pwd)"
mkdir -p "$DIST_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"

if [[ -z "$OUT_DIR" ]]; then
	OUT_DIR="${REPO_ROOT}/out/${VARIANT}-${DEVICE}"
fi
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

if [[ -z "$JOBS" ]]; then
	JOBS="$(nproc)"
fi

if [[ -n "$TOOLCHAIN_DIR" ]]; then
	[[ -d "$TOOLCHAIN_DIR/bin" ]] || die "toolchain bin/ directory not found: $TOOLCHAIN_DIR/bin"
	TOOLCHAIN_DIR="$(cd "$TOOLCHAIN_DIR" && pwd)"
	export PATH="${TOOLCHAIN_DIR}/bin:${PATH}"
fi

for cmd in make bc bison flex python3 zip patch; do
	command -v "$cmd" >/dev/null 2>&1 || die "required tool missing in PATH: $cmd"
done
command -v clang >/dev/null 2>&1 || die "clang not found in PATH (pass --toolchain-dir)"

VARIANT_CONFIG="${REPO_ROOT}/configs/${VARIANT}.config"
BASE_DEFCONFIG="vendor/sdm845-perf_defconfig"
COMMON_CONFIG="${KERNEL_DIR}/arch/arm64/configs/vendor/xiaomi/sdm845-common.config"
DEVICE_CONFIG="${KERNEL_DIR}/arch/arm64/configs/vendor/xiaomi/${DEVICE}.config"

[[ -f "$VARIANT_CONFIG" ]] || die "missing variant config: $VARIANT_CONFIG"
[[ -f "${KERNEL_DIR}/arch/arm64/configs/${BASE_DEFCONFIG}" ]] || die "missing base defconfig in kernel tree"
[[ -f "$COMMON_CONFIG" ]] || die "missing common config: $COMMON_CONFIG"
[[ -f "$DEVICE_CONFIG" ]] || die "missing device config: $DEVICE_CONFIG"

setup_riverosu() {
	local patch_file
	if [[ ! -f "${KERNEL_DIR}/fs/susfs.c" ]]; then
		for patch_file in "${REPO_ROOT}/patches/kernel/"*.patch; do
			[[ -e "$patch_file" ]] || die "no kernel patches found in ${REPO_ROOT}/patches/kernel"
			echo "==> Applying $(basename "$patch_file")"
			git -C "$KERNEL_DIR" apply --check "$patch_file"
			git -C "$KERNEL_DIR" apply "$patch_file"
		done
	fi

	if [[ ! -e "${KERNEL_DIR}/KernelSU/.git" ]]; then
		[[ -n "$BAKASU_DIR" ]] || die "--bakasu-dir is required when ${KERNEL_DIR}/KernelSU is not present"
		[[ -e "${BAKASU_DIR}/.git" ]] || die "BakaSU checkout with .git not found: $BAKASU_DIR"
		BAKASU_DIR="$(cd "$BAKASU_DIR" && pwd)"
		if [[ "$BAKASU_DIR" != "${KERNEL_DIR}/KernelSU" ]]; then
			rm -rf "${KERNEL_DIR}/KernelSU"
			cp -a "$BAKASU_DIR" "${KERNEL_DIR}/KernelSU"
		fi
	fi

	ln -sfn "../KernelSU/kernel" "${KERNEL_DIR}/drivers/kernelsu"
	if ! grep -q 'kernelsu/' "${KERNEL_DIR}/drivers/Makefile"; then
		printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >>"${KERNEL_DIR}/drivers/Makefile"
	fi
	if ! grep -q 'drivers/kernelsu/Kconfig' "${KERNEL_DIR}/drivers/Kconfig"; then
		python3 - "${KERNEL_DIR}/drivers/Kconfig" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
idx = text.rfind("endmenu")
if idx == -1:
    raise SystemExit("endmenu not found in drivers/Kconfig")
text = text[:idx] + 'source "drivers/kernelsu/Kconfig"\n' + text[idx:]
open(path, "w").write(text)
PY
	fi
}

if [[ "$VARIANT" == "riverosu" ]]; then
	setup_riverosu
fi

export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-neroices}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-riverose}"

MAKE_FLAGS=(
	ARCH=arm64
	SUBARCH=arm64
	LLVM=1
	LLVM_IAS=1
	CC=clang
	LD=ld.lld
	AR=llvm-ar
	NM=llvm-nm
	OBJCOPY=llvm-objcopy
	OBJDUMP=llvm-objdump
	READELF=llvm-readelf
	OBJSIZE=llvm-size
	STRIP=llvm-strip
	CROSS_COMPILE=aarch64-linux-gnu-
	CROSS_COMPILE_COMPAT=arm-linux-gnueabi-
	CLANG_TRIPLE=aarch64-linux-gnu-
)

echo "==> Configuring ${VARIANT} for ${DEVICE}"
make -C "$KERNEL_DIR" O="$OUT_DIR" "${MAKE_FLAGS[@]}" "$BASE_DEFCONFIG"
"${KERNEL_DIR}/scripts/kconfig/merge_config.sh" -m -O "$OUT_DIR" \
	"${OUT_DIR}/.config" "$COMMON_CONFIG" "$DEVICE_CONFIG" "$VARIANT_CONFIG"
make -C "$KERNEL_DIR" O="$OUT_DIR" "${MAKE_FLAGS[@]}" olddefconfig

echo "==> Building ${VARIANT} for ${DEVICE} (${JOBS} jobs)"
make -C "$KERNEL_DIR" O="$OUT_DIR" -j"$JOBS" "${MAKE_FLAGS[@]}" \
	KCFLAGS="-w -Wno-error" Image.gz-dtb dtbs

IMAGE_PATH="${OUT_DIR}/arch/arm64/boot/Image.gz-dtb"
[[ -f "$IMAGE_PATH" ]] || die "expected build output missing: $IMAGE_PATH"

if [[ -n "$ANYKERNEL_DIR" ]]; then
	[[ -d "$ANYKERNEL_DIR" ]] || die "AnyKernel3 directory not found: $ANYKERNEL_DIR"
	AK_PATCH="${REPO_ROOT}/patches/anykernel/${VARIANT}.patch"
	[[ -f "$AK_PATCH" ]] || die "missing AnyKernel3 patch: $AK_PATCH"

	STAGE_DIR="${OUT_DIR}/anykernel"
	rm -rf "$STAGE_DIR"
	mkdir -p "$STAGE_DIR"
	tar -C "$ANYKERNEL_DIR" \
		--exclude='.git' \
		--exclude='.github' \
		--exclude='*.zip' \
		--exclude='Image*' \
		-cf - . | tar -C "$STAGE_DIR" -xf -

	patch -d "$STAGE_DIR" -p1 <"$AK_PATCH"
	cp -f "$IMAGE_PATH" "${STAGE_DIR}/Image.gz-dtb"

	ZIP_NAME="${VARIANT}-${DEVICE}-${VERSION_TAG}.zip"
	ZIP_PATH="${DIST_DIR}/${ZIP_NAME}"
	rm -f "$ZIP_PATH"
	(cd "$STAGE_DIR" && zip -r9 "$ZIP_PATH" .)
	echo "==> Packaged ${ZIP_PATH}"
else
	OUT_IMAGE="${DIST_DIR}/${VARIANT}-${DEVICE}-${VERSION_TAG}-Image.gz-dtb"
	cp -f "$IMAGE_PATH" "$OUT_IMAGE"
	echo "==> Copied ${OUT_IMAGE}"
fi
