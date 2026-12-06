#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

forbidden=(
	'Routing\.(reroute|recheck|forceCheck|leaveBucket|changeZoneCount|forget|settle)\('
	'Links\.(attach|detach|detachAll|subscribe|unsubscribe|unsubscribeAll)\('
	'Entities\.(join|leave|drop|dropGroup)\('
	'Occupancy\.(move|exit|exitObserver|exitUnsubscribed|exitAll|leaveZone|setZoneDestroying)\('
	'GroupPresence\.(groupsChanged|subscriptionChanged|groupDestroyed)\('
	'ZoneShapes\.(setDynamic|allocateSlot|add|remove)\('
	'References\.(link|forget|release)\('
	'\.groups =([^=]|$)'
)
pattern=$(IFS='|'; echo "${forbidden[*]}")

failed=0

# grep exits 1 when nothing matches, and 2 on an error, which must fail the check too
check() {
	local message=$1
	shift
	local status=0
	grep -nE "$@" || status=$?
	if [ "$status" -eq 0 ]; then
		echo "$message" >&2
		failed=1
	elif [ "$status" -ne 1 ]; then
		echo "check-structure: grep failed" >&2
		exit "$status"
	fi
}

check "API modules must leave these operations to Core/Groups, Core/Wiring and Core/GroupPresence" \
	"$pattern" src/API/*.luau

check "Ask Occupancy.bringsIn, isSubscribed or Links.subscribes instead of reading a group's subscribers" \
	'subscribers\[' -r src --include='*.luau' \
	--exclude=Links.luau --exclude=Occupancy.luau --exclude=Routing.luau

check "Zones are added and removed through Wiring" \
	'ZoneShapes\.(allocateSlot|add|remove)\(' -r src --include='*.luau' --exclude=Wiring.luau --exclude=ZoneShapes.luau

writers=(
	'\.activeObserverMemberships Occupancy'
	'\.(strategy|dropped|members|memberIndices) Entities'
	'\.(linkedObservers|soleObserver|bucketIndex|needsStatic|needsDynamic|staticZoneCount|dynamicZoneCount) Routing'
	'\.(precisionSq|updateRate) Routing,Observer'
	'\.logicVersion Scheduler,Routing'
	'\.(lastPosition|clearCenter) Scheduler'
	'\.clearRadius Scheduler,Routing'
	'\.(staticVersion|dynamicVersion) Scheduler,ZoneShapes'
	'\.subscribers Links'
	'\.(autoClean|removalWatches) Groups'
	'\.priority Observer'
	'\.enabled Wiring'
	'\.(enteredCallbacks|exitedCallbacks|transitionedCallbacks) Wiring,Callbacks'
	'\.tracked Occupancy'
	'\.trackers GroupPresence,Wiring'
	'\.(hasAttached|hasSubscribed) Observer'
	'Registry\.groups Groups'
	'Registry\.(observers|zoneIdToZoneObj) Wiring'
	'Registry\.autoSyncZones Zone'
)
for rule in "${writers[@]}"; do
	read -r field owners <<<"$rule"
	excludes=(--exclude=Registry.luau)
	for owner in ${owners//,/ }; do
		excludes+=("--exclude=$owner.luau")
	done
	check "Only $owners may write ${field//\\/}" \
		"$field(\[[^]]*\])? *=([^=]|$)" -r src --include='*.luau' "${excludes[@]}"
done

exit "$failed"
