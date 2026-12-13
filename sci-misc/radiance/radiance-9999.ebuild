# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

# Radiance (codeberg.org/StillDeadcode/radiance) — inference engine for AMD GPUs.
#
# The alec-overlay's 9999 pattern, mirroring sci-misc/llama-cpp/llama-cpp-9999.ebuild:
#
#  - `radiance-9999`  always rebuildable (the stable/serial alias); pinned to the
#                     v2.7.0 commit so the build is reproducible, not "whatever main
#                     is at rebuild time". Bump deliberately.
#  - `radiance-2.7.0` (non-9999) fixed tag — same layout, SRC_URI tarball, for anyone
#                     who wants a clean/reproducible install without a rebuild trigger.
#
# Why the v2.7.0 pin: this ebuild exists for the gfx1100 (RDNA3) Qwen4-35B-A3B path
# (see docs/radiance-gfx1100-plan.md in the llama-swap repo). The gfx11 kernel/arch
# fixes for Qwen4 are in #860 (IQR rows on every gfx11 target), #866 (hc_write/
# hc_read), #869 (mtp_enter), #870 (gqa8 attention at 4-token pages) and #874
# (prefetch takes any stored form) — all merged outside the PR flow ahead of
# v2.7.0, per the maintainer's comment on radiance issue #949.
#
# Why gfx1100 and not gfx11-generic: the target is a single RX 7900 XTX (gfx1100).
# libr4d/gfx1151/libhalo decline at configure time (libr3d's family regex ^gfx11 matches
# gfx1100); building for the chip, not the family, keeps the kernels minimal.

EAPI=8

inherit cmake

if [[ ${PV} == *9999* ]]; then
	inherit git-r3
	EGIT_REPO_URI="https://codeberg.org/StillDeadcode/radiance.git"
	EGIT_COMMIT="acd90986892f8c6da16342989a24fc4850191d2a"
	KEYWORDS="~amd64"
else
	SRC_URI="https://codeberg.org/StillDeadcode/radiance/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
	S="${WORKDIR}/radiance-v${PV}"
	KEYWORDS="~amd64"
fi

DESCRIPTION="RDNA3/RDNA4 inference engine (C++20 + HIP)"
HOMEPAGE="https://codeberg.org/StillDeadcode/radiance"
LICENSE="Apache-2.0"
SLOT="0"

# Targets, not the toolchain: only gfx1100 kernels are ever compiled here.
# hipcc is /usr/bin/hipcc (dev-util/hip).
BDEPEND="
	dev-build/cmake
	app-alternatives/ninja
	dev-util/hip
	media-video/ffmpeg
	sys-libs/zlib
	sci-libs/openblas
	llvm-runtimes/openmp
"

RDEPEND="
	dev-util/hip
	media-video/ffmpeg
	sys-libs/zlib
	sci-libs/openblas
	llvm-runtimes/openmp
	net-misc/curl
"

# FFMPEG: media decoding (images/video/audio). Qwen4 is multimodal, so keep it ON.
# RAD_GPU_TARGETS: gfx1100 only — the whole build skips libr4d/libhalo, which
# declare the gfx12 family.
CMAKE_ARGS=(
	-DCMAKE_INSTALL_PREFIX=/usr
	-DRAD_WITH_HIP=ON
	-DRAD_WITH_FFMPEG=ON
	-DRAD_GPU_TARGETS=gfx1100
	-DRAD_BUILD_TESTS=OFF
)

src_prepare() {
	# The cmake eclass defines no default src_prepare phase — cmake_src_prepare
	# must be called explicitly (it sets CMAKE_USE_DIR/BUILD_DIR and the
	# _CMAKE_PREPARE_HAS_RUN guard cmake_src_configure checks).
	cmake_src_prepare
	# clang-23 amdgcn builtin operand types (llvm/llvm-project#182331): fdot2
	# and f16 WMMA builtins now take _Float16 vectors; bf16 dot2 takes short.
	# Rebased from radiance-2.7.0-clang23-amdgcn-operand-types.patch onto the
	# acd90986 (2.9.0) pin: 17 files = 6 libr3d + kernelcommon/rad_gpu_wmma_gfx11.h
	# + 10 libhalo. 2.9.0 moved the WMMA fragment typedefs into
	# kernelcommon/rad_gpu_wmma_gfx11.h (libr3d/r3dh_wmma.h and libhalo/halo_wmma.h
	# are now thin shims) - retype v16bf->short, v16hf->_Float16 there. libhalo
	# sources ARE compiled into libr3d (CMakeLists compiles ../libhalo directly),
	# so its 10 cleanly-applying hunks stay; halo_wmma.h is covered via the shim.
	# r3d_common.h and halo_gemm_wa16_nt_m64.hip already used clang-23 types.
	eapply "${FILESDIR}/radiance-2.9.0-clang23-dot2-operands.patch"
}

src_configure() {
	cmake_src_configure
}

src_install() {
	cmake_src_install
}

pkg_postinst() {
	local bin="${ED}/usr/bin/radiance"
	local home="${ED}/usr/share/radiance"
	elog "radiance installed: ${bin}"
	elog "plugin search path: compiled-in /usr/share/radiance (RAD_DEFAULT_HOME)"
	elog "  kernels:    ${home}/kernels"
	elog "  architectures: ${home}/architectures"
	elog "  quantizers: ${home}/quantizers"
	elog ""
	elog "smoke check: /usr/bin/radiance --version"
	elog "RUNTIME CHECK is separate and deliberately not done here:"
	elog "loading a model consumes the GPU and is user-side"
}
