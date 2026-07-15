#!/bin/bash
# 一次性创建名为 "WindowMaster Dev" 的自签名代码签名证书,导入登录钥匙串并信任。
# 之后 build_app.sh 会自动用它签名,签名身份稳定 —— 辅助功能授权不再每次失效。
#
# 过程中会弹出 1~2 个系统对话框(信任证书的授权、以及 codesign 首次用私钥),
# 按提示点"始终允许 / 允许"即可。全程只需一次。
set -euo pipefail

CERT_NAME="WindowMaster Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if security find-identity -v -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; then
    echo "证书「$CERT_NAME」已存在,无需重复创建。"
    exit 0
fi

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CERT_NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

echo "① 生成自签名证书…"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf"

# 私钥和证书分开导入,避开 OpenSSL 3 生成的 PKCS12 与 macOS 钥匙串的 MAC 不兼容问题
echo "② 导入登录钥匙串(私钥 + 证书)…"
security import "$WORK/key.pem" -k "$KEYCHAIN" \
    -T /usr/bin/codesign -T /usr/bin/security
security import "$WORK/cert.pem" -k "$KEYCHAIN" \
    -T /usr/bin/codesign -T /usr/bin/security

echo "③ 信任该证书用于代码签名(可能弹出授权对话框,请点允许)…"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

echo "④ 校验:"
security find-identity -v -p codesigning | grep "$CERT_NAME" || {
    echo "证书未被识别为有效签名身份,请检查上一步是否点了允许。" >&2
    exit 1
}
echo "完成。现在重新运行 ./scripts/build_app.sh 即可用稳定签名构建。"
