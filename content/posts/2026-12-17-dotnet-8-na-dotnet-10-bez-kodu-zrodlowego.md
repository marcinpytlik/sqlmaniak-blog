---
title: "Jak uruchomić aplikację .NET 8 na .NET 10 bez kodu źródłowego – Major Version Roll Forward w praktyce"
date: 2026-12-17T08:00:00+01:00
draft: false
translationKey: "dotnet-8-na-dotnet-10-bez-kodu-zrodlowego"
slug: "dotnet-8-na-dotnet-10-bez-kodu-zrodlowego"
description: "Studium przypadku uruchomienia aplikacji .NET 8 na runtime .NET 10 bez rekompilacji i dostępu do źródeł."
categories: [".NET", "Troubleshooting"]
tags: [".NET 8", ".NET 10", "PowerShell", "Roll Forward", "IBM MQ", "Application Modernization"]
---

Nie każdy problem związany z modernizacją aplikacji wymaga dostępu do kodu źródłowego, rekompilacji czy wymiany bibliotek. Czasami wystarczy zrozumieć mechanizmy technologii, z której korzystamy.

Dzisiaj spotkałem się z przypadkiem, który początkowo wyglądał na migrację z .NET Framework do .NET 10. Ostatecznie rozwiązanie testu uruchomienia sprowadziło się do jednego parametru.

## 1. Problem

Otrzymałem skompilowaną aplikację konsolową komunikującą się z IBM MQ. Nie miałem źródeł ani SDK. Na Windows x64 dostępny był tylko runtime .NET 10. Rozważałem dekompilację i rekonstrukcję projektu, ale najpierw postanowiłem zweryfikować hipotezę o .NET Framework.

Nazwę aplikacji i ścieżki zanonimizowałem. Dalsze przykłady diagnostyczne są instrukcjami, nie zapisem wszystkich wykonanych testów.

## 2. Najpierw diagnostyka

**Nie rozwiązuj problemu, dopóki nie upewnisz się, że rzeczywiście istnieje w takiej postaci, w jakiej został przedstawiony.**

```powershell
Get-ChildItem -Recurse -File |
    Where-Object { $_.Extension -in '.exe', '.dll', '.config' } |
    Select-Object Name, Length,
        @{Name='FileVersion';Expression={$_.VersionInfo.FileVersion}},
        @{Name='ProductVersion';Expression={$_.VersionInfo.ProductVersion}} |
    Format-Table -AutoSize
```

Wśród zależności znalazłem:

| Component | Version |
|---|---|
| EXE / DLL | 1.0.0.0 |
| Microsoft.Extensions.Configuration | 9.0.3 |
| Microsoft.Extensions.DependencyInjection | 9.0.3 |
| Microsoft.Extensions.Logging | 9.0.3 |
| System.Text.Json | 9.0.3 |
| NLog | 5.4.0 |
| IBM MQ (amqmdnetstd.dll) | 9.4.2.0 |

Obecność EXE i DLL o tej samej nazwie sugerowała współczesny .NET. Wersje Microsoft.Extensions nie pozwalają jednak ustalić Target Framework.

## 3. Środowisko uruchomieniowe

```powershell
dotnet --info
dotnet --list-runtimes
Get-Content .\Application.runtimeconfig.json
```

Na komputerze widoczny był Microsoft.NETCore.App 10.0.16 x64, bez SDK i bez runtime 8 lub 9. Brak SDK nie przeszkadza w uruchamianiu aplikacji framework-dependent.

## 4. Plik runtimeconfig.json

Istotny fragment konfiguracji:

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

Aplikacja była przeznaczona dla .NET 8, a nie .NET Framework ani .NET 9. To zmieniło sposób rozwiązania problemu.

## 5. Dlaczego .NET 10 nie wystarcza domyślnie?

Współczesny .NET umożliwia instalację wielu runtime obok siebie (side-by-side). Host, w tym hostfxr, wybiera framework według polityki zgodności. Domyślna polityka nie pozwala na przejście z .NET 8 do .NET 10. Zmiana głównej wersji może wpływać na API, bezpieczeństwo, serializację, sieć, wydajność i biblioteki zewnętrzne.

## 6. Czym jest Roll Forward?

| Strategia | Znaczenie |
|---|---|
| Disable | Dokładnie wymagana wersja |
| LatestPatch | Najnowsza poprawka w wymaganej wersji major.minor |
| Minor | Najbliższa wyższa minor w tej samej major, gdy wymagana minor jest niedostępna |
| LatestMinor | Najwyższa dostępna minor w wymaganej major |
| Major | Najbliższa wyższa major, gdy wymaganej major nie można użyć |
| LatestMajor | Najwyższa dostępna zgodna major i minor |

Domyślną strategią jest Minor. W moim przypadku interesowała mnie Major.

## 7. Major a LatestMajor

Dla aplikacji wymagającej .NET 8 (pomijając poprawki):

| Runtime | Minor | Major | LatestMajor |
|---|---|---|---|
| 8.0, 9.0, 10.0 | 8.0 | 8.0 | 10.0 |
| 9.0, 10.0 | — | 9.0 | 10.0 |
| 10.0 | — | 10.0 | 10.0 |
| 8.0, 10.0 | 8.0 | 8.0 | 10.0 |

Major nie wybiera zawsze najnowszego runtime. LatestMajor jest bardziej agresywna. W produkcji wolę świadomie kontrolować takie zachowanie.

## 8. Test bez zmiany plików

W kontrolowanym środowisku testowym, z odpowiednimi argumentami i kolejką testową:

```powershell
dotnet --roll-forward Major .\Application.dll
```

```text
StartApp
info: Program[0]
      start app
```

Mechanizm zadziałał. Komunikat startowy potwierdził wejście w kod aplikacji, ale nie jest dowodem pełnej komunikacji MQ.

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

Nie potrzebowałem dekompilacji, SDK, rekompilacji ani instalacji starszego runtime.

## 9. Trwała konfiguracja

Po pozytywnym teście można wykonać kopię pliku runtimeconfig.json i dodać ustawienie:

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

Nie zmieniamy tfm ani framework.version. Pozostałe ustawienia zachowujemy. Aplikacja pozostaje skompilowana dla .NET 8.

## 10. Automatyzacja w PowerShell 7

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

Skrypt tworzy kopię, oblicza SHA-256, modyfikuje konfigurację i sprawdza zapis. Status CONFIGURATION UPDATED nie potwierdza kompatybilności aplikacji.

## 11. Zmienna środowiskowa

Alternatywnie można zastosować DOTNET_ROLL_FORWARD w bieżącym procesie i jego procesach potomnych. Nie ustawiałbym jej globalnie na serwerze.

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

Kolejność nadpisywania od najniższego priorytetu: runtimeconfig.json, DOTNET_ROLL_FORWARD, parametr --roll-forward hosta dotnet.

## 12. Dowód załadowania runtime

Dotnet --info nie dowodzi, jaki runtime załadował konkretny proces. Można sprawdzić coreclr.dll, podając zweryfikowany PID i mając odpowiednie uprawnienia:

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

Ścieżka i PID są przykładowe, a nie wynikiem pomiaru tego przypadku.

## 13. Diagnostyka hosta

Host .NET 10 obsługuje DOTNET_HOST_TRACE. W starszych wersjach stosowano COREHOST_TRACE i odpowiadające mu zmienne. Śledzenie jest użyteczne także przy procesach krótkotrwałych. Uruchomienie może wykonywać operacje biznesowe, dlatego testujemy wyłącznie w kontrolowanym środowisku.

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

Log może zawierać ścieżki i dane środowiskowe, więc należy odpowiednio go chronić.

## 14. Biblioteki zewnętrzne

W analizowanej aplikacji znajdowała się biblioteka IBM MQ 9.4.2.0. Nie potwierdziłem oficjalnego wsparcia tej wersji z .NET 10. Dokumentacja IBM opisuje wsparcie .NET 10 od MQ 9.4.5; przed wdrożeniem należy sprawdzić aktualną macierz wsparcia dla konkretnego klienta.

Rozróżniam trzy rzeczy: zgodność runtime, zgodność funkcjonalną i wsparcie producenta. Sukces uruchomienia nie dowodzi pozostałych. Nie wymieniałbym pojedynczych DLL bez analizy zależności i zgodności binarnej.

## 15. Checklista produkcyjna

- [ ] Potwierdzenie Target Framework i inwentaryzacja zależności.
- [ ] Kopia konfiguracji i potwierdzenie załadowanego runtime.
- [ ] Test startu, połączenia z Queue Managerem, uwierzytelniania i TLS.
- [ ] Wysyłanie i odbieranie komunikatów (jeżeli dotyczy).
- [ ] Transakcje, obsługa błędów i ponowne połączenie po awarii sieci.
- [ ] Logi, wydajność i testy regresji.
- [ ] Wsparcie producenta i przetestowany rollback.

Dla SQL Server sprawdziłbym dodatkowo Microsoft.Data.SqlClient, System.Data.SqlClient, szyfrowanie, Windows Authentication, Kerberos, pooling, transakcje, timeouty i retry.

## 16. Rollback

```powershell
Copy-Item -LiteralPath $BackupPath -Destination $ConfigPath -Force -ErrorAction Stop
if ((Get-FileHash -LiteralPath $BackupPath).Hash -ne
    (Get-FileHash -LiteralPath $ConfigPath).Hash) {
    throw 'Rollback verification failed.'
}
Write-Host 'Configuration rollback: PASS'
```

Przywrócenie konfiguracji nie przywraca działającego runtime. Jeżeli .NET 8 nie jest dostępny, aplikacja ponownie może nie wystartować. Plan rollback musi uwzględniać zgodny runtime.

## 17. Czy to migracja?

Nie. Roll Forward nie zmienia Target Framework, IL, pakietów NuGet ani kodu źródłowego. Nie daje dostępu do nowych API w skompilowanym kodzie i nie gwarantuje kompatybilności. Pełna migracja oznacza przebudowę projektu i testy. Roll Forward jest narzędziem operacyjnym.

## 18. Ograniczenia

Nie jest to sposób na migrację klasycznego .NET Framework, aplikacji Native AOT ani self-contained z własnym runtime. Nie naprawia usuniętych API, brakujących bibliotek, różnic x86/x64 i niekompatybilnej serializacji. WPF, Windows Forms oraz ASP.NET Core mogą wymagać dodatkowych frameworków współdzielonych.

## 19. Wynik studium przypadku

| Element | Wynik |
|---|---|
| Target Framework | net8.0 |
| Runtime dostępny | .NET 10.0.16 x64 |
| Źródła / SDK | Brak |
| Dekompilacja / rekompilacja | Niewymagana |
| Mechanizm | Major Roll Forward |
| Test uruchomienia | PASS |
| Pełna regresja i wsparcie | Niepotwierdzone |

## 20. Refleksja administratora

Przez lata pracy z SQL Server, systemami operacyjnymi i aplikacjami przekonywałem się, że złożoność rozwiązania nie świadczy o jego jakości. Nie musiałem zostać deweloperem aplikacji, której źródeł nie posiadałem. Wystarczyło zrozumieć host .NET.

**Najpierw diagnozuj. Następnie zrozum mechanizm. Dopiero później wprowadzaj zmianę.** Wybieraj najmniejszą zmianę, która skutecznie rozwiązuje rzeczywisty problem.

## Dokumentacja

- [Microsoft Learn – Select which .NET version to use](https://learn.microsoft.com/en-us/dotnet/core/versions/selection)
- [Microsoft Learn – dotnet command](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet)
- [Microsoft Learn – .NET environment variables](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet-environment-variables)
- [Microsoft Learn – Troubleshoot app launch failures](https://learn.microsoft.com/en-us/dotnet/core/runtime-discovery/troubleshoot-app-launch)
- [GitHub – Framework Version Resolution](https://github.com/dotnet/runtime/blob/main/docs/design/features/framework-version-resolution.md)
- [IBM MQ documentation](https://www.ibm.com/docs/en/ibm-mq/9.4.x)

---

Marcin Pytlik | SQLManiak
