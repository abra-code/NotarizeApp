#!/bin/sh
# Notarize.check.sh - diagnostic: show signature, Gatekeeper, and staple status
# for the release copy when one was made, else the chosen target. Not a
# pipeline stage; triggered by the Inspect Signature button in the log header.
source "${OMC_APP_BUNDLE_PATH}/Contents/Resources/Scripts/lib.notarize.sh"

target="$(work_target)"
if [ -z "$target" ]; then
    "$alert_tool" --level caution --title "Notarize" "Choose an app or installer package first."
    exit 0
fi

clear_log
set_status "Inspecting signature..."
append_log "=== Inspect: $target ==="
kind="$(target_kind_of "$target")"
if [ "$kind" = "zip" ]; then
    # What the pipeline checks before an upload, then what Gatekeeper says
    # about the contents as they unpack now.
    check_zip_contents "$target"
    validate_zip "$target"
    set_status "Signature inspection complete."
    exit 0
fi
if [ "$kind" = "pkg" ]; then
    # codesign knows nothing about a flat package; pkgutil reports its signature
    # and, once notarized, the notary ticket as well.
    run_pkg_signature_check "$target"
else
    append_log "codesign -dv --verbose=4:"
    out="$("$codesign_tool" -dv --verbose=4 "$target" 2>&1)"
    append_log "$out"
    run_codesign_verify "$target"
    # The nested-code state is the clue a bare "rejected" from spctl withholds,
    # so state it outright rather than leaving it to be inferred.
    preflight_nested_code "$target"
    preflight_debug_entitlement "$target"
fi
run_spctl "$target"
append_log "Staple status:"
if [ "$kind" = "tool" ]; then
    append_log "A program outside a bundle has nowhere to hold a ticket; Gatekeeper looks it up online."
else
    sout="$("$xcrun_tool" stapler validate "$target" 2>&1)"
    append_log "$sout"
fi
set_status "Signature inspection complete."
