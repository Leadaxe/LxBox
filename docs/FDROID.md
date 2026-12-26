# Publishing on F-Droid

Related: [`RELEASE_PROCESS.md`](RELEASE_PROCESS.md), [`BUILD.md`](BUILD.md).

| What | Where |
|---|---|
| Recipe | `metadata/com.leadaxe.lxbox.yml` in `fdroid/fdroiddata` (merged 2026-09-06) |
| Fork for CI runs | `gitlab.com/leadaxe/fdroiddata`, branch `com.leadaxe.lxbox` |
| MR | [fdroiddata!44731](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/44731) |
| Open MR | [fdroiddata!50151](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/50151) (2026-09-26): 2.25.5, submodules by directory pathspec, cronet-go ref derived from the core's `go.mod`. Replaces the failed bot MR !49202 (2.24.2, missing `submodules/utls`) |
| Last manual MR | [fdroiddata!55894](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/55894) (merged 2026-11-05): 2.25.19, `cronet-go` srclib pin moved to a live commit after upstream rewrote the `go` branch. Replaces the failed bot MR !55831 (issue #196). Later attempt [!57023](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/57023) (drop x86_64) was closed by the maintainer, see "Job limit" below. [!59605](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/59605) (opened 2026-11-28): 2.26.0, the build fetches the cronet-go commit from the core's `go.mod` by full hash; replaces the failed bot MR !59368. |
| RFP | [rfp#4218](https://gitlab.com/fdroid/rfp/-/work_items/4218) |

F-Droid builds from source at `commit:`, including `libbox.aar` from
`Leadaxe/sing-box-lx` and `libcronet.a` from Chromium. It then compares the
result byte for byte with the release APK from GitHub and publishes our APK
under our signature.

GitLab token: `~/.gitlab-token`, mode `600`, scope `api`. Pass it inline in the
push URL; never store it in the `remote`.

## Per release

Auto-update is on: `checkupdates` reads the version from `app/pubspec.yaml` at
the new tag and opens the MR itself. Edit the recipe by hand only when the
recipe itself must change.

Checklist for a manual edit:

1. `commit:` — the full commit hash of the tag, not the tag name.
   `git rev-parse v2.X.Y^{commit}`.
2. `versionCode` per block: `scripts/version-code.sh 2.X.Y arm64-v8a`.
3. `srclibs`: the pins only seed the clones. `prebuild:` checks out the
   core tag from `app/android/libbox.version`. `build:` then checks out
   `cronet-go` at the commit the core's `go.mod` requires and inits its
   `naiveproxy` submodule. Since the 2.26.0 blocks the commit is resolved by
   `go mod download -json github.com/sagernet/cronet-go`: the `.info` file it
   names carries the full hash (`Origin.Hash` from the Go proxy), and the build
   fetches that hash before checkout. Upstream force-pushes the `go` branch on
   every regeneration, so the commit in `go.mod` may be reachable from no
   branch; GitHub still serves it by full hash. The `cronet-go` srclib pin
   must be a commit under an upstream tag (now `d9872d6d`,
   `v150.0.7871.63-2`): tagged commits survive the rewrites, the generated
   "Generate all package" commits do not. `checkupdates` copies the pin to new
   blocks, so it rarely needs touching.
4. `CurrentVersion` / `CurrentVersionCode`.
   Core submodules: `git submodule update --init submodules` (the directory
   pathspec), never a list by name. A list silently misses a new submodule and
   the Go build fails at `reading submodules/<name>/go.mod` (2.24.2, !49202,
   `submodules/utls`). Blocks before 2.25.5 keep the old list: their core has
   no `utls`, so the pathspec form would not change anything for them.
5. Toolchain versions are read from the sources (`android/flutter.version`,
   the core's `go.version` and `kotlin.version`, `android/libbox.version`). The
   only version literals are the Kotlin fallback and its two libraries, see
   "Recipe".
6. `fdroid lint com.leadaxe.lxbox && fdroid rewritemeta com.leadaxe.lxbox && git diff --quiet metadata/com.leadaxe.lxbox.yml`
   (`pip install fdroidserver`). `rewritemeta` is a separate CI job; it fails on
   key order and on a missing trailing newline. Apply the diff it prints.
7. Push; the pipeline starts on its own. The verdict is in the `fdroid build`
   log: `compared built binary to supplied reference binary successfully`.
   `check apk` only scans for non-free classes and extra signing blocks.

Changelog for the new version goes into the **release commit**
(`fastlane/metadata/android/<locale>/changelogs/<versionCode>.txt`, ≤ 500
characters). Fastlane is read from the build commit, not from the branch.

### Build watchdog

`.github/workflows/fdroid-watch.yml` runs `scripts/fdroid-mr-watch.sh` daily at
09:30 UTC: it checks the head pipeline of the newest open `com.leadaxe.lxbox*`
MR in fdroiddata. On `failed` it reopens issue `FDROID_WATCH_ISSUE` and comments
once per pipeline. The comment names each failed job with its
`failure_reason` and quotes up to three error lines from its log. `DRY_RUN=1` prints instead of writing; `FDROID_WATCH_MR=<iid>`
picks the MR. The schedule only runs from `main`. Spec:
[`719`](spec/tasks/719-fdroid-mr-watch.md).

## Fastlane

`fastlane/metadata/android/{en-US,ru}/` in the repository root, not under `app/`.

| What | File |
|---|---|
| Title | `title.txt` |
| Short description (≤ 80 characters) | `short_description.txt` |
| Full description | `full_description.txt` |
| Icon | `images/icon.png` |
| Screenshots | `images/phoneScreenshots/N.png`, ordered by N |
| Changelog | `changelogs/<versionCode>.txt` |

The changelog file name must equal the recipe's `versionCode`. Screenshots must
not show the Servers screen (personal subscriptions); use servers from
`public-servers-manifest.json`.

## Recipe

| What | Why |
|---|---|
| `libbox.aar` built from source | prebuilt binaries are not allowed |
| `libcronet.a` built from Chromium, `cmp` against the blob in `cronet-go` | same; ~50 min per ABI |
| One build block per ABI, each with `--target-platform` and `LXBOX_ABI_FILTER` | `--target-platform` narrows only the Flutter engine and the Dart snapshot; the AAR's `.so` for all ABIs would land in the APK (31 MB → 71 MB). `LXBOX_ABI_FILTER` in [build.gradle.kts](../app/android/app/build.gradle.kts) clears `ndk.abiFilters` and excludes foreign ABIs in `packaging.jniLibs` |
| AAR built with `make -f Makefile.lx lx-libbox`, never `make lib_android` | since core 1.15 the AAR is built by `sing-ffi`; `Makefile.lx` applies our tag set, `lib_android` builds with the upstream one. The result is `build/ffi/libbox.aar` |
| `LX_FFI_PLATFORM=android-main`, `--target android/<arch>` | no legacy AAR, and only the ABI of the block: `arm`, `arm64` or `amd64` |
| `kotlinc` assembled from Maven Central jars | `sing-ffi` compiles the Kotlin bindings; Debian's Kotlin is too old. The version comes from the core's `kotlin.version`, `2.5.0` if the file is absent |
| `jq` in `sudo:` | `Makefile.lx` edits `ffi.json` with it |
| No `--dart-define=LXBOX_DISTRIBUTION` | any define ends up in the compiled Dart code and breaks the byte comparison. The install channel is detected at runtime from `installingPackageName` (§390). The define stays only for the AAB |

The core is built unpatched. Blocks before 2.27.0 (core 1.14, gomobile) keep the
old steps: `make lib_install`, `make lib_android` and a `sed` over
`cmd/internal/build_libbox/main.go`. That file is gone in 1.15, which is why the
bot MR [!64119](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/64119)
failed.

`kotlinc` must be the version the released AAR was built with: its output,
`classes.jar`, ends up in the APK. The JDK matters less: JDK 21 in the recipe and
JDK 17 in the core's CI gave the same `classes.jar` for 2.27.0. When the Kotlin
version changes, check the two versions written out in the recipe
(`kotlinx-coroutines-core-jvm` 1.8.0, `annotations` 13.0) against the `lib/` of
the official compiler zip.

Maven dependencies need nothing in the recipe: the native code editor
(`io.github.Rosemoe.sora-editor` 0.23.6, LGPL-2.1, with tm4e / joni / jcodings)
comes from Maven Central as pure JVM artifacts — no prebuilt `.so`, no JitPack —
and `dependenciesInfo.includeInApk = false` is already set (§624). To be
confirmed by the next buildserver run.

### Buildserver

1. `make.bash` needs a bootstrap Go: `apt-get install golang-go` and `GOROOT_BOOTSTRAP`.
2. The scanner runs between `prebuild:` and `build:`. Build the core in
   `build:`, otherwise its output needs `scanignore`.
3. `git -C $$srclib$$ checkout -f`: fdroidserver removes the signing configs in
   the Flutter clone and a plain checkout refuses to switch.
4. The core needs the submodules `sing-tun`, `wireguard-go`, `gvisor`. Take the
   list from `go.mod` (`grep -A15 '^replace' go.mod | grep '=> \./'`), not from
   `.gitmodules`.
5. `rewritemeta` key order follows their schema: `Binaries` after `Repo`,
   `AllowedAPKSigningKeys` before `MaintainerNotes`.
6. Job limit: `build_timeout` raised to 5 h in the project API, but the shared
   runner kills a job at **3 h**. Two ABIs take 73 min, three took 2 h 45 min
   and hit the limit. x86_64 was dropped on 2026-09-06 and returned in
   !48904 on 2026-09-14 (owner's decision); that three-block job took 97 min,
   about 30 min per ABI, and all three matched the GitHub APKs. Later
   three-block jobs took 2 h 36–39 min, and on 2026-11-12 (2.25.21, !56967) the
   job hit 3 h on the x86_64 APK. The maintainer merged that bot MR with the red
   CI anyway and closed !57023, which dropped x86_64; the owner then decided to
   leave x86_64 in. A CI timeout does not block their buildserver. The 3 h limit
   belongs to the shared runner; we cannot raise it. Dropping x86_64 later means
   deleting the newest x86_64 block, not moving it: `rewritemeta` sorts `Builds`
   by versionCode, and `checkupdates` needs the last block to equal
   `CurrentVersionCode` (it copies the last `len(VercodeOperation)` blocks as
   templates).
   Runner variance: the same Chromium build took 25 min once and 50 min
   another time.
7. The first CI run on GitLab needs account verification (phone or card),
   otherwise the pipeline fails as "yaml invalid" with zero jobs.
8. `DEPENDENCY METADATA` in the APK Signing Block fails `check apk`
   (`Found extra signing block`). Disabled with `dependenciesInfo { includeInApk = false }`
   in [`app/android/app/build.gradle.kts`](../app/android/app/build.gradle.kts).
   Left on for the AAB.
9. A pinned commit can become unreachable when upstream rewrites history
   (`cronet-go`: 2026-08-06, 2026-08-31, 2026-11-03, 2026-11-26;
   `unable to read tree`). fdroidserver clones and checks out the SHA, so a
   srclib pin must stay reachable from a branch or tag: pin `cronet-go` to a
   tagged commit. The commit from the core's `go.mod` is fetched by full hash
   (item 3), so it may be unreachable. Fallback if GitHub ever drops the
   object: bump the core so `go.mod` points at a live commit.
10. A kernel bump needs no recipe change while the core is built the same way
    (1.15 changed the build tool and did need one): `build:` runs
    `git -C $$sing-box-lx$$ checkout -f $(cat android/libbox.version)`, and
    it follows the cronet-go version in the core's `go.mod`. Before the
    2.25.5 blocks a cronet-go change in `go.mod` needed a new srclib pin
    (between lx.28 and lx.35, and at lx.38 for 2.23.2: the bot MR failed on
    `cmp`).

### Reviewer threads

Remarks are threads. A text reply does not close one; someone must press
**Resolve**, otherwise `blocking_discussions_resolved: false` keeps the
`waiting-for-upstream` label on.

```bash
curl -sS --header "PRIVATE-TOKEN: $(cat ~/.gitlab-token)" \
  "https://gitlab.com/api/v4/projects/36528/merge_requests/44731/discussions?per_page=100" \
  | python3 -c "import sys,json; print(sum(1 for d in json.load(sys.stdin) for n in d['notes'] if n.get('resolvable') and not n.get('resolved')), 'unresolved')"
```

Close one: `PUT .../discussions/<id>?resolved=true`.

## Reproducibility

`Binaries` (release APK URL per block) and `AllowedAPKSigningKeys` are set.
This is irreversible: Android does not update an app under a different key, so
dropping `Binaries` would make the catalogue entry a different application to
the system. Losing `upload-keystore.jks` ends updates.

Every release must match byte for byte or it never reaches the catalogue.

| File | Cause | Fix |
|---|---|---|
| `libapp.so` | absolute build path in the Dart AOT snapshot | `mv` into `/home/runner/work/LxBox/LxBox` at the start of `build:`, the path our CI uses |
| `libflutter_zxing.so` | different linker flags on the two sides | flag set once in `build.gradle.kts`, removed from the recipe |
| `libdartjni.so` | `.note.gnu.build-id` (20 bytes at `0x2e0`) | `-Wl,--build-id=none` |
| APK Signing Block | `DEPENDENCY METADATA`, 7185 bytes | `dependenciesInfo.includeInApk = false` |

The NDK adds `-Wl,--build-id=sha1` unconditionally (`build/cmake/flags.cmake:72`).
lld hashes the output before strip, including debug info with absolute paths, so
identical shipped libraries get different ids. The flag lives in
[`app/android/build.gradle.kts`](../app/android/build.gradle.kts) (the root
file) as `-DCMAKE_SHARED_LINKER_FLAGS`, so both builds share it. `-D` replaces
the whole cache variable; verified by building: the section is gone, the section
set is otherwise unchanged. `--filesystem-root` does not work with `flutter build apk`.

### Compare

```bash
scripts/verify-fdroid-apk.sh <apk-from-fdroid> <apk-from-github>
scripts/verify-fdroid-apk.sh --blocks <apk>     # signing blocks only
```

Both are needed. `META-INF/` is compared separately: besides the signature it
holds ~76 androidx version files. A file-by-file diff does not see the APK
Signing Block, which sits outside the zip structure. Our APK is ~12 KB larger
because of the v2/v3 block; there is no `.RSA` file, use
`apksigner verify --print-certs`.

## versionCode

§379, one formula for both channels, ABI last:

```
versionCode = ((major × 10000 + minor × 100 + patch) × 100 + PRE) × 10 + ABI
```

`PRE`: `01-49` = `-rc.N`, `50` = release, `51-98` = `-hotfixN`.
`ABI`: `0` universal, `1` armeabi-v7a, `2` arm64-v8a, `4` x86_64.

The formula exists only in [`scripts/version-code.sh`](../scripts/version-code.sh).
Details: [§379](spec/tasks/379-version-code-from-version.md). The ABI goes last
because the catalogue sorts by versionCode; Flutter's `--split-per-abi`
(`ABI × 1000 + code`) is not used, GitHub builds one run per target.

```yaml
AutoUpdateMode: Version
UpdateCheckMode: Tags ^v\d+\.\d+\.\d+(-hotfix\d+)?$
VercodeOperation:
  - '%c + 1'
  - '%c + 2'
  - '%c + 4'
UpdateCheckData: app/pubspec.yaml|version:\s.+\+(\d+)|.|version:\s(.+)\+
```

The pattern after `Tags` filters tag names: release tags and `-hotfixN` pass,
release candidates `-rc.N` are never picked up (§436). `UpdateCheckIgnore`
would not do it: `checkupdates` applies it only in `HTTP` mode and when
parsing a manifest, not in `Tags` mode with `UpdateCheckData`.
The pattern, `'%c + 4'` and the x86_64 block came in !48904.

`UpdateCheckData` reads the ABI=0 code from pubspec (`2.23.0+22300500`);
`VercodeOperation` adds each block's ABI digit, one operation per block.
It is `%c + ABI`, not `%c * 10 + ABI`: the `× 10` is already in the formula.
`AutoUpdateMode` is `Version` without `v%v`; under `Tags` the tag is put into
`commit:` as is. Pending: anchor the regexes as `(?m)^version:` so a commented
`version:` line in pubspec cannot match first.

## Network requests and consent

The first-run prompt "Check for updates?" sets `auto_check_updates`
(default **false**).

| Request | When | Gated |
|---|---|---|
| GitHub Releases API, fallback `docs/latest.json` | launch, ≤ once per 24 h | yes (§379) |
| `app/assets/nudges.json`, message feed (bundled copy in the APK; versions before §776 read the copy `app/assets/support.json`) | home screen with the tunnel up, once per process | yes (§422); without consent: last cached copy, else the bundled one |
| `app/assets/donate.json` (bundled copy) | About → Support, on tap | no, user action |
| `public-servers-manifest.json` | that screen, on open | no, user action |
| `stats.lxbox-bot.workers.dev` `/v1/report`, `/v1/delete` (usage statistics) | ≤ once per 24 h; delete on tap | yes: "Share usage statistics", off until the one-time question after the update question is answered; in the F-Droid build its box is **unticked** (Google Play and GitHub builds: ticked); by default only while the VPN or the local proxy runs |

| L×Box chat server, its relay on Google and the model service the user chose (AI chat); `app/assets/ai_chat.json` for the server address | only after the user connects the chat with a promo code or an own key | yes: the chat is off until connected; while it is active, usage statistics are on |

With "Skip" the app makes no request to `raw.githubusercontent.com` on its own.

## Permissions

| Permission | Reason |
|---|---|
| `QUERY_ALL_PACKAGES` | Per-app routing: the "Tunnel apps" list uses `PackageManager.getInstalledApplications()` in `VpnPlugin.kt`. Since Android 11 the call returns only system packages and `<queries>` entries without it. Install-time, no prompt. |
| `ACCESS_BACKGROUND_LOCATION`, fine, coarse | Current Wi-Fi SSID/BSSID for `wifi_ssid` / `wifi_bssid` rules; `WifiManager.getConnectionInfo()` requires it on API 29+. Declared only, never prompted; users of those rules grant it in Settings. Everything else works without it. |
| `RECORD_AUDIO` | Not ours. It came from the manifest of `camera_android_camerax` (via `camera`, a dependency of the `flutter_zxing` QR scanner). Removed at manifest merge with `tools:node="remove"` after v2.23.0. |
