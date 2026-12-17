---
title: "Eine .NET-8-Anwendung ohne Quellcode unter .NET 10 ausführen – Major Version Roll Forward in der Praxis"
date: 2026-12-17T08:00:00+01:00
draft: false
translationKey: "dotnet-8-na-dotnet-10-bez-kodu-zrodlowego"
slug: "dotnet-8-na-dotnet-10-bez-kodu-zrodlowego"
description: "Eine praktische Fallstudie zur Ausführung einer .NET-8-Anwendung unter .NET 10 ohne Neukompilierung und Quellcode."
categories: [".NET", "Troubleshooting"]
tags: [".NET 8", ".NET 10", "PowerShell", "Roll Forward", "IBM MQ", "Application Modernization"]
---

Nicht jedes Problem bei der Modernisierung einer Anwendung erfordert Quellcode, eine Neukompilierung oder den Austausch von Bibliotheken. Manchmal genügt es, die bereits vorhandenen technischen Mechanismen zu verstehen.

Heute begegnete mir ein Fall, der zunächst wie eine Migration von .NET Framework auf .NET 10 aussah. Am Ende genügte für den Starttest ein einziger Konfigurationsparameter.

## 1. Das Problem

Ich erhielt eine kompilierte Konsolenanwendung, die mit IBM MQ kommuniziert. Weder Quellcode noch SDK waren verfügbar. Auf dem Windows-x64-System war ausschließlich die .NET-10-Runtime installiert. Ich erwog eine Dekompilierung und Rekonstruktion des Projekts, wollte aber zunächst die Annahme überprüfen, dass es sich um eine .NET-Framework-Anwendung handelte.

Anwendungsname und Pfade wurden anonymisiert. Die zusätzlichen Diagnosebeispiele sind Anleitungen und keine Aufzeichnung sämtlicher tatsächlich durchgeführter Tests.

## 2. Zuerst die Diagnose

**Löse kein Problem, bevor du sichergestellt hast, dass es tatsächlich in der beschriebenen Form besteht.**

```powershell
Get-ChildItem -Recurse -File |
    Where-Object { $_.Extension -in '.exe', '.dll', '.config' } |
    Select-Object Name, Length,
        @{Name='FileVersion';Expression={$_.VersionInfo.FileVersion}},
        @{Name='ProductVersion';Expression={$_.VersionInfo.ProductVersion}} |
    Format-Table -AutoSize
```

Unter den Abhängigkeiten fand ich:

| Component | Version |
|---|---|
| EXE / DLL | 1.0.0.0 |
| Microsoft.Extensions.Configuration | 9.0.3 |
| Microsoft.Extensions.DependencyInjection | 9.0.3 |
| Microsoft.Extensions.Logging | 9.0.3 |
| System.Text.Json | 9.0.3 |
| NLog | 5.4.0 |
| IBM MQ (amqmdnetstd.dll) | 9.4.2.0 |

Eine EXE und eine DLL mit demselben Namen deuteten auf modernes .NET hin. Aus den Versionen der Microsoft.Extensions-Bibliotheken lässt sich das Zielframework jedoch nicht eindeutig ableiten.

## 3. Laufzeitumgebung

```powershell
dotnet --info
dotnet --list-runtimes
Get-Content .\Application.runtimeconfig.json
```

Auf dem Rechner war Microsoft.NETCore.App 10.0.16 x64 verfügbar, jedoch weder ein SDK noch die Runtime 8 oder 9. Für die Ausführung einer frameworkabhängigen Anwendung ist kein SDK erforderlich.

## 4. Die Datei runtimeconfig.json

Der relevante Konfigurationsausschnitt:

```json
{
  "runtimeOptions": {
    "tfm": "net8.0",
    "framework": {
      "name": "Microsoft.NETCore.App",
      "version": "8.0.0"
    }
  }
}
```

Die Anwendung zielte auf .NET 8 ab, nicht auf .NET Framework oder .NET 9. Damit änderte sich der Lösungsansatz grundlegend.

## 5. Warum genügt .NET 10 standardmäßig nicht?

Modernes .NET ermöglicht die parallele Installation mehrerer Laufzeitversionen (Side-by-Side). Der Host einschließlich hostfxr wählt das Framework anhand einer Kompatibilitätsrichtlinie aus. Standardmäßig ist kein Wechsel von .NET 8 auf .NET 10 zulässig. Eine neue Hauptversion kann APIs, Sicherheit, Serialisierung, Netzwerkkommunikation, Leistung und Drittanbieterbibliotheken beeinflussen.

## 6. Was ist Roll Forward?

| Richtlinie | Bedeutung |
|---|---|
| Disable | Exakt die angeforderte Version |
| LatestPatch | Neuester Patch innerhalb der angeforderten Major.Minor-Version |
| Minor | Nächsthöhere Minor-Version derselben Major-Version, wenn die angeforderte Minor-Version fehlt |
| LatestMinor | Höchste verfügbare Minor-Version der angeforderten Major-Version |
| Major | Nächsthöhere Major-Version, wenn die angeforderte Major-Version nicht verwendet werden kann |
| LatestMajor | Höchste verfügbare kompatible Major- und Minor-Version |

Die Standardeinstellung ist Minor. In meinem Fall war Major interessant.

## 7. Major und LatestMajor im Vergleich

Für eine Anwendung, die .NET 8 benötigt (Patchversionen ausgeblendet):

| Runtime | Minor | Major | LatestMajor |
|---|---|---|---|
| 8.0, 9.0, 10.0 | 8.0 | 8.0 | 10.0 |
| 9.0, 10.0 | — | 9.0 | 10.0 |
| 10.0 | — | 10.0 | 10.0 |
| 8.0, 10.0 | 8.0 | 8.0 | 10.0 |

Major wählt nicht automatisch die neueste Runtime. LatestMajor ist weitergehend. In Produktionsumgebungen möchte ich dieses Verhalten bewusst kontrollieren.

## 8. Test ohne Änderung der Anwendungsdateien

In einer kontrollierten Testumgebung mit geeigneten Argumenten und einer Testwarteschlange:

```powershell
dotnet --roll-forward Major .\Application.dll
```

```text
StartApp
info: Program[0]
      start app
```

Der Mechanismus funktionierte. Die Startmeldung bestätigte die Ausführung des Anwendungscodes, aber noch nicht die vollständige MQ-Kommunikation.

```text
Application.dll (net8.0)
         |
      .NET Host / hostfxr
         |
      rollForward = Major
         |
         +-- .NET 8  : NOT FOUND
         +-- .NET 9  : NOT FOUND
         +-- .NET 10 : AVAILABLE
                       |
                    CoreCLR
                       |
                 Application Start
```

Dekompilierung, SDK, Neukompilierung und Installation einer älteren Runtime waren nicht erforderlich.

## 9. Dauerhafte Konfiguration

Nach einem erfolgreichen Test kann man runtimeconfig.json sichern und die Einstellung ergänzen:

```json
{
  "runtimeOptions": {
    "tfm": "net8.0",
    "rollForward": "Major",
    "framework": {
      "name": "Microsoft.NETCore.App",
      "version": "8.0.0"
    }
  }
}
```

tfm, framework.version und alle übrigen vorhandenen Einstellungen bleiben unverändert. Die Anwendung wurde weiterhin für .NET 8 kompiliert.

## 10. Automatisierung mit PowerShell 7

```powershell
$ErrorActionPreference = 'Stop'
$ConfigPath = (Resolve-Path '.\Application.runtimeconfig.json').Path
$BackupPath = '{0}.{1}.bak' -f $ConfigPath,
    (Get-Date -Format 'yyyyMMdd-HHmmssfff')

$Config = Get-Content -LiteralPath $ConfigPath -Raw |
    ConvertFrom-Json -AsHashtable
if ($Config.runtimeOptions.tfm -ne 'net8.0') {
    throw 'Unexpected Target Framework.'
}

Copy-Item -LiteralPath $ConfigPath -Destination $BackupPath
$OriginalHash = (Get-FileHash -LiteralPath $BackupPath -Algorithm SHA256).Hash

try {
    $Config.runtimeOptions['rollForward'] = 'Major'
    $Config | ConvertTo-Json -Depth 100 |
        Set-Content -LiteralPath $ConfigPath -Encoding utf8NoBOM
    $Verification = Get-Content -LiteralPath $ConfigPath -Raw |
        ConvertFrom-Json
    if ($Verification.runtimeOptions.rollForward -ne 'Major') {
        throw 'Configuration verification failed.'
    }
}
catch {
    Copy-Item -LiteralPath $BackupPath -Destination $ConfigPath -Force
    throw
}

[PSCustomObject]@{
    TargetFramework = $Verification.runtimeOptions.tfm
    RequestedRuntime = $Verification.runtimeOptions.framework.version
    RollForward = $Verification.runtimeOptions.rollForward
    Backup = $BackupPath
    OriginalSHA256 = $OriginalHash
    ModifiedSHA256 = (Get-FileHash -LiteralPath $ConfigPath -Algorithm SHA256).Hash
    Status = 'CONFIGURATION UPDATED'
}
```

Das Skript erstellt eine Sicherung, berechnet SHA-256-Prüfsummen, ändert die Richtlinie und überprüft die gespeicherte Konfiguration. CONFIGURATION UPDATED bestätigt nicht die Kompatibilität der Anwendung.

## 11. Umgebungsvariable

Alternativ lässt sich DOTNET_ROLL_FORWARD für den aktuellen Prozess und dessen Kindprozesse setzen. Eine globale Einstellung auf einem Server würde ich vermeiden.

```powershell
$PreviousValue = $env:DOTNET_ROLL_FORWARD
try {
    $env:DOTNET_ROLL_FORWARD = 'Major'
    & '.\Application.exe'
    Write-Host "Exit code: $LASTEXITCODE"
}
finally {
    if ($null -eq $PreviousValue) {
        Remove-Item Env:\DOTNET_ROLL_FORWARD -ErrorAction SilentlyContinue
    } else {
        $env:DOTNET_ROLL_FORWARD = $PreviousValue
    }
}
```

Priorität in aufsteigender Reihenfolge: runtimeconfig.json, DOTNET_ROLL_FORWARD und der Parameter --roll-forward des dotnet-Hosts.

## 12. Nachweis der geladenen Runtime

Dotnet --info zeigt nicht, welche Runtime ein bestimmter Prozess tatsächlich geladen hat. Mit der verifizierten PID und geeigneten Berechtigungen lässt sich coreclr.dll untersuchen:

```powershell
# Replace 12340 with the verified application PID.
$Process = Get-Process -Id 12340
$Process.Modules |
    Where-Object ModuleName -eq 'coreclr.dll' |
    Select-Object FileName,
        @{Name='RuntimeVersion';Expression={$_.FileVersionInfo.ProductVersion}}
```

```text
C:\Program Files\dotnet\shared\Microsoft.NETCore.App\10.0.16\coreclr.dll
```

Pfad und PID sind illustrative Beispiele, keine Messergebnisse dieses Falls.

## 13. Hostdiagnose

Der .NET-10-Host unterstützt DOTNET_HOST_TRACE. Ältere Hosts verwendeten COREHOST_TRACE und die zugehörigen Variablen. Das Tracing ist auch bei kurzlebigen Prozessen hilfreich. Da die Ausführung Geschäftsoperationen auslösen kann, sollte der Test nur in einer kontrollierten Umgebung erfolgen.

```powershell
$Names = 'DOTNET_HOST_TRACE','DOTNET_HOST_TRACE_VERBOSITY','DOTNET_HOST_TRACEFILE'
$Previous = @{}
foreach ($Name in $Names) {
    $Previous[$Name] = [Environment]::GetEnvironmentVariable($Name,'Process')
}
try {
    $env:DOTNET_HOST_TRACE = '1'
    $env:DOTNET_HOST_TRACE_VERBOSITY = '4'
    $env:DOTNET_HOST_TRACEFILE = Join-Path $env:TEMP 'Application-host-trace.log'
    dotnet --roll-forward Major .\Application.dll
}
finally {
    foreach ($Name in $Names) {
        [Environment]::SetEnvironmentVariable($Name,$Previous[$Name],'Process')
    }
}
```

Das Protokoll kann Pfade und Umgebungsinformationen enthalten und muss entsprechend geschützt werden.

## 14. Drittanbieterbibliotheken

Die Anwendung enthielt die IBM-MQ-Clientbibliothek in Version 9.4.2.0. Eine offizielle Unterstützung dieser Version unter .NET 10 konnte ich nicht bestätigen. Die IBM-Dokumentation beschreibt die Unterstützung von .NET 10 ab MQ 9.4.5; vor dem Einsatz ist die aktuelle Supportmatrix für den konkreten Client zu prüfen.

Ich unterscheide Laufzeitkompatibilität, funktionale Kompatibilität und Herstellersupport. Ein erfolgreicher Start belegt die beiden anderen Punkte nicht. Einzelne DLLs sollten nicht ohne Prüfung der Abhängigkeiten und Binärkompatibilität ausgetauscht werden.

## 15. Checkliste für den Produktionseinsatz

- [ ] Zielframework bestätigen und Abhängigkeiten inventarisieren.
- [ ] Konfiguration sichern und geladene Runtime verifizieren.
- [ ] Start, Queue-Manager-Verbindung, Authentifizierung und TLS testen.
- [ ] Nachrichtenversand und gegebenenfalls Nachrichtenempfang testen.
- [ ] Transaktionen, Fehlerbehandlung und Wiederverbindung nach Netzwerkausfall prüfen.
- [ ] Protokolle, Leistung und Regressionstests auswerten.
- [ ] Herstellersupport bestätigen und Rollback testen.

Bei SQL-Server-Anwendungen würde ich zusätzlich Microsoft.Data.SqlClient, System.Data.SqlClient, Verschlüsselung, Windows-Authentifizierung, Kerberos, Connection Pooling, Transaktionen, Timeouts und Wiederholungsversuche prüfen.

## 16. Rollback

```powershell
Copy-Item -LiteralPath $BackupPath -Destination $ConfigPath -Force -ErrorAction Stop
if ((Get-FileHash -LiteralPath $BackupPath).Hash -ne
    (Get-FileHash -LiteralPath $ConfigPath).Hash) {
    throw 'Rollback verification failed.'
}
Write-Host 'Configuration rollback: PASS'
```

Die Wiederherstellung der Konfiguration stellt keine funktionsfähige Runtime wieder her. Fehlt .NET 8, kann die Anwendung erneut nicht starten. Ein vollständiger Rollback-Plan muss eine kompatible Runtime berücksichtigen.

## 17. Ist das eine Migration?

Nein. Roll Forward ändert weder das Zielframework noch IL, NuGet-Pakete oder Quellcode. Bereits kompilierter Code erhält dadurch keinen Zugriff auf neue APIs, und die Kompatibilität ist nicht garantiert. Eine vollständige Migration umfasst den Neuaufbau des Projekts und Tests. Roll Forward ist ein betrieblicher Mechanismus.

## 18. Grenzen

Dies ist kein Verfahren zur Migration klassischer .NET-Framework-Anwendungen, von Native-AOT-Anwendungen oder self-contained-Anwendungen mit eigener Runtime. Entfernte APIs, fehlende Bibliotheken, x86/x64-Unterschiede oder inkompatible Serialisierung werden nicht behoben. WPF, Windows Forms und ASP.NET Core können zusätzliche gemeinsam genutzte Frameworks benötigen.

## 19. Ergebnis der Fallstudie

| Element | Ergebnis |
|---|---|
| Zielframework | net8.0 |
| Verfügbare Runtime | .NET 10.0.16 x64 |
| Quellcode / SDK | Nicht vorhanden |
| Dekompilierung / Neukompilierung | Nicht erforderlich |
| Mechanismus | Major Roll Forward |
| Starttest | PASS |
| Vollständige Regression und Herstellersupport | Nicht bestätigt |

## 20. Gedanken eines Administrators

In vielen Jahren mit SQL Server, Betriebssystemen und Anwendungen habe ich gelernt, dass die Komplexität einer Lösung kein Qualitätsmerkmal ist. Ich musste nicht zum Entwickler einer Anwendung werden, deren Quellcode mir fehlte. Das Verständnis des .NET-Hosts genügte.

**Zuerst diagnostizieren. Dann den Mechanismus verstehen. Erst danach Änderungen vornehmen.** Wähle die kleinste Änderung, die das tatsächliche Problem wirksam löst.

## Dokumentation

- [Microsoft Learn – Select which .NET version to use](https://learn.microsoft.com/en-us/dotnet/core/versions/selection)
- [Microsoft Learn – dotnet command](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet)
- [Microsoft Learn – .NET environment variables](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet-environment-variables)
- [Microsoft Learn – Troubleshoot app launch failures](https://learn.microsoft.com/en-us/dotnet/core/runtime-discovery/troubleshoot-app-launch)
- [GitHub – Framework Version Resolution](https://github.com/dotnet/runtime/blob/main/docs/design/features/framework-version-resolution.md)
- [IBM MQ documentation](https://www.ibm.com/docs/en/ibm-mq/9.4.x)

---

Marcin Pytlik | SQLManiak
