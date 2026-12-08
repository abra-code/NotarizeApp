#!/bin/sh
# Notarize.validate.sh - validate the stapled ticket and Gatekeeper assessment
# on the release copy when one was made, else the chosen target
source "${OMC_APP_BUNDLE_PATH}/Contents/Resources/Scripts/lib.notarize.sh"

target="$(work_target)"
if [ -z "$target" ]; then
    "$alert_tool" --level caution --title "Notarize" "Choose an app or installer package first."
    exit 0
fi
kind="$(target_kind_of "$target")"

clear_log
rail_set "$RAIL_VALIDATE_ID" running
set_status "Validating..."
case "$kind" in
    zip)
        validate_zip "$target"
        rc=$?
        ;;
    tool)
        # stapler refuses a bare program ("incapable of working with Document
        # files"), so only Gatekeeper's online lookup can answer.
        append_log "A program outside a bundle carries no stapled ticket; Gatekeeper looks it up online."
        run_spctl "$target"
        rc=$?
        ;;
    *)
        append_log "stapler validate:"
        out="$("$xcrun_tool" stapler validate "$target" 2>&1)"
        staple_rc=$?
        append_log "$out"
        run_spctl "$target"
        spctl_rc=$?
        rc=1
        if [ "$staple_rc" = "0" ] && [ "$spctl_rc" = "0" ]; then
            rc=0
        fi
        ;;
esac
if [ "$rc" = "0" ]; then
    rail_set "$RAIL_VALIDATE_ID" done
else
    rail_set "$RAIL_VALIDATE_ID" failed
fi
set_status "Validation complete."
