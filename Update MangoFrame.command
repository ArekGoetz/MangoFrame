#!/bin/bash
# Update MangoFrame: double-click to build the source in this folder, check it,
# and only then replace the working copy (MangoFrame.app in this folder). The same app goes into release/MangoFrame.dmg.
#
#   Update MangoFrame.command          build, check, replace, open
#   Update MangoFrame.command --undo   go back to a build kept in build-history
#
# It never contacts GitHub and never touches the copy in /Applications.
# Written for the bash 3.2 that comes with macOS.
set -u
set -o pipefail

KEEP=5            # how many builds to keep for undo
CHECK_LIMIT=480   # seconds before a check counts as stuck
BUNDLE_ID=local.arekgoetz.MangoFrame

cd "$(dirname "$0")" || exit 1
ROOT=$(pwd -P)
APP="$ROOT/MangoFrame.app"
BUILT="$ROOT/build/MangoFrame.app"
HISTORY="$ROOT/build-history"
CURRENT="$HISTORY/current.txt"      # name of the kept build now in use
LOG="$ROOT/build/update-log.txt"
LOCK="$HISTORY/running.pid"
LOCKED=no
DONE=no             # yes once the new copy is in place

say()  { printf '%s\n' "$*"; }
stop() { say ""; say "STOPPED: $*"; exit 1; }
# When all went well there is nothing left to read: closes this window and those of earlier updates that wait for Return.
# Only Terminal windows in which this script was opened, and only once nothing runs in them.
close_windows() {
  local pid
  for pid in $(pgrep -f '^/bin/bash .*/Update MangoFrame[.]command$'); do
    if [ "$pid" != "$$" ]; then kill -9 "$pid" 2>/dev/null; fi
  done
  # Without a terminal of its own, so that it does not keep this window busy.
  /usr/bin/perl -e 'use POSIX; exit if fork; POSIX::setsid(); sleep 2; exec @ARGV' /usr/bin/osascript \
    -e 'tell application "Terminal"' \
    -e 'set old to {}' \
    -e 'repeat with w in windows' \
    -e 'try' \
    -e 'if (count of tabs of w) is 1 and busy of tab 1 of w is false and history of tab 1 of w contains "MangoFrame.command ; exit" then set end of old to id of w' \
    -e 'end try' \
    -e 'end repeat' \
    -e 'repeat with i in old' \
    -e 'close (first window whose id is (i as integer))' \
    -e 'end repeat' \
    -e 'end tell' </dev/null >"$ROOT/build/close-windows.txt" 2>&1
}
finish() {
  local code=$?
  unlist_key 2>/dev/null
  if [ "$LOCKED" = yes ]; then rm -f "$LOCK"; fi
  if [ "$DONE" = yes ] && [ -t 0 ]; then close_windows; exit "$code"; fi
  if [ -t 0 ]; then say ""; read -r -p "Press Return to finish. " _ || true; fi
  exit "$code"
}
trap finish EXIT
trap 'say ""; say "Cancelled."; exit 130' INT TERM HUP

lock() {
  mkdir -p "$HISTORY" "$ROOT/build" || stop "Cannot write to $ROOT"
  if [ -f "$LOCK" ] && kill -0 "$(cat "$LOCK")" 2>/dev/null; then
    stop "Another update or undo is already running."
  fi
  echo $$ > "$LOCK" && LOCKED=yes
}

# --- Looking before starting -------------------------------------------------
preflight() {
  [ "$(uname -s)" = Darwin ] || stop "This script only runs on a Mac."
  local os major minor
  os=$(sw_vers -productVersion); major=${os%%.*}; minor=${os#*.}; minor=${minor%%.*}
  if [ "$major" -lt 14 ] || { [ "$major" -eq 14 ] && [ "$minor" -lt 4 ]; }; then
    stop "Building and checking need macOS 14.4 or newer; this is $os."
  fi
  xcode-select -p >/dev/null 2>&1 ||
    stop "Apple's command line tools are missing. Run this in Terminal once: xcode-select --install"
  xcrun --find swiftc >/dev/null 2>&1 ||
    stop "The Swift compiler was not found. Run xcode-select --install in Terminal."
  for f in build.sh test.sh check-panel.sh Info.plist main.swift; do
    [ -f "$f" ] || stop "$f is missing from this folder."
  done
}

# A stable signature lets macOS remember permissions between updates. An Apple Development certificate is used
# if there is one. Otherwise MangoFrame has its own signing key, made once on this Mac. It is kept in
# ~/Library/Application Support/MangoFrame/signing, outside this folder, and is good for nothing else.
KEYDIR="$HOME/Library/Application Support/MangoFrame/signing"
KEYNAME="MangoFrame Local Signing"

make_key() (
  umask 077
  mkdir -p "$KEYDIR" && work=$(mktemp -d) || exit 1
  trap 'rm -rf "$work"' EXIT
  pass=$(/usr/bin/openssl rand -hex 24) && printf '%s' "$pass" > "$KEYDIR/password" || exit 1
  cat > "$work/conf" <<CONF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$KEYNAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CONF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes -config "$work/conf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" &&
  /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$KEYNAME" \
    -out "$work/id.p12" -passout "pass:$pass" &&
  rm -f "$KEYDIR/signing.keychain-db" &&
  security create-keychain -p "$pass" "$KEYDIR/signing.keychain-db" &&
  security set-keychain-settings "$KEYDIR/signing.keychain-db" &&
  security unlock-keychain -p "$pass" "$KEYDIR/signing.keychain-db" &&
  security import "$work/id.p12" -k "$KEYDIR/signing.keychain-db" -P "$pass" -T /usr/bin/codesign &&
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$KEYDIR/signing.keychain-db" >/dev/null
)

# codesign only finds a key whose keychain is on the user's search list. MangoFrame's is there only while this script runs.
CHAINS=()
list_key() {
  local line
  while IFS= read -r line; do
    line=${line#*\"}; line=${line%\"*}
    if [ -n "$line" ] && [ "$line" != "$KEYDIR/signing.keychain-db" ]; then CHAINS[${#CHAINS[@]}]=$line; fi
  done < <(security list-keychains -d user)
  [ "${#CHAINS[@]}" -gt 0 ] || return 1
  security list-keychains -d user -s "${CHAINS[@]}" "$KEYDIR/signing.keychain-db"
}
unlist_key() { if [ "${#CHAINS[@]}" -gt 0 ]; then security list-keychains -d user -s "${CHAINS[@]}"; CHAINS=(); fi; }

# Signs a copy of a small program, to be sure the key works before the app depends on it.
try_key() {
  local probe result=1
  probe=$(mktemp) || return 1
  cp /usr/bin/true "$probe"
  codesign --force --sign "$1" --keychain "$KEYDIR/signing.keychain-db" "$probe" && result=0
  rm -f "$probe"; return $result
}

own_key() {
  local chain="$KEYDIR/signing.keychain-db" id
  if [ ! -f "$chain" ] || [ ! -f "$KEYDIR/password" ]; then
    say "Making MangoFrame's own signing key (once)."
    make_key >> "$LOG" 2>&1 || return 1
  fi
  security unlock-keychain -p "$(cat "$KEYDIR/password")" "$chain" >> "$LOG" 2>&1 || return 1
  id=$(security find-identity -p codesigning "$chain" 2>/dev/null | awk '/MangoFrame Local Signing/ {print $2; exit}')
  [ -n "$id" ] || return 1
  list_key >> "$LOG" 2>&1 || return 1
  if ! try_key "$id" >> "$LOG" 2>&1; then unlist_key; return 1; fi
  SIGN_IDENTITY=$id; SIGN_KEYCHAIN=$chain
  export SIGN_KEYCHAIN
}

choose_signature() {
  { say ""; say "=== Signature"; } >> "$LOG"
  if [ -z "${SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null |
      grep '"Apple Development' | sort -t '"' -k 2 | awk 'NR==1 {print $2}')
  fi
  if [ -n "$SIGN_IDENTITY" ]; then
    SIGNED="Apple Development certificate"
  elif own_key; then
    SIGNED="MangoFrame's own key (permissions last between updates)"
  else
    SIGNED="none (macOS will ask for permissions again)"
  fi
  if [ -n "$SIGN_IDENTITY" ]; then export SIGN_IDENTITY; else unset SIGN_IDENTITY; fi
  say "Signature: $SIGNED"; say "Signature: $SIGNED" >> "$LOG"
}

# What macOS remembers a permission by. It must be the same for the old and the new copy.
requirement() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p'; }

# --- Building and checking ---------------------------------------------------
# Runs one step with its output in the log; ends a check app that is stuck.
step() {
  local title=$1 limit=$2 pid waited=0 result=0; shift 2
  printf '%-32s' "$title"
  { say ""; say "=== $title"; } >> "$LOG"
  "$@" >> "$LOG" 2>&1 < /dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$limit" -gt 0 ] && [ "$waited" -ge "$limit" ]; then
      say "Took longer than $limit seconds." >> "$LOG"
      pkill -f "$BUILT/Contents/MacOS/MangoFrame"   # only the copy being checked
      sleep 2; kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null; result=1; break
    fi
    sleep 1; waited=$((waited+1))
  done
  if [ "$result" -eq 0 ]; then wait "$pid" || result=1; fi
  if [ "$result" -eq 0 ]; then say "OK"; return 0; fi
  say "FAILED"; say ""
  tail -25 "$LOG"
  if grep -q 'detritus not allowed' "$LOG"; then
    say ""; say "This usually means iCloud is syncing this folder. Move it out of Documents, or exclude it from iCloud."
  fi
  say ""; say "Full log: $LOG"
  stop "Your working copy was not changed."
}

frame_check() {
  local report="$ROOT/build/frame-check.txt"
  rm -f "$report"
  open -g -n -W --stdout "$report" "$BUILT" --args --isolated --frame-check
  cat "$report"
  grep -q '^FRAME RESULT 0 failures$' "$report"
}

# --- Keeping and replacing ---------------------------------------------------
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist"; }

# keep APP NAME: files a build, zipped so Spotlight does not list extra copies.
keep() {
  mkdir -p "$HISTORY/$2" &&
  ditto -c -k --keepParent "$1" "$HISTORY/$2/partial.zip" &&
  mv "$HISTORY/$2/partial.zip" "$HISTORY/$2/MangoFrame.zip" && return 0
  rm -rf "${HISTORY:?}/$2"; return 1
}

kept_builds() {   # oldest first
  local z
  for z in "$HISTORY"/20*/MangoFrame.zip; do
    if [ -f "$z" ]; then basename "$(dirname "$z")"; fi
  done
}

prune() {
  local extra name
  extra=$(( $(kept_builds | wc -l) - KEEP ))
  [ "$extra" -gt 0 ] || return 0
  kept_builds | head -n "$extra" | while IFS= read -r name; do
    if [ "$name" != "$(cat "$CURRENT" 2>/dev/null)" ]; then rm -rf "${HISTORY:?}/$name"; fi
  done
}

# A working copy that is not already in build-history is kept before anything else.
keep_unknown() {
  local was name
  was=$(cat "$CURRENT" 2>/dev/null)
  if [ -d "$APP" ] && { [ -z "$was" ] || [ ! -f "$HISTORY/$was/MangoFrame.zip" ]; }; then
    name="$(date +%Y-%m-%d_%H-%M-%S)_earlier_v$(version_of "$APP")"
    keep "$APP" "$name" && say "$name" > "$CURRENT" ||
      stop "Could not keep the existing copy, so nothing was changed."
  fi
}

quit_running() {
  pgrep -x MangoFrame >/dev/null || return 0
  say ""
  say "Quitting MangoFrame. If it is recording, it asks you first and saves the video."
  local waited=0
  osascript -l JavaScript >/dev/null 2>&1 <<JS
ObjC.import("AppKit");
var apps = \$.NSRunningApplication.runningApplicationsWithBundleIdentifier("$BUNDLE_ID");
for (var i = 0; i < apps.count; i++) { apps.objectAtIndex(i).terminate; }
JS
  # Up to two minutes: time to answer its question and to finish saving a video.
  while pgrep -x MangoFrame >/dev/null; do
    [ "$waited" -ge 120 ] && return 1
    sleep 1; waited=$((waited+1))
  done
}

# replace APP NAME: puts a ready app in place, restoring the old one on failure.
replace() {
  local new=$1 name=$2 old="$ROOT/build/replaced/MangoFrame.app" before after
  before=$(requirement "$APP"); after=$(requirement "$new")
  codesign --verify --strict "$new" || stop "The new app's signature is not valid. Your working copy was not changed."
  quit_running || stop "MangoFrame was left open, so it was not replaced. This build is kept; choose it later with Undo MangoFrame Update."
  rm -rf "$ROOT/build/replaced"; mkdir -p "$ROOT/build/replaced"
  if [ -d "$APP" ]; then mv "$APP" "$old" || stop "Could not move the old copy. Nothing was replaced."; fi
  if ! mv "$new" "$APP"; then
    if [ -d "$old" ]; then mv "$old" "$APP"; fi
    stop "Could not put the new copy in place. The old one was put back."
  fi
  say "$name" > "$CURRENT"
  rm -rf "$ROOT/build/replaced"
  # Signed differently: macOS would show the old entry as switched on and still refuse. Forget it, so it asks afresh.
  if [ "$before" != "$after" ]; then
    tccutil reset ScreenCapture "$BUNDLE_ID" >> "$LOG" 2>&1
    tccutil reset Accessibility "$BUNDLE_ID" >> "$LOG" 2>&1
    say "Screen recording has to be allowed once more for this copy." | tee -a "$LOG"
  else say "Permissions: kept from the copy before." >> "$LOG"; fi
  # macOS keeps showing an app's old icon until it notices the app changed.
  touch "$APP" "$ROOT"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
}

# --- The two commands --------------------------------------------------------
update() {
  local version name
  say "Update MangoFrame"; say "Folder: $ROOT"
  preflight; lock; : > "$LOG"
  keep_unknown
  choose_signature; say ""
  # The source is copied before building, so each kept build has its own source.
  rm -rf "$ROOT/build/source" "$BUILT"
  mkdir -p "$ROOT/build/source" &&
    cp -p ./*.swift ./*.sh ./*.in ./*.md Info.plist "$ROOT/build/source/" || stop "Could not copy the source."

  step "Building"                     0              ./build.sh
  step "Main checks"                  "$CHECK_LIMIT" ./test.sh
  step "Frame and recording checks"   "$CHECK_LIMIT" frame_check
  step "Panel and movie checks"       "$CHECK_LIMIT" ./check-panel.sh

  version=$(version_of "$BUILT") || stop "Could not read the version. Your working copy was not changed."
  name="$(date +%Y-%m-%d_%H-%M-%S)_v$version"
  keep "$BUILT" "$name" && mv "$ROOT/build/source" "$HISTORY/$name/source" ||
    stop "Could not keep this build for undo, so your working copy was not changed."
  # The same app as a disk image for GitHub and other Macs, in release/. An update does not fail because of it.
  printf '%-32s' "Disk image for other Macs"; { say ""; say "=== Disk image"; } >> "$LOG"
  if [ -f image.sh ] && /bin/zsh ./image.sh "$BUILT" >> "$LOG" 2>&1 < /dev/null; then say "OK"; else say "not made (see the log)"; say "IMAGE FAILED" >> "$LOG"; fi
  replace "$BUILT" "$name"
  prune
  say ""; say "MangoFrame $version is ready: $APP"
  if open "$APP"; then DONE=yes; else say "Open it by double-clicking MangoFrame in this folder."; fi
}

undo() {
  local names=() name line i choice default=0 now restored="$ROOT/build/restored"
  say "Undo MangoFrame Update"; say ""
  [ "$(uname -s)" = Darwin ] || stop "This script only runs on a Mac."
  lock
  keep_unknown
  now=$(cat "$CURRENT" 2>/dev/null)
  while IFS= read -r line; do names[${#names[@]}]=$line; done < <(kept_builds | sort -r)
  [ "${#names[@]}" -gt 0 ] || stop "There are no kept builds yet."
  for ((i=0; i<${#names[@]}; i++)); do
    if [ "${names[$i]}" = "$now" ]; then
      say "  $((i+1)). ${names[$i]}   (in use)"
      if [ $((i+1)) -lt "${#names[@]}" ]; then default=$((i+2)); fi
    else
      say "  $((i+1)). ${names[$i]}"
    fi
  done
  say ""
  if [ "$default" -gt 0 ]; then
    read -r -p "Number to go back to (Return for $default): " choice || stop "Nothing was changed."
    choice=${choice:-$default}
  else
    read -r -p "Number to use (Return to cancel): " choice || stop "Nothing was changed."
  fi
  case "$choice" in ''|*[!0-9]*) stop "Nothing was changed.";; esac
  choice=$((10#$choice))
  if [ "$choice" -lt 1 ] || [ "$choice" -gt "${#names[@]}" ]; then stop "There is no build $choice. Nothing was changed."; fi
  name=${names[$((choice-1))]}
  if [ "$name" = "$now" ] && [ -d "$APP" ]; then stop "That build is already in use."; fi

  rm -rf "$restored"; mkdir -p "$restored"
  ditto -x -k "$HISTORY/$name/MangoFrame.zip" "$restored" || stop "Could not unpack that build. Nothing was changed."
  replace "$restored/MangoFrame.app" "$name"
  rm -rf "$restored"
  say ""; say "Now using $name."
  say "The source files in this folder were not changed, so the next update builds them again."
  if [ -d "$HISTORY/$name/source" ]; then say "The source of this build is in build-history/$name/source."; fi
  open "$APP" || say "Open it by double-clicking MangoFrame in this folder."
}

case "${1:-}" in
  "")     update ;;
  --undo) undo ;;
  *)      stop "Unknown option: $1" ;;
esac
