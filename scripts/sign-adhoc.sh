#!/bin/sh
# 用现成的描述文件和 p12 证书给已编译（未签名）的 MeshNet.app 重签名，用于 Ad Hoc 真机测试。
# 证书只导入一个临时钥匙串，结束后删除，不改动登录钥匙串。证书、密码不要放进仓库。
#
# 用法：scripts/sign-adhoc.sh <MeshNet.app> <profile.mobileprovision> <certificate.p12> <密码文件> <App Group>
# 密码文件可以只有密码，也可以是"说明: 密码"的形式（取最后一个冒号之后的内容）。
#
# 先编译（Bundle ID 前缀、App Group 必须与描述文件一致）：
#   xcodebuild -project MeshNet.xcodeproj -scheme MeshNet -configuration Release -destination 'generic/platform=iOS' \
#     -derivedDataPath build/adhoc CODE_SIGNING_ALLOWED=NO MESH_BUNDLE_PREFIX=<描述文件的 Bundle ID> MESH_APP_GROUP=<App Group> build
set -eu
APP=$1 PROFILE=$2 P12=$3 PWFILE=$4 GROUP=$5

TMP=$(mktemp -d)
chmod 700 "$TMP"
KC="$TMP/sign.keychain-db"
KCPASS=$(uuidgen)
OLD_KCS=$(security list-keychains -d user | tr -d '"')
cleanup() {
	security list-keychains -d user -s $OLD_KCS >/dev/null 2>&1 || true
	security delete-keychain "$KC" >/dev/null 2>&1 || true
	rm -rf "$TMP"
}
trap cleanup EXIT

security create-keychain -p "$KCPASS" "$KC"
security set-keychain-settings "$KC"
security unlock-keychain -p "$KCPASS" "$KC"
P12PASS=$(sed -E 's/.*:[[:space:]]*//' "$PWFILE" | tr -d '\r\n')
# 有些 p12 的加密方式 security 解不开：用 openssl 在临时目录里重新封装一次再导入
printf '%s' "$P12PASS" > "$TMP/p12pass"
openssl pkcs12 -in "$P12" -passin "file:$TMP/p12pass" -nodes -out "$TMP/identity.pem" 2>/dev/null
openssl pkcs12 -export -in "$TMP/identity.pem" -passout "pass:$KCPASS" -out "$TMP/repacked.p12"
rm -f "$TMP/p12pass" "$TMP/identity.pem"
security import "$TMP/repacked.p12" -k "$KC" -P "$KCPASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KCPASS" "$KC" >/dev/null
security list-keychains -d user -s "$KC" $OLD_KCS
IDENTITY=$(security find-identity -v -p codesigning "$KC" | awk 'NR==1 {print $2}')
[ -n "$IDENTITY" ] || { echo "p12 里没有可用的签名证书" >&2; exit 1; }

# 描述文件里的团队与 App ID
security cms -D -i "$PROFILE" > "$TMP/profile.plist"
APPID=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$TMP/profile.plist")
TEAM=$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$TMP/profile.plist")
GTA=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:get-task-allow' "$TMP/profile.plist")
echo "证书 $IDENTITY，团队 $TEAM，App ID $APPID"

# 只申请用到的能力：Packet Tunnel、App Group
cat > "$TMP/ent.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>application-identifier</key><string>$APPID</string>
	<key>com.apple.developer.team-identifier</key><string>$TEAM</string>
	<key>com.apple.developer.networking.networkextension</key><array><string>packet-tunnel-provider</string></array>
	<key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>
	<key>keychain-access-groups</key><array><string>$TEAM.*</string></array>
	<key>get-task-allow</key><$GTA/>
</dict>
</plist>
PLIST

sign() {
	cp "$PROFILE" "$1/embedded.mobileprovision"
	codesign -f -s "$IDENTITY" --keychain "$KC" --entitlements "$TMP/ent.plist" --generate-entitlement-der "$1"
}
for appex in "$APP"/PlugIns/*.appex; do
	[ -d "$appex" ] && sign "$appex"
done
sign "$APP"
codesign --verify --deep --strict "$APP" && echo "签名完成：$APP"
