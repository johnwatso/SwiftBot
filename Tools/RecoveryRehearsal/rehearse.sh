#!/bin/zsh
# Rehearse using a private copy. No app targets, live clients or production data.
set -euo pipefail
umask 077
if (( $# != 2 )); then
    echo "Usage: $0 <Ruru checkout> <local development identity>" >&2
    exit 2
fi
ruru=${1:A}
here=${0:A:h}
src=$here/../../Sources/SwiftBot
lab=$(mktemp -d /private/tmp/swiftbot-recovery.XXXXXX)
trap 'rm -rf -- "$lab"' EXIT
mkdir "$lab/src" "$lab/src/Documentation"
cd "$lab/src"
cp -R "$ruru"/{Configuration,Resources,Sources,Tests,ruru.icon,LICENSE,project.yml} .
cp "$ruru/Documentation/ruru-status-v1.schema.json" Documentation/
# Build the participant from the exact published SwiftBot dependency, even
# when the local authority checkout contains unpublished client edits.
bot=${here:h:h}
lock="$bot/SwiftBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
url=https://github.com/johnwatso/ruru.git
index=0
while identity=$(plutil -extract "pins.$index.identity" raw "$lock" 2>/dev/null); do
    [[ "$identity" == ruru ]] && break
    (( ++index ))
done
[[ "$identity" == ruru && $(plutil -extract "pins.$index.location" raw "$lock") == "$url" ]] || {
    echo "Missing RuruClient package pin" >&2
    exit 1
}
revision=$(plutil -extract "pins.$index.state.revision" raw "$lock")
if ! [[ "$revision" =~ '^[0-9a-f]{40}$' ]] ||
   ! grep -Fqx "    revision: $revision" "$bot/project.yml" ||
   ! grep -Fq "revision = $revision;" "$bot/SwiftBot.xcodeproj/project.pbxproj"; then
    echo "Inconsistent SwiftBot package revision" >&2
    exit 1
fi
git init -q "$lab/pinned"
git -C "$lab/pinned" fetch --quiet --depth=1 --no-tags "$url" "$revision"
[[ $(git -C "$lab/pinned" rev-parse FETCH_HEAD) == "$revision" ]]
git -C "$lab/pinned" archive "$revision" Clients/RuruClient/{Package.swift,Sources,Tests} | tar -xf -
echo "Rehearsing SwiftBot with published RuruClient $revision"
participant=Tests/Chaos/Participant
cp "$src"/Services/{SwiftBotRecovery,DiscordGatewayConnection}.swift "$here/SimulatedGateway.swift" "$participant/"
# Include the real payload, state and diagnostics types without unrelated UI models.
{
    echo 'import Foundation'
    sed -n '/^enum BotStatus:/,/^}/p' "$src/Models/BotStateModels.swift"
    # Gateway startup needs the real idle text, but not the guild activity tracker.
    echo 'enum DiscordBotPresence {'
    sed -n '/^struct DiscordBotPresence {$/,/^}$/ { /^    static let idle = /p; }' "$src/Models/BotStateModels.swift"
    echo '}'
    sed -n '/^struct GatewayPayload:/,/^}/p; /^enum DiscordJSON:/,/^}/p' "$src/Models/GatewayModels.swift"
    sed -n '/^struct GatewayReconnectDiagnostic /,/^}/p; /^struct ConnectionDiagnostics /,/^}/p' "$src/AppModelTypes.swift"
} > "$participant/GatewayTypes.swift"
[[ $(grep -c '^    static let idle = ' "$participant/GatewayTypes.swift") == 1 ]] || {
    echo "Missing or ambiguous DiscordBotPresence.idle in BotStateModels.swift" >&2
    exit 1
}
# Fail closed if the generic worker hook ever changes.
hook='try await client.confirmApplicationReady(for: lease)'
[[ $(grep -Fc "$hook" "$participant/main.swift") == 1 ]]
sed -i '' "s/$hook/try await SimulatedGateway.check(lease)/" "$participant/main.swift"
grep -Fq 'try await SimulatedGateway.check(lease)' "$participant/main.swift"
xcodegen
pins=Ruru.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
mkdir -p "${pins:h}"
cp "$ruru/$pins" "$pins"
xcodebuild -project Ruru.xcodeproj -scheme RuruChaos -derivedDataPath "$lab/derived" \
    -disableAutomaticPackageResolution -skipPackageUpdates build-for-testing
"$ruru/Scripts/Chaos/rehearse_recovery.sh" "$lab/derived/Build/Products/Debug" "$2" | tee "$lab/result.log"
run=$(sed -n 's/^Rehearsal directory: //p' "$lab/result.log")
logs="$run/logs/application-confirmed"
for node in primary standby; do
    grep -q '"swiftbot_checks_passed"' "$logs/p-$node#1.jsonl"
    [[ $(grep -c 'application-ready' "$logs/proxy-$node.jsonl") == 1 ]]
    grep 'application-ready' "$logs/proxy-$node.jsonl" | grep -q '"status":200'
done
echo "SwiftBot rehearsal passed. Summary in $logs/summary.json"
