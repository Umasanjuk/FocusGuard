# 16 KB release gate

Treat **February 1, 2027** as a hard stop for incompatible updates. Android 15+ targeting already calls for 16 KB support on 64-bit devices. See [Android’s page-size guide](https://developer.android.com/guide/practices/page-sizes). Build tools and a passing debug binary alone cannot certify release.

## Host prerequisite before signing

On the preparation PC, Windows Application Control blocked Flutter 3.50.4's ARM and ARM64 gen_snapshot.exe during unsigned AOT compilation. The installed and isolated copies have matching SHA-256 hashes. No Windows security settings were changed. Use an approved build host or have the administrator verify the official Flutter binaries against organizational policy. Do not disable protections. A signing key cannot fix a blocked compiler.

From mobile on the trusted host, confirm the installed SDK path and run this unsigned preflight. It supplies the installed NDK details Flutter normally passes so Gradle does not request CMake just to provision the NDK.

~~~powershell
$android = "$env:LOCALAPPDATA\Android\sdk"
if (!(Test-Path "$android\ndk\28.2.13676358\source.properties")) { throw 'Check NDK installation' }
Push-Location android
try {
    .\gradlew.bat "-Pflutter.androidSdkRoot=$android" "-Pflutter.installedNdkVersions=28.2.13676358" :app:mergeReleaseNativeLibs :app:minifyReleaseWithR8
    if ($LASTEXITCODE) { throw 'Resolve native compilation before signing' }
} finally { Pop-Location }
~~~

## Signed verification

Follow [08](08-signing-and-key-recovery.md) first. Install a trusted [bundletool all JAR](https://github.com/google/bundletool/releases), Android build tools 36.0.0 and NDK 28.2.13676358. Start a disposable Android 15+ 16 KB system image. Adjust the emulator serial and JAR path. The script probes only that emulator and never installs an artifact.

~~~powershell
Set-Location F:\FocusGate_Android_Source\FocusGate\focus-guard-monorepo\mobile
$env:GRADLE_OPTS='-Djava.net.preferIPv4Stack=true'
..\docs\play-release\verify-16kb.ps1 -Bundletool "$HOME\Tools\bundletool-all.jar" -Emulator emulator-5554
~~~

Add -SplitDebugInfo to archive separate Dart symbols for each build. Keep the archive outside Git. Use a clean checkout and fresh output directory. Build commands run by the harness are equivalent to

~~~powershell
flutter build appbundle --release --dart-define=FOCUSGUARD_API=
flutter build apk --release --split-per-abi --dart-define=FOCUSGUARD_API=
~~~

Do not supply cloud definitions. Preserve the AAB mapping before the APK build overwrites it. The harness stores artifacts, header reports, mapping files and hashes under the private versioned archive. Verify signer fingerprints manually against the private upload certificate. Reject unsigned entries, signing errors or unexpected signers. Self-signed upload certificates may produce trust-chain warnings.

## Required evidence

- bundletool dump config must show PAGE_ALIGNMENT_16K. Check Play-generated splits again before rollout.
- zipalign -c -P 16 -v 4 must succeed on every APK. apksigner verify --verbose --print-certs must verify v2 and the expected signer.
- llvm-readelf -Wl runs on every .so, including libapp.so and libflutter.so. For each 64-bit LOAD require alignment at least 0x4000 and congruent file offset and virtual address modulo 16384. The harness applies the same conservative checks to 32-bit splits. Investigate 32-bit-only findings separately.
- GNU_RELRO absent passes the alignment test. Otherwise VirtAddr + MemSiz must be divisible by 0x4000 or end exactly at the containing LOAD end. A writable tail sharing an unaligned end page fails. The RELRO alignment column alone is insufficient.
- adb -s emulator-5554 shell getconf PAGE_SIZE must return 16384. Test launch, SQLite, blocking, camera, DND, background work and restart without page-size compatibility mode. A page-size probe alone does not exercise the app.
- Before the deadline, archive tool versions, Play App Bundle Explorer results, output hashes, headers and tester sign-off. Replace incompatible prebuilts and rerun all gates. Do not waive a failed native check.
