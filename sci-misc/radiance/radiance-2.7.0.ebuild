# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

# Radiance (codeberg.org/StillDeadcode/radiance) — inference engine for AMD GPUs.
#
# Review artifact for the gfx1100 (RDNA3) Qwen4-35B-A3B engine swap; see
# docs/radiance-gfx1100-engine.md in the llama-swap repo for the full story.
#
# Pin: the v2.7.0 tag, commit d6be929d0909c6ef37e20951bf8b53e0c6a8d6b4
# (tagged 2026-12-08). v2.7.0 is the release that carries the gfx11 fixes for
# Qwen4 — #860 (IQR rows on every gfx11 target), #866 (hc_write/hc_read),
# #869 (mtp_enter), #870 (gqa8 attention at 4-token pages) and #874 (prefetch
# takes any stored form) — merged ahead of the release per the maintainer's
# note on issue #949. Do NOT float on main (main is past v2.9.0). The host
# overlay already carries a radiance-9999 pinned at this same commit; this
# file is the fixed-tag counterpart.
#
# Target: gfx1100 only (single RX 7900 XTX). Building for the chip, not the
# family, keeps the kernels minimal: libr4d/libhalo/glm decline at configure or
# load time when RAD_GPU_TARGETS holds no gfx12/gfx1151. Do NOT ship gfx1201
# kernels.
#
# Install layout (CMAKE_INSTALL_PREFIX=/usr):
#   /usr/bin/radiance            the engine (plus rad-convert, rad-info, ...)
#   /usr/share/radiance          plugin prefix (RAD_DEFAULT_HOME, compiled in):
#     kernels/ architectures/ quantizers/ vectors/ fixtures/
# The serving wrapper exports RADIANCE_HOME=/usr/share/radiance; the compiled-in
# default already points there, so the export is belt-and-braces for the
# buildless-pod hostPath mounts of /usr and /usr/lib64.
#
# Carried patches (files/), both disclosed, neither a source substitution —
# everything else is the pinned v2.7.0 tree:
#
# 1. radiance-2.7.0-clang23-amdgcn-operand-types.patch
#    LLVM 23 (the host's ROCm 10.2 toolchain) changed the amdgcn builtin operand
#    types — llvm/llvm-project PR #182331 — so __builtin_amdgcn_fdot2 and the
#    f16 WMMA builtins take _Float16 vectors and the bf16 dot2/WMMA builtins
#    take short vectors; v2.7.0 passes __fp16/__bf16 vectors in 20 libr3d/
#    libhalo files and does not compile on clang 23 (this is exactly how the
#    prior sci-misc/radiance-9999 emerge failed). The patch retypes those
#    vectors — the same typedefs r3d_common.h already uses in-tree (_Float16
#    for f16 codes, short for bf16 codes); bit-identical payloads, same
#    instructions. Verified: fdot2/wmma operand shapes compile and lower on
#    clang 23.1.4/gfx1100 before the tree build was attempted.
#
# 2. radiance-2.7.0-version-flag.patch
#    Upstream v2.7.0 has NO --version flag (main() accepts only --help/-h,
#    --check, --config FILE; the release version is compiled in as RAD_VERSION
#    from project(radiance VERSION 2.7.0) and reported by the /version route).
#    The patch adds a --version flag printing that compiled-in macro — the
#    value comes from the pinned tag's own CMakeLists, not a hardcoded string.
#
# Overlay placement: copy BOTH files plus files/ into
#   ~/.local/var/db/gentoo-alec-local-overlay/sci-misc/radiance/
#   radiance-2.7.0.ebuild   ->  sci-misc/radiance/radiance-2.7.0.ebuild
#   files/radiance-2.7.0-clang23-amdgcn-operand-types.patch
#   files/radiance-2.7.0-version-flag.patch
# then `emerge -1 sci-misc/radiance` (the overlay's
# package.accept_keywords/radiance line already exists).

EAPI=8

inherit cmake

SRC_URI="https://codeberg.org/StillDeadcode/radiance/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
S="${WORKDIR}/radiance"
KEYWORDS="~amd64"

DESCRIPTION="Modular inference engine for AMD accelerators (C++20 + HIP), gfx1100 build"
HOMEPAGE="https://codeberg.org/StillDeadcode/radiance"
LICENSE="Apache-2.0"
SLOT="0"

# Targets, not the toolchain: only gfx1100 kernels are ever compiled here.
# ROCm is Gentoo-packaged (no /opt/rocm): hipcc is /usr/bin/hipcc (clang 23).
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

# Recipe parity with the verified build on alight (docs/radiance-gfx1100-engine.md):
# host code via the eclass toolchain (gcc-15, /usr/bin/c++), device code via the
# HIP compiler CMake picks up (clang 23 / ROCm 10.2). The eclass sets
# -DCMAKE_INSTALL_PREFIX="${EPREFIX}/usr" itself, so RAD_DEFAULT_HOME compiles in
# as /usr/share/radiance, and src_install stages through DESTDIR="${D}" so
# portage owns every file. CMAKE_BUILD_TYPE=Release matches the verified direct
# build (device kernels are -O3 under both Release and RelWithDebInfo; host code
# differs by -O3/-g, and the verified artifact is the -O3 one).
CMAKE_BUILD_TYPE=Release

src_prepare() {
	# The cmake eclass defines no default src_prepare phase — cmake_src_prepare
	# must be called explicitly (it sets CMAKE_USE_DIR/BUILD_DIR and the
	# _CMAKE_PREPARE_HAS_RUN guard cmake_src_configure checks).
	cmake_src_prepare
	# clang-23 amdgcn builtin operand types (_Float16 / short); see header note 1.
	eapply "${FILESDIR}/${P}-clang23-amdgcn-operand-types.patch"
	# --version flag printing the compiled-in RAD_VERSION; see header note 2.
	eapply "${FILESDIR}/${P}-version-flag.patch"
}

src_configure() {
	# RAD_GPU_TARGETS: gfx1100 only — libr4d/libhalo (gfx12/gfx1151 families) skip
	# themselves when the intersection is empty. RAD_WITH_FFMPEG stays ON: Qwen4 is
	# multimodal, so keep media decoding available.
	#
	# NOTE: this eclass version reads the LOWERCASE `mycmakeargs` array. The
	# legacy uppercase MYCMAKEARGS path expands ${MYCMAKEARGS} without [@], so a
	# multi-element array there silently reaches cmake as only its FIRST element
	# (observed on this host: just -DRAD_WITH_HIP=ON, leaving RAD_BUILD_TESTS at
	# its ON default and the test-only emu_wmma11 shims to fail on clang 23).
	local mycmakeargs=(
		-DRAD_WITH_HIP=ON
		-DRAD_WITH_FFMPEG=ON
		-DRAD_GPU_TARGETS=gfx1100
		-DRAD_BUILD_TESTS=OFF
	)
	cmake_src_configure
}

src_install() {
	cmake_src_install
}

pkg_postinst() {
	local bin="${ED}/usr/bin/radiance"
	local home="${ED}/usr/share/radiance"
	elog "radiance installed: ${bin}"
	elog "plugin search path: compiled-in ${home} (RAD_DEFAULT_HOME)"
	elog "  kernels:       ${home}/kernels"
	elog "  architectures: ${home}/architectures"
	elog "  quantizers:    ${home}/quantizers"
	elog ""
	elog "smoke check: /usr/bin/radiance --version   (no model load, no endpoint)"
	elog "Runtime checks (model load) are deliberately NOT done here — they are"
	elog "user-side, gate-first-load."
}