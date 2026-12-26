---
title: ".NET 10, EF Core 10 and SQL Server 2022: JIT, ReadyToRun and Native AOT in 420 Measurements"
date: 2026-11-08T08:00:00+01:00
slug: "dotnet10-efcore10-sqlserver-startup-jit-r2r-native-aot"
description: "Seven publishing variants, two experiments and 420 successful startup measurements of a .NET 10 application using EF Core 10 and SQL Server 2022."
category: "SQL Server"
tags:
  - SQL Server
  - .NET 10
  - EF Core
  - Native AOT
  - ReadyToRun
  - benchmark
draft: false
---

# .NET 10, EF Core 10 and SQL Server 2022: JIT, ReadyToRun and Native AOT in 420 Measurements

What does it really cost to start a small .NET application that creates an Entity Framework Core context, opens a connection to SQL Server and executes a single query?

From a database administrator's perspective, it is easy to focus on SQL execution time. But before SQL Server receives the query, a great deal must happen on the client: starting the process, initializing the environment, loading libraries, preparing EF Core and opening the connection.

I decided to measure it. I prepared **seven publishing variants** of a .NET 10 application and conducted **two experiments with 210 runs each**. All 420 measurements succeeded.

> **The most important qualification:** this is a benchmark of a short-lived application process, not a SQL Server engine performance test or a general ranking of .NET application throughput.

## Environment and scope

| Component | Configuration |
|---|---|
| Host OS | Windows 11, build 26300 |
| .NET | 10.0.14 |
| EF Core | 10.0.14 |
| SQL Server | SQL Server 2022 in Docker |
| SQL endpoint | 127.0.0.1:14333 |
| PowerShell (second experiment) | 7.6.9 |
| Number of variants | 7 |
| Successful measurements | 420 |

### Hardware and container configuration

| Parameter | Configuration |
|---|---|
| Host OS | Microsoft Windows 11 Pro, version 10.0.26300 (build 26300), x64 |
| CPU | Intel Core i5-1035G1 @ 1.00 GHz |
| Physical cores / logical processors | 4 / 8 |
| Host RAM | 7.81 GiB |
| .NET SDK | 10.0.403 |
| PowerShell | 7.6.9 |
| Docker Client / Engine | 29.9.2 / 29.9.2 |
| Container environment | Linux, 8 CPUs and 4,003,069,952 bytes of memory reported by `docker info` (approximately 3.73 GiB) |
| SQL Server container | `sql2022-startuplab` |
| Container image (tag) | `mcr.microsoft.com/mssql/server:2022-latest` |
| SQL Server | **2022 RTM-CU27 (KB5104824), 16.0.4295.3 (X64)** |
| Port mapping | `127.0.0.1:14333 → 1433/tcp` |
| Container memory limit | 4 GiB (`MemoryLimit=4294967296`) |
| Container CPU limit | No explicit limit (`NanoCPUs=0`, `CpuQuota=0`) |

The results relate to a specific environment: a host with about 8 GiB of RAM and SQL Server running in a Linux container. The Docker environment reported about 3.73 GiB of memory, less than the 4 GiB limit recorded in the container's own configuration. Performance may differ on other hardware, with different resource limits or with another image version. The `2022-latest` tag is mutable; the exact engine version was read from the SQL Server startup log.

Each process performs the same sequence: creates `DbContextOptions` and `LabDbContext`, opens a connection, executes `SELECT 1` via `ExecuteSqlRawAsync`, writes the JSON result and exits.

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

This is not a test of LINQ or LINQ query compilation. `SELECT 1` is not used here to measure data-processing speed in SQL Server. For this query, `ExecuteSqlRawAsync` returned `-1` as the number of affected rows — this is not an error.

## What did I measure?

- **WallMs** — the time of the entire process, measured by an external script from launch to exit.
- **ContextMs** — configuration and creation of the EF Core context.
- **ConnectionMs** — the first `OpenConnectionAsync`.
- **SqlMs** — the call to `ExecuteSqlRawAsync("SELECT 1")`, including client-side costs.
- **ManagedTotalMs** — the time from the first managed instruction to completion of the SQL operation, **before** result serialization.
- **WorkingSetBytes** — process memory at the moment of measurement, not peak memory usage.

Do not add the independent stage medians and expect to obtain precisely the median of the whole: medians are calculated independently.

## Seven variants

| Identifier | Publishing |
|---|---|
| B1-JIT | `PublishReadyToRun=false` |
| R1-R2R | `PublishReadyToRun=true` |
| R2-Composite | `PublishReadyToRun=true`, `PublishReadyToRunComposite=true` |
| R3-NoTiering | `PublishReadyToRun=true`, `TieredCompilation=false` |
| A1-AOT | `PublishAot=true` |
| A2-AOT-Size | `PublishAot=true`, `OptimizationPreference=Size` |
| A3-AOT-Speed | `PublishAot=true`, `OptimizationPreference=Speed` |

ReadyToRun contains native code prepared ahead of time, but still uses the .NET runtime and may work alongside JIT. Native AOT compiles the application into native code at publishing time. Disabling Tiered Compilation is not a new compilation technique; it is a separate runtime configuration.

## Benchmark 1: Sequential

First, I ran each variant **30 times in succession**. All 210 trials completed successfully.

| Variant | Median WallMs | P95 WallMs |
|---|---:|---:|
| B1-JIT | 932.77 ms | 1091.90 ms |
| R1-R2R | 533.71 ms | 646.69 ms |
| R2-Composite | 435.29 ms | 506.52 ms |
| R3-NoTiering | 632.99 ms | 752.96 ms |
| A1-AOT | 123.52 ms | 229.70 ms |
| A2-AOT-Size | 130.06 ms | 199.22 ms |
| A3-AOT-Speed | **121.85 ms** | 167.28 ms |

Native AOT achieved a markedly shorter total process time. But could the order of the tests have influenced the result? After 30 consecutive runs of one variant, system caches and the state of the environment may differ from when the next variant is tested.

That is why I conducted a second experiment.

## Benchmark 2: Interleaved

This time I performed **30 rounds**, running all seven variants in each round in an order randomized with the Fisher–Yates algorithm. Two warm-up rounds were excluded from the results.

Parameters for the second series: `Rounds=30`, `WarmupRounds=2`, `Seed=20261107`, and a 60-second timeout per process. I calculated the P95 percentile using linear interpolation at position `(n-1)*p`.

Again, **210/210 trials succeeded**.

![Comparison of WallMs medians in both experiments](/images/dotnet10-startup-wall-2026.svg)

| Variant | Median WallMs | P95 WallMs | Median ManagedTotalMs |
|---|---:|---:|---:|
| B1-JIT | 930.47 ms | 1072.11 ms | 748.68 ms |
| R1-R2R | 540.78 ms | 588.75 ms | 374.12 ms |
| R2-Composite | 448.21 ms | 487.21 ms | 274.11 ms |
| R3-NoTiering | 642.79 ms | 723.48 ms | 462.25 ms |
| A1-AOT | 134.43 ms | 147.48 ms | 82.84 ms |
| A2-AOT-Size | 142.03 ms | 182.37 ms | 80.70 ms |
| A3-AOT-Speed | **131.49 ms** | 141.56 ms | 80.44 ms |

The ranking of the variants did not change. In the second series, the median of A3-AOT-Speed was **85.9% lower** than the median of B1-JIT — approximately **7.1 times shorter process duration**.

This is a strong observation within the scenario tested. It does not mean that every Native AOT application will be seven times faster.

The difference between the A1-AOT and A3-AOT-Speed medians was just **2.94 ms**. I do not consider this evidence of an advantage for the `Speed` optimization without additional experiments.

## Where does the time go?

Below are the stage medians from the second experiment:

| Stage | JIT | Composite R2R | AOT Speed |
|---|---:|---:|---:|
| ContextMs | 187.42 ms | 81.40 ms | 18.10 ms |
| ConnectionMs | 502.35 ms | 180.62 ms | 59.80 ms |
| SqlMs | 56.79 ms | 10.50 ms | 2.28 ms |

The largest difference is not confined to the query itself. It is also evident during context initialization and the first opening of a connection.

**DBA note:** `SqlMs` is not a measure of SQL Server engine processing time. It also includes the costs of the client, EF Core, SqlClient and communication. These numbers must not be used to claim that SQL Server executes `SELECT 1` dozens of times faster.

## Process memory

![Median working set by variant](/images/dotnet10-startup-memory-2026.svg)

| Variant | Median Working Set |
|---|---:|
| B1-JIT | 56.71 MiB |
| R1-R2R | 55.13 MiB |
| R2-Composite | 57.11 MiB |
| R3-NoTiering | 55.82 MiB |
| A1-AOT | 26.83 MiB |
| A2-AOT-Size | 36.40 MiB |
| A3-AOT-Speed | 26.82 MiB |

In this experiment A1 and A3 had a lower working set than the variants using the .NET runtime. A2-AOT-Size is interesting: optimizing binary size does **not automatically** produce the smallest working set.

I do not compare the sizes of published files here, because I have not yet collected verified values for them. The working set is not a measurement of peak memory consumption either.

## The path to working Native AOT: two real problems

### 1. EF Core required a compiled model

The first Native AOT builds ended at startup with the message:

```text
Model building is not supported when publishing
with NativeAOT. Use a compiled model.
```

I added `Microsoft.EntityFrameworkCore.Design`, prepared an `IDesignTimeDbContextFactory<LabDbContext>` and generated the model:

```powershell
dotnet ef dbcontext optimize `
    --project .\src\StartupLab\StartupLab.csproj `
    --startup-project .\src\StartupLab\StartupLab.csproj `
    --output-dir CompiledModels `
    --namespace StartupLab.CompiledModels `
    --nativeaot
```

The files `LabDbContextAssemblyAttributes.cs`, `LabDbContextModel.cs` and `LabDbContextModelBuilder.cs` were created. The tool reported that the model would be discovered automatically. After a change to the model, it needs to be generated again.

### 2. JSON required source generation

The next error concerned serialization of an anonymous object:

```text
Reflection-based serialization has been disabled
for this application.
```

I replaced the anonymous object with an explicit `BenchmarkResult` type and added a `System.Text.Json` context:

```csharp
[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(BenchmarkResult))]
internal partial class BenchmarkJsonContext : JsonSerializerContext
{
}
```

All variants retained the identical JSON contract used by the measurement script.

AOT publishing still generated warnings related to trimming and EF Core and SqlClient compatibility. **A successful test run does not demonstrate that a library is fully compatible with every Native AOT scenario.**

## A side issue: Windows Code Integrity

While preparing ReadyToRun variants, Windows blocked selected artifacts under the `VerifiedAndReputableDesktop` policy. The original R3 variant terminated with code `0xC0000602`.

A controlled experiment, however, showed that a fresh R3 worked both unsigned and after signing its DLL. I therefore did not confirm that signing alone was responsible for the original file's failure.

This is an important methodological lesson: **first verify that every variant performs the same operation, then interpret the performance results.**

## What does this benchmark not prove?

I did not test the throughput of a long-running application, ASP.NET Core, large LINQ queries, result materialization, change tracking or multithreaded workloads.

The second experiment reduces the effect of execution order but does not eliminate the influence of the Windows scheduler, caches, SQL Server container state and other factors. I did not perform a formal significance test of the differences between A1 and A3.

Importantly, all variants in this series already used the common code with the generated EF Core model and JSON source generation. We are comparing **the publishing and startup configurations of the same application**, not the isolated performance of the compiler itself.

## Conclusions

1. **Native AOT substantially reduced total process time** in the tested scenario: approximately 131.49 ms median for A3 versus 930.47 ms for JIT in the second experiment.
2. **Composite ReadyToRun was fastest among the variants without Native AOT**, with a median of 448.21 ms.
3. **Interleaving the variants did not change their ranking**, increasing confidence in the observed trend.
4. **Much of the difference occurs before and around the first SQL call**, not within the database engine itself.
5. **Native AOT requires compatibility work** — in this experiment, a compiled EF Core model and reflection-free JSON serialization.

For short-lived CLI tools, processes launched on demand or periodically executed tasks, startup cost can be significant. In services running continuously for many hours, the outcome may be different.

**The most important conclusion from a DBA's perspective: the performance of an operation using SQL Server begins before the server receives its first query.**

---

*Experiment: 7 variants × 30 trials × 2 series = 420 successful measurements. Results come from the files `summary-20261107-194308.csv` and `summary-interleaved-20261107-195140.csv`. The next natural step is reproducing the experiment in Linux containers and Kubernetes — but that is a topic for a separate article.*
