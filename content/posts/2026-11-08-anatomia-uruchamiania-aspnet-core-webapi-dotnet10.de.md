---
title: "Von dotnet new bis zum ersten HTTP 200: Anatomie des ASP.NET-Core-Web-API-Starts in .NET 10"
date: 2026-11-08T10:00:00+01:00
slug: "anatomia-uruchamiania-aspnet-core-webapi-dotnet10"
description: "Was passiert zwischen dotnet new, dotnet build und der ersten HTTP-200-Antwort? CoreCLR, IL, JIT, Kestrel und die Ergebnisse von 60 Messungen auf Windows x64."
category: ".NET"
tags:
  - .NET 10
  - ASP.NET Core
  - Web API
  - CoreCLR
  - JIT
  - Kestrel
  - performance
draft: false
---

# Von `dotnet new` bis zum ersten HTTP 200: Anatomie des ASP.NET-Core-Web-API-Starts in .NET 10

Wir führen drei Befehle aus:

```powershell
dotnet new webapi
dotnet build
dotnet run
```

Kurz darauf meldet die Konsole `Now listening on: http://127.0.0.1:5080`, und der Endpunkt liefert HTTP 200. Was passiert zwischen diesen Ereignissen? Erzeugt `dotnet build` Maschinencode? Wann arbeitet der JIT? Wer startet den HTTP-Server? Und warum unterscheidet sich die intern gemessene Zeit von der Zeit bis zur ersten Antwort?

Ich habe das mit einer kleinen Web API unter .NET 10 untersucht. Dafür führte ich **60 Starts** durch, jeweils 30 in Debug und Release, und verglich interne mit externen Messungen.

> Dieser Beitrag beschreibt Mechanismen des Anwendungsstarts anhand von Messungen in einer konkreten Umgebung. Er ist kein allgemeines Performance-Ranking von Debug und Release.

## Testumgebung

| Komponente | Konfiguration |
|---|---|
| Betriebssystem | Windows 11 Pro, Build 26300, x64 |
| Prozessor | Intel Core i5-1035G1, 4 Kerne / 8 logische Prozessoren |
| RAM | 7,81 GiB |
| .NET SDK | 10.0.403 |
| .NET Runtime | 10.0.14 |
| PowerShell | 7.6.9 |
| Anwendung | Minimale ASP.NET Core Web API, ohne Datenbank |
| Messungen | 30 Debug + 30 Release |

Die Anwendung verwendet bewusst keine Datenbank: Ich möchte den Start von Prozess, Runtime und HTTP-Server beobachten, nicht die Kosten einer SQL-Server-Verbindung.

## 1. `dotnet new`: Projekt erstellen

```powershell
mkdir C:\Lab\WebApiStartup
cd C:\Lab\WebApiStartup
dotnet new webapi -n StartupWebApi --framework net10.0 --no-https
cd StartupWebApi
```

Die Vorlage erzeugt unter anderem `StartupWebApi.csproj`, `Program.cs`, die Anwendungskonfiguration und ein Startprofil. `dotnet new` kompiliert die Anwendung noch nicht.

Wichtige Projekteinstellungen:

```xml
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
```

`Microsoft.NET.Sdk.Web` stellt die Buildmechanismen für ASP.NET Core bereit, `net10.0` legt das Zielframework fest. Das bedeutet noch nicht, dass das gesamte Programm zu nativem x64-Code kompiliert wurde.

## 2. `dotnet build`: Von C# zu IL

```powershell
dotnet build -c Debug
dotnet build -c Release
```

Beim normalen Build wandelt der Roslyn-Compiler C# in **Common Intermediate Language (IL)** und Metadaten um. Im Verzeichnis `bin\Release\net10.0` finden wir unter anderem:

- `StartupWebApi.dll` — Assembly mit IL und Metadaten;
- `StartupWebApi.exe` — nativer Anwendungshost;
- `StartupWebApi.runtimeconfig.json` — Runtime-Konfiguration;
- `StartupWebApi.deps.json` — Abhängigkeitsinformationen.

**Eine EXE bedeutet nicht Native AOT.** Bei einem gewöhnlichen Build kann der Anwendungscode weiterhin zur Laufzeit per JIT kompiliert werden.

![Von C# über Roslyn und IL zum x64-Maschinencode](/images/webapi-dotnet10-kompilacja-il-jit.svg)

Die Darstellung ist vereinfacht: Einige Frameworkbibliotheken können bereits vorbereiteten Code wie ReadyToRun verwenden. Der JIT muss nicht beim Start jede Methode kompilieren.

## 3. Minimale Web API

Für das Experiment verwendete ich drei Endpunkte: `/ping`, `/runtime` und `/work`. Der erste prüft die HTTP-Bereitschaft, der zweite liefert Runtime-Informationen und der dritte führt eine kleine Berechnung aus.

Die wichtigsten Ausschnitte aus `Program.cs`:

```csharp
using System.Diagnostics;
using System.Runtime.InteropServices;

var startupTimer = Stopwatch.StartNew();
var builder = WebApplication.CreateBuilder(args);
builder.WebHost.UseUrls("http://127.0.0.1:5080");

var app = builder.Build();

app.MapGet("/ping", () => Results.Ok(new
{
    Status = "OK",
    Message = "StartupWebApi is running",
    Timestamp = DateTimeOffset.UtcNow
}));

app.MapGet("/runtime", () => Results.Ok(new
{
    Framework = RuntimeInformation.FrameworkDescription,
    OS = RuntimeInformation.OSDescription,
    Architecture = RuntimeInformation.ProcessArchitecture.ToString(),
    ProcessId = Environment.ProcessId,
    ProcessorCount = Environment.ProcessorCount,
    Is64BitProcess = Environment.Is64BitProcess
}));

app.MapGet("/work", () =>
{
    var timer = Stopwatch.StartNew();
    long sum = 0;
    for (int i = 0; i < 1_000_000; i++) sum += i;
    timer.Stop();
    return Results.Ok(new
    {
        Result = sum,
        ElapsedMs = timer.Elapsed.TotalMilliseconds
    });
});

app.Lifetime.ApplicationStarted.Register(() =>
{
    startupTimer.Stop();
    Console.WriteLine($"Startup time: {startupTimer.Elapsed.TotalMilliseconds:F3} ms");
});

await app.RunAsync();
```

**Messgrenze:** `startupTimer` startet am Anfang von `Program.cs` und endet bei `ApplicationStarted`. Die Initialisierung von Prozess und Runtime vor dem Eintritt in verwalteten Code ist nicht enthalten.

## 4. `dotnet run`: Was startet in welcher Reihenfolge?

```powershell
dotnet run --no-build --no-launch-profile
```

`--no-build` überspringt die Kompilierung, `--no-launch-profile` ignoriert die Einstellungen aus `launchSettings.json`.

Vereinfacht läuft der Start so ab:

1. **.NET CLI / Anwendungshost** startet den Prozess und wählt die .NET Runtime. Dazu gehören unter anderem `hostfxr` und `hostpolicy`.
2. **CoreCLR** initialisiert Runtime, Assemblyverwaltung, Speicherverwaltung, Ausnahmebehandlung und JIT.
3. **JIT** übersetzt benötigten IL-Code in Prozessorinstruktionen. Nicht alles muss beim Start kompiliert werden; weitere Methoden können bei den ersten Requests folgen.
4. **`Program.cs`** erstellt `WebApplicationBuilder`, konfiguriert die Anwendung und registriert Endpunkte.
5. **ASP.NET Core und Kestrel** starten Host und HTTP-Listener.
6. **HTTP-Client** sendet `GET /ping` und empfängt HTTP 200.

![Startpfad der Web API und Grenzen zweier Messungen](/images/webapi-dotnet10-sciezka-startu.svg)

Das Diagramm zeigt zwei unterschiedliche Messgrößen. Die interne endet bei `ApplicationStarted`; die externe erst, wenn das Testskript HTTP 200 empfängt. Beide Werte sind nicht austauschbar.

## 5. Erste Beobachtung: 2542 ms

Ein einzelner Debug-Start lieferte:

```text
Framework: .NET 10.0.14
Architecture: X64
Process ID: 21332
Startup time: 2542,255 ms
```

Dieser Wert lag deutlich über späteren Messungen. Ein Versuch reicht nicht aus, um die typische Startdauer zu bestimmen oder die Verzögerung dem JIT zuzuordnen. Deshalb wiederholte ich die Messung.

## 6. Experiment: 60 unabhängige Starts

Ein PowerShell-Skript startete die Anwendung in einem eigenen Prozess, versuchte eine Verbindung zu `http://127.0.0.1:5080/ping` und beendete anschließend den Prozess. Erfasst wurden:

- **StartupToHttp200Ms** — Zeit vom Beginn der `Start-Process`-Prozedur bis zum Empfang von HTTP 200;
- **ManagedStartupMs** — von der Anwendung gemeldete Zeit vom Anfang von `Program.cs` bis `ApplicationStarted`;
- Startstatus und Diagnosedaten.

Debug- und Release-Builds wurden **vor** den Messungen erstellt. Die Kompilierungszeit ist nicht enthalten. Die Konfigurationen wurden nacheinander gemessen, nicht zufällig verschachtelt.

### Ergebnisse

| Metrik | Debug | Release |
|---|---:|---:|
| Versuche | 30 | 30 |
| Erfolgreiche HTTP-200-Antworten | 30 | 30 |
| Median bis HTTP 200 | **674,04 ms** | **676,07 ms** |
| P95 bis HTTP 200 | 1210,25 ms | 1179,24 ms |
| Minimum bis HTTP 200 | 645,94 ms | 650,47 ms |
| Maximum bis HTTP 200 | 1522,95 ms | 1182,08 ms |
| Median der internen Startzeit | **251,41 ms** | **251,27 ms** |
| P95 der internen Startzeit | 374,08 ms | 352,81 ms |

![Ergebnisse von 60 ASP.NET-Core-Web-API-Starts: Debug und Release](/images/webapi-dotnet10-wyniki-60-prob.svg)

Die Differenz der Mediane bis HTTP 200 beträgt **2,03 ms**, also etwa **0,3 %**. In diesem konkreten Test zeigte Release bei der Startbereitschaft dieser kleinen Web API keinen praktisch relevanten Vorteil.

Das beweist nicht, dass Debug und Release in allen Anwendungen gleich schnell sind. Ein Debug-Build ohne angehängten Debugger ist außerdem nicht mit der Ausführung unter einem aktiven Debugger gleichzusetzen.

### Warum etwa 251 ms gegenüber 675 ms?

Die interne Messung beginnt erst in `Program.cs` und endet bei `ApplicationStarted`. Die externe umfasst zusätzlich `Start-Process`, Prozess- und Runtime-Initialisierung, Bereitschaftsabfragen, Requestverarbeitung und den Overhead des PowerShell-Clients.

**Die Differenz der Mediane ist nicht einfach der „JIT-Aufwand“ oder „CoreCLR-Aufwand“.** Es handelt sich um Mediane verschiedener Messgrößen. Ohne zusätzliche Instrumentierung lässt sich der Anteil der einzelnen Phasen nicht genau bestimmen.

Dafür wären beispielsweise ETW, EventPipe oder präzise Zeitstempel an mehreren Startpunkten nötig.

## 7. Erster Request und folgende Requests

In einem separaten kurzen Test rief ich `/work` zehnmal auf. Die vom Server gemeldete Rechenzeit lag zwischen 1,06 und 3,72 ms, die clientseitige Dauer zwischen 3,63 und 33,66 ms.

Beim zweiten Versuch maß der Client beispielsweise **33,66 ms**, während die gemessene Schleife auf dem Server **2,05 ms** dauerte. HTTP-Latenz ist also nicht die Ausführungszeit einer einzelnen Methode.

Schwankungen der Rechenzeit können mit Code-Warm-up und Runtime-Optimierungen vereinbar sein. Zehn Versuche reichen aber nicht aus, um Tiered Compilation als konkrete Ursache nachzuweisen.

## 8. `dotnet run`, `dotnet DLL` oder `EXE`?

Für die Entwicklung ist `dotnet run` bequem:

```powershell
dotnet run --no-build --no-launch-profile
```

Man kann auch die Assembly direkt starten:

```powershell
dotnet .\bin\Release\net10.0\StartupWebApi.dll
```

oder den Anwendungshost:

```powershell
.\bin\Release\net10.0\StartupWebApi.exe
```

Im Benchmark mit 60 Versuchen wurde `StartupWebApi.exe` direkt gestartet, damit der Overhead von `dotnet run` nicht in die Messung eingeht. Es handelt sich weiterhin um eine normale CoreCLR-Anwendung, nicht automatisch um Native AOT.

## 9. Einschränkungen und nächster Schritt

Nicht getestet wurden ReadyToRun, Native AOT, Self-contained-Publishing, Containerstarts, parallele Last oder der Start unter einem Debugger. Betriebssystem-Caches, Antivirensoftware und andere Prozesse könnten die Ergebnisse beeinflusst haben.

Was haben wir festgestellt?

1. `dotnet build` und die Ausführung sind unterschiedliche Phasen. Ein Standard-Build erzeugt IL; der JIT kann zur Laufzeit Maschinencode erzeugen.
2. `ApplicationStarted` und das erste HTTP 200 markieren **unterschiedliche Messgrenzen**.
3. Bei dieser kleinen Web API waren die Mediane bis HTTP 200 fast identisch: **674,04 ms Debug** und **676,07 ms Release**.
4. Ein einzelner langsamer Start beweist keinen JIT-Overhead. Es braucht Messreihen und Diagnostik.

Als nächstes bietet sich der Vergleich derselben Anwendung mit JIT, ReadyToRun und Native AOT an. Erst damit lässt sich prüfen, ob vorab erzeugter nativer Code die Zeit bis zum ersten HTTP 200 verkürzt.

---

*Experiment: 7. November 2026. Quelldaten: `webapi-startup-raw-20261107-213449.csv` und `webapi-startup-summary-20261107-213449.csv`. Alle 60/60 Starts erfolgreich.*
