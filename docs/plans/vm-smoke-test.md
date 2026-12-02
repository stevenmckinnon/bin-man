# Running the UI smoke test in a macOS VM

Status: research only, 2026-12-01. Nothing is installed or downloaded yet. Every step below that installs, downloads or adds a file needs the owner's go-ahead (listed at the end).
`[unverified]` marks anything I could not confirm on this Mac or from a primary source.

## 1. This Mac

| | |
|---|---|
| macOS | 27.2, build 26B123 (`sw_vers`; Darwin 27.2.0) |
| Arch / chip | arm64, Apple M2 Pro (6P + 4E = 10 cores), MacBook Pro Mac14,9 |
| RAM | 32 GB |
| Free disk | 101 GiB free of 460 GiB on `/` (`df -h /`) |
| Toolchain | Xcode 27.2 (27B52), Swift 6.4.2, SDK macOS 27.2 |
| VM tools | **None installed.** No `tart`, `utm`/`utmctl`, `prlctl`, `vz`, `lume`, `vbctl`, `sshpass` on `PATH`. Nothing matching UTM, VirtualBuddy, Parallels, VMware or Tart in `/Applications`. Nothing VM-related in `brew list`. |
| Other | Homebrew at `/opt/homebrew`, `gh` installed. `pmset`: sleep is currently held off by `caffeinate` and others. |

## 2. What the tests actually need

### `scripts/ui-smoke.sh` + `Sources/BinMan/Dev/UISmoke.swift`

- **A logged-in GUI (Aqua) session with a WindowServer.** It opens real windows, sheets, a Settings window and a menu bar item. A VM guest that auto-logs in to the desktop gives it this.
- **The screen unlocked and the window on screen.** `SmokeKit.screenIsLocked` is logged, and several checks only run fully when `window.occlusionState.contains(.visible)` (Bin Run frame counts, `--screen-captures`). In the guest, the Tart images turn the screen lock and screensaver off.
- **No Accessibility or Screen Recording permission** for the default run:
  - Clicks and keys are synthetic events posted *inside the process* (`NSApp.postEvent`, `window.sendEvent`). They are not `CGEvent` posts to the system.
  - The accessibility tree is read in-process: `enableAccessibility()` sets `AXManualAccessibility` on itself. There is no `AXUIElement` and no TCC.
  - Snapshots are `cacheDisplay(in:to:)`, an offscreen draw of the app's own view.
  - Only `--screen-captures` shells out to `/usr/sbin/screencapture -l`. That needs Screen Recording (`CGPreflightScreenCaptureAccess`), and the run already skips it without the permission.
- **Real input must not arrive.** `watchRealInput` counts real clicks and keys, and real clicks have broken runs before. This is exactly why the Mac is unusable during a run on the host, and it is the main gain from a VM.
- **Focus.** `SmokeKit.forceActivate()` activates the app, ignoring other apps. Inside a guest that only steals focus *within the guest*.
- **The real Trash.** Collection really goes to `~/.Trash` of whoever runs it, and the script cleans up by recorded path. In a VM that is the guest's Trash, so this gets safer.
- **Real data must stay unchanged.** The script hashes `~/Library/Application Support/BinMan/*.json` and the prefs plist before and after. In a guest these are empty, so the check still runs but is trivially true. It is still meaningful as a regression guard.
- **No `claude` CLI, network, Keychain or notarization** for the default phases (`main relaunch close-quits`, and `game`). They pass `--fake-chat` (`FakeHeadOffice.transport()`), and UISmoke checks "head office is available (scripted)".
  - The `quit-real` phase uses `--real-chat` and needs the real `claude` plus its login. It costs a real turn, so it **stays on the host**: no Anthropic credentials go into a VM.
- **Build.** By default it runs `swift build` and uses the debug binary. With `--binary PATH` it builds nothing. The debug binary links only system frameworks and `/usr/lib/swift` (checked with `otool -L`). Its host-path rpaths point at nothing it needs, because Sparkle's `libBinManUpdates.dylib` loads only in a release build with a feed. So one 26 MB file can be copied into a guest.
- **Shell tools:** bash, `mktemp`, `shasum`, `pgrep`, `seq`. All of them ship with macOS. No python3 (which would trigger the Command Line Tools prompt on a bare guest).
- **Window size.** The main window has `minWidth: 940, minHeight: 660` and `defaultSize 1180×760` (`BinManApp.swift`). Tart's default guest display is **1024×768**, which won't fit the default size. Give the guest at least 1440×900; this plan uses 1920×1200.

### `scripts/update-test.sh`

This needs, on the host:

- the notarized DMG from the release dry run;
- the **Developer ID** identity (`sign-app.sh "$ID"`);
- **Keychain access to the Sparkle private key** (`sign_update --account binman`);
- python3, to serve the appcast on 127.0.0.1 and to make the tampered DMG.

The Sparkle install runs *without any window* (`--update-test`). Only the optional `SHOT=` step opens Sparkle's window and uses `screencapture`, which needs Screen Recording. So it hardly takes over the Mac, and splitting it buys little.

| Step | Where |
|---|---|
| Build and Developer ID signing of the 0.9.9 app, `sign_update` of the DMG, appcast writing | **Host only** (keys) |
| The two install runs (tampered, good) and the `--mcp` version check | Could run in a VM if the host hands over `old.app`, both DMGs and the appcast, and the guest serves them on its own 127.0.0.1 (needs python3 or another server in the guest). This would mean splitting the script. |
| `spctl -a -vv` | Prints only. The Tart images run `spctl --global-disable`, so the output in a guest would differ. |
| `SHOT=` window capture | VM possible, with a one-time Screen Recording grant in the guest |

**Recommendation:** leave `update-test.sh` on the host for now.

### `scripts/release.sh --dry-run`

It does **not** run the UI smoke (no reference to `ui-smoke`). It needs:

- `swift test` and the universal release build;
- the Developer ID, `notarytool` with the Keychain profile, and stapling;
- dmgbuild;
- `sign_update` with the Sparkle key. The first time, a SecurityAgent dialog appears, which is why it needs an unlocked screen.

None of that should go into a VM without the owner's say, and none of it needs the screen beyond that one Keychain dialog. **All host.** Its offscreen renders (`--render-icon`, `--render-dmg-background`) don't take over the Mac.

### Split

| Script | Can run in a VM | Must stay on the host |
|---|---|---|
| `ui-smoke.sh` | Phases `main`, `relaunch`, `close-quits`, `game`, `--steps/--from`, `--almanac`. `--screen-captures` works after a one-time grant in the guest. | Building the binary (recommended). Phase `quit-real` (real `claude` and its login). |
| `update-test.sh` | Possibly the two install runs and `SHOT=`, after a split | All signing (Developer ID, Sparkle key) and getting the DMG. Recommend all of it stays. |
| `release.sh --dry-run` | Nothing worth moving | Everything (Keychain, notary, Sparkle key) |

## 3. Options

Apple's rule for all of these: the macOS licence allows up to **two** extra macOS copies in VMs on a Mac you own, and Virtualization.framework refuses a third running macOS guest. One smoke VM at a time is fine. A stopped golden VM plus one running clone counts as one running. ([eclecticlight](https://eclecticlight.co/2022/08/04/virtualisation-on-apple-silicon-macs-8-how-apple-limits-vms/), [Apple forum on the macOS 27 SLA](https://developer.apple.com/forums/thread/845455))

**Host/guest versions.** A guest can be as new as the host (27.2) or older, down to macOS 12. Apple's current restore images for VMs ([ipsw.me API, VirtualMac2,1](https://api.ipsw.me/v4/device/VirtualMac2,1?type=ipsw)):

| Version | Build | Restore image |
|---|---|---|
| 27.2.1 | 26B131 | 25.6 GB |
| 27.2 | 26B123 | 25.6 GB (same build as this Mac) |
| 26.6.2 | 25G83 | 19.8 GB |

Don't install 27.2.1 in a guest until the host is on 27.2.1. A guest newer than the host may need device support the host lacks `[unverified for point releases]`. VirtualBuddy's notes say a macOS 27 guest needs a 26+ host with compatible device support. The host-built binary targets macOS 14, so a later Sonoma (14) guest could also test the minimum OS: optional, and another ~25 GB.

**SwiftUI in a guest.** macOS guests get Apple's paravirtual Metal GPU, so AppKit and SwiftUI render normally. What differs or doesn't work:

- **Performance numbers** (CPU %, ms per frame, launch time) aren't comparable with the host. The Bin Run's "ticks > elapsed × 120 × 0.8" check could flake on 4 vCPUs `[unverified]`.
- **Apple ID features** (iCloud, App Store sign-in) are unavailable or limited in VMs. None of these tests use them.
- **TCC prompts** must be clicked once, on the golden VM, so clones inherit the grant. SIP stays on, so TCC can't be scripted.
- **On macOS 15+ hosts, Tart needs the host's login keychain unlocked** to start a VM ([Tart FAQ](https://tart.run/faq/)). That holds while the owner is logged in.

### Tart (recommended)

- **Licence and owner:** `FSL-1.1-ALv2`, "Copyright OpenAI 2022-2026" ([LICENSE](https://github.com/cirruslabs/tart/blob/main/LICENSE)). The old Fair Source 100-core cap is gone. Any use is allowed except a "Competing Use" (selling it as a substitute product), so internal or personal use is fine. Each release becomes Apache 2.0 two years after it ships.
  - The tart.run licensing page still described the old terms per [a secondary source](https://computingforgeeks.com/install-tart-macos-linux-vms-apple-silicon/), and that page 404'd for me. The LICENSE file is the one that counts.
  - Install is now `brew install openai/tools/tart` ([README](https://github.com/cirruslabs/tart)). Latest release: 2.42.0, 17 Nov ([releases](https://github.com/cirruslabs/tart/releases)). 2.35.0 notes building on macOS 26 with Xcode 27.
- **Creating a guest:** either clone a prebuilt image from ghcr.io, or `tart create --from-ipsw=<url|latest>`. Prebuilt images come from [cirruslabs/macos-image-templates](https://github.com/cirruslabs/macos-image-templates): `macos-{golden-gate,tahoe,sequoia,sonoma}-{vanilla,base}` and `-xcode:N`.
  - **`golden-gate` is macOS 27.2, build 26B123**: its template uses `UniversalMac_27.2_26B123_Restore.ipsw`, the exact build of this Mac.
  - The template uses `disk_size_gb = 50`, 4 CPU, 8 GB and user `admin`/`admin`. It sets **auto-login**, turns off the screen lock, screensaver and sleep, turns on Remote Login and Screen Sharing, sets passwordless sudo, and **turns off Gatekeeper globally** (from the tahoe and golden-gate vanilla templates).
  - `-base` adds Homebrew and the **Tart Guest Agent**, which `tart exec` needs ([Crow CI doc](https://crowci.dev/dev/configuration/env-vars/backend-tart/), [guest agent](https://github.com/openai/tart-guest-agent)). `-vanilla` has neither.
  - The README says `macos-tahoe-base` is a ~25 GB download. I assume `macos-golden-gate-base` is similar `[unverified]`, and that `ghcr.io/cirruslabs/macos-golden-gate-base:latest` is published (the template exists; I didn't query the registry) `[unverified]`.
- **Headless GUI session:** the guest auto-logs in to a real desktop on its own virtual display. `tart run --no-graphics` shows no host window, so nothing on the host takes focus. I assume the guest still has its display with `--no-graphics`, as the Packer templates rely on `[unverified]`. Fallback: `tart run` and leave its window in the background, or `--vnc`.
- **Sharing files:** `tart run --dir=name:/host/path[:ro] VM` uses virtiofs, auto-mounted in a macOS guest at `/Volumes/My Shared Files/name` ([quick start](https://github.com/cirruslabs/tart/blob/main/docs/quick-start.md)).
- **Running commands:**
  - `tart exec VM cmd…` goes through the guest agent. The agent is meant to run as a launchd per-user agent, which puts its commands in the logged-in GUI session, and that is what an AppKit app needs `[unverified: check once with a window-opening command]`. 2.41.1 tuned `tart exec` windows.
  - Or `ssh admin@$(tart ip VM)`, but an SSH session isn't the Aqua session. Use `sudo launchctl asuser 501 sudo -u admin …` if a window won't open from SSH `[unverified]`.
- **Clean state:** there are no snapshots, but `tart clone golden run-N` is an APFS copy-on-write clone, near instant and almost free. Run it, then `tart delete`. VMs live in `~/.tart/vms`, pulled images in `~/.tart/cache/OCIs`. `tart clone` auto-prunes old cache entries when space is low (up to 100 GB; `--prune-limit`, `TART_NO_AUTO_PRUNE`) ([FAQ](https://tart.run/faq/)).
- **Downsides:** the image's well-known `admin`/`admin` login, Gatekeeper off and passwordless sudo. It sits on the NAT network that only the host can reach, but treat it as untrusted and put no secrets in it.

### VirtualBuddy

- A GUI app, now with `vbctl` (2.3 beta 2) to list, start and stop VMs, manage shared folders and check guest status. Latest stable is 2.2.1 (19 Oct); 2.3 beta 2 is from 27 Nov ([releases](https://github.com/insidegui/VirtualBuddy/releases)).
- It installs from an IPSW (25.6 GB for 27.2). With macOS 27 on host and guest it can skip Setup Assistant.
- Shared folders need the VirtualBuddyGuest app in the guest.
- No run-a-command channel was listed (service tunnels can forward SSH), so you'd still SSH in.
- No snapshots: "duplicate the VM", or the 2.2 saved-state feature.
- Nice for hands-on use, weaker for a scripted per-run clone. The CLI is beta.

### UTM

- Can make macOS guests with its Apple Virtualization backend: pick an IPSW in the UI, ~25.6 GB.
- Shared directory (virtiofs) for macOS 13+ guests `[unverified for current UTM]`.
- `utmctl` can start, stop and clone, but `utmctl exec` needs the QEMU guest agent, so it doesn't work for Apple-backend VMs. You'd SSH in `[unverified]`.
- No copy-on-write snapshots for Apple-backend VMs `[unverified]`.
- Good general VM app; more manual setup than Tart for this job.

### Plain Virtualization.framework

- Writing our own Swift host (Apple's "Running macOS in a virtual machine on Apple silicon" sample) gives full control: display size, virtiofs, a vsock command channel.
- It is several hundred lines to own and maintain, with the same guest-setup work (Setup Assistant, auto-login, SSH) done by hand.
- Tart is a thin, well-used wrapper over exactly this. No reason to write our own.

Parallels is commercial, isn't installed, and adds nothing here.

## 4. Build in the guest or on the host?

**Build on the host; the guest only runs the binary.**

- The guest is the same macOS build (27.2, 26B123). The binary links only system libraries and targets macOS 14.
- Building in the guest would mean Xcode or Command Line Tools in the guest (`-xcode` images are much larger; Xcode alone is many GB), a second SwiftPM cache and slower builds on 4 vCPUs. All for nothing: `ui-smoke.sh` already takes `--binary`.
- It also tests the exact bits built on the host.
- Copy the binary to the guest's own disk before running it, instead of running it off virtiofs (avoids any exec or xattr oddity on the share) `[precaution, not a known problem]`.

## 5. Recommended setup (runbook to approve)

Assumptions: Tart, `macos-golden-gate-base`, one VM at a time. Times assume ~200 Mbit/s; scale for your line.

1. **Install Tart** (needs go-ahead; small download, tens of MB `[unverified size]`):
   ```sh
   brew install openai/tools/tart
   tart --version            # expect 2.42.x
   ```
2. **Pull the golden image** (needs go-ahead; **~25 GB download** `[est. from the tahoe-base figure]`, ~20 min):
   ```sh
   tart clone ghcr.io/cirruslabs/macos-golden-gate-base:latest binman-smoke-golden
   tart set binman-smoke-golden --cpu 4 --memory 8192 --display 1920x1200
   ```
   - The VM disk is 50 GB sparse; ~25–30 GB really used `[est.]`.
   - The OCI copy in `~/.tart/cache` may hold another ~25 GB until pruned. Peak is ~55 GB of the 101 GB free; after pruning the cache, ~30 GB.
   - Per-run clones add only what a run writes (well under 1 GB `[est.]`).
   - Fallback if that image tag doesn't exist: `tart create --from-ipsw=<27.2 26B123 URL> binman-smoke-golden` (25.6 GB). Then do Setup Assistant by hand, create user `admin`, turn on auto-login and Remote Login, and set Lock Screen to never. There is no guest agent then, so use SSH.
3. **One-time manual pass inside the golden VM** (~15 min). Grants made here are inherited by every clone.
   ```sh
   mkdir -p build/vm-share && swift build && cp "$(swift build --show-bin-path)/BinMan" build/vm-share/ && cp scripts/ui-smoke.sh build/vm-share/
   tart run --dir=smoke:"$PWD/build/vm-share" binman-smoke-golden &      # with a window this time
   tart exec binman-smoke-golden whoami                                  # expect: admin
   ```
   In the guest window:
   - Check that it logged straight in to the desktop and that Lock Screen is "Never".
   - Optionally change the Dock or turn off notifications banners.
   - Run the smoke once by hand from Terminal in the guest (the same commands as `vm-smoke.sh` below). Click Allow on any TCC prompt that appears `[unverified whether any appears; the default run shouldn't trigger one]`.
   - If you want `--screen-captures`: System Settings › Privacy & Security › Screen Recording, and allow the agent or Terminal.

   Then shut down the guest (`tart stop binman-smoke-golden`) and **never run the golden VM again except to update it on purpose**.
4. **Add `scripts/vm-smoke.sh`** (needs go-ahead; sketch below). Optionally give `build/vm-share` a `.gitignore` entry; `build/` is presumably already ignored.
5. **Each run** (~1 min of overhead on top of the smoke itself `[est.]`). The host stays usable throughout. Keep the lid open or `caffeinate`: host sleep pauses the VM, and I assume a host *screen lock* doesn't `[unverified]`.
   ```sh
   scripts/vm-smoke.sh                       # all default phases
   scripts/vm-smoke.sh --phase game
   scripts/vm-smoke.sh --steps chat,finds
   ```
   Results land in `build/vm-smoke/<timestamp>/` (PNG snapshots, `report-*.txt`, `log-*.txt`).
6. **Updating the guest OS** (when the host moves to 27.2.1, say): pull a newer `golden-gate-base` tag, or run Software Update inside the golden VM and redo step 3's checks.

Keep running on the host: `scripts/ui-smoke.sh --phase quit-real`, `scripts/update-test.sh`, and `scripts/release.sh … --dry-run`.

### Sketch: `scripts/vm-smoke.sh` (not created)

```bash
#!/usr/bin/env bash
# Runs scripts/ui-smoke.sh inside a throwaway clone of a Tart macOS VM, so this Mac stays usable.
#   scripts/vm-smoke.sh [ui-smoke args…]      (no --binary or OUTPUT_DIR: this script sets them)
# Needs: tart, and a golden VM (BINMAN_VM, default binman-smoke-golden) set up per
# docs/plans/vm-smoke-test.md. Never use with --phase quit-real (needs the real claude: host only).
# Exit status: ui-smoke's (0 passed, 1 a check failed, 2 other); 3 the VM couldn't start.
set -euo pipefail
cd "$(dirname "$0")/.."
GOLDEN="${BINMAN_VM:-binman-smoke-golden}"
RUN="binman-smoke-$(date +%Y%m%d-%H%M%S)"
for a in "$@"; do [[ "$a" == quit-real ]] && { echo "vm-smoke: quit-real runs on the host only" >&2; exit 64; }; done
command -v tart >/dev/null || { echo "vm-smoke: tart isn't installed" >&2; exit 3; }
tart list | awk '{print $2}' | grep -qx "$GOLDEN" || { echo "vm-smoke: no VM named $GOLDEN" >&2; exit 3; }

# 1. Build here; hand the guest only the binary and the script.
swift build >/dev/null
SHARE="$PWD/build/vm-smoke/${RUN#binman-smoke-}"
mkdir -p "$SHARE/out"
cp "$(swift build --show-bin-path)/BinMan" "$SHARE/BinMan"
cp scripts/ui-smoke.sh "$SHARE/ui-smoke.sh"

# 2. A copy-on-write clone, started headless; removed whatever happens.
tart clone "$GOLDEN" "$RUN"
VMPID=""
cleanup() {
  tart stop "$RUN" >/dev/null 2>&1 || true
  [[ -n "$VMPID" ]] && wait "$VMPID" 2>/dev/null || true
  tart delete "$RUN" >/dev/null 2>&1 || true
}
trap cleanup EXIT
caffeinate -i -w $$ &                       # host idle sleep would pause the guest
tart run --no-graphics --dir="smoke:$SHARE" "$RUN" > "$SHARE/tart.log" 2>&1 &
VMPID=$!

# 3. Wait for the guest agent (and so the logged-in desktop).
ready=0
for _ in $(seq 1 90); do
  if tart exec "$RUN" /usr/bin/true >/dev/null 2>&1; then ready=1; break; fi
  sleep 2
done
[[ $ready == 1 ]] || { echo "vm-smoke: the guest didn't come up (see $SHARE/tart.log)" >&2; exit 3; }
sleep 5                                     # let the Finder and Dock settle after login

# 4. Run it from the guest's own disk, in the guest's GUI session; copy the results back.
ARGS="$(printf ' %q' "$@")"
set +e
tart exec "$RUN" /bin/bash -lc "
  set -e
  S='/Volumes/My Shared Files/smoke'
  mkdir -p ~/smoke/scripts && cp \"\$S/BinMan\" ~/smoke/BinMan && cp \"\$S/ui-smoke.sh\" ~/smoke/scripts/
  chmod +x ~/smoke/BinMan ~/smoke/scripts/ui-smoke.sh
  rc=0; ~/smoke/scripts/ui-smoke.sh ~/smoke/out --binary ~/smoke/BinMan $ARGS || rc=\$?
  ditto ~/smoke/out \"\$S/out\"
  exit \$rc"
rc=$?
set -e
echo "vm-smoke: results in $SHARE/out (exit $rc)"
exit $rc
```

Notes on the sketch:

- `ui-smoke.sh` does `cd "$(dirname "$0")/.."` and writes `build/ui-smoke` only by default. Here it gets an explicit output dir, so the `~/smoke` layout is enough.
- In the guest it never runs `swift build`, because `--binary` is given.
- It assumes `tart exec` passes the exit status through and runs in the GUI session `[unverified]`.
- If that turns out wrong, swap step 4 for `ssh admin@$(tart ip "$RUN") 'sudo launchctl asuser 501 sudo -u admin …'`. That needs `sshpass` or a key put into the golden VM.

## Needs the owner's go-ahead

1. Installing Tart from the third-party tap `openai/tools/tart` (under FSL-1.1-ALv2).
2. Downloading the ~25 GB `macos-golden-gate-base` image (or the 25.6 GB macOS 27.2 IPSW), using ~30–55 GB of the 101 GB free.
3. Accepting the image's built-in setup: `admin`/`admin` login, passwordless sudo, Gatekeeper off, Remote Login and Screen Sharing on. It is reachable only from this Mac over Tart's NAT. Alternatively, build our own from the IPSW, which means more manual setup.
4. The one-time manual pass inside the golden VM, including any TCC or Screen Recording grants there.
5. Adding `scripts/vm-smoke.sh` (and any `.gitignore` line) to the repo.
6. Confirming that **no** Developer ID certificate, notary profile, Sparkle private key, GitHub token or Claude login ever goes into the VM. Under this plan none does: `update-test.sh`, the release dry run and the `quit-real` phase stay on the host.
7. Optional: a second (Sonoma 14) guest to test the minimum OS. It is another ~25 GB, and Apple's two-VM limit only counts running guests.
