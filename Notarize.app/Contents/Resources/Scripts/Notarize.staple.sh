#!/bin/sh
# Notarize.staple.sh - staple the notarization ticket to the release copy when
# one was made, else the chosen target
source "${OMC_APP_BUNDLE_PATH}/Contents/Resources/Scripts/lib.notarize.sh"

target="$(work_target)"
if [ -z "$target" ]; then
    "$alert_tool" --level caution --title "Notarize" "Choose an app or installer package first."
    exit 0
fi
kind="$(target_kind_of "$target")"
if [ "$kind" = "tool" ]; then
    rail_set "$RAIL_STAPLE_ID" skipped
    append_log "Nothing to staple: a program outside a bundle has nowhere to hold a ticket. Gatekeeper looks the ticket up online the first time the program is opened."
    set_status "A program outside a bundle cannot be stapled."
    exit 0
fi

show_progress 1
rail_set "$RAIL_STAPLE_ID" running
set_status "Stapling notarization ticket..."
if [ "$kind" = "zip" ]; then
    staple_zip "$target"
    staple_rc=$?
    if [ "$staple_rc" = "2" ]; then
        rail_set "$RAIL_STAPLE_ID" skipped
        set_status "The zip holds no app to staple."
        show_progress 0
        exit 0
    fi
else
    staple_app "$target"
    staple_rc=$?
fi
if [ "$staple_rc" != "0" ]; then
    rail_set "$RAIL_STAPLE_ID" failed
    set_status "Stapling failed."
    show_progress 0
    exit 0
fi
rail_set "$RAIL_STAPLE_ID" done
show_view "$REVEAL_BTN_ID" 1
set_status "Stapled."
show_progress 0
