#!/bin/bash
# Use one per-user signing identity for local builds. Never install it as a
# trusted root or put private material in the project or the distribution.
set -euo pipefail
umask 077
app="${1:?Expected the path to the staged Narr8 app}"
directory="$HOME/Library/Developer/Narr8/LocalSigning"
mkdir -p "$directory"
if [[ ! -O "$directory" || -L "$directory" ]]; then
    echo "Expected a private signing directory owned by this user." >&2
    exit 1
fi
chmod 700 "$directory"
identity="$directory/Narr8.pem"
work="$(mktemp -d "$directory/build.XXXXXXXX")"
keychain="$work/signing.keychain-db"
cleanup() {
    if [[ -e "$keychain" ]]; then
        /usr/bin/security delete-keychain "$keychain" >/dev/null
    fi
    for file in "$work/key.pem" "$work/cert.pem" "$work/new.pem" "$work/import.p12"; do
        if [[ -f "$file" ]]; then unlink "$file"; fi
    done
    rmdir "$work"
}
trap cleanup EXIT

if [[ ! -e "$identity" ]]; then
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
        -subj '/CN=Narr8 Local Development/' -keyout "$work/key.pem" -out "$work/cert.pem" \
        -addext 'basicConstraints=critical,CA:FALSE' -addext 'keyUsage=critical,digitalSignature' \
        -addext 'extendedKeyUsage=critical,codeSigning'
    # Local file permissions protect the identity, like other development keys.
    cat "$work/key.pem" "$work/cert.pem" > "$work/new.pem"
    # Never overwrite another build's identity when two builds start together.
    ln "$work/new.pem" "$identity" || test -f "$identity"
fi
[[ -O "$identity" && -f "$identity" && ! -L "$identity" ]] || exit 1
chmod 600 "$identity"
fingerprint="$(/usr/bin/openssl x509 -in "$identity" -noout -sha1 -fingerprint | cut -d= -f2 | tr -d :)"
[[ "$fingerprint" =~ ^[A-Fa-f0-9]{40}$ ]] || exit 1

# Limit the import and ACL changes to a disposable, dedicated keychain.
password="$(/usr/bin/openssl rand -hex 32)"
/usr/bin/openssl pkcs12 -export -in "$identity" -inkey "$identity" -out "$work/import.p12" -passout stdin <<< "$password"
/usr/bin/security create-keychain -p "$password" "$keychain"
/usr/bin/security unlock-keychain -p "$password" "$keychain"
/usr/bin/security import "$work/import.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign -x >/dev/null
/usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
/usr/bin/codesign --force --sign "$fingerprint" --keychain "$keychain" --timestamp=none "$app"
