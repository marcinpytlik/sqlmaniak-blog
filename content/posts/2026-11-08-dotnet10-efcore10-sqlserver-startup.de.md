---
title: ".NET 10, EF Core 10 und SQL Server 2022: JIT, ReadyToRun und Native AOT in 420 Messungen"
date: 2026-11-08T08:00:00+01:00
slug: "dotnet10-efcore10-sqlserver-start-jit-r2r-native-aot"
description: "Sieben Veröffentlichungsvarianten, zwei Experimente und 420 erfolgreiche Startmessungen einer .NET-10-Anwendung mit EF Core 10 und SQL Server 2022."
category: "SQL Server"
tags:
  - SQL Server
  - .NET 10
  - EF Core
  - Native AOT
  - ReadyToRun
  - Benchmark
draft: false
---

# .NET 10, EF Core 10 und SQL Server 2022: JIT, ReadyToRun und Native AOT in 420 Messungen

Was kostet es wirklich, eine kleine .NET-Anwendung zu starten, die einen Entity Framework Core-Kontext erstellt, eine Verbindung zu SQL Server öffnet und eine einzelne Abfrage ausführt?

Aus Sicht eines Datenbankadministrators konzentriert man sich leicht auf die Ausführungszeit von SQL. Bevor SQL Server jedoch die Abfrage erhält, muss auf Clientseite einiges geschehen: Der Prozess muss starten, die Laufzeitumgebung initialisiert, Bibliotheken geladen, EF Core vorbereitet und die Verbindung geöffnet werden.

Ich beschloss, dies zu messen. Ich bereitete **sieben Veröffentlichungsvarianten** einer .NET-10-Anwendung vor und führte **zwei Experimente mit je 210 Starts** durch. Alle 420 Messungen waren erfolgreich.

> **Der wichtigste Vorbehalt:** Dies ist ein Benchmark eines kurzlebigen Anwendungsprozesses, kein Leistungstest der SQL-Server-Engine und keine allgemeine Rangliste des Durchsatzes von .NET-Anwendungen.

## Umgebung und Umfang

| Komponente | Konfiguration |
|---|---|
| Host-Betriebssystem | Windows 11, build 26300 |
| .NET | 10.0.14 |
| EF Core | 10.0.14 |
| SQL Server | SQL Server 2022 in Docker |
| SQL-Endpunkt | 127.0.0.1:14333 |
| PowerShell (zweites Experiment) | 7.6.9 |
| Anzahl der Varianten | 7 |
| Anzahl erfolgreicher Messungen | 420 |

### Hardware- und Containerkonfiguration

| Parameter | Konfiguration |
|---|---|
| Host-Betriebssystem | Microsoft Windows 11 Pro, Version 10.0.26300 (build 26300), x64 |
| Prozessor | Intel Core i5-1035G1 @ 1,00 GHz |
| Physische Kerne / logische Prozessoren | 4 / 8 |
| Host-RAM | 7,81 GiB |
| .NET SDK | 10.0.403 |
| PowerShell | 7.6.9 |
| Docker Client / Engine | 29.9.2 / 29.9.2 |
| Containerumgebung | Linux, 8 CPUs und 4 003 069 952 Byte Speicher, gemeldet von `docker info` (etwa 3,73 GiB) |
| SQL-Server-Container | `sql2022-startuplab` |
| Container-Image (Tag) | `mcr.microsoft.com/mssql/server:2022-latest` |
| SQL Server | **2022 RTM-CU27 (KB5104824), 16.0.4295.3 (X64)** |
| Portzuordnung | `127.0.0.1:14333 → 1433/tcp` |
| Speicherlimit des Containers | 4 GiB (`MemoryLimit=4294967296`) |
| CPU-Limit des Containers | Kein explizites Limit (`NanoCPUs=0`, `CpuQuota=0`) |

Die Ergebnisse gelten für eine konkrete Umgebung: einen Host mit etwa 8 GiB RAM und SQL Server in einem Linux-Container. Die Docker-Umgebung meldete etwa 3,73 GiB Speicher, weniger als das in der Konfiguration des Containers selbst hinterlegte Limit von 4 GiB. Auf anderer Hardware, mit anderen Ressourcenlimits oder einer anderen Image-Version kann die Leistung abweichen. Das Tag `2022-latest` ist veränderlich; die genaue Engine-Version wurde aus dem Startprotokoll von SQL Server ausgelesen.

Jeder Prozess führt dieselbe Abfolge aus: Er erstellt `DbContextOptions` und `LabDbContext`, öffnet eine Verbindung, führt `SELECT 1` über `ExecuteSqlRawAsync` aus, schreibt das JSON-Ergebnis und beendet sich.

```csharp
var create = Stopwatch.StartNew();
var options = new DbContextOptionsBuilder<LabDbContext>()
    .UseSqlServer(connectionString)
    .Options;
await using var db = new LabDbContext(options);
create.Stop();

var open = Stopwatch.StartNew();
await db.Database.OpenConnectionAsync();
open.Stop();

var query = Stopwatch.StartNew();
var affected = await db.Database.ExecuteSqlRawAsync("SELECT 1");
query.Stop();
```

Dies ist kein Test von LINQ oder der Kompilierung von LINQ-Abfragen. `SELECT 1` dient hier nicht dazu, die Datenverarbeitungsgeschwindigkeit von SQL Server zu messen. `ExecuteSqlRawAsync` lieferte für diese Abfrage `-1` als Anzahl der geänderten Zeilen — das ist kein Fehler.

## Was habe ich gemessen?

- **WallMs** — Dauer des gesamten Prozesses, gemessen von einem externen Skript vom Start bis zur Beendigung.
- **ContextMs** — Konfiguration und Erstellung des EF-Core-Kontexts.
- **ConnectionMs** — der erste Aufruf von `OpenConnectionAsync`.
- **SqlMs** — Aufruf von `ExecuteSqlRawAsync("SELECT 1")` einschließlich der clientseitigen Kosten.
- **ManagedTotalMs** — Zeit von der ersten verwalteten Anweisung bis zum Abschluss der SQL-Operation, **vor** der Serialisierung des Ergebnisses.
- **WorkingSetBytes** — Prozessspeicher zum Messzeitpunkt, nicht der maximale Speicherverbrauch.

Man sollte nicht die einzelnen Mediane der Phasen addieren und erwarten, dass die Summe exakt dem Median der Gesamtdauer entspricht: Mediane werden unabhängig berechnet.

## Sieben Varianten

| Bezeichnung | Veröffentlichung |
|---|---|
| B1-JIT | `PublishReadyToRun=false` |
| R1-R2R | `PublishReadyToRun=true` |
| R2-Composite | `PublishReadyToRun=true`, `PublishReadyToRunComposite=true` |
| R3-NoTiering | `PublishReadyToRun=true`, `TieredCompilation=false` |
| A1-AOT | `PublishAot=true` |
| A2-AOT-Size | `PublishAot=true`, `OptimizationPreference=Size` |
| A3-AOT-Speed | `PublishAot=true`, `OptimizationPreference=Speed` |

ReadyToRun enthält im Voraus vorbereiteten nativen Code, nutzt aber weiterhin die .NET-Laufzeit und kann mit JIT zusammenarbeiten. Native AOT kompiliert die Anwendung bei der Veröffentlichung in nativen Code. Die Deaktivierung von Tiered Compilation ist keine neue Kompilierungstechnik, sondern eine separate Konfiguration des Laufzeitverhaltens.

## Benchmark 1: Sequential

Zunächst startete ich jede Variante **30-mal hintereinander**. Alle 210 Versuche wurden erfolgreich abgeschlossen.

| Variante | Median WallMs | P95 WallMs |
|---|---:|---:|
| B1-JIT | 932,77 ms | 1091,90 ms |
| R1-R2R | 533,71 ms | 646,69 ms |
| R2-Composite | 435,29 ms | 506,52 ms |
| R3-NoTiering | 632,99 ms | 752,96 ms |
| A1-AOT | 123,52 ms | 229,70 ms |
| A2-AOT-Size | 130,06 ms | 199,22 ms |
| A3-AOT-Speed | **121,85 ms** | 167,28 ms |

Native AOT erreichte eine deutlich kürzere Gesamtprozessdauer. Aber könnte die Reihenfolge der Tests das Ergebnis beeinflusst haben? Nach 30 aufeinanderfolgenden Starts einer Variante können sich System-Caches und der Zustand der Umgebung von denen beim Test der nächsten Variante unterscheiden.

Deshalb führte ich ein zweites Experiment durch.

## Benchmark 2: Interleaved

Diesmal führte ich **30 Runden** durch. In jeder Runde startete ich alle sieben Varianten in einer mit dem Fisher–Yates-Algorithmus zufällig bestimmten Reihenfolge. Zwei Aufwärmrunden flossen nicht in die Ergebnisse ein.

Parameter der zweiten Serie: `Rounds=30`, `WarmupRounds=2`, `Seed=20261107`, Timeout je Prozess 60 Sekunden. Das P95-Perzentil bestimmte ich mittels linearer Interpolation an der Position `(n-1)*p`.

Erneut waren **210/210 Versuche erfolgreich**.

![Vergleich der WallMs-Mediane in beiden Experimenten](/images/dotnet10-startup-wall-2026.svg)

| Variante | Median WallMs | P95 WallMs | Median ManagedTotalMs |
|---|---:|---:|---:|
| B1-JIT | 930,47 ms | 1072,11 ms | 748,68 ms |
| R1-R2R | 540,78 ms | 588,75 ms | 374,12 ms |
| R2-Composite | 448,21 ms | 487,21 ms | 274,11 ms |
| R3-NoTiering | 642,79 ms | 723,48 ms | 462,25 ms |
| A1-AOT | 134,43 ms | 147,48 ms | 82,84 ms |
| A2-AOT-Size | 142,03 ms | 182,37 ms | 80,70 ms |
| A3-AOT-Speed | **131,49 ms** | 141,56 ms | 80,44 ms |

Die Rangfolge der Varianten blieb unverändert. In der zweiten Serie war der Median von A3-AOT-Speed **85,9 % niedriger** als der von B1-JIT — eine etwa **7,1-mal kürzere Prozessdauer**.

Das ist eine starke Beobachtung innerhalb des untersuchten Szenarios. Es bedeutet nicht, dass jede Native-AOT-Anwendung siebenmal schneller sein wird.

Der Unterschied zwischen den Medianen von A1-AOT und A3-AOT-Speed betrug nur **2,94 ms**. Ohne weitere Experimente werte ich ihn nicht als Nachweis eines Vorteils der Optimierung `Speed`.

## Wo bleibt die Zeit?

Nachfolgend die Mediane der Phasen aus dem zweiten Experiment:

| Phase | JIT | Composite R2R | AOT Speed |
|---|---:|---:|---:|
| ContextMs | 187,42 ms | 81,40 ms | 18,10 ms |
| ConnectionMs | 502,35 ms | 180,62 ms | 59,80 ms |
| SqlMs | 56,79 ms | 10,50 ms | 2,28 ms |

Der größte Unterschied betrifft nicht die Abfrage selbst. Er zeigt sich auch bei der Initialisierung des Kontexts und beim ersten Öffnen der Verbindung.

**Hinweis für DBA:** `SqlMs` ist kein Maß für die Verarbeitungszeit der SQL-Server-Engine. Es umfasst auch die Kosten von Client, EF Core, SqlClient und Kommunikation. Aus diesen Zahlen darf man nicht ableiten, dass SQL Server `SELECT 1` um ein Vielfaches schneller ausführt.

## Prozessspeicher

![Median des Working Sets nach Variante](/images/dotnet10-startup-memory-2026.svg)

| Variante | Median Working Set |
|---|---:|
| B1-JIT | 56,71 MiB |
| R1-R2R | 55,13 MiB |
| R2-Composite | 57,11 MiB |
| R3-NoTiering | 55,82 MiB |
| A1-AOT | 26,83 MiB |
| A2-AOT-Size | 36,40 MiB |
| A3-AOT-Speed | 26,82 MiB |

In diesem Experiment hatten A1 und A3 ein kleineres Working Set als die Varianten mit .NET-Laufzeit. Interessant ist A2-AOT-Size: Die Optimierung der Binärgröße bedeutet **nicht automatisch** das kleinste Working Set.

Die Größen der veröffentlichten Dateien vergleiche ich hier nicht, weil ich noch keine verifizierten Werte dafür erhoben habe. Das Working Set ist auch kein Maß für den maximalen Speicherverbrauch.

## Der Weg zu funktionierendem Native AOT: zwei reale Probleme

### 1. EF Core erforderte ein kompiliertes Modell

Die ersten Native-AOT-Veröffentlichungen endeten beim Start mit folgender Meldung:

```text
Model building is not supported when publishing
with NativeAOT. Use a compiled model.
```

Ich ergänzte `Microsoft.EntityFrameworkCore.Design`, bereitete eine `IDesignTimeDbContextFactory<LabDbContext>` vor und generierte das Modell:

```powershell
dotnet ef dbcontext optimize `
    --project .\src\StartupLab\StartupLab.csproj `
    --startup-project .\src\StartupLab\StartupLab.csproj `
    --output-dir CompiledModels `
    --namespace StartupLab.CompiledModels `
    --nativeaot
```

Dabei entstanden die Dateien `LabDbContextAssemblyAttributes.cs`, `LabDbContextModel.cs` und `LabDbContextModelBuilder.cs`. Das Werkzeug meldete, dass das Modell automatisch erkannt wird. Nach einer Änderung des Modells muss es erneut generiert werden.

### 2. JSON erforderte Source Generation

Der nächste Fehler betraf die Serialisierung eines anonymen Objekts:

```text
Reflection-based serialization has been disabled
for this application.
```

Ich ersetzte das anonyme Objekt durch den expliziten Typ `BenchmarkResult` und ergänzte einen `System.Text.Json`-Kontext:

```csharp
[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(BenchmarkResult))]
internal partial class BenchmarkJsonContext : JsonSerializerContext
{
}
```

Alle Varianten behielten denselben JSON-Vertrag bei, den das Messskript verwendete.

Die AOT-Veröffentlichung erzeugte weiterhin Warnungen zu Trimming und zur Kompatibilität von EF Core und SqlClient. **Ein erfolgreicher Testlauf beweist nicht die vollständige Kompatibilität einer Bibliothek mit allen Native-AOT-Szenarien.**

## Ein Nebenproblem: Windows Code Integrity

Beim Vorbereiten der ReadyToRun-Varianten blockierte Windows ausgewählte Artefakte gemäß der Richtlinie `VerifiedAndReputableDesktop`. Die ursprüngliche R3-Variante endete mit dem Code `0xC0000602`.

Ein kontrolliertes Experiment zeigte jedoch, dass ein neu erzeugtes R3 sowohl unsigniert als auch nach dem Signieren der DLL funktionierte. Damit konnte ich nicht bestätigen, dass allein die Signierung die Ursache für den Ausfall der ursprünglichen Datei war.

Eine wichtige methodische Erkenntnis: **Zuerst prüfen wir, ob jede Variante dieselbe Operation ausführt; erst danach interpretieren wir die Leistungsergebnisse.**

## Was beweist dieser Benchmark nicht?

Ich untersuchte weder den Durchsatz einer dauerhaft laufenden Anwendung noch ASP.NET Core, große LINQ-Abfragen, Ergebnismaterialisierung, Change Tracking oder Multithreading-Last.

Das zweite Experiment verringert den Einfluss der Startreihenfolge, beseitigt aber nicht den Einfluss des Windows-Schedulers, der Caches, des Zustands des SQL-Server-Containers und anderer Faktoren. Ich führte keinen formalen Signifikanztest für die Unterschiede zwischen A1 und A3 durch.

Wichtig ist, dass in dieser Serie bereits alle Varianten denselben Code mit generiertem EF-Core-Modell und JSON Source Generation verwendeten. Wir vergleichen **Veröffentlichungs- und Startkonfigurationen derselben Anwendung**, nicht die isolierte Leistung des Compilers selbst.

## Schlussfolgerungen

1. **Native AOT verkürzte die gesamte Prozessdauer** im untersuchten Szenario erheblich: etwa 131,49 ms Median für A3 gegenüber 930,47 ms für JIT im zweiten Experiment.
2. **Composite ReadyToRun war die schnellste Variante ohne Native AOT**, mit einem Median von 448,21 ms.
3. **Die verschachtelte Ausführung der Varianten änderte ihre Rangfolge nicht**, was das Vertrauen in den beobachteten Trend erhöht.
4. **Ein wesentlicher Teil des Unterschieds entsteht vor und rund um den ersten SQL-Aufruf**, nicht in der Datenbank-Engine selbst.
5. **Native AOT erfordert Kompatibilitätsarbeit** — in diesem Experiment ein kompiliertes EF-Core-Modell und JSON-Serialisierung ohne Reflection.

Für kurzlebige CLI-Werkzeuge, bei Bedarf gestartete Prozesse oder regelmäßig ausgeführte Aufgaben können die Startkosten erheblich sein. Bei Diensten, die viele Stunden ununterbrochen laufen, kann das Ergebnis anders aussehen.

**Die wichtigste Erkenntnis aus DBA-Sicht: Die Leistung einer Operation mit SQL Server beginnt noch bevor der Server die erste Abfrage erhält.**

---

*Experiment: 7 Varianten × 30 Versuche × 2 Serien = 420 erfolgreiche Messungen. Die Ergebnisse stammen aus den Dateien `summary-20261107-194308.csv` und `summary-interleaved-20261107-195140.csv`. Der nächste natürliche Schritt ist die Wiederholung des Experiments in Linux-Containern und Kubernetes — aber das ist ein Thema für einen eigenen Artikel.*
