# Run from mobile using Kotlin, JDK 21, JUnit 4 and the cached SQLite JDBC driver.
param([string]$Compiler='kotlinc', [string]$JUnit, [string]$Hamcrest,
    [string]$AndroidJar,

    [string]$Jdbc=(Get-ChildItem "$HOME/.gradle/caches/modules-2/files-2.1/org.xerial/sqlite-jdbc" -Filter 'sqlite-jdbc-*.jar' -Recurse | Select-Object -First 1 -ExpandProperty FullName))
$src='android/app/src/main/kotlin/com/focusguard/app'
$out='.dart_tool/coverage-tests.jar'
if (!$AndroidJar) {
    $sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { "$env:LOCALAPPDATA/Android/sdk" }
    $AndroidJar = Get-ChildItem "$sdk/platforms" -Filter android.jar -Recurse |
        Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (!$AndroidJar) { throw 'Pass -AndroidJar with an installed Android platform android.jar' }
# Windows kotlinc.bat splits unquoted semicolon-separated arguments.
$classpath = "$JUnit$([IO.Path]::PathSeparator)$AndroidJar"
if ($Compiler -like '*.bat' -and $PSVersionTable.PSVersion.Major -lt 7) { $classpath = '"' + $classpath + '"' }
& $Compiler -cp $classpath "$src/data/ContactVault.kt" "$PSScriptRoot/ContactVaultSqliteTest.kt" `
     "$PSScriptRoot/SQLiteDatabase.kt" "$PSScriptRoot/CoverageDbTest.kt" `
    "$src/domain/Tracking.kt" "$src/domain/Policy.kt" "$src/domain/UsageReplay.kt" `
    "$src/wellbeing/WellbeingTimeline.kt" "$src/wellbeing/WellbeingStore.kt" -include-runtime -d $out
if ($LASTEXITCODE) { throw 'Host compilation failed' }
$runtime = ($out,$Jdbc,$JUnit,$Hamcrest,$AndroidJar) -join [IO.Path]::PathSeparator
java -cp $runtime org.junit.runner.JUnitCore com.focusguard.app.wellbeing.CoverageDbTest com.focusguard.app.data.ContactVaultSqliteTest
if ($LASTEXITCODE) { throw 'SQLite integration tests failed' }
