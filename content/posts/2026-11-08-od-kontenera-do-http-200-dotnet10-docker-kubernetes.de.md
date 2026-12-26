---
title: "Vom Container bis HTTP 200: ASP.NET Core Web API mit .NET 10 auf Docker und Kubernetes"
date: 2026-11-08T14:00:00+01:00
slug: "vom-container-bis-http-200-dotnet10-docker-kubernetes"
description: "Dieselbe ASP.NET Core Web API mit .NET 10 in Docker und Kubernetes: Prozessstart, Containerstart, Pod Ready und die erste HTTP-200-Antwort messen."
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

# Vom Container bis HTTP 200: ASP.NET Core Web API mit .NET 10 auf Docker und Kubernetes

Im [vorherigen Experiment](/de/posts/anatomia-uruchamiania-aspnet-core-webapi-dotnet10/) startete ich eine kleine ASP.NET Core Web API unter Windows 11. Ich maß die Zeit vom Prozessstart bis zur ersten HTTP-200-Antwort sowie die von der Anwendung bei `ApplicationStarted` gemeldete Zeit.

Diesmal bleibt die Anwendungslogik unverändert. Ich ändere die Laufzeitumgebung: zunächst **Docker**, anschließend **Kubernetes in Docker Desktop**.

Die Frage lautet nicht nur „Wie lange dauert der Start?“, sondern auch: **Was gilt genau als Ende des Startvorgangs?** In Containern und Kubernetes ist die Antwort weniger eindeutig.

> Dies ist ein Experiment auf einem einzelnen Rechner, kein Ranking Docker gegen Kubernetes. Unterschiedliche Mechanismen für Portfreigabe und Bereitschaftserkennung können die Ergebnisse beeinflussen.

## Testumgebung

| Komponente | Konfiguration |
|---|---|
| Host | Windows 11 Pro, Build 26300 |
| CPU | Intel Core i5-1035G1, 4 Kerne / 8 logische Prozessoren |
| RAM | 7,81 GiB |
| PowerShell | 7.6.9 |
| .NET im Container | 10.0.14, Linux x64 |
| Docker Desktop | 29.9.2 |
| Kubernetes | v1.36.1, Kontext `docker-desktop` |
| Knoten | `desktop-control-plane`, Debian 13, containerd 2.3.1 |
| Anwendungsimage | `startupwebapi:1.0` |
| Testendpunkt | `GET /ping`, Port 5080 |

Die Anwendung verwendet keine Datenbank. Ich wollte den Start des ASP.NET-Core-Hosts und von Kestrel von den Initialisierungskosten externer Verbindungen trennen.

## 1. Dieselbe Anwendung, andere Umgebung

Die Anwendung bietet drei Endpunkte: `/ping`, `/runtime` und `/work`. Für die Bereitschaftsprüfung nutze ich den ersten.

In `Program.cs` messe ich die Zeit vom Beginn der Ausführung verwalteten Codes bis `ApplicationStarted`:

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

Im Container verwende ich `0.0.0.0` statt `127.0.0.1`. Dadurch lauscht Kestrel auf den Containerschnittstellen und kann von Docker oder Kubernetes weitergeleiteten Verkehr annehmen.

**Hinweis:** Die Messung `Startup time` umfasst nicht die .NET-Prozessinitialisierung vor dem Eintritt in `Program.cs`.

## 2. Docker: vom Image zum laufenden Kestrel

Ich erstellte das Image mehrstufig: Das .NET-10-SDK dient zum Kompilieren und Veröffentlichen; der finale Container nutzt das ASP.NET Core Runtime 10 Image.

Vereinfachtes `Dockerfile`:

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

Bei .NET-Projekten sollten mindestens `bin` und `obj` in `.dockerignore` stehen. Beim Vorbereiten des Experiments verursachte das Kopieren lokaler Buildartefakte in den Container den Fehler `NETSDK1064`. Der Ausschluss dieser Verzeichnisse löste das Problem.

Build und Start:

```powershell
docker build -t startupwebapi:1.0 .
docker run --rm -p 5080:5080 startupwebapi:1.0
Invoke-RestMethod http://127.0.0.1:5080/ping
```

Bei den automatisierten Messungen vergab das Skript einen dynamischen Hostport, damit aufeinanderfolgende Starts nicht kollidierten.

Was habe ich gemessen? Die PowerShell-Stoppuhr begann **vor** dem Aufruf von `docker run` und stoppte nach der ersten HTTP-200-Antwort. Die Zeit umfasst somit auch den Start des Docker-Clients, Daemon-Vorgänge, die Portfreigabe und HTTP-Polling.

## 3. Kubernetes: Running ist noch nicht Ready

Ich importierte dasselbe Image in die `containerd`-Umgebung des Docker-Desktop-Clusters. Im Experiment verwendete ich `imagePullPolicy: Never`, damit das Image nicht bei jedem Versuch heruntergeladen wurde.

Beispiel einer Containerdefinition:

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

Jeder Versuch erzeugte einen eigenen Pod, ohne ein vorhandenes Deployment zu verändern.

In Kubernetes gibt es mehrere unterschiedliche Ereignisse:

1. Die Anfrage zur Pod-Erstellung erreicht die API.
2. Der Scheduler weist den Pod einem Knoten zu.
3. Die Runtime startet den Container.
4. Der .NET-Prozess startet Anwendung und Kestrel.
5. Die Readiness-Probe erhält eine erfolgreiche Antwort.
6. Kubernetes meldet `Pod Ready=True`.

**`Pod Running` bedeutet nicht, dass die Anwendung bereits HTTP-Anfragen annimmt.** Das zeigte sich auch bei der Entwicklung des Benchmarks.

Der Versuch, `kubectl port-forward` zu starten, während der Pod noch `Pending` war, führte zu:

```text
unable to forward port because pod is not running.
Current status=Pending
```

Nachdem das Skript auf `Running` wartete, trat ein weiterer Fall auf: Der Pod lief bereits, aber Kestrel lauschte noch nicht, weshalb die Verbindung zu Port 5080 abgewiesen wurde. Das ist kein Beleg für einen Anwendungsfehler, sondern ein Wettlauf zwischen Startphasen.

## 4. Erste Messungen: Pod-Bereitschaft

Zunächst führte ich **30 Kubernetes-Messungen** mit drei Aufwärmversuchen durch. Alle 30 Messversuche erreichten Ready.

| Metrik | Median | P95 |
|---|---:|---:|
| PowerShell-Client → beobachtetes Pod Ready | 3.809,34 ms | 6.722,64 ms |
| Pod-Erstellung → Ready laut Kubernetes-Zeitstempeln | 3.000 ms | 5.550 ms |
| Verwalteter .NET-Start | 739,59 ms | 1.379,49 ms |

Die Kubernetes-Ereigniszeitstempel besitzen in diesem Datensatz eine Auflösung in der Größenordnung von Sekunden. Daraus berechnete Differenzen dürfen nicht als millisekundengenaue Messungen verstanden werden.

Außerdem sind **Pod Ready und das erste von einem externen Client beobachtete HTTP 200 nicht dieselbe Messung**. Daher führte ich ein weiteres Experiment durch.

## 5. Zweite Serie: erstes HTTP 200 in beiden Umgebungen

In der Kontrollserie nutzte ich dieselbe Anwendung und den Endpunkt `/ping`, 30 Messversuche pro Umgebung, drei Aufwärmversuche und HTTP-Polling alle 50 ms.

Bei Docker verband sich der Client mit dem auf dem Host veröffentlichten Port. Bei Kubernetes nutzte ich `kubectl port-forward`, gestartet nach dem Übergang des Pods zu `Running`. Die Stoppuhr begann jedoch bereits vor der Anfrage zur Pod-Erstellung.

### Ergebnisse der Kontrollserie

| Statistik | Docker | Kubernetes |
|---|---:|---:|
| Erfolgreiche Versuche | 30/30 | 29/30 |
| Median bis HTTP 200 | **1.921,12 ms** | **2.671,71 ms** |
| Mittelwert bis HTTP 200 | 2.005,58 ms | 3.059,45 ms |
| P95 bis HTTP 200 | 2.699,60 ms | 5.526,20 ms |
| Maximum bis HTTP 200 | 2.785,88 ms | 6.603,94 ms |
| Median des verwalteten .NET-Starts | 721,56 ms | 632,08 ms |

Unter den erfolgreichen Versuchen lag der Median bis HTTP 200 in Kubernetes um etwa **751 ms (39 %)** höher. Der P95-Unterschied war größer: ungefähr **2,83 Sekunden**.

Das bedeutet nicht, dass „Kubernetes 751 ms hinzufügt“. Ich vergleiche zwei unterschiedliche Netzwerkpfade: einen von Docker veröffentlichten Port und einen `kubectl port-forward`-Tunnel. Die Kubernetes-Zeit enthält auch den Tunnelaufbau und den Aufwand der `kubectl`-Operationen.

Einer der 30 Kubernetes-Versuche scheiterte, weil die Verbindung vorzeitig an einen Port weitergeleitet wurde, auf dem die Anwendung noch nicht lauschte. Die Kubernetes-Zeitstatistiken beziehen sich auf **29 erfolgreiche Versuche**; den fehlgeschlagenen Versuch ersetze ich weder durch null noch verschweige ich ihn bei der Erfolgsquote.

## 6. Warum unterscheiden sich .NET-Startzeit und HTTP-Zeit so stark?

In der letzten Serie benötigte Docker median etwa **722 ms** vom Beginn von `Program.cs` bis `ApplicationStarted`, während der Client nach ungefähr **1.921 ms** HTTP 200 beobachtete.

Die entsprechenden Kubernetes-Mediane lagen bei etwa **632 ms** und **2.672 ms**.

Ich subtrahiere diese Mediane nicht und bezeichne die Differenz als Kosten der Containerisierung oder Orchestrierung. Es handelt sich um unterschiedliche Uhren und Messgrenzen. Die externe Messung umfasst unter anderem den Werkzeugstart, Container-Runtime-Vorgänge, Statusbeobachtung und HTTP-Verbindungsbehandlung.

Interessant ist auch die umgekehrte Reihenfolge der internen Mediane: In dieser Serie war der verwaltete .NET-Start in Kubernetes kürzer als in Docker. Das beweist nicht, dass Kubernetes .NET beschleunigt. Hostlast, CPU-Planung und wechselnde Versuchsbedingungen können dazu beitragen.

## 7. Drei Lehren aus dem Experiment

**Erstens: den Endpunkt der Messung benennen.** `ApplicationStarted`, `Container Started`, `Pod Running`, `Pod Ready` und HTTP 200 sind verschiedene Ereignisse.

**Zweitens: Readiness-Probes sind wichtig.** In Kubernetes wird die Pod-Bereitschaft durch Sonden beobachtet; deren Frequenz beeinflusst, wann Ready gemeldet wird.

**Drittens: Der Benchmark muss ebenso sorgfältig vorbereitet werden wie die Anwendung.** Während der Tests korrigierte ich den Umgang mit optionalen Pod-Statusfeldern, Argumente für `kubectl port-forward` und die Reihenfolge des Tunnelaufbaus. Fehler des Messskripts dürfen nicht als Plattformfehler dargestellt werden.

## 8. Wie geht es weiter?

Jetzt liegen Startmessungen derselben Anwendung unter Windows, Docker und Kubernetes vor. Die Daten zeigen den Unterschied zwischen der Startzeit der Anwendung selbst und dem Zeitpunkt, ab dem ein Client sie verwenden kann.

Für eine vollständige Analyse müssen die Kosten von Prozessstart, Containerstart, Orchestrierung und Netzwerkpfad noch präziser getrennt werden. Deshalb erkläre ich keinen Sieger.

**Die wichtigste Erkenntnis:** Wenn wir sagen, eine Anwendung sei „gestartet“, sollten wir zunächst klären, *für wen* sie bereits bereit ist: für die .NET Runtime, das Containersystem, Kubernetes oder den HTTP-Client.

---

*Experiment: 8. November 2026. Umgebung: Windows 11, Docker Desktop und lokales Kubernetes. Die Ergebnisse gelten für den beschriebenen Rechner und die Methodik; sie sind kein universeller Plattformbenchmark.*
