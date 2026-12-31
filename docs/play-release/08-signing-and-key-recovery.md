# Private upload key · owner actions

Run in PowerShell on your trusted Windows workstation with JDK 21 on PATH. Use a private encrypted folder outside Git. Do not paste passwords into chat, shell history or Gradle command arguments.

~~~powershell
$private = Join-Path $HOME 'FocusGuard-private'
New-Item -ItemType Directory -Force -Path $private | Out-Null
$key = Join-Path $private 'focusguard-upload.jks'
if (Test-Path -LiteralPath $key) { throw 'Existing keystore. Verify and reuse it rather than replacing it.' }
keytool -genkeypair -keystore $key -storetype JKS -alias focusguard-upload -keyalg RSA -keysize 4096 -sigalg SHA256withRSA -validity 10000
if ($LASTEXITCODE) { throw 'Key generation failed' }
keytool -list -v -keystore $key -alias focusguard-upload
keytool -exportcert -rfc -keystore $key -alias focusguard-upload -file "$private\upload-cert.pem"
~~~

Enter your real public certificate details at the prompts. Store strong passwords separately in a password manager. Record SHA-256 certificate fingerprints. Keep two encrypted backups on independent offline media in different locations. Verify each with keytool and compare fingerprints. Protect recovery codes and restrict access to release operators.

## Session-only credentials

From mobile, set these only in a private PowerShell process. Child processes inherit them. Avoid process dumps, verbose logs and Gradle configuration cache. Close the session after verification.

~~~powershell
$env:FOCUSGUARD_UPLOAD_STORE_FILE = "$HOME\FocusGuard-private\focusguard-upload.jks"
$env:FOCUSGUARD_UPLOAD_KEY_ALIAS = 'focusguard-upload'
$env:FOCUSGUARD_UPLOAD_STORE_PASSWORD = (Get-Credential -UserName 'store' -Message 'Keystore password').GetNetworkCredential().Password
$env:FOCUSGUARD_UPLOAD_KEY_PASSWORD = (Get-Credential -UserName 'key' -Message 'Private key password').GetNetworkCredential().Password
Push-Location android
try {
    .\gradlew.bat :app:validateUploadSigning --no-configuration-cache
    if ($LASTEXITCODE) { throw 'Stop before building' }
} finally { Pop-Location }
~~~

Alternative local fallback is ignored mobile/android/key.properties with storeFile, storePassword, keyAlias and keyPassword. Use forward slashes in absolute paths and Java properties escaping. Values there are plaintext. Environment values take precedence per field. Never commit this file, keys, mappings or symbols.

## Play App Signing

Enroll in [Play App Signing](https://developer.android.com/studio/publish/app-signing). Prefer Google-generated app signing keys and your separate private upload key. Register the public upload certificate as requested. Compare local release signer with the upload fingerprint and Play-installed signer with the app signing fingerprint. Store both. Never provide the private keystore to a tester.

If lost or exposed, freeze releases, revoke affected access, generate a replacement upload key and request an upload key reset in Play Console. Reconcile certificates and notify release owners. App signing key compromise requires a separate Google Play escalation. Do not rotate it as an upload-key recovery shortcut.

After verification clear the inherited environment before any unrelated commands.

~~~powershell
$env:FOCUSGUARD_UPLOAD_STORE_FILE = $null
$env:FOCUSGUARD_UPLOAD_KEY_ALIAS = $null
$env:FOCUSGUARD_UPLOAD_STORE_PASSWORD = $null
$env:FOCUSGUARD_UPLOAD_KEY_PASSWORD = $null
~~~
