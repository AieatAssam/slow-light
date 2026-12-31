#!/bin/sh
# Signed device build, from the project root:  sh tools/ios_signed.sh
# The team comes from the signing certificate in this Mac's keychain, so it never has to be written into the repo.
# Uses the provisioning profile already on the Mac. Add --refresh when the profile is missing, expired or older than
# the certificate: Xcode then registers what it needs with your Apple account and fetches a new one.
set -e
refresh=
case $#:${1:-} in
0:) ;;
1:--refresh) refresh=-allowProvisioningUpdates;;
*) echo "usage: ios_signed.sh [--refresh]"; exit 2;;
esac
team=$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject -nameopt multiline | sed -n 's/ *organizationalUnitName *= *//p')
test -n "$team" || { echo "No Apple Development certificate in the keychain"; exit 1; }
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" xcodebuild -quiet -project SlowLight.xcodeproj -scheme SlowLight \
	-configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/ios/derived $refresh \
	CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" PROVISIONING_PROFILE_SPECIFIER="" DEVELOPMENT_TEAM="$team" build
app=build/ios/derived/Build/Products/Release-iphoneos/SlowLight.app
codesign --verify --deep --strict "$app"
echo "Signed: $app"
