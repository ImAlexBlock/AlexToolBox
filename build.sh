#!/bin/bash
# 构建 AlexToolBox.app：release 构建 → 组装 bundle → 签名。
#
# 签名身份决定钥匙串条目的 ACL 和 TCC 授权能否跨构建保留：
# ad-hoc 签名的 designated requirement 是 cdhash，每次构建都变，于是每次重装都要重新
# 输入登录钥匙串密码、重新授权辅助功能/蓝牙。用固定证书签名后 DR 变成
# `identifier "dev.alexblock.alextoolbox" and certificate leaf = H"…"`，点一次「始终允许」即长期有效。
# 没有可用证书时才退回 ad-hoc。可用 CODESIGN_IDENTITY 覆盖。
#
# SwiftUI 的宏插件只在 Xcode 工具链里提供，Command Line Tools 缺失时显式指定 Xcode。
set -euo pipefail

cd "$(dirname "$0")"

export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

APP="build/AlexToolBox.app"
CONTENTS="$APP/Contents"

swift build -c release --product AlexToolBox
BIN_PATH=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN_PATH/AlexToolBox" "$CONTENTS/MacOS/AlexToolBox"
cp Resources/Info.plist "$CONTENTS/Info.plist"

IDENTITY=${CODESIGN_IDENTITY:-}
if [[ -z "$IDENTITY" ]]; then
    # 优先固定证书；自签证书即可，TCC 与钥匙串 ACL 只比对签名与 DR，不要求公证。
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/^[[:space:]]*[0-9]*) \([0-9A-F]\{40\}\) ".*"$/\1/p' \
        | head -1)
fi
if [[ -z "$IDENTITY" ]]; then
    echo "warning: 未找到代码签名证书，退回 ad-hoc 签名（每次构建都会重弹钥匙串授权）" >&2
    IDENTITY=-
fi

codesign --force --sign "$IDENTITY" --identifier dev.alexblock.alextoolbox "$APP"
codesign --verify --verbose=1 "$APP"

echo "$(pwd)/$APP"
