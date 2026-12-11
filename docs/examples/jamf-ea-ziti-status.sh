#!/bin/sh
#
# Jamf Pro extension attribute for Ziti Desktop Edge (macOS). Prints one line, for example:
#   2.61 (680), Connected, settings locked, intercept only, 2 identities (2 enrolled, 0 blocked), 1 managed network (1 of 1 identities enrolled), report from 2026-12-10
#
# The connection status comes from the system. The rest comes from the status report the app keeps for the logged-in
# user (status.plist in its app group container), as of the app's last run. The user can change or delete that file, so
# use it to spot problems, not as proof of compliance. The script reads it as root, so it only accepts a small regular
# file owned by the user, and reads it once.
#
# To report a single value instead, e.g. for a smart group, set FIELD to one of the report's keys (tunnelStatus,
# tunnelSettings, interceptOnly, identities, identitiesEnrolled, identitiesBlocked, ...).

FIELD=""

APP="/Applications/Ziti Desktop Edge.app"
VPN_TYPE_RE='io\.netfoundry\.ZitiPacketTunnel'
MAX_REPORT_BYTES=65536
MAX_MANAGED_IDENTITIES=100

# without markup or control characters, so a value can't end the result early or add lines
clean() {
    /usr/bin/printf '%s' "$1" | /usr/bin/tr -d '<>\000-\037\177'
}

result() {
    /usr/bin/printf '<result>%s</result>\n' "$(clean "$1")"
    exit 0
}

# digits only, otherwise "?"
number() {
    case "$1" in
        ''|*[!0-9]*) /usr/bin/printf '?' ;;
        *) /usr/bin/printf '%s' "$1" ;;
    esac
}

# "1 identity", "2 identities"
count_of() {
    if [ "$1" = "1" ]; then /usr/bin/printf '1 %s' "$2"; else /usr/bin/printf '%s %s' "$1" "$3"; fi
}

[ -d "$APP" ] || result "Not installed"
version=$(/usr/bin/defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)
build=$(/usr/bin/defaults read "$APP/Contents/Info.plist" CFBundleVersion 2>/dev/null)

# Lines look like
#   * (Connected)      <UUID> VPN (io.netfoundry.ZitiPacketTunnel) "Ziti Desktop Edge"  [VPN:io.netfoundry.ZitiPacketTunnel]
# Matched up to the opening quote of the name, which the user can choose. A Mac can have more than one Ziti configuration
# (the app's own and a locked one), so the most active status wins.
statuses=$(/usr/sbin/scutil --nc list | /usr/bin/sed -n -E "s/^[* ] *\(([A-Za-z]+)\) +[0-9A-Fa-f-]+ +VPN \($VPN_TYPE_RE\) \".*/\1/p")
tunnel=""
for s in Connected Connecting Reasserting Disconnecting Disconnected; do
    if /usr/bin/printf '%s\n' "$statuses" | /usr/bin/grep -qx "$s"; then
        tunnel=$s
        break
    fi
done
[ -n "$statuses" ] && [ -z "$tunnel" ] && tunnel=$(/usr/bin/printf '%s\n' "$statuses" | /usr/bin/head -1)
[ -n "$tunnel" ] || tunnel="No tunnel configuration"
configurations=$(/usr/bin/printf '%s\n' "$statuses" | /usr/bin/grep -c .)
[ "$configurations" -gt 1 ] && tunnel="$tunnel ($configurations configurations)"

[ -n "$FIELD" ] && [ "$FIELD" = "tunnelStatus" ] && result "$tunnel"
summary="$version ($build), $tunnel"

user=$(/usr/bin/stat -f %Su /dev/console)
case "$user" in
    ''|root|loginwindow|_mbsetupuser) result "$summary, no user logged in" ;;
esac
home=$(/usr/bin/dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null | /usr/bin/sed -n 's/^NFSHomeDirectory: //p')
[ -n "$home" ] || home="/Users/$user"

# the app group container is named after the app's team, so read it from the installed app
entitlements=$(/usr/bin/mktemp)
copy=$(/usr/bin/mktemp)
trap '/bin/rm -f "$entitlements" "$copy"' EXIT
/usr/bin/codesign -d --entitlements - --xml "$APP" > "$entitlements" 2>/dev/null
group=$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups:0" "$entitlements" 2>/dev/null)
case "$group" in
    ''|*[!A-Za-z0-9.-]*|*..*) result "$summary, unreadable app group" ;;
esac
report="$home/Library/Group Containers/$group/status.plist"

# a small regular file of the user's, not a link (to another file root could read), copied once so it can't change
# between reads. plutil refuses a named pipe rather than waiting on it
readable() {
    [ -f "$report" ] && [ ! -L "$report" ] &&
        [ "$(/usr/bin/stat -f %Su "$report")" = "$user" ] &&
        [ "$(/usr/bin/stat -f %z "$report")" -le "$MAX_REPORT_BYTES" ]
}
if ! readable || ! /usr/bin/plutil -convert xml1 -o "$copy" -- "$report" 2>/dev/null || ! readable; then
    [ -n "$FIELD" ] && result ""
    result "$summary, no status report for $user"
fi

value() {
    /usr/bin/plutil -extract "$1" raw -o - -- "$copy" 2>/dev/null
}

[ -n "$FIELD" ] && result "$(value "$FIELD")"

case "$(value tunnelSettings)" in
    locked) summary="$summary, settings locked" ;;
    editable) summary="$summary, settings editable" ;;
    invalid) summary="$summary, locked settings invalid" ;;
esac
[ "$(value lockedPending)" = "true" ] && summary="$summary, locked settings waiting"
[ "$(value interceptOnly)" = "true" ] && summary="$summary, intercept only"
[ "$(value allowedCAsIgnored)" = "true" ] && summary="$summary, allowed CAs ignored (settings not locked)"

details="$(number "$(value identitiesEnrolled)") enrolled"
blocked=$(value identitiesBlocked)
[ -n "$blocked" ] && details="$details, $(number "$blocked") blocked"
summary="$summary, $(count_of "$(number "$(value identities)")" identity identities) ($details)"

networks=$(value managedNetworks)
if [ -n "$networks" ]; then
    enrolled=0
    count=0
    if /usr/bin/plutil -type managedIdentities -expect array -- "$copy" >/dev/null 2>&1; then
        count=$(number "$(value managedIdentities)")
        [ "$count" = "?" ] && count=0
        [ "$count" -gt "$MAX_MANAGED_IDENTITIES" ] && count=$MAX_MANAGED_IDENTITIES
    fi
    i=0
    while [ "$i" -lt "$count" ]; do
        [ "$(value "managedIdentities.$i.enrolled")" = "true" ] && enrolled=$((enrolled + 1))
        i=$((i + 1))
    done
    summary="$summary, $(count_of "$(number "$networks")" "managed network" "managed networks") ($enrolled of $count identities enrolled)"
fi

updated=$(value updated)
case "$updated" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*) summary="$summary, report from ${updated%%T*}" ;;
    *) summary="$summary, report undated" ;;
esac
result "$summary"
