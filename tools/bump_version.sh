#!/bin/sh
# Stamp the app with version YYYY.M.D.N, where N restarts at 1 each day.
# With no argument the next N comes from the version in SlowLight.xcodeproj; CI passes the release version instead.
# Apple allows at most three integers per field, so iOS gets YYYY.M.D plus build YYMMDDNN, which caps at 99 builds a day.
set -eu
cd "$(dirname "$0")/.."
project=SlowLight.xcodeproj/project.pbxproj
if [ $# -gt 0 ]; then
    full=$1
else
    today=$(date +%Y.%-m.%-d)
    last=$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION = \(.*\);$/\1/p' "$project" | head -n 1)
    n=1
    case $last in
        "$(date +%y%m%d)"[0-9][0-9]) n=${last#??????}; n=$((${n#0} + 1));;
    esac
    full="$today.$n"
fi
echo "$full" | grep -Eq '^20[0-9]{2}\.([1-9]|1[0-2])\.([1-9]|[12][0-9]|3[01])\.([1-9]|[1-9][0-9])$' || { echo "bad version: $full" >&2; exit 1; }
IFS=. read -r y m d n <<EOF
$full
EOF
today="$y.$m.$d" code=$(printf '%02d%02d%02d%02d' $((y - 2000)) "$m" "$d" "$n")
for key in MARKETING_VERSION CURRENT_PROJECT_VERSION; do
    grep -q "^[[:space:]]*$key = .*;$" "$project" || { echo "no $key in $project" >&2; exit 1; }
done
export today code
perl -pi -e '
  s/^(\s*MARKETING_VERSION = ).*;$/$1$ENV{today};/;
  s/^(\s*CURRENT_PROJECT_VERSION = ).*;$/$1$ENV{code};/;
' "$project"
echo "$full"
