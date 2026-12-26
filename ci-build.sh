#!/bin/bash
#
# PullOver X CI 环境准备 + 打包入口。
#
# 在 macOS runner 上准备 Theos 头/链接桩，把仓库内 deps（roothide 头与
# tbd、AltList 框架桩）铺到 $THEOS_ROOT 对应搜索路径，再调用基线打包脚本
# roothide.sh / rootless.sh。
#
# Usage:
#   ./ci-build.sh [roothide|rootless]
#
set -euo pipefail

# Theos 根目录：CI 里由 workflow 检出到 $GITHUB_WORKSPACE/theos，本地默认 /opt/theos。
THEOS_ROOT="${THEOS:-/opt/theos}"

SCHEME="${1:-roothide}"
case "$SCHEME" in
  roothide) PACK_SCRIPT="roothide.sh" ;;
  rootless) PACK_SCRIPT="rootless.sh" ;;
  *) echo "error: unknown scheme '$SCHEME' (use roothide|rootless)" >&2; exit 1 ;;
esac

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$project_dir"

# ---- Make 工具 ---------------------------------------------------------------
# 打包走 theos 的 aggregate `make package`；macOS 自带 GNU make（3.81）够用，
# Intel 镜像上不装 Homebrew 也能跑（SneakyCam 的 intel 入口就是这么跑的）。
# 若 runner 上装了 brew 的 make，则优先用 gmake。
MAKE_BIN="$(command -v gmake || command -v make || true)"
[[ -n "$MAKE_BIN" ]] || { echo "error: no make/gmake found" >&2; exit 1; }
printf 'make: %s\n' "$MAKE_BIN"
export MAKE_BIN

# 签名统一走系统 codesign（不装 ldid）：与 SneakyCam 的 intel 入口同口径。
export TARGET_CODESIGN="${TARGET_CODESIGN:-codesign}"
export TARGET_CODESIGN_FLAGS="${TARGET_CODESIGN_FLAGS:--f -s -}"

# ---- Restore or install Theos -----------------------------------------------
if [ ! -d $THEOS_ROOT ]; then
  sudo mkdir -p /opt
  sudo chown -R "$USER" /opt
  git clone --depth=1 https://github.com/theos/theos.git $THEOS_ROOT
fi

# ---- Supplementary headers (Preferences / rootless) ---------------------------
if [ ! -f $THEOS_ROOT/vendor/include/substrate.h ] || \
   [ ! -f $THEOS_ROOT/vendor/include/Preferences/Preferences.h ]; then
  mkdir -p $THEOS_ROOT/vendor/include
  git clone --depth=1 https://github.com/theos/headers.git /tmp/theos-headers
  cp -R /tmp/theos-headers/. $THEOS_ROOT/vendor/include/
  rm -rf $THEOS_ROOT/vendor/include/.git
  rm -rf /tmp/theos-headers
fi

# Standalone substrate.h (theos/headers ships a broken symlink).
rm -f $THEOS_ROOT/vendor/include/substrate.h
printf '%s\n' \
  '#ifndef _SUBSTRATE_H' \
  '#define _SUBSTRATE_H' \
  '#include <objc/runtime.h>' \
  '#ifdef __cplusplus' \
  'extern "C" {' \
  '#endif' \
  'void MSHookMessageEx(Class _class, SEL sel, IMP imp, IMP *result);' \
  'void MSHookFunction(void *symbol, void *replace, void **result);' \
  '#ifdef __cplusplus' \
  '}' \
  '#endif' \
  '#endif' \
  > $THEOS_ROOT/vendor/include/substrate.h

# ---- Link stub tbds ----------------------------------------------------------
mkdir -p $THEOS_ROOT/vendor/lib/iphone/roothide \
         $THEOS_ROOT/vendor/lib/iphone/rootless \
         $THEOS_ROOT/lib/iphone/roothide \
         $THEOS_ROOT/lib/iphone/rootless

# theos checks for vendor/include/.git and vendor/lib/.git as submodule markers
# before-all. Shallow clone leaves them absent; create the markers so the check
# passes (headers/stubs are laid down manually above).
touch $THEOS_ROOT/vendor/include/.git $THEOS_ROOT/vendor/lib/.git

# libsubstrate.tbd — MSHookMessageEx / MSHookFunction.
cat > $THEOS_ROOT/vendor/lib/libsubstrate.tbd <<'TBD'
--- !tapi-tbd
tbd-version:     4
targets:         [ arm64-ios, arm64e-ios, armv7-ios, armv7s-ios ]
install-name:    '@loader_path/.jbroot/usr/lib/libsubstrate.dylib'
current-version: 0
compatibility-version: 0
exports:
  - targets:      [ arm64-ios, arm64e-ios, armv7-ios, armv7s-ios ]
    symbols:      [ _MSHookMessageEx, _MSHookFunction ]
...
TBD
for S in roothide rootless; do
  cp $THEOS_ROOT/vendor/lib/libsubstrate.tbd \
     $THEOS_ROOT/vendor/lib/iphone/$S/libsubstrate.tbd
done

# libroothide.tbd — roothide scheme links -lroothide.
cp deps/roothide/roothide/libroothide.tbd \
   $THEOS_ROOT/vendor/lib/iphone/roothide/libroothide.tbd

# libroot.tbd — rootless scheme links -lroot. Stub the same path-resolution
# symbols exported by libroothide so rootless builds link cleanly.
cat > $THEOS_ROOT/vendor/lib/libroot.tbd <<'TBD'
--- !tapi-tbd
tbd-version:     4
targets:         [ arm64-ios, arm64e-ios ]
install-name:    /var/jb/usr/lib/libroot.dylib
current-version: 0
compatibility-version: 0
exports:
  - targets:      [ arm64-ios, arm64e-ios ]
    symbols:      [ __Z6jbrootNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEE,
                    __Z6jbrootP8NSString, __Z6rootfsNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEE,
                    __Z6rootfsP8NSString, _jbrand, _jbroot, _jbroot_alloc, _jbrootat_alloc,
                    _rootfs, _rootfs_alloc ]
...
TBD
cp $THEOS_ROOT/vendor/lib/libroot.tbd \
   $THEOS_ROOT/vendor/lib/iphone/rootless/libroot.tbd

# ---- dm.pl packaging script (theos submodule, not cloned shallow) ------------
# bin/dm.pl in theos is a symlink into vendor/dm.pl/dm.pl; the shallow clone
# leaves that target empty, so the gmake package check reports "requires dm.pl".
mkdir -p $THEOS_ROOT/vendor/dm.pl
cp deps/dm.pl/dm.pl $THEOS_ROOT/vendor/dm.pl/dm.pl
chmod +x $THEOS_ROOT/vendor/dm.pl/dm.pl

# ---- roothide package scheme module -----------------------------------------
# Mainline theos ships no roothide scheme; install the bundled module so the
# gmake package step recognizes THEOS_PACKAGE_SCHEME=roothide.
mkdir -p $THEOS_ROOT/vendor/mod
cp -R deps/roothide-mod/roothide $THEOS_ROOT/vendor/mod/roothide

# ---- roothide headers ---------------------------------------------------------
mkdir -p $THEOS_ROOT/vendor/include/roothide
cp deps/roothide/roothide.h $THEOS_ROOT/vendor/include/roothide.h
cp deps/roothide/roothide/roothide.h \
   deps/roothide/roothide/stub.h \
   deps/roothide/roothide/module.modulemap \
   $THEOS_ROOT/vendor/include/roothide/

# ---- AltList framework stub + headers ----------------------------------------
# clang resolves <AltList/...h> through FRAMEWORK_SEARCH_PATHS and looks inside
# the framework's Headers/ dir, so headers live next to each scheme's tbd stub.
mkdir -p $THEOS_ROOT/lib/iphone/roothide/AltList.framework/Headers \
         $THEOS_ROOT/lib/iphone/rootless/AltList.framework/Headers
cp deps/altlist/roothide/AltList.framework/AltList.tbd \
   $THEOS_ROOT/lib/iphone/roothide/AltList.framework/AltList.tbd
cp deps/altlist/rootless/AltList.framework/AltList.tbd \
   $THEOS_ROOT/lib/iphone/rootless/AltList.framework/AltList.tbd
for S in roothide rootless; do
  cp deps/altlist/Headers/AltList/*.h \
     $THEOS_ROOT/lib/iphone/$S/AltList.framework/Headers/
done
# Vendor include fallback (header-search path, in addition to framework path).
mkdir -p $THEOS_ROOT/vendor/include/AltList
cp deps/altlist/Headers/AltList/*.h $THEOS_ROOT/vendor/include/AltList/

# ---- Sanity check -------------------------------------------------------------
ls $THEOS_ROOT/vendor/include/substrate.h \
   $THEOS_ROOT/vendor/include/Preferences/Preferences.h \
   $THEOS_ROOT/vendor/lib/iphone/roothide/libsubstrate.tbd \
   $THEOS_ROOT/vendor/lib/iphone/rootless/libsubstrate.tbd
ls $THEOS_ROOT/vendor/lib/iphone/roothide/libroothide.tbd \
   $THEOS_ROOT/vendor/lib/iphone/rootless/libroot.tbd
ls $THEOS_ROOT/lib/iphone/roothide/AltList.framework/AltList.tbd \
   $THEOS_ROOT/lib/iphone/rootless/AltList.framework/AltList.tbd
ls $THEOS_ROOT/lib/iphone/roothide/AltList.framework/Headers/ATLApplicationListMultiSelectionController.h
ls $THEOS_ROOT/lib/iphone/rootless/AltList.framework/Headers/ATLApplicationListMultiSelectionController.h

# ---- Build --------------------------------------------------------------------
bash "$PACK_SCRIPT"
