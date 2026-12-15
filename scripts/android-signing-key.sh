#!/bin/bash
# Makes the key the Android app's releases are signed with, once, and gives it to GitHub as the repository's secrets
# ANDROID_KEYSTORE_BASE64 and ANDROID_KEYSTORE_PASSWORD (.github/workflows/android.yml reads them).
#   scripts/android-signing-key.sh [key file]   default: ~/Documents/financy-android-key.p12
# Keep the key file and its password safe, e.g. in your password manager: every release must be signed with this same
# key, or phones refuse to install it over the last one. Needs keytool (a JDK) and gh, signed in.
set -euo pipefail

key=${1:-$HOME/Documents/financy-android-key.p12}
repo=rjdestigter/financy
if [[ -e "$key" ]]; then
  echo "$key is there already: it's your key. Remove it only if no release was ever signed with it."
  echo "To give GitHub this key again: base64 < \"$key\" | gh secret set ANDROID_KEYSTORE_BASE64 --repo $repo"
  echo "and: gh secret set ANDROID_KEYSTORE_PASSWORD --repo $repo   (it asks for the password)"
  exit 1
fi
keytool=keytool
for k in "${JAVA_HOME:-/none}/bin/keytool" /opt/homebrew/opt/openjdk@17/bin/keytool /usr/local/opt/openjdk@17/bin/keytool; do
  [[ -x "$k" ]] && { keytool=$k; break; }
done
"$keytool" -help > /dev/null 2>&1 || { echo "keytool not found: install a JDK, e.g. brew install openjdk@17"; exit 1; }
gh auth status > /dev/null 2>&1 || { echo "Sign in to GitHub first: gh auth login"; exit 1; }

password=$(openssl rand -base64 24 | tr -d '/+=')
# About 27 years. A PKCS12 file has one password, for the file and the key in it.
FINANCY_PW="$password" "$keytool" -genkeypair -keystore "$key" -storetype PKCS12 -storepass:env FINANCY_PW \
  -alias financy -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Financy"
chmod 600 "$key"

# Shown before the upload, so a failed upload never leaves a key whose password is lost.
cat << EOF

The key is made. Save both in your password manager now: without them, no later release can install over this one.
  the file  $key
  password  $password

EOF

base64 < "$key" | gh secret set ANDROID_KEYSTORE_BASE64 --repo "$repo"
printf '%s' "$password" | gh secret set ANDROID_KEYSTORE_PASSWORD --repo "$repo"

cat << EOF
Done: GitHub has the key as two secrets. The next release you publish gets a signed APK. To sign one you've already
published:
  gh workflow run android.yml --repo $repo -f tag=<its tag>
EOF
