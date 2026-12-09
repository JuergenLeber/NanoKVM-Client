#!/bin/sh
# Writes Config/Local.xcconfig with the team ID and regenerates the Xcode project.
#
#   scripts/setup-signing.sh            team ID from the "Apple Development" certificate in the Keychain
#   scripts/setup-signing.sh ABCDE12345 specify the team ID explicitly
set -eu
cd "$(dirname "$0")/.."

team="${1:-}"
if [ -z "$team" ]; then
    # The team ID is in the certificate's OU field.
    teams=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
        | awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{printf "%s", c | "openssl x509 -noout -subject"; close("openssl x509 -noout -subject")}' \
        | sed -n 's/.*OU=\([A-Z0-9]\{10\}\).*/\1/p' | sort -u)
    count=$(printf '%s\n' "$teams" | grep -c . || true)
    if [ "$count" -eq 0 ]; then
        echo "No \"Apple Development\" certificate found. Sign in under Xcode → Settings → Accounts" >&2
        echo "or pass the team ID: $0 <TEAM_ID>" >&2
        exit 1
    elif [ "$count" -gt 1 ]; then
        echo "Several teams found, please pick one: $0 <TEAM_ID>" >&2
        printf '  %s\n' $teams >&2
        exit 1
    fi
    team="$teams"
fi

cat > Config/Local.xcconfig <<XC
// Created by scripts/setup-signing.sh – do not check in.
DEVELOPMENT_TEAM = $team
XC
echo "Team ID $team → Config/Local.xcconfig"

if command -v xcodegen >/dev/null; then xcodegen generate --quiet; fi
