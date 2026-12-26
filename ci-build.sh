#!/bin/bash
#
# PullOver X CI 环境准备 + 打包入口。
#
# 在 macOS runner 上准备 Theos 头/链接桩，把仓库内 deps（roothide 头与
# tbd、AltList 框架桩）铺到 /opt/theos 对应搜索路径，再调用基线打包脚本
# roothide.sh / rootless.sh。
#
# Usage:
#   ./ci-build.sh [roothide|rootless]
#
set -euo pipefail

SCHEME="${1:-roothide}"
case "$SCHEME" in
  roothide) PACK_SCRIPT="roothide.sh" ;;
  rootless) PACK_SCRIPT="rootless.sh" ;;
  *) echo "error: unknown scheme '$SCHEME' (use roothide|rootless)" >&2; exit 1 ;;
esac

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$project_dir"

# ---- Install ldid & dpkg & GNU make -----------------------------------------
# Homebrew's `make` formula ships the gmake binary required by the Theos
# aggregate packaging step.
brew update >/dev/null
brew install ldid dpkg make
# Homebrew 前缀随宿主架构不同（Apple Silicon 是 /opt/homebrew，Intel 是 /usr/local），
# 用 brew --prefix 取实际值，避免 Intel runner 上 gmake/ldid 找不到。
echo "$(brew --prefix)/bin" >> "$GITHUB_PATH"
command -v gmake || { echo "error: gmake not found after installing make" >&2; exit 1; }

# ---- Restore or install Theos -----------------------------------------------
if [ ! -d /opt/theos ]; then
  sudo mkdir -p /opt
  sudo chown -R "$USER" /opt
  git clone --depth=1 https://github.com/theos/theos.git /opt/theos
fi

# ---- Supplementary headers (Preferences / rootless) ---------------------------
if [ ! -f /opt/theos/vendor/include/substrate.h ] || \
   [ ! -f /opt/theos/vendor/include/Preferences/Preferences.h ]; then
  mkdir -p /opt/theos/vendor/include
  git clone --depth=1 https://github.com/theos/headers.git /tmp/theos-headers
  cp -R /tmp/theos-headers/. /opt/theos/vendor/include/
  rm -rf /opt/theos/vendor/include/.git
  rm -rf /tmp/theos-headers
fi

# Standalone substrate.h (theos/headers ships a broken symlink).
rm -f /opt/theos/vendor/include/substrate.h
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
  > /opt/theos/vendor/include/substrate.h

# ---- Link stub tbds ----------------------------------------------------------
mkdir -p /opt/theos/vendor/lib/iphone/roothide \
         /opt/theos/vendor/lib/iphone/rootless \
         /opt/theos/lib/iphone/roothide \
         /opt/theos/lib/iphone/rootless

# theos checks for vendor/include/.git and vendor/lib/.git as submodule markers
# before-all. Shallow clone leaves them absent; create the markers so the check
# passes (headers/stubs are laid down manually above).
touch /opt/theos/vendor/include/.git /opt/theos/vendor/lib/.git

# libsubstrate.tbd — MSHookMessageEx / MSHookFunction.
cat > /opt/theos/vendor/lib/libsubstrate.tbd <<'TBD'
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
  cp /opt/theos/vendor/lib/libsubstrate.tbd \
     /opt/theos/vendor/lib/iphone/$S/libsubstrate.tbd
done

# libroothide.tbd — roothide scheme links -lroothide.
cp deps/roothide/roothide/libroothide.tbd \
   /opt/theos/vendor/lib/iphone/roothide/libroothide.tbd

# libroot.tbd — rootless scheme links -lroot. Stub the same path-resolution
# symbols exported by libroothide so rootless builds link cleanly.
cat > /opt/theos/vendor/lib/libroot.tbd <<'TBD'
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
cp /opt/theos/vendor/lib/libroot.tbd \
   /opt/theos/vendor/lib/iphone/rootless/libroot.tbd

# ---- dm.pl packaging script (theos submodule, not cloned shallow) ------------
# bin/dm.pl in theos is a symlink into vendor/dm.pl/dm.pl; the shallow clone
# leaves that target empty, so the gmake package check reports "requires dm.pl".
mkdir -p /opt/theos/vendor/dm.pl
cp deps/dm.pl/dm.pl /opt/theos/vendor/dm.pl/dm.pl
chmod +x /opt/theos/vendor/dm.pl/dm.pl

# ---- roothide package scheme module -----------------------------------------
# Mainline theos ships no roothide scheme; install the bundled module so the
# gmake package step recognizes THEOS_PACKAGE_SCHEME=roothide.
mkdir -p /opt/theos/vendor/mod
cp -R deps/roothide-mod/roothide /opt/theos/vendor/mod/roothide

# ---- roothide headers ---------------------------------------------------------
mkdir -p /opt/theos/vendor/include/roothide
cp deps/roothide/roothide.h /opt/theos/vendor/include/roothide.h
cp deps/roothide/roothide/roothide.h \
   deps/roothide/roothide/stub.h \
   deps/roothide/roothide/module.modulemap \
   /opt/theos/vendor/include/roothide/

# ---- AltList framework stub + headers ----------------------------------------
# clang resolves <AltList/...h> through FRAMEWORK_SEARCH_PATHS and looks inside
# the framework's Headers/ dir, so headers live next to each scheme's tbd stub.
mkdir -p /opt/theos/lib/iphone/roothide/AltList.framework/Headers \
         /opt/theos/lib/iphone/rootless/AltList.framework/Headers
cp deps/altlist/roothide/AltList.framework/AltList.tbd \
   /opt/theos/lib/iphone/roothide/AltList.framework/AltList.tbd
cp deps/altlist/rootless/AltList.framework/AltList.tbd \
   /opt/theos/lib/iphone/rootless/AltList.framework/AltList.tbd
for S in roothide rootless; do
  cp deps/altlist/Headers/AltList/*.h \
     /opt/theos/lib/iphone/$S/AltList.framework/Headers/
done
# Vendor include fallback (header-search path, in addition to framework path).
mkdir -p /opt/theos/vendor/include/AltList
cp deps/altlist/Headers/AltList/*.h /opt/theos/vendor/include/AltList/

# ---- Sanity check -------------------------------------------------------------
ls /opt/theos/vendor/include/substrate.h \
   /opt/theos/vendor/include/Preferences/Preferences.h \
   /opt/theos/vendor/lib/iphone/roothide/libsubstrate.tbd \
   /opt/theos/vendor/lib/iphone/rootless/libsubstrate.tbd
ls /opt/theos/vendor/lib/iphone/roothide/libroothide.tbd \
   /opt/theos/vendor/lib/iphone/rootless/libroot.tbd
ls /opt/theos/lib/iphone/roothide/AltList.framework/AltList.tbd \
   /opt/theos/lib/iphone/rootless/AltList.framework/AltList.tbd
ls /opt/theos/lib/iphone/roothide/AltList.framework/Headers/ATLApplicationListMultiSelectionController.h
ls /opt/theos/lib/iphone/rootless/AltList.framework/Headers/ATLApplicationListMultiSelectionController.h

# ---- Build --------------------------------------------------------------------
bash "$PACK_SCRIPT"
