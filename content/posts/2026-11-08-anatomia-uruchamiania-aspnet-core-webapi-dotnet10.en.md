---
title: "From dotnet new to the First HTTP 200: Anatomy of ASP.NET Core Web API Startup in .NET 10"
date: 2026-11-08T10:00:00+01:00
slug: "anatomia-uruchamiania-aspnet-core-webapi-dotnet10"
description: "What happens between dotnet new, dotnet build, and the first HTTP 200 response? CoreCLR, IL, JIT, Kestrel, and results from 60 runs on Windows x64."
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

# From `dotnet new` to the First HTTP 200: Anatomy of ASP.NET Core Web API Startup in .NET 10

We execute three commands:

```powershell
dotnet new webapi
dotnet build
dotnet run
```

Soon the console reports `Now listening on: http://127.0.0.1:5080`, and the endpoint returns HTTP 200. What happens between these events? Does `dotnet build` produce machine code? When does the JIT run? Who starts the HTTP server? And why does the time measured inside the application differ from the time to the first response?

I investigated this using a small .NET 10 Web API. I performed **60 runs**, 30 each in Debug and Release, comparing internal and external measurements.

> This article examines application startup mechanisms using measurements from a specific environment. It is not a universal Debug-versus-Release performance ranking.

## Environment

| Component | Configuration |
|---|---|
| OS | Windows 11 Pro, build 26300, x64 |
| CPU | Intel Core i5-1035G1, 4 cores / 8 logical processors |
| RAM | 7.81 GiB |
| .NET SDK | 10.0.403 |
| .NET Runtime | 10.0.14 |
| PowerShell | 7.6.9 |
| Application | Minimal ASP.NET Core Web API, no database |
| Measurements | 30 Debug + 30 Release |

The absence of a database is intentional: I want to observe process, runtime, and HTTP server startup rather than the cost of connecting to SQL Server.

## 1. `dotnet new`: Creating the Project

```powershell
mkdir C:\Lab\WebApiStartup
cd C:\Lab\WebApiStartup
dotnet new webapi -n StartupWebApi --framework net10.0 --no-https
cd StartupWebApi
```

The template creates `StartupWebApi.csproj`, `Program.cs`, application configuration, and a launch profile, among other files. `dotnet new` itself does not compile the application.

Key project settings:

```xml
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
```

`Microsoft.NET.Sdk.Web` provides ASP.NET Core build support; `net10.0` selects the target framework. Neither implies that the entire program has been compiled into native x64 code.

## 2. `dotnet build`: From C# to IL

```powershell
dotnet build -c Debug
dotnet build -c Release
```

In a standard build, the Roslyn compiler transforms C# into **Common Intermediate Language (IL)** and metadata. The `bin\Release\net10.0` directory includes:

- `StartupWebApi.dll` — assembly containing IL and metadata;
- `StartupWebApi.exe` — native application host;
- `StartupWebApi.runtimeconfig.json` — runtime configuration;
- `StartupWebApi.deps.json` — dependency information.

**An EXE does not mean Native AOT.** In an ordinary build, the application's code may still be JIT-compiled at runtime.

![From C# through Roslyn and IL to x64 machine code](/images/webapi-dotnet10-kompilacja-il-jit.svg)

This is a simplified diagram: some framework libraries can use precompiled code such as ReadyToRun. The JIT does not necessarily compile every method at startup.

## 3. Minimal Web API

For the experiment I used three endpoints: `/ping`, `/runtime`, and `/work`. The first checks HTTP readiness, the second reports runtime details, and the third performs a small computational task.

Key excerpts from `Program.cs`:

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

**Measurement boundary:** `startupTimer` begins at the start of `Program.cs` and stops on `ApplicationStarted`. It does not include process or runtime initialization before managed code begins.

## 4. `dotnet run`: What Starts, and in What Order?

```powershell
dotnet run --no-build --no-launch-profile
```

`--no-build` skips compilation; `--no-launch-profile` ignores `launchSettings.json`.

In simplified form:

1. **.NET CLI / application host** starts the process and selects the .NET runtime. Hosting components include `hostfxr` and `hostpolicy`.
2. **CoreCLR** initializes the runtime, assembly loading, memory management, exception handling, and JIT.
3. **JIT** compiles required IL into processor instructions. Not everything is compiled at startup; some code is compiled when requests arrive.
4. **`Program.cs`** creates `WebApplicationBuilder`, configures the app, and registers endpoints.
5. **ASP.NET Core and Kestrel** start the host and HTTP listener.
6. **HTTP client** sends `GET /ping` and receives HTTP 200.

![Web API startup path and boundaries of two measurements](/images/webapi-dotnet10-sciezka-startu.svg)

The diagram shows two different metrics. The internal metric ends at `ApplicationStarted`; the external metric ends only when the test script receives HTTP 200. These values are not interchangeable.

## 5. First Observation: 2542 ms

One Debug run reported:

```text
Framework: .NET 10.0.14
Architecture: X64
Process ID: 21332
Startup time: 2542,255 ms
```

This result was much higher than later measurements. A single run is not enough to estimate typical startup time or attribute the delay to JIT, so I repeated the experiment.

## 6. Experiment: 60 Independent Starts

A PowerShell script launched the application in a separate process, attempted to connect to `http://127.0.0.1:5080/ping`, and then stopped the process. It recorded:

- **StartupToHttp200Ms** — time from the start of the `Start-Process` procedure until HTTP 200 was received;
- **ManagedStartupMs** — time reported by the application from the beginning of `Program.cs` to `ApplicationStarted`;
- startup status and diagnostic details.

Debug and Release builds were prepared **before** measurement, so compilation time was excluded. The two configurations were measured sequentially, not randomly interleaved.

### Results

| Metric | Debug | Release |
|---|---:|---:|
| Attempts | 30 | 30 |
| Successful HTTP 200 | 30 | 30 |
| Median time to HTTP 200 | **674.04 ms** | **676.07 ms** |
| P95 time to HTTP 200 | 1210.25 ms | 1179.24 ms |
| Minimum time to HTTP 200 | 645.94 ms | 650.47 ms |
| Maximum time to HTTP 200 | 1522.95 ms | 1182.08 ms |
| Median internal startup time | **251.41 ms** | **251.27 ms** |
| P95 internal startup time | 374.08 ms | 352.81 ms |

![Results of 60 ASP.NET Core Web API starts: Debug and Release](/images/webapi-dotnet10-wyniki-60-prob.svg)

The median time-to-HTTP-200 difference is **2.03 ms**, approximately **0.3%**. In this specific test, Release showed no practically meaningful startup-readiness advantage for this small Web API.

This does not prove that Debug and Release perform identically in all applications. Running a Debug build without a debugger is also different from running under an attached debugger.

### Why About 251 ms Versus 675 ms?

The internal measurement starts only in `Program.cs` and ends at `ApplicationStarted`. The external one also includes `Start-Process`, process and runtime initialization, readiness polling, request processing, and PowerShell client overhead.

**Subtracting the medians does not give the “JIT cost” or “CoreCLR cost.”** These are medians of different measurements; without further instrumentation, we cannot isolate each stage.

To break the duration into components, we would need ETW, EventPipe, or precise timestamps at multiple startup points.

## 7. First Request Versus Subsequent Requests

In a separate short test I called `/work` ten times. Server-reported computation times ranged from 1.06 to 3.72 ms, while client-side durations ranged from 3.63 to 33.66 ms.

For example, on the second attempt the client measured **33.66 ms** while the server's measured loop took **2.05 ms**. HTTP latency is not the execution time of one method.

Variations in computation time may be consistent with code warm-up and runtime optimization, but ten samples cannot establish Tiered Compilation as the specific cause.

## 8. `dotnet run`, `dotnet DLL`, or `EXE`?

`dotnet run` is convenient during development:

```powershell
dotnet run --no-build --no-launch-profile
```

You can also run the assembly directly:

```powershell
dotnet .\bin\Release\net10.0\StartupWebApi.dll
```

or launch the application host:

```powershell
.\bin\Release\net10.0\StartupWebApi.exe
```

The 60-run benchmark started `StartupWebApi.exe` directly to avoid including the overhead of `dotnet run` in the measured path. This is still a normal CoreCLR application, not automatically Native AOT.

## 9. Limitations and Next Steps

I did not test ReadyToRun, Native AOT, self-contained publishing, container startup, parallel load, or startup under an attached debugger. OS caches, antivirus software, and other processes could have influenced the results.

What did we learn?

1. `dotnet build` and execution are distinct phases. A standard build produces IL; JIT may compile machine code during execution.
2. `ApplicationStarted` and the first HTTP 200 define **different measurement boundaries**.
3. In this small Web API, median time to HTTP 200 was almost identical: **674.04 ms Debug** and **676.07 ms Release**.
4. One slow startup is not sufficient evidence of JIT overhead; repeated measurements and diagnostics are necessary.

A natural next experiment is to compare the same application under JIT, ReadyToRun, and Native AOT. Only then can we assess whether precompiling native code reduces time to first HTTP 200.

---

*Experiment: November 7, 2026. Source data: `webapi-startup-raw-20261107-213449.csv` and `webapi-startup-summary-20261107-213449.csv`. All 60/60 starts succeeded.*
