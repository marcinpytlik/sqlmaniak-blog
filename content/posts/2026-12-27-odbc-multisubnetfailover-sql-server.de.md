---
title: "ODBC und MultiSubnetFailover – übersteht die Anwendung einen SQL Server FCI-Failover?"
date: 2026-12-27T20:31:00+01:00
draft: true
translationKey: "odbc-multisubnetfailover-sql-server"
slug: "odbc-multisubnetfailover-sql-server"
description: "Microsoft ODBC Driver 18 für SQL Server FCI und AG in mehreren Subnetzen konfigurieren, DNS und TLS prüfen und die Wiederverbindung nach einem Failover messen."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "ODBC", "FCI", "WSFC", "MultiSubnetFailover", "Hochverfügbarkeit", "DBA"]
---

## Der Cluster hat erfolgreich umgeschaltet. Was ist mit der Anwendung?

Stellen wir uns eine SQL Server 2022 FCI mit zwei Knoten in zwei unterschiedlichen Subnetzen vor. Die SQL-Server-Rolle wechselt auf den zweiten Knoten. Der Cluster ist online, SQL Server läuft. Dennoch kann die Anwendung für einige Zeit keine Verbindung herstellen.

Unterstützt der ODBC-Treiber den Parameter MultiSubnetFailover?

**Ja.** Für Microsoft ODBC Driver for SQL Server lautet die korrekte Syntax `MultiSubnetFailover=Yes`. Dieser Artikel konzentriert sich auf klassische FCI- und AG-Installationen unter Windows Server und verwendet Beispiele von einem Windows-Laborclient. Der Mechanismus ist jedoch nicht auf Windows-Clients beschränkt: Aktuelle ODBC-Treiber unterstützen ihn auch unter Linux und macOS, unter Berücksichtigung der Plattformanforderungen.

## 1. FCI ist nicht AG, und ein virtueller Name ist kein Knotenname

| Architektur | Verbindungsendpunkt | Was ändert sich nach dem Failover? |
|---|---|---|
| SQL Server FCI | Virtueller Netzwerkname der Instanz (VNN) | Rollenbesitzer, aktive IP und physischer Knoten |
| Always On AG | Name des Verfügbarkeitsgruppenlisteners | Primärreplikat und aktive IP des Listeners |

Bei einer FCI wird die SQL-Server-Instanz auf einen anderen Knoten umgeschaltet, während die Anwendung weiterhin ihren VNN verwendet. Bei einer AG wechseln die Datenbankrollen zwischen Replikaten, und die Anwendung nutzt den Listener. In beiden Fällen sollte der Client nicht fest an einen physischen Knoten oder eine einzige IP-Adresse gebunden sein. Siehe auch [AG oder FCI](/de/posts/ag-oder-fci-sql-server/).

Beispieltopologie einer FCI mit fiktiven Adressen aus Dokumentationsbereichen:

| Ressource | Subnetz A | Subnetz B |
|---|---|---|
| Knoten | NODE01 | NODE02 |
| IP der virtuellen Instanz | 192.0.2.10 | 198.51.100.10 |
| VNN (beide Standorte) | sql-fci.lab.example | sql-fci.lab.example |

Bei einer üblichen Multi-Subnet-FCI besteht eine OR-Abhängigkeit zwischen der Netzwerknamensressource und den IP-Adressressourcen; eine gültige aktive IP am Standort des Rollenbesitzers genügt. Ein Cluster mit zwei Netzwerkschnittstellen ist nicht automatisch eine Multi-Subnet-FCI.

## 2. DNS und Reihenfolge der Verbindungsversuche

Mit `RegisterAllProvidersIP=1` (Standardeinstellung einer Multi-Subnet-FCI) registriert der virtuelle Name auch inaktive IP-Adressen im DNS. Ein Client kann beide Adressen erhalten, unabhängig davon, welcher Knoten die Rolle besitzt. Dieses Verhalten ist beabsichtigt.

Eine ältere Bibliothek kann die Adressen nacheinander versuchen. Ist die erste Adresse nicht erreichbar, verliert der Client Wartezeit. Neuere Treiber können TNIR (TransparentNetworkIPResolution) verwenden: zunächst wird die erste Adresse versucht, danach erfolgen parallele Versuche mit den aufgelösten Adressen. Daher bedeutet `MultiSubnetFailover=No` nicht zwangsläufig ausschließlich sequenzielle Versuche.

Mit `MultiSubnetFailover=Yes` versucht der Treiber die aufgelösten TCP-Adressen parallel und wiederholt TCP-Verbindungsversuche schneller. TNIR ändert bei dieser Konfiguration die Reihenfolge der Versuche nicht. Auch Cluster in einem einzigen Subnetz können davon profitieren. Ich nutze den Parameter für eine FCI oder einen AG-Listener, nicht als Standardoptimierung für jede eigenständige Instanz.

Mit `RegisterAllProvidersIP=0` wird nur die aktive Adresse registriert. DNS-Aktualisierung und Clientcache (einschließlich HostRecordTTL) können die Wiederverbindungszeit beeinflussen. MultiSubnetFailover aktualisiert DNS nicht automatisch und repariert kein fehlerhaftes Routing. Änderungen an WSFC-Parametern erfordern eine Bewertung aller Clients und einen genehmigten Plan; ich ändere sie nicht allein, weil ein älterer Client langsam reagiert.

## 3. Welcher ODBC-Treiber?

| Treiber | MultiSubnetFailover | Empfehlung |
|---|---|---|
| Microsoft ODBC Driver 18 for SQL Server | Ja | Bevorzugt für neue Installationen |
| Microsoft ODBC Driver 17 for SQL Server | Ja | Für bestehende Installationen möglich; Version und Support prüfen |
| Microsoft ODBC Driver 13.1 for SQL Server | Ja | Historisch, nicht für neue Installationen |
| ODBC Driver 13.0 und älter | Abhängig von Version und Plattform | Unterstützung nicht voraussetzen; die Microsoft-Tabelle nennt 13.1+ |
| SQL Server Native Client 11.0 ODBC | Ja | Altlösung, nicht für neue Anwendungen empfohlen |
| Älterer integrierter Treiber namens SQL Server | Unterstützung nicht voraussetzen | Auf aktuellen Microsoft-Treiber migrieren |

SQL Server Native Client **ODBC** sollte nicht mit seinem OLE-DB-Pendant verwechselt werden. Die Schnittstellen und Möglichkeiten unterscheiden sich. Ebenso wichtig: Die Installation eines neuen Treibers führt nicht automatisch dazu, dass ein bestehender DSN diesen verwendet.

## 4. Connection String für ODBC Driver 18

Die Windows-Authentifizierung im Beispiel verwendet die Identität des Anwendungsprozesses. Ersetze den FCI-Namen, den Port und die Datenbank durch die tatsächlichen Werte. Der Connection String besteht aus einer einzigen Zeile.

```ini
Driver={ODBC Driver 18 for SQL Server};Server=tcp:sql-fci.lab.example,1433;Database=MyDatabase;Trusted_Connection=Yes;Encrypt=Yes;TrustServerCertificate=No;MultiSubnetFailover=Yes;
```

Wichtige Bestandteile:

- `Server=tcp:...` wählt TCP und verweist auf den VNN der FCI oder den AG-Listener.
- Der explizite Port vermeidet die Abhängigkeit von der Porterkennung durch SQL Browser. 1433 ist ein Beispiel.
- `MultiSubnetFailover=Yes` aktiviert die Verbindungsstrategie für mehrere Adressen. Ich kombiniere diesen Parameter nicht mit `Failover_Partner` (Database Mirroring).
- `Trusted_Connection=Yes` aktiviert die integrierte Authentifizierung. SQL-Authentifizierung erfordert sicher bereitgestellte Anmeldedaten.
- `Encrypt=Yes;TrustServerCertificate=No` wählt Verschlüsselung und reguläre Zertifikatsprüfung. Driver 18 verlangt standardmäßig Verschlüsselung; beim Wechsel von Driver 17 auf 18 können bisher nicht sichtbare Zertifikatsprobleme auftreten.

Bei einer FCI muss das Serverzertifikat auf jedem möglichen Besitzerknoten korrekt konfiguriert sein und dem für die Verbindung verwendeten virtuellen Namen entsprechen. Der Client muss der Zertifikatskette vertrauen. Zertifikatsfehler behebe ich in Produktion nicht durch TrustServerCertificate=Yes. Ab SQL Server 2022 kann Encrypt=Strict (TDS 8.0) verwendet werden, sofern der gesamte Verbindungsweg dies unterstützt.

Für Kerberos prüfe ich den MSSQLSvc-SPN für die richtige SQL-Server-Dienstidentität, den FQDN von VNN beziehungsweise Listener und den Port. MultiSubnetFailover ändert weder die Authentifizierung noch korrigiert es falsch konfigurierte SPNs. In AG erfordert das Routing von Lesezugriffen zu sekundären Replikaten eine separate Read-only-Routing-Konfiguration und ApplicationIntent=ReadOnly.

## 5. Diagnose auf der Clientseite

Auf dem Anwendungsrechner prüfe ich installierte Treiber, Architektur und DSNs.

```powershell
Get-OdbcDriver |
    Where-Object Name -match 'SQL Server' |
    Select-Object Name, Platform |
    Format-Table -AutoSize

[Environment]::Is64BitProcess

Get-OdbcDsn | Select-Object Name, DriverName, DsnType, Platform
```

Die 32- oder 64-Bit-Architektur der Anwendung muss zu Treiber und DSN passen. PowerShell zeigt die Architektur des aktuellen Prozesses, nicht die eines beliebigen Anwendungsdienstes; diese ist separat zu prüfen. Unter Windows befindet sich der entsprechende ODBC-Datenquellenadministrator unter `System32\odbcad32.exe` für 64 Bit und `SysWOW64\odbcad32.exe` für 32 Bit. Ich überprüfe den tatsächlich verwendeten Connection String beziehungsweise DSN, ohne Geheimnisse offenzulegen.

Anschließend prüfe ich DNS und die Erreichbarkeit jeder zurückgegebenen IPv4-Adresse am richtigen Port:

```powershell
$Name = 'sql-fci.lab.example'
$Port = 1433

$IPs = Resolve-DnsName -Name $Name -Type A -ErrorAction Stop |
    Where-Object IPAddress |
    Select-Object -ExpandProperty IPAddress -Unique

foreach ($IP in $IPs) {
    Test-NetConnection -ComputerName $IP -Port $Port |
        Select-Object ComputerName, RemoteAddress, RemotePort, TcpTestSucceeded
}
```

Dass eine inaktive IP-Adresse zu einem bestimmten Zeitpunkt nicht antwortet, kann völlig normal sein. Test-NetConnection prüft TCP, nicht SQL-Authentifizierung oder TLS. In einer IPv6-Umgebung sind auch AAAA-Einträge und deren Ports zu prüfen.

Auf der Clusterseite prüfe ich die Ressourcen der FCI-Rolle und die Einstellungen **ihrer** Network-Name-Ressource, nicht des administrativen Namens des gesamten WSFC. Die folgenden Befehle sind rein lesend; ich führe sie von einem autorisierten Verwaltungsrechner mit dem Modul FailoverClusters aus.

```powershell
Import-Module FailoverClusters -ErrorAction Stop
$Role = 'SQL Server (MSSQLSERVER)' # Replace with the actual FCI role.

$Resources = Get-ClusterGroup -Name $Role | Get-ClusterResource
$Resources | Format-Table Name, ResourceType, State, OwnerNode

$Resources |
    Where-Object ResourceType -eq 'Network Name' |
    Get-ClusterParameter |
    Where-Object Name -in 'RegisterAllProvidersIP', 'HostRecordTTL' |
    Format-Table Name, Value
```

RegisterAllProvidersIP und HostRecordTTL ändere ich während dieser Diagnose nicht.

## 6. Womit habe ich mich tatsächlich verbunden?

In einer neu aufgebauten Anwendungssitzung führe ich aus:

```sql
SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ServerName')) AS InstanceName,
       CONVERT(nvarchar(128), SERVERPROPERTY('ComputerNamePhysicalNetBIOS')) AS PhysicalNode,
       CONVERT(nvarchar(48), CONNECTIONPROPERTY('local_net_address')) AS LocalIP,
       CONVERT(int, CONNECTIONPROPERTY('local_tcp_port')) AS LocalPort,
       CONVERT(nvarchar(20), CONNECTIONPROPERTY('net_transport')) AS Transport,
       CONVERT(nvarchar(20), CONNECTIONPROPERTY('auth_scheme')) AS AuthScheme,
       DB_NAME() AS DatabaseName,
       ORIGINAL_LOGIN() AS OriginalLogin;
```

Bei einer FCI erwarte ich nach einem kontrollierten Failover eine Änderung von PhysicalNode und in dieser Topologie auch LocalIP. InstanceName bleibt der Name derselben virtuellen Instanz. Transport sollte TCP anzeigen. AuthScheme zeigt, ob die integrierte Authentifizierung tatsächlich Kerberos oder NTLM verwendet hat. Bei Bedarf prüfe ich die Verschlüsselung zusätzlich auf Clientseite oder anhand von encrypt_option in sys.dm_exec_connections mit entsprechenden Berechtigungen.

## 7. Labor: messen statt vermuten

In einer kontrollierten Testumgebung bereite ich eine einfache Probe mit dem tatsächlichen ODBC Driver 18 vor, nicht mit SqlClient. Ich verwende Windows PowerShell 5.1 und führe das Skript mit einer autorisierten Testidentität und geeigneter Prozessarchitektur auf einem Clientrechner aus. FCI- und Datenbanknamen sind Beispiele. Das Skript führt keinen Failover durch; es öffnet eine Verbindung und führt einen Lesezugriff aus. ConnectRetryCount=0 deaktiviert für diese Probe die Wiederherstellung inaktiver Verbindungen.

```powershell
# Save as Test-FciOdbc.ps1. Run once in a new Windows PowerShell process.
param(
    [ValidateSet('Yes','No')]
    [string]$MultiSubnetFailover = 'Yes'
)

$ErrorActionPreference = 'Stop'
$cs = 'Driver={ODBC Driver 18 for SQL Server};' +
      'Server=tcp:sql-fci.lab.example,1433;Database=MyDatabase;' +
      'Trusted_Connection=Yes;Encrypt=Yes;TrustServerCertificate=No;' +
      "MultiSubnetFailover=$MultiSubnetFailover;ConnectRetryCount=0;"

$cn = [System.Data.Odbc.OdbcConnection]::new($cs)
$clock = [Diagnostics.Stopwatch]::StartNew()
$startedUtc = [datetime]::UtcNow
$cmd = $null
$reader = $null
$stage = 'Open'

try {
    $cn.Open()
    $clock.Stop()
    $stage = 'Query'
    $cmd = $cn.CreateCommand()
    $cmd.CommandTimeout = 10
    $cmd.CommandText = @'
SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ComputerNamePhysicalNetBIOS')),
       CONVERT(nvarchar(48), CONNECTIONPROPERTY('local_net_address')),
       CONVERT(nvarchar(20), CONNECTIONPROPERTY('auth_scheme'));
'@
    $reader = $cmd.ExecuteReader()
    if (-not $reader.Read()) { throw 'No diagnostic row returned.' }

    [pscustomobject]@{
        StartedUtc = $startedUtc.ToString('o')
        MultiSubnetFailover = $MultiSubnetFailover
        OpenMs = $clock.ElapsedMilliseconds
        PhysicalNode = $reader.GetValue(0)
        LocalIP = $reader.GetValue(1)
        AuthScheme = $reader.GetValue(2)
        Result = 'PASS'
    }
}
catch {
    $clock.Stop()
    [pscustomobject]@{
        StartedUtc = $startedUtc.ToString('o')
        MultiSubnetFailover = $MultiSubnetFailover
        Stage = $stage
        OpenAttemptMs = $clock.ElapsedMilliseconds
        Result = 'FAIL'
        Error = $_.Exception.Message
    }
}
finally {
    if ($reader) { $reader.Dispose() }
    if ($cmd) { $cmd.Dispose() }
    $cn.Dispose()
}
```

Jeden Versuch starte ich in einem neuen Prozess, um keine Pool-Verbindungen aus dem vorherigen Versuch zu übernehmen. Zwei separate Ausführungen mit unverändertem Clusterzustand:

```powershell
powershell.exe -NoProfile -File .\Test-FciOdbc.ps1 -MultiSubnetFailover Yes
powershell.exe -NoProfile -File .\Test-FciOdbc.ps1 -MultiSubnetFailover No
```

Messplan:

1. Treiberversion, DNS-Ergebnisse, Rollenbesitzer und Zertifikatsgültigkeit erfassen. Bedingungen einschließlich Login-Timeout in beiden Varianten identisch halten.
2. Vor dem Failover mehrere Versuche mit Yes und No ausführen. StartedUtc, OpenMs, PhysicalNode, LocalIP, AuthScheme und auftretende Fehler protokollieren.
3. In einem genehmigten Laborfenster die FCI-Rolle nach dem üblichen Administratorverfahren zwischen Subnetzen verschieben. Von einem separaten Client wiederholte, zeitlich begrenzte Verbindungsversuche durchführen und den Beginn des Failovers, die Rollenbereitschaft und die erste erfolgreiche Verbindung notieren.
4. In beide Richtungen mit Yes und No wiederholen, einschließlich TNIR und DNS-Cache. Die Ergebnisverteilung und die Zeit bis zur Wiederverfügbarkeit der Anwendung vergleichen, nicht einzelne Zufallsmessungen.
5. Das tatsächliche Anwendungsverhalten separat testen, einschließlich Pool-Verbindungen, Transaktionen und Fehlerbehandlung.

OpenMs misst die Dauer von Open(), nicht die Failover-Dauer. FAIL enthält die Fehlerphase und die Dauer des Open()-Versuchs. Der Login-Timeout (ODBC SQL_ATTR_LOGIN_TIMEOUT) unterscheidet sich vom Abfrage-Timeout. Ohne reale Tests gehe ich nicht von konkreten Zahlen aus; das Skript ist ein Versuchsvorschlag, kein Bericht über gemessene Leistung.

## 8. Was bietet MultiSubnetFailover nicht?

Der Parameter erhält keine laufende Sitzung während eines FCI-Failovers und gewährleistet auch nicht die Wiederherstellung einer aktiven Transaktion. Nach dem Failover muss die Anwendung auf Verbindungsabbrüche und unklare Ergebnisse von Schreiboperationen vorbereitet sein (der Server hat die Transaktion möglicherweise bestätigt, die Antwort hat den Client jedoch nicht erreicht).

ConnectRetryCount und ConnectRetryInterval unterstützen die Wiederherstellung geeigneter inaktiver Verbindungen; sie ersetzen keine Wiederholung einer erstmaligen Verbindung. Auf Anwendungsebene wiederhole ich nur vorübergehende Fehler mit begrenzter Versuchszahl, Backoff und maximaler Wartezeit. Falsche Kennwörter oder Fehler bei der Zertifikatsprüfung werden nicht erneut versucht. Schreiboperationen müssen idempotent sein oder eine Prüfung des Ergebnisses vor einer Wiederholung ermöglichen. MultiSubnetFailover ersetzt weder DR-Tests noch die Planung von RTO und RPO.

## 9. Checkliste für DBA und Entwickler

- [ ] Geeigneter unterstützter Treiber und passende Anwendungsarchitektur.
- [ ] TCP zum FCI-VNN beziehungsweise AG-Listener mit dem tatsächlichen Port.
- [ ] MultiSubnetFailover=Yes in der aktiven Anwendungskonfiguration.
- [ ] Geprüfte DNS-, IP-, Routing-, Firewall- und WSFC-Abhängigkeiten.
- [ ] Korrektes TLS, vertrauenswürdiges Zertifikat und korrekte SPNs.
- [ ] Tests vor und nach dem Failover in beide Richtungen vom Anwendungsclient.
- [ ] Abgestimmte Timeouts, Wiederholungs- und Transaktionsstrategie der Anwendung.
- [ ] Gemessenes RTO aus Anwendersicht.

## Fazit

ODBC unterstützt MultiSubnetFailover. Bei SQL Server FCI sind der richtige virtuelle Name, ein aktueller Treiber, DNS und Zertifikate ebenso wichtig wie der Parameter selbst. Die Hochverfügbarkeit der Instanz bedeutet noch keine Hochverfügbarkeit der Anwendung.

**Aus Anwendersicht ist der Failover erst abgeschlossen, wenn die Anwendung ihren Vorgang wieder sicher ausführen kann.**

## Microsoft-Dokumentation

- [ODBC Driver – high availability and disaster recovery](https://learn.microsoft.com/en-gb/sql/connect/odbc/odbc-driver-support-for-high-availability-disaster-recovery?view=sql-server-ver17)
- [SQL Server multi-subnet clustering](https://learn.microsoft.com/en-us/sql/sql-server/failover-clusters/windows/sql-server-multi-subnet-clustering-sql-server)
- [Driver and client connectivity support for availability groups](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/always-on-client-connectivity-sql-server?view=sql-server-ver16)
- [Configure ODBC connections to Microsoft SQL](https://learn.microsoft.com/en-gb/sql/connect/odbc/configure-connections?view=sql-server-ver17)
- [DSN and connection string keywords and attributes](https://learn.microsoft.com/en-us/sql/connect/odbc/dsn-connection-string-attribute)
- [Transparent Network IP Resolution](https://learn.microsoft.com/en-us/sql/connect/odbc/using-transparent-network-ip-resolution)
- [SQL Server Native Client – high availability and disaster recovery](https://learn.microsoft.com/en-us/sql/relational-databases/native-client/features/sql-server-native-client-support-for-high-availability-disaster-recovery)
- [ODBC Driver major version differences](https://learn.microsoft.com/en-us/sql/connect/odbc/major-version-differences)
