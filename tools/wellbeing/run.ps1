# Run from mobile using Kotlin, JDK 21, JUnit 4 and the cached SQLite JDBC driver.
param([string]$Compiler='kotlinc', [string]$JUnit, [string]$Hamcrest,
    [string]$Jdbc=(Get-ChildItem "$HOME/.gradle/caches/modules-2/files-2.1/org.xerial/sqlite-jdbc" -Filter 'sqlite-jdbc-*.jar' -Recurse | Select-Object -First 1 -ExpandProperty FullName))
$src='android/app/src/main/kotlin/com/focusguard/app'
$out='.dart_tool/coverage-tests.jar'
& $Compiler -cp "$JUnit" "$PSScriptRoot/SQLiteDatabase.kt" "$PSScriptRoot/CoverageDbTest.kt" `
    "$src/domain/Tracking.kt" "$src/domain/Policy.kt" "$src/domain/UsageReplay.kt" `
    "$src/wellbeing/WellbeingTimeline.kt" "$src/wellbeing/WellbeingStore.kt" -include-runtime -d $out
if ($LASTEXITCODE) { throw 'Host compilation failed' }
java -cp "$out;$Jdbc;$JUnit;$Hamcrest" org.junit.runner.JUnitCore com.focusguard.app.wellbeing.CoverageDbTest
if ($LASTEXITCODE) { throw 'SQLite integration tests failed' }
