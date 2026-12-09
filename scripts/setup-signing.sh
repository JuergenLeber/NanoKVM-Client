#!/bin/sh
# Schreibt Config/Local.xcconfig mit der Team-ID und erzeugt das Xcode-Projekt neu.
#
#   scripts/setup-signing.sh            Team-ID aus dem „Apple Development“-Zertifikat im Schlüsselbund
#   scripts/setup-signing.sh ABCDE12345 Team-ID ausdrücklich angeben
set -eu
cd "$(dirname "$0")/.."

team="${1:-}"
if [ -z "$team" ]; then
    # Die Team-ID steht im Feld OU des Zertifikats.
    teams=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
        | awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{printf "%s", c | "openssl x509 -noout -subject"; close("openssl x509 -noout -subject")}' \
        | sed -n 's/.*OU=\([A-Z0-9]\{10\}\).*/\1/p' | sort -u)
    count=$(printf '%s\n' "$teams" | grep -c . || true)
    if [ "$count" -eq 0 ]; then
        echo "Kein „Apple Development“-Zertifikat gefunden. In Xcode unter Einstellungen → Accounts" >&2
        echo "anmelden oder die Team-ID angeben: $0 <TEAM_ID>" >&2
        exit 1
    elif [ "$count" -gt 1 ]; then
        echo "Mehrere Teams gefunden, bitte eins angeben: $0 <TEAM_ID>" >&2
        printf '  %s\n' $teams >&2
        exit 1
    fi
    team="$teams"
fi

cat > Config/Local.xcconfig <<XC
// Erzeugt von scripts/setup-signing.sh – nicht einchecken.
DEVELOPMENT_TEAM = $team
XC
echo "Team-ID $team → Config/Local.xcconfig"

if command -v xcodegen >/dev/null; then xcodegen generate --quiet; fi
