#!/usr/bin/env bash
# Print a stable codesign identity on stdout. Diagnostics go to stderr.
# Ad-hoc signatures change the cdhash every rebuild, so macOS drops the
# Accessibility grant. The same certificate keeps the designated requirement.
set -euo pipefail

LOCAL_NAME="Seto Local Signing"

identity_name() {
    python3 -c 'import sys
line = sys.stdin.read()
start = line.find("\"")
end = line.rfind("\"")
if start >= 0 and end > start:
    print(line[start + 1:end])
'
}

first_matching() {
    local needle="$1"
    security find-identity -v -p codesigning 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            *"$needle"*)
                printf '%s\n' "$line" | identity_name
                break
                ;;
        esac
    done
}

if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    printf '%s\n' "$SIGNING_IDENTITY"
    exit 0
fi

if name="$(first_matching "Apple Development:")"; [[ -n "$name" ]]; then
    echo "서명: Apple Development 인증서 (${name})" >&2
    printf '%s\n' "$name"
    exit 0
fi

if name="$(first_matching "Developer ID Application:")"; [[ -n "$name" ]]; then
    echo "서명: Developer ID Application 인증서 (${name})" >&2
    printf '%s\n' "$name"
    exit 0
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"${LOCAL_NAME}\""; then
    echo "서명: 기존 로컬 인증서 ${LOCAL_NAME}" >&2
    printf '%s\n' "$LOCAL_NAME"
    exit 0
fi

echo "서명: 로그인 키체인에 '${LOCAL_NAME}' 인증서를 한 번 만듭니다." >&2
echo "같은 인증서로 다시 서명하면 손쉬운 사용 권한이 빌드 사이에 유지됩니다." >&2

login="${HOME}/Library/Keychains/login.keychain-db"
if [[ ! -f "$login" ]]; then
    login="${HOME}/Library/Keychains/login.keychain"
fi
if [[ ! -f "$login" ]]; then
    echo "로그인 키체인을 찾지 못했습니다." >&2
    echo "키체인 접근에서 로그인 키체인을 연 뒤 다시 ./build.sh 를 실행하세요." >&2
    exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/ext.cnf" <<'EOF'
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -new -newkey rsa:2048 -nodes \
    -keyout "$work/key.pem" \
    -out "$work/csr.pem" \
    -subj "/CN=${LOCAL_NAME}"
openssl x509 -req -days 3650 \
    -in "$work/csr.pem" \
    -signkey "$work/key.pem" \
    -out "$work/cert.pem" \
    -extfile "$work/ext.cnf"
openssl pkcs12 -export \
    -inkey "$work/key.pem" \
    -in "$work/cert.pem" \
    -out "$work/seto.p12" \
    -passout pass:seto-local

if ! security import "$work/seto.p12" -k "$login" -P seto-local -f pkcs12 -A \
    -T /usr/bin/codesign -T /usr/bin/security; then
    echo "로그인 키체인이 잠겨 인증서를 넣지 못했습니다." >&2
    echo "키체인 접근에서 로그인 키체인 잠금을 해제한 뒤 다시 ./build.sh 를 실행하세요." >&2
    exit 1
fi

if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "\"${LOCAL_NAME}\""; then
    echo "인증서를 넣었지만 codesign 용도로 보이지 않습니다." >&2
    echo "키체인 접근에서 '${LOCAL_NAME}'을 열고 codesign 사용을 '항상 허용'으로 둔 뒤 다시 실행하세요." >&2
    exit 1
fi

echo "서명: 로컬 인증서 ${LOCAL_NAME}을 만들었습니다." >&2
echo "처음 codesign이 키 사용을 물으면 '항상 허용'을 고르세요." >&2
echo "대화 상자 없이 쓰려면 로그인 키체인 암호로 다음을 한 번 실행하세요:" >&2
echo "  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k '<로그인 암호>' \"$login\"" >&2
printf '%s\n' "$LOCAL_NAME"
