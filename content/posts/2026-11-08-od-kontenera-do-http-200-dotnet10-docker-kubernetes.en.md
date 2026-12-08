---
title: "From Container to HTTP 200: ASP.NET Core Web API on .NET 10 with Docker and Kubernetes"
date: 2026-11-08T14:00:00+01:00
slug: "from-container-to-http-200-dotnet10-docker-kubernetes"
description: "The same ASP.NET Core Web API on .NET 10 in Docker and Kubernetes: measuring process startup, container startup, Pod Ready and the first HTTP 200."
category: ".NET"
tags:
  - .NET 10
  - ASP.NET Core
  - Docker
  - Kubernetes
  - Kestrel
  - performance
  - benchmarking
draft: false
---

# From Container to HTTP 200: ASP.NET Core Web API on .NET 10 with Docker and Kubernetes

In the [previous experiment](/en/posts/anatomia-uruchamiania-aspnet-core-webapi-dotnet10/), I ran a small ASP.NET Core Web API on Windows 11. I measured both the interval from launching the process to its first HTTP 200 response and the time the application reported at `ApplicationStarted`.

This time, the application logic stays the same. I change the execution environment: first **Docker**, then **Kubernetes in Docker Desktop**.

The question is not simply “how long does startup take?” but **what exactly counts as the end of startup?** In containers and Kubernetes, the answer is less straightforward.

> This is an experiment on one computer, not a Docker-versus-Kubernetes ranking. Different port-publishing and readiness-observation mechanisms can affect the results.

## Environment

| Component | Configuration |
|---|---|
| Host | Windows 11 Pro, build 26300 |
| CPU | Intel Core i5-1035G1, 4 cores / 8 logical processors |
| RAM | 7.81 GiB |
| PowerShell | 7.6.9 |
| .NET in container | 10.0.14, Linux x64 |
| Docker Desktop | 29.9.2 |
| Kubernetes | v1.36.1, context `docker-desktop` |
| Node | `desktop-control-plane`, Debian 13, containerd 2.3.1 |
| Application image | `startupwebapi:1.0` |
| Test endpoint | `GET /ping`, port 5080 |

The application does not use a database. I wanted to separate ASP.NET Core host and Kestrel startup from the cost of initializing connections to external services.

## 1. Same application, different surroundings

The application exposes three endpoints: `/ping`, `/runtime` and `/work`. I use the first to detect readiness.

In `Program.cs`, I measure the time from the beginning of managed-code execution to `ApplicationStarted`:

```csharp
var startupTimer = Stopwatch.StartNew();
var builder = WebApplication.CreateBuilder(args);

builder.WebHost.UseUrls("http://0.0.0.0:5080");

var app = builder.Build();

app.MapGet("/ping", () => Results.Ok(new
{
    Status = "OK",
    Message = "StartupWebApi is running",
    Timestamp = DateTimeOffset.UtcNow
}));

app.Lifetime.ApplicationStarted.Register(() =>
{
    startupTimer.Stop();
    Console.WriteLine(
        $"Startup time: {startupTimer.Elapsed.TotalMilliseconds:F3} ms");
});

await app.RunAsync();
```

Inside the container I use `0.0.0.0` rather than `127.0.0.1`. This lets Kestrel listen on container interfaces and accept traffic forwarded by Docker or Kubernetes.

**Note:** the `Startup time` measurement excludes .NET process initialization before entry into `Program.cs`.

## 2. Docker: from image to a running Kestrel

I built a multi-stage image: the .NET 10 SDK compiles and publishes the application, while the final container uses the ASP.NET Core Runtime 10 image.

Simplified `Dockerfile`:

```dockerfile
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY . .
RUN dotnet publish -c Release -o /app/publish

FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
COPY --from=build /app/publish .
EXPOSE 5080
ENTRYPOINT ["dotnet", "StartupWebApi.dll"]
```

For a .NET project, it is worth excluding at least `bin` and `obj` in `.dockerignore`. During preparation, copying local build artifacts into the container caused `NETSDK1064`. Excluding those directories fixed it.

Build and run:

```powershell
docker build -t startupwebapi:1.0 .
docker run --rm -p 5080:5080 startupwebapi:1.0
Invoke-RestMethod http://127.0.0.1:5080/ping
```

The automated measurement script assigned a dynamic host port so successive runs would not conflict.

What did I measure? The PowerShell stopwatch started **before** invoking `docker run` and stopped after receiving the first HTTP 200. Thus the interval includes starting the Docker client, daemon operations, port publishing and HTTP polling.

## 3. Kubernetes: Running does not mean Ready

I imported the same image into the Docker Desktop cluster's `containerd` environment. I used `imagePullPolicy: Never` so that each run did not pull the image.

Example container definition:

```yaml
containers:
  - name: startupwebapi
    image: startupwebapi:1.0
    imagePullPolicy: Never
    ports:
      - containerPort: 5080
    readinessProbe:
      httpGet:
        path: /ping
        port: 5080
      periodSeconds: 1
      timeoutSeconds: 1
      failureThreshold: 3
```

Each trial created a separate Pod without modifying an existing Deployment.

Kubernetes exposes several distinct events:

1. A Pod creation request reaches the API.
2. The scheduler assigns the Pod to a node.
3. The runtime starts the container.
4. The .NET process starts the application and Kestrel.
5. The readiness probe receives a successful response.
6. Kubernetes reports `Pod Ready=True`.

**`Pod Running` does not mean the application is already accepting HTTP requests.** I saw this while developing the benchmark.

Attempting `kubectl port-forward` while the Pod was still `Pending` produced:

```text
unable to forward port because pod is not running.
Current status=Pending
```

After changing the script to wait for `Running`, another case appeared: the Pod was running but Kestrel had not started listening, so the connection to port 5080 was refused. That is not evidence of an application failure; it is a race between startup stages.

## 4. Initial measurements: Pod readiness

I first performed **30 Kubernetes measurements**, plus three warm-up trials. All 30 measured trials reached Ready.

| Metric | Median | P95 |
|---|---:|---:|
| PowerShell client → observed Pod Ready | 3,809.34 ms | 6,722.64 ms |
| Pod creation → Ready according to Kubernetes timestamps | 3,000 ms | 5,550 ms |
| Managed .NET startup | 739.59 ms | 1,379.49 ms |

The Kubernetes event timestamps in this dataset have roughly second-level resolution. Differences derived from them must not be interpreted as millisecond-precision measurements.

Moreover, **Pod Ready and the first HTTP 200 observed by an external client are different measurements**. I therefore ran an additional experiment.

## 5. Second series: first HTTP 200 in both environments

The control series used the same application and `/ping` endpoint, 30 measured trials per environment, three warm-ups and HTTP polling every 50 ms.

For Docker, the client connected to the published host port. For Kubernetes, I used `kubectl port-forward`, started after the Pod reached `Running`. However, the stopwatch started before requesting Pod creation.

### Control-series results

| Statistic | Docker | Kubernetes |
|---|---:|---:|
| Successful trials | 30/30 | 29/30 |
| Median time to HTTP 200 | **1,921.12 ms** | **2,671.71 ms** |
| Mean time to HTTP 200 | 2,005.58 ms | 3,059.45 ms |
| P95 time to HTTP 200 | 2,699.60 ms | 5,526.20 ms |
| Maximum time to HTTP 200 | 2,785.88 ms | 6,603.94 ms |
| Median managed .NET startup | 721.56 ms | 632.08 ms |

Among successful trials, the Kubernetes median time to HTTP 200 was about **751 ms (39%)** higher. The P95 difference was larger: approximately **2.83 seconds**.

This does not mean that “Kubernetes adds 751 ms.” I am comparing different network paths: a Docker-published port and a `kubectl port-forward` tunnel. The Kubernetes measurement also includes establishing that tunnel and the overhead of `kubectl` operations.

One of the 30 Kubernetes trials failed because the connection was forwarded prematurely to a port on which the application was not yet listening. Kubernetes timing statistics cover **29 successful trials**; I neither replace the failed trial with zero nor hide it in the success count.

## 6. Why do .NET startup and HTTP timings differ so much?

In the final series, Docker took a median of about **722 ms** from the beginning of `Program.cs` to `ApplicationStarted`, while the client observed HTTP 200 after about **1,921 ms**.

The corresponding Kubernetes medians were approximately **632 ms** and **2,672 ms**.

I do not subtract these medians and call the difference the cost of containerization or orchestration. These are different clocks and measurement boundaries. External timing includes, among other things, launching the tool, container-runtime activity, observing state and handling the HTTP connection.

The reversed order of internal medians is also interesting: managed .NET startup was shorter in Kubernetes than in Docker in this series. That does not prove Kubernetes accelerates .NET. Host load, CPU scheduling and conditions between trials may all contribute.

## 7. Three lessons from the experiment

**First: name the measurement endpoint.** `ApplicationStarted`, `Container Started`, `Pod Running`, `Pod Ready` and HTTP 200 are distinct events.

**Second: readiness probes matter.** In Kubernetes, Pod readiness is observed by a probe mechanism whose frequency affects when Ready is reported.

**Third: the benchmark needs as much care as the application.** During testing I corrected the handling of optional Pod status fields, `kubectl port-forward` arguments and the order in which the tunnel was established. Measurement-script bugs must not be presented as platform bugs.

## 8. What next?

I now have startup results for the same application on Windows, Docker and Kubernetes. The data illustrates the difference between the application's own startup time and the time at which a client can use it.

A complete analysis will require a more precise separation of process startup, container startup, orchestration and network-path costs. That is why I am not declaring a winner.

**The main conclusion:** when we say an application has “started,” we should first establish *for whom* it is already ready: the .NET runtime, the container system, Kubernetes or the HTTP client.

---

*Experiment: November 8, 2026. Environment: Windows 11, Docker Desktop and local Kubernetes. Results apply to the specific machine and methodology described; they are not a universal platform benchmark.*
