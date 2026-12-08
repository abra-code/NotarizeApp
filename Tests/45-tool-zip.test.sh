#!/bin/sh
# Tests/45-tool-zip.test.sh - the two targets that are not a bundle or a
# package: a bare command line program, and a zip archive of things signed
# elsewhere.
#
# A program is signed with codesign itself (the bundled signer only walks
# bundles), uploaded zipped, never stapled - it has nowhere to hold a ticket -
# and assessed with Gatekeeper's install policy, because the execute policy
# rejects every bare program as "not an app".
#
# A zip is never signed here. Its contents are checked, it is uploaded as it
# is, and once accepted its apps are stapled and the zip is rebuilt around
# them. ditto, zipinfo and file(1) run for real on real archives; codesign,
# stapler, spctl and notarytool are the fake world, as everywhere else.
. "${OMCTEST_LIB:?set OMCTEST_LIB, or run via: appletbuilder test}"
. "$OMCTEST_TESTS/lib.test.notarize.sh"

IDENTITY="Developer ID Application: Test Developer (TEAMID1234)"
OTHER_IDENTITY="Developer ID Application: Other Developer (OTHERTEAM1)"

# The window the instant before Notarize is clicked, as in 40-pipeline.
arm_window() { # <target>
    reset_document
    identities_set codesigning "$IDENTITY"
    ntz_call known_profiles_add notary-team >/dev/null
    omc_object "$1"
    omc_run Notarize.main.init
    omc_control "$IDENTITY_PICKER_ID" 1
    omc_control "$PROFILE_PICKER_ID" 1
    notary_submit_result Accepted
}

check_window_is_idle() { # <label>
    check "$1: Notarize is usable again" "1" "$(ui_enabled "$NOTARIZE_BTN_ID")"
    check "$1: Stop is disabled"         "0" "$(ui_enabled "$CANCEL_BTN_ID")"
    check "$1: the busy flag was cleared" "" "$(busy)"
}

# A folder laid out like a release: one app, one bare program, one library, a
# license. Prints the folder.
make_release_folder() { # <name>
    local top="$OMCTEST_WORK/$1"
    /bin/rm -rf "$top"
    /bin/mkdir -p "$top/lib"
    make_app Viewer.app com.example.viewer "$top" >/dev/null
    make_tool helper-tool "$top" >/dev/null
    make_library libhelper.dylib "$top/lib" >/dev/null
    printf 'license\n' > "$top/LICENSE.txt"
    printf '%s' "$top"
}

# Sign everything in an unpacked release folder the way the notary service
# wants it.
sign_release_contents() { # <unpacked-top-folder>
    sig_set "$1/Viewer.app"
    sig_set "$1/helper-tool"
    sig_set "$1/lib/libhelper.dylib" --no-runtime
}

section "what counts as a program, a library and a zip"
tool="$(make_tool mytool)"
library="$(make_library libthing.dylib)"
printf 'not code\n' > "$OMCTEST_WORK/notes"
/bin/chmod +x "$OMCTEST_WORK/notes"
check "a Mach-O executable with no extension is a program" "tool" "$(ntz_call target_kind_of "$tool")"
check "a library is not a target" "" "$(ntz_call target_kind_of "$library")"
check "an executable script is not a program" "" "$(ntz_call target_kind_of "$OMCTEST_WORK/notes")"
check "the refusal names the library for what it is" "yes" \
    "$(ntz_call unsupported_target_reason "$library" | /usr/bin/grep -q 'That is a library' && echo yes || echo no)"
check "and the general refusal lists all four kinds" "yes" \
    "$(ntz_call unsupported_target_reason "$OMCTEST_WORK/notes" | /usr/bin/grep -q 'zip archive (.zip) or a command line program' && echo yes || echo no)"
zip="$(make_zip Kinds.zip "$(make_release_folder Kinds)")"
check "a zip file is a zip" "zip" "$(ntz_call target_kind_of "$zip")"
/bin/mkdir -p "$OMCTEST_WORK/Folder.zip"
check "a folder named .zip is not" "" "$(ntz_call target_kind_of "$OMCTEST_WORK/Folder.zip")"
# A universal library: a fat header naming one arm64 slice at 4096, then the
# slice. For a universal binary file(1) adds a line per slice that starts with
# the path, even with -b, and this path contains "executable".
/bin/mkdir -p "$OMCTEST_WORK/executables"
fat="$OMCTEST_WORK/executables/libfat.dylib"
{
    printf '\312\376\272\276\000\000\000\001\001\000\000\014\000\000\000\000\000\000\020\000\000\000\000\040\000\000\000\014'
    /bin/dd if=/dev/zero bs=1 count=4068 2>/dev/null
    printf '\317\372\355\376\014\000\000\001\000\000\000\000\006\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000'
} > "$fat"
check "a universal library in a folder named executables is a library" "library" "$(ntz_call macho_kind_of "$fat")"
check "and so not a target" "" "$(ntz_call target_kind_of "$fat")"

section "the window for a program keeps signing and entitlements"
tool="$(make_tool cli-tool)"
arm_window "$tool"
check "the status line names it a program" "Ready: cli-tool (command line program)" "$(ui_value "$STATUS_ID")"
check "the identity picker is usable" "1" "$(ui_enabled "$IDENTITY_PICKER_ID")"
check "the entitlements field is usable" "1" "$(ui_enabled "$ENTITLEMENTS_FIELD_ID")"

section "the window for a zip has nothing to sign with"
zip="$(make_zip Window.zip "$(make_release_folder Window)")"
# An entitlements file beside the zip is what an app's window would pick up.
make_entitlements Window.entitlements com.apple.security.cs.allow-jit >/dev/null
arm_window "$zip"
check "the entitlements field stays empty" "" "$(ui_value "$ENTITLEMENTS_FIELD_ID")"
/bin/rm -f "$OMCTEST_WORK/Window.entitlements"
check "the status line says the contents are checked, not signed" \
    "Ready: Window.zip (zip archive: its contents are checked, not signed)" "$(ui_value "$STATUS_ID")"
check "the identity picker is disabled" "0" "$(ui_enabled "$IDENTITY_PICKER_ID")"
check "the entitlements field is disabled" "0" "$(ui_enabled "$ENTITLEMENTS_FIELD_ID")"
check "and its Browse button" "0" "$(ui_enabled "$ENTITLEMENTS_BROWSE_ID")"
check "Notarize is usable" "1" "$(ui_enabled "$NOTARIZE_BTN_ID")"

section "an unsigned program is signed with codesign, uploaded zipped, and not stapled"
tool="$(make_tool unsigned-tool)"
arm_window "$tool"
spctl_set "$tool" 0 "$tool: accepted
source=Notarized Developer ID"
omc_run Notarize.run
check_status "the run completed" 0
check "the signing stage ran" "done" "$(rail_state "$RAIL_SIGN_ID")"
check "the bundled signer was not used" "0" "$(signer_runs)"
check "codesign signed it once" "1" "$(fake_mentions codesign '--sign')"
sign_call="$(/usr/bin/grep -n -- '--sign' "$NOTARIZE_FAKE_DIR/codesign.log" | /usr/bin/head -1 | /usr/bin/cut -d: -f1)"
check "with the selected identity" "$IDENTITY" "$(fake_arg_after codesign --sign "$sign_call")"
check "with the hardened runtime" "runtime" "$(fake_arg_after codesign --options "$sign_call")"
check "with a secure timestamp" "yes" "$(fake_arg codesign --timestamp "$sign_call")"
check "replacing what was there" "yes" "$(fake_arg codesign --force "$sign_call")"
check "an unsigned program has no identifier to carry over" "" \
    "$(fake_argv codesign "$sign_call" | /usr/bin/grep -- '--identifier=')"
check "the signature was verified after signing" "yes" "$(log_says 'Code signature is valid')"
check "the upload was an archive of the program" "$(state_dir_path)/upload.zip" "$(ntz_call upload_path)"
check "the archive holds the program" "unsigned-tool" "$(zip_entries "$(state_dir_path)/upload.zip")"
check "submission succeeded" "done" "$(rail_state "$RAIL_SUBMIT_ID")"
check "stapling was skipped" "skipped" "$(rail_state "$RAIL_STAPLE_ID")"
check "stapler was never run" "0" "$(fake_mentions xcrun 'stapler')"
check "the log says why" "yes" "$(log_says 'has nowhere to hold a ticket')"
check "Gatekeeper was asked with the install policy" "install" "$(fake_arg_after spctl --type 1)"
check "the result was accepted" "done" "$(rail_state "$RAIL_VALIDATE_ID")"
check "the log does not claim it was stapled" "yes" "$(log_says 'Done. Accepted, and ready at')"
check "the developer was notified" "1" "$(notify_mention 'unsigned-tool is notarized and ready')"
check_window_is_idle "after a program run"

section "a program already signed as the window asks is not signed again"
tool="$(make_tool signed-tool)"
arm_window "$tool"
sig_set "$tool"
omc_run Notarize.run
check "the signing stage was skipped" "skipped" "$(rail_state "$RAIL_SIGN_ID")"
check "codesign was never asked to sign" "0" "$(fake_mentions codesign '--sign')"
check "it was still uploaded" "done" "$(rail_state "$RAIL_SUBMIT_ID")"

section "a program signed without the hardened runtime is signed again"
tool="$(make_tool no-runtime-tool)"
arm_window "$tool"
sig_set "$tool" --no-runtime
omc_run Notarize.run
check "the log names the reason" "yes" "$(log_says 'not signed with the hardened runtime')"
check "codesign signed it" "1" "$(fake_mentions codesign '--sign')"
check "the run went through" "done" "$(rail_state "$RAIL_VALIDATE_ID")"

section "the identifier is carried over, but not a linker's made-up one"
tool="$(make_tool carried-tool)"
arm_window "$tool"
sig_set "$tool" --authority "$OTHER_IDENTITY"
omc_run Notarize.sign
check "an existing Developer ID identifier is kept" "1" "$(fake_mentions codesign '--identifier=fake.carried-tool')"
tool="$(make_tool linked-tool)"
arm_window "$tool"
sig_set "$tool" --linker
omc_run Notarize.sign
check "codesign signed it" "1" "$(fake_mentions codesign '--sign')"
check "the linker's identifier is not kept" "0" "$(fake_mentions codesign '--identifier=')"

section "a program's entitlements are carried over, without the debugger one"
tool="$(make_tool jit-tool)"
ent="$(make_entitlements jit.entitlements com.apple.security.cs.allow-jit com.apple.security.get-task-allow)"
arm_window "$tool"
sig_set "$tool" --entitlements "$ent"
omc_run Notarize.sign
sign_call="$(/usr/bin/grep -n -- '--sign' "$NOTARIZE_FAKE_DIR/codesign.log" | /usr/bin/head -1 | /usr/bin/cut -d: -f1)"
used="$(fake_arg_after codesign --entitlements "$sign_call")"
check "codesign was given an entitlements file" "yes" "$([ -f "$used" ] && echo yes || echo no)"
check "it keeps allow-jit" "1" "$(/usr/bin/grep -c 'com.apple.security.cs.allow-jit' "$used" 2>/dev/null)"
check "it drops the debugger entitlement" "0" "$(/usr/bin/grep -c 'get-task-allow' "$used" 2>/dev/null)"
check "and the log says so" "yes" "$(log_says 'It is not carried over')"

section "a program left unsigned by choice must already be acceptable"
tool="$(make_tool debug-tool)"
ent="$(make_entitlements debug.entitlements com.apple.security.get-task-allow)"
arm_window "$tool"
sig_set "$tool" --entitlements "$ent"
# The last row is "Don't Code-sign".
omc_control "$IDENTITY_PICKER_ID" 2
omc_run Notarize.run
check "the run stopped at the signing stage" "failed" "$(rail_state "$RAIL_SIGN_ID")"
check "the log names the debugger entitlement" "yes" "$(log_says 'asks for the debugger entitlement')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"
check "codesign was never asked to sign" "0" "$(fake_mentions codesign '--sign')"
check_window_is_idle "after the refusal"

section "Staple Ticket on a program explains instead of failing"
tool="$(make_tool staple-tool)"
arm_window "$tool"
omc_run Notarize.staple
check "the stage is marked skipped" "skipped" "$(rail_state "$RAIL_STAPLE_ID")"
check "stapler was never run" "0" "$(fake_mentions xcrun 'stapler')"
check "the status line says why" "A program outside a bundle cannot be stapled." "$(ui_value "$STATUS_ID")"

section "Validate Result on a program asks Gatekeeper only"
tool="$(make_tool validate-tool)"
arm_window "$tool"
omc_run Notarize.validate
check "stapler was never run" "0" "$(fake_mentions xcrun 'stapler')"
check "Gatekeeper was asked with the install policy" "install" "$(fake_arg_after spctl --type 1)"
check "the result was accepted" "done" "$(rail_state "$RAIL_VALIDATE_ID")"

section "a zip whose contents are all signed: checked, uploaded as is, stapled, rebuilt"
zip="$(make_zip Release.zip "$(make_release_folder Release)")"
before="$(zip_entries "$zip")"
# The fake stapler changes nothing and a ditto rebuild of unchanged contents is
# byte for byte the archive it unpacked, so only the file's identity says
# whether the zip was replaced.
before_inode="$(/usr/bin/stat -f %i "$zip")"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/Release"
spctl_set "$dir/Release/Viewer.app" 0 "accepted"
omc_run Notarize.run
check_status "the run completed" 0
check "the check stage passed" "done" "$(rail_state "$RAIL_SIGN_ID")"
check "nothing was signed" "0" "$(fake_mentions codesign '--sign')"
check "and the bundled signer never signed" "0" "$(signer_runs)"
check "the app was checked" "yes" "$(log_says 'ok      Release/Viewer.app')"
check "the program was checked" "yes" "$(log_says 'ok      Release/helper-tool')"
check "the library was checked" "yes" "$(log_says 'ok      Release/lib/libhelper.dylib')"
check "the license was not taken for code" "no" "$(log_says 'LICENSE.txt')"
check "the log names who signed them" "yes" "$(log_says "^  $IDENTITY")"
check "the zip itself was uploaded" "$(canonical "$zip")" "$(ntz_call upload_path)"
check "no archive was built" "no" "$([ -f "$(state_dir_path)/upload.zip" ] && echo yes || echo no)"
check "the app in it was stapled" "1" "$(fake_mentions xcrun "stapler.staple.*Release/Viewer.app")"
check "the stage says so" "done" "$(rail_state "$RAIL_STAPLE_ID")"
check "the zip was replaced by a rebuilt one" "yes" \
    "$([ "$(/usr/bin/stat -f %i "$zip")" != "$before_inode" ] && echo yes || echo no)"
check "the rebuilt zip has the same entries" "$before" "$(zip_entries "$zip")"
check "no rebuild was left beside it" "no" \
    "$([ -e "$OMCTEST_WORK/.Release.zip.notarize-stapling" ] && echo yes || echo no)"
check "the log says to take the checksum now" "yes" "$(log_says 'take any checksum you publish for it now')"
check "Gatekeeper was asked about the app" "1" "$(fake_mentions spctl 'execute.*Release/Viewer.app')"
check "and about the program, with the install policy" "1" "$(fake_mentions spctl 'install.*Release/helper-tool')"
check "but not about the library" "0" "$(fake_mentions spctl 'libhelper')"
check "the result was accepted" "done" "$(rail_state "$RAIL_VALIDATE_ID")"
check "and the log says it was stapled" "yes" "$(log_says 'Done. Accepted, stapled, and ready at')"
check_window_is_idle "after a zip run"

section "a zip holding an unsigned program is not uploaded"
zip="$(make_zip Unsigned.zip "$(make_release_folder Unsigned)")"
before_sum="$(/usr/bin/shasum "$zip" | /usr/bin/cut -c1-40)"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/Unsigned"
sig_unsigned "$dir/Unsigned/helper-tool"
omc_run Notarize.run
check "the check stage failed" "failed" "$(rail_state "$RAIL_SIGN_ID")"
check "the log names the program" "yes" "$(log_says 'FAILED  Unsigned/helper-tool: the existing signature is missing or does not verify')"
check "the app still passed" "yes" "$(log_says 'ok      Unsigned/Viewer.app')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"
check "the developer was told Notarize does not sign inside a zip" "1" \
    "$(alerts_mention 'Notarize does not sign inside a zip')"
check "the zip was not touched" "$before_sum" "$(/usr/bin/shasum "$zip" | /usr/bin/cut -c1-40)"
check_window_is_idle "after the refusal"

section "a zip holding an app without the hardened runtime is not uploaded"
zip="$(make_zip NoRuntime.zip "$(make_release_folder NoRuntime)")"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/NoRuntime"
sig_set "$dir/NoRuntime/Viewer.app" --no-runtime
omc_run Notarize.run
check "the log names the app" "yes" "$(log_says 'FAILED  NoRuntime/Viewer.app')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"

section "a zip holding an unsigned library is not uploaded"
zip="$(make_zip Lib.zip "$(make_release_folder Lib)")"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/Lib"
sig_unsigned "$dir/Lib/lib/libhelper.dylib"
omc_run Notarize.run
check "the log names the library" "yes" "$(log_says 'FAILED  Lib/lib/libhelper.dylib')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"

section "a zip with \"._\" entries inside an app is refused"
top="$(make_release_folder Inline)"
printf 'attributes\n' > "$top/Viewer.app/Contents/._Info.plist"
zip="$OMCTEST_WORK/Inline.zip"
/bin/rm -f "$zip"
( cd "$OMCTEST_WORK" && /usr/bin/zip -q -r "$zip" Inline )
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/Inline"
omc_run Notarize.run
check "the check stage failed" "failed" "$(rail_state "$RAIL_SIGN_ID")"
check "the log names the entry" "yes" "$(log_says 'Inline/Viewer.app/Contents/._Info.plist')"
check "and how to make the zip instead" "yes" "$(log_says 'ditto -c -k --sequesterRsrc --keepParent')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"

section "a zip with no code in it is refused"
/bin/rm -rf "$OMCTEST_WORK/Docs"
/bin/mkdir -p "$OMCTEST_WORK/Docs"
printf 'readme\n' > "$OMCTEST_WORK/Docs/README.txt"
zip="$(make_zip Docs.zip "$OMCTEST_WORK/Docs")"
arm_window "$zip"
omc_run Notarize.run
check "the check stage failed" "failed" "$(rail_state "$RAIL_SIGN_ID")"
check "the log says there is nothing to notarize" "yes" "$(log_says 'holds no code (no app, program or library)')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"

section "a zip with no app is notarized but not rebuilt"
/bin/rm -rf "$OMCTEST_WORK/ToolOnly"
/bin/mkdir -p "$OMCTEST_WORK/ToolOnly"
make_tool only-tool "$OMCTEST_WORK/ToolOnly" >/dev/null
zip="$(make_zip ToolOnly.zip "$OMCTEST_WORK/ToolOnly")"
before_sum="$(/usr/bin/shasum "$zip" | /usr/bin/cut -c1-40)"
before_inode="$(/usr/bin/stat -f %i "$zip")"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sig_set "$dir/ToolOnly/only-tool"
omc_run Notarize.run
check "submission succeeded" "done" "$(rail_state "$RAIL_SUBMIT_ID")"
check "stapling was skipped" "skipped" "$(rail_state "$RAIL_STAPLE_ID")"
check "stapler was never run" "0" "$(fake_mentions xcrun 'stapler')"
check "the zip is byte for byte the same" "$before_sum" "$(/usr/bin/shasum "$zip" | /usr/bin/cut -c1-40)"
check "and the same file, not a rebuild" "$before_inode" "$(/usr/bin/stat -f %i "$zip")"
check "the result was accepted" "done" "$(rail_state "$RAIL_VALIDATE_ID")"
check "and the log does not claim stapling" "yes" "$(log_says 'Done. Accepted, and ready at')"

section "a stapling failure leaves the zip as it was"
zip="$(make_zip StapleFails.zip "$(make_release_folder StapleFails)")"
before_sum="$(/usr/bin/shasum "$zip" | /usr/bin/cut -c1-40)"
before_inode="$(/usr/bin/stat -f %i "$zip")"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/StapleFails"
stapler_fails staple
omc_run Notarize.run
check "the staple stage failed" "failed" "$(rail_state "$RAIL_STAPLE_ID")"
check "the zip is byte for byte the same" "$before_sum" "$(/usr/bin/shasum "$zip" | /usr/bin/cut -c1-40)"
check "and the same file, not a rebuild" "$before_inode" "$(/usr/bin/stat -f %i "$zip")"
check "the developer was told it is notarized but unchanged" "1" \
    "$(alerts_mention 'The zip is notarized but left as it was')"
check_window_is_idle "after the stapling failure"

section "a checksum file beside the zip is called out after rebuilding"
zip="$(make_zip Summed.zip "$(make_release_folder Summed)")"
printf 'old checksum\n' > "$zip.sha256"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/Summed"
omc_run Notarize.run
check "the staple stage ran" "done" "$(rail_state "$RAIL_STAPLE_ID")"
check "the log warns the checksum no longer matches" "yes" "$(log_says 'Summed.zip.sha256 beside it describes the zip before stapling')"

section "Staple Ticket on a zip opened through a symlink staples the real zip"
/bin/mkdir -p "$OMCTEST_WORK/real"
real_zip="$OMCTEST_WORK/real/Linked.zip"
/bin/rm -f "$real_zip" "$OMCTEST_WORK/Linked.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$(make_release_folder Linked)" "$real_zip"
/bin/ln -s real/Linked.zip "$OMCTEST_WORK/Linked.zip"
before_inode="$(/usr/bin/stat -f %i "$real_zip")"
arm_window "$OMCTEST_WORK/Linked.zip"
# Unpacked by Validate Result or Inspect Signature while stapling runs: the
# stapling has a folder of its own, so this is not what it rebuilds from.
dir="$(zip_preview "$real_zip")"
printf 'not in the zip\n' > "$dir/sentinel"
omc_run Notarize.staple
check "the stage is done" "done" "$(rail_state "$RAIL_STAPLE_ID")"
check "the link is still a link" "yes" "$([ -L "$OMCTEST_WORK/Linked.zip" ] && echo yes || echo no)"
check "the real zip was replaced" "yes" \
    "$([ "$(/usr/bin/stat -f %i "$real_zip")" != "$before_inode" ] && echo yes || echo no)"
check "the rebuild did not read the shared unpack folder" "0" "$(zip_entries "$real_zip" | /usr/bin/grep -c sentinel)"
check "and left that folder alone" "yes" "$([ -f "$dir/sentinel" ] && echo yes || echo no)"

section "a rebuilt zip missing an entry is not accepted"
full="$(make_zip Full.zip "$(make_release_folder Full)")"
/bin/rm -f "$OMCTEST_WORK/Full/LICENSE.txt"
partial="$OMCTEST_WORK/Partial.zip"
/bin/rm -f "$partial"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$OMCTEST_WORK/Full" "$partial"
ntz_call zip_covers_entries "$full" "$partial" >/dev/null
check "a zip with more entries covers one with fewer" "0" "$?"
ntz_call zip_covers_entries "$partial" "$full" >/dev/null
check "one that lacks an entry does not" "1" "$?"

section "Sign Only on a zip explains instead of signing"
zip="$(make_zip SignOnly.zip "$(make_release_folder SignOnly)")"
arm_window "$zip"
omc_run Notarize.sign
check "the developer was told why" "1" "$(alerts_mention 'A zip archive is never signed here')"
check "codesign was never asked to sign" "0" "$(fake_mentions codesign '--sign')"
check "and the bundled signer never ran" "0" "$(signer_runs)"

section "Submit and Wait on a zip makes the same check first"
zip="$(make_zip Submit.zip "$(make_release_folder Submit)")"
arm_window "$zip"
dir="$(zip_preview "$zip")"
sign_release_contents "$dir/Submit"
sig_unsigned "$dir/Submit/Viewer.app"
omc_run Notarize.submit
check "the submit stage failed" "failed" "$(rail_state "$RAIL_SUBMIT_ID")"
check "the log names the app" "yes" "$(log_says 'FAILED  Submit/Viewer.app')"
check "nothing was uploaded" "0" "$(fake_mentions xcrun 'notarytool')"
check_window_is_idle "after the refused submit"

section "the Open panel offers zips and programs"
check "zip archives" "1" "$(/usr/bin/grep -c '"public.zip-archive"' "$(command_json)")"
check "command line programs" "1" "$(/usr/bin/grep -c '"public.unix-executable"' "$(command_json)")"

section "cumulative: no handler wrote to a view id the window does not declare"
ui_hygiene_check

omctest_end
