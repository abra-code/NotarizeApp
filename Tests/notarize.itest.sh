# Tests/notarize.itest.sh - Notarize through the real engine (appletbuilder itest, OMC 5.5).
#
# The omctest suites (*.test.sh) run Notarize's handlers one at a time with stand-ins for codesign,
# security, spctl and notarytool; this file launches the applet itself and drives its windows over
# the bridge. Nothing here is sent to Apple, signed or stapled:
# - the target is the applet under test, opened as a developer would open any app, and only read;
# - notary profiles are the ones Notarize registered under $HOME, which is the test's own, so
#   there are none, and both actions that upload refuse before they start;
# - Inspect Signature only reads the signature (codesign -dv, codesign --verify, spctl --assess,
#   stapler validate), all answered on this Mac;
# - the credentials wizard is walked through its steps but never saved or tested, the two
#   actions that talk to the notary service.

eval "$(/usr/bin/sed -n 's/^\([A-Z][A-Z0-9_]*_ID\)=\([0-9][0-9]*\)$/\1=\2/p' \
    "$ITEST_APP/Contents/Resources/Scripts/lib.notarize.sh")"
check "the view ids imported from lib.notarize.sh" "30 32 33 51 60 62 65 800 801 810 814" \
    "$NOTARIZE_BTN_ID $CANCEL_BTN_ID $CREDENTIALS_BTN_ID $PROFILE_PICKER_ID $STATUS_ID $LOG_ID $INSPECT_BTN_ID $CRED_STEP1_ID $CRED_PICK_APPLEID_ID $CRED_STEP2_ID $CRED_BACK2_ID"

property() { # <window> <view-id> <name> -> the view's property as the bridge gives it (JSON)
    itest_call actionui.getProperty "{\"window\": \"$1\", \"viewID\": $2, \"name\": \"$3\"}"
}
# What would change if anything signed or stapled the applet: its seal, its executable, and
# Contents/CodeResources, where stapler puts a bundle's ticket (absent until something staples it).
executable="$ITEST_APP/Contents/MacOS/$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$ITEST_APP/Contents/Info.plist")"
signature_digest() {
    /bin/cat "$ITEST_APP/Contents/_CodeSignature/CodeResources" "$executable" \
        "$ITEST_APP/Contents/CodeResources" 2>/dev/null \
        | /sbin/md5 -q
}
# Otherwise the last check would compare two digests of nothing.
check "the files that show a signature are there" "yes" \
    "$([ -f "$ITEST_APP/Contents/_CodeSignature/CodeResources" ] && [ -f "$executable" ] && printf yes || printf no)"
state_of() { # <window> -> the window's state folder (lib.notarize.sh state_dir)
    printf '%s' "$ITEST_TMPDIR/notarize-state-$1"
}

app_digest="$(signature_digest)"
bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$ITEST_APP/Contents/Info.plist")"

section "A bare launch asks for something to notarize"
# The main command takes a file or folder, so with none the engine asks for one; with no answer
# queued the harness cancels the panel, and no window opens.
itest_wait_idle 60
check "an open panel" "open" "$(itest_panel last kind)"
check "with the command's message" "Choose an app or installer package to notarize" "$(itest_panel last message)"
check "canceled" "true" "$(itest_panel last canceled)"
check "so no window opened" "" "$(itest_windows)"

section "Chosen in the open panel, the applet itself is the window's target"
itest_panels_clear
itest_answer_open "$ITEST_APP"
itest_run Notarize --open-panel > /dev/null
itest_wait_idle 60
window="$(itest_windows)"
check "one window" "1" "$(printf '%s\n' "$window" | /usr/bin/grep -c .)"
check "the panel was answered" "false" "$(itest_panel last canceled)"
check "the window is ready for it" "Ready: $(/usr/bin/basename "$ITEST_APP")" "$(itest_value "$window" "$STATUS_ID")"
check "window init stored the target" "$ITEST_APP" "$(/bin/cat "$(state_of "$window")/target.txt" 2>/dev/null)"
check "Notarize is enabled" "false" "$(property "$window" "$NOTARIZE_BTN_ID" disabled)"
check "Stop is not" "true" "$(property "$window" "$CANCEL_BTN_ID" disabled)"
check "the log starts empty" "" "$(itest_value "$window" "$LOG_ID")"
check "the test's home has no notary profiles" "[]" "$(property "$window" "$PROFILE_PICKER_ID" options)"
check_contains "the signing picker ends with the row that leaves the signature alone" "\"Don't Code-sign\"]" \
    "$(property "$window" "$IDENTITY_PICKER_ID" options)"

section "Notarize with no profile refuses before it touches the target"
# The guard for this whole file: with a profile to pick, the next click would sign and upload.
# With no output folder set it would also sign the target in place. Notarize.run reads the
# profile from the window's profiles.txt (selected_profile), not from the picker, and the picker
# starts as [] in Notarize.json, so a failed options update would leave it [] over a real list:
# both have to be empty.
profiles="$(property "$window" "$PROFILE_PICKER_ID" options)"
profile_rows="$(/usr/bin/grep -c . "$(state_of "$window")/profiles.txt" 2>/dev/null)"
check "the profile list Notarize.run reads is empty too" "0" "$profile_rows"
if [ "$profiles" = "[]" ] && [ "$profile_rows" = "0" ]; then
    alerts_reset
    check "the button runs the pipeline" "Notarize.run" "$(itest_click "$window" "$NOTARIZE_BTN_ID")"
    itest_wait_idle 60
    check "one alert" "1" "$(alerts_count)"
    check "pointing at the credentials" "1" "$(alerts_mention "Set up notary credentials first")"
    check "nothing was logged" "" "$(itest_value "$window" "$LOG_ID")"
    check "no release copy was made" "no" "$([ -f "$(state_of "$window")/release.txt" ] && printf yes || printf no)"
    check "Notarize is still enabled" "false" "$(property "$window" "$NOTARIZE_BTN_ID" disabled)"
else
    # The profile check above has failed already; this says what was left out.
    printf '     skipped: with a profile to pick, Notarize would sign and upload\n'
fi

section "Inspect Signature reads the applet's signature"
check "the button runs the check" "Notarize.check" "$(itest_click "$window" "$INSPECT_BTN_ID")"
itest_wait_idle 120
log="$(itest_value "$window" "$LOG_ID")"
check_contains "the log names the target" "=== Inspect: $ITEST_APP ===" "$log"
check_contains "with codesign's details" "Identifier=$bundle_id" "$log"
check_contains "the Gatekeeper and staple checks ran" "Staple status:" "$log"
check "and it finished" "Signature inspection complete." "$(itest_value "$window" "$STATUS_ID")"

section "The credentials wizard steps forward and back"
before="$(itest_windows)"
check "the button opens the wizard" "Notarize.creds.open" "$(itest_click "$window" "$CREDENTIALS_BTN_ID")"
itest_wait_idle 60
wizard="$(itest_new_window "$before")"
check "in a window of its own" "yes" "$([ -n "$wizard" ] && printf yes || printf no)"
check "on step 1" "false" "$(property "$wizard" "$CRED_STEP1_ID" hidden)"
check "with step 2 hidden" "true" "$(property "$wizard" "$CRED_STEP2_ID" hidden)"
check "Apple ID goes to step 2" "Notarize.creds.pick" "$(itest_click "$wizard" "$CRED_PICK_APPLEID_ID")"
itest_wait_idle 60
check "which shows" "false" "$(property "$wizard" "$CRED_STEP2_ID" hidden)"
check "in place of step 1" "true" "$(property "$wizard" "$CRED_STEP1_ID" hidden)"
check "Continue waits for the fields" "true" "$(property "$wizard" "$CRED_CONTINUE_ID" disabled)"
check "Back returns" "Notarize.creds.back" "$(itest_click "$wizard" "$CRED_BACK2_ID")"
itest_wait_idle 60
check "to step 1" "false" "$(property "$wizard" "$CRED_STEP1_ID" hidden)"
itest_close "$wizard" > /dev/null
itest_wait_idle 60
check "closing the wizard leaves the document window" "$window" "$(itest_windows)"

section "Something Notarize cannot take still gets a window, which says so"
NOTES="$ITEST_WORK/notes.txt"
printf 'not an app\n' > "$NOTES"
before="$(itest_windows)"
itest_run Notarize --file "$NOTES" > /dev/null
itest_wait_idle 60
other="$(itest_new_window "$before")"
check "a second window" "yes" "$([ -n "$other" ] && printf yes || printf no)"
check "naming the way out" "Nothing to notarize. Drop an app, a package, a zip archive or a program on the Notarize icon." \
    "$(itest_value "$other" "$STATUS_ID")"
check "with Notarize disabled" "true" "$(property "$other" "$NOTARIZE_BTN_ID" disabled)"
check "the first window kept its target" "$ITEST_APP" "$(/bin/cat "$(state_of "$window")/target.txt" 2>/dev/null)"

section "Closing a window removes its state"
check "the second window has state to remove" "yes" "$([ -n "$other" ] && [ -d "$(state_of "$other")" ] && printf yes || printf no)"
itest_close "$other" > /dev/null
itest_wait_idle 60
check "the closed window's state is gone" "no" "$([ -d "$(state_of "$other")" ] && printf yes || printf no)"
check "the open one's is not" "yes" "$([ -d "$(state_of "$window")" ] && printf yes || printf no)"

section "The applet was only read"
check "its signature and executable are unchanged" "$app_digest" "$(signature_digest)"
