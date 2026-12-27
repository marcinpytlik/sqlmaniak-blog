---
title: "ODBC and MultiSubnetFailover – will the application survive a SQL Server FCI failover?"
date: 2026-12-27T20:31:00+01:00
draft: true
translationKey: "odbc-multisubnetfailover-sql-server"
slug: "odbc-multisubnetfailover-sql-server"
description: "Configure Microsoft ODBC Driver 18 for multi-subnet SQL Server FCI and AG, verify DNS and TLS, and measure application reconnection after failover."
categories: ["SQL Server"]
tags: ["SQL Server 2022","ODBC","FCI","WSFC","MultiSubnetFailover","High availability","DBA"]
---

## The cluster failed over successfully. What about the application?

Imagine a SQL Server 2022 FCI running on two nodes in two different subnets. The SQL Server role moves to the second node. The cluster is online and SQL Server is running. Nevertheless, for a while the application cannot connect.

Does the ODBC driver support the MultiSubnetFailover parameter?

**Yes.** For Microsoft ODBC Driver for SQL Server, the correct syntax is `MultiSubnetFailover=Yes`. This article focuses on conventional FCI and AG deployments on Windows Server, with examples from a Windows lab client. The mechanism is not restricted to Windows clients: current ODBC drivers also support it on Linux and macOS, subject to platform requirements.

## 1. FCI is not AG, and a virtual name is not a node name

| Architecture | Connection endpoint | What changes after failover? |
|---|---|---|
| SQL Server FCI | Instance virtual network name (VNN) | Role owner, active IP and physical node |
| Always On AG | Availability group listener name | Primary replica and listener's active IP |

In FCI, the SQL Server instance fails over and the application continues to use its VNN. In AG, database roles move between replicas and the application uses the listener. Neither topology calls for pinning clients to a physical node or a single IP. See also [AG or FCI](/en/posts/ag-vs-fci-sql-server/).

Example FCI topology with fictional addresses from documentation ranges:

| Resource | Subnet A | Subnet B |
|---|---|---|
| Node | NODE01 | NODE02 |
| Virtual instance IP | 192.0.2.10 | 198.51.100.10 |
| VNN (both locations) | sql-fci.lab.example | sql-fci.lab.example |

A standard multi-subnet FCI network name resource has an OR dependency on its IP address resources; a valid active IP at the owner location is sufficient. A cluster with two network interfaces is not automatically a multi-subnet FCI.

## 2. DNS and connection attempt order

With `RegisterAllProvidersIP=1` (the default for a multi-subnet FCI), the virtual name registers inactive IP addresses in DNS as well. A client can receive both addresses regardless of which node owns the role. This is intentional.

A legacy library may try addresses sequentially. If the first one is unreachable, the client spends time waiting. Newer drivers may use TNIR (TransparentNetworkIPResolution), trying the first address before attempting the resolved addresses in parallel. Therefore, do not assume that `MultiSubnetFailover=No` always means strictly sequential attempts.

With `MultiSubnetFailover=Yes`, the driver tries resolved TCP addresses in parallel and retries TCP connection attempts more aggressively. TNIR does not change the connection sequence in this configuration. Single-subnet clusters can benefit as well. I use the parameter for FCI or an AG listener rather than as a default optimization for every standalone instance.

With `RegisterAllProvidersIP=0`, only the active address is registered. DNS update latency and the client cache (including HostRecordTTL) may affect recovery time. MultiSubnetFailover does not magically refresh DNS or repair broken routing. Changes to WSFC parameters require an assessment of all clients and an approved plan; I do not change them simply because one old client is slow.

## 3. Which ODBC driver?

| Driver | MultiSubnetFailover | Recommendation |
|---|---|---|
| Microsoft ODBC Driver 18 for SQL Server | Yes | Preferred for new deployments |
| Microsoft ODBC Driver 17 for SQL Server | Yes | Possible for existing deployments; check version and support |
| Microsoft ODBC Driver 13.1 for SQL Server | Yes | Historical, not for new deployments |
| ODBC Driver 13.0 and older | Depends on version and platform | Do not assume support; Microsoft's table lists 13.1+ |
| SQL Server Native Client 11.0 ODBC | Yes | Legacy, not recommended for new applications |
| Legacy built-in driver named SQL Server | Do not assume support | Migrate to a current Microsoft driver |

Do not confuse SQL Server Native Client **ODBC** with its OLE DB counterpart. They have different interfaces and capabilities. Equally important: installing a newer driver does not automatically make an old DSN use it.

## 4. ODBC Driver 18 connection string

Windows Authentication in this example uses the identity of the application process. Replace the FCI name, port and database with actual values. The connection string is a single line.

```ini
Driver={ODBC Driver 18 for SQL Server};Server=tcp:sql-fci.lab.example,1433;Database=MyDatabase;Trusted_Connection=Yes;Encrypt=Yes;TrustServerCertificate=No;MultiSubnetFailover=Yes;
```

Key parts:

- `Server=tcp:...` selects TCP and points to the FCI's VNN or AG listener.
- The explicit port avoids dependence on SQL Browser port discovery. 1433 is an example.
- `MultiSubnetFailover=Yes` enables the multi-address connection strategy. I do not combine this setting with `Failover_Partner` (database mirroring).
- `Trusted_Connection=Yes` selects integrated authentication. SQL Authentication requires credentials supplied through a secure mechanism.
- `Encrypt=Yes;TrustServerCertificate=No` selects encryption and normal certificate validation. Driver 18 requires encryption by default; upgrading from Driver 17 may expose certificate problems that were previously hidden.

In FCI, the server certificate must be configured correctly on each possible owner node and match the virtual name used for the connection. The client must trust its chain. I do not resolve certificate errors by enabling TrustServerCertificate=Yes in production. For SQL Server 2022 and later, consider Encrypt=Strict (TDS 8.0) if the entire connection path supports it.

For Kerberos, I verify the MSSQLSvc SPN associated with the correct SQL Server service identity, VNN/listener FQDN and port. MultiSubnetFailover neither changes authentication nor fixes incorrect SPNs. In AG, routing reads to secondary replicas requires separate read-only routing configuration and ApplicationIntent=ReadOnly.

## 5. Client-side diagnosis

On the application host I check installed drivers, architecture and DSNs.

```powershell
Get-OdbcDriver |
    Where-Object Name -match 'SQL Server' |
    Select-Object Name, Platform |
    Format-Table -AutoSize

[Environment]::Is64BitProcess

Get-OdbcDsn | Select-Object Name, DriverName, DsnType, Platform
```

The application's 32-bit or 64-bit architecture must match the driver and DSN. PowerShell reports the current process architecture, not that of an arbitrary application service; verify the latter separately. On Windows, the corresponding ODBC Data Source Administrator is `System32\odbcad32.exe` for 64 bit and `SysWOW64\odbcad32.exe` for 32 bit. Check the actual connection string or DSN used by the application without disclosing secrets.

Next I check DNS and the reachability of each returned IPv4 address on the correct port:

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

An inactive IP address not responding at a given moment may be perfectly normal. Test-NetConnection checks TCP, not SQL authentication or TLS. In an IPv6 environment, check AAAA records and corresponding ports as well.

On the cluster side, I inspect the FCI role resources and settings for **its** Network Name resource, not the administrative name of the entire WSFC. These commands are read-only; run them from an authorized management host with the FailoverClusters module.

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

I do not change RegisterAllProvidersIP or HostRecordTTL during this diagnosis.

## 6. Where did I actually connect?

From a newly established application session, run:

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

For an FCI, after a controlled failover I expect PhysicalNode and, in this topology, LocalIP to change. InstanceName remains the name of the same virtual instance. Transport should show TCP. AuthScheme indicates whether integrated authentication actually selected Kerberos or NTLM. If needed, verify encryption on the client or via encrypt_option in sys.dm_exec_connections with appropriate permissions.

## 7. Lab: measure instead of assuming

In a controlled test environment I prepare a simple probe using real ODBC Driver 18, not SqlClient. Use Windows PowerShell 5.1 and run the script as an authorized test identity with the appropriate process architecture on the client host. The FCI and database names are examples. The script does not perform failover; it opens one connection and runs a read. ConnectRetryCount=0 disables idle connection recovery for this probe.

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

Run each attempt in a new process to avoid inheriting pooled connections from the preceding probe. Here are two independent runs with the cluster in the same state:

```powershell
powershell.exe -NoProfile -File .\Test-FciOdbc.ps1 -MultiSubnetFailover Yes
powershell.exe -NoProfile -File .\Test-FciOdbc.ps1 -MultiSubnetFailover No
```

Measurement plan:

1. Record driver version, DNS results, role owner and certificate validity. Keep conditions, including login timeout, identical between variants.
2. Before failover, run several Yes and No probes. Record StartedUtc, OpenMs, PhysicalNode, LocalIP, AuthScheme and any errors.
3. In an approved lab window, move the FCI role between subnets using the administrator's standard procedure. From a separate client make repeated, bounded connection attempts, noting the start of failover, role readiness and first successful connection.
4. Repeat in both directions with Yes and No, accounting for TNIR and DNS caching. Compare the result distribution and time until application recovery, not isolated random measurements.
5. Separately test the actual application's behavior, including pooled connections, transactions and error handling.

OpenMs measures the Open() call, not failover duration. FAIL contains the error stage and Open() attempt time. The login timeout (ODBC SQL_ATTR_LOGIN_TIMEOUT) is different from the query timeout. I do not assume numerical results without actual testing; the script is a proposed experiment, not a report of measured performance.

## 8. What does MultiSubnetFailover not provide?

It does not preserve an ongoing session during FCI failover or guarantee recovery of an active transaction. After failover, applications must handle a broken connection and an ambiguous write outcome (the server may have committed the transaction but the response never reached the client).

ConnectRetryCount and ConnectRetryInterval help recover eligible idle connections; they do not retry an initial connection. At application level, retry only transient errors, with a bounded attempt count, backoff and maximum wait. Do not retry incorrect passwords or certificate validation failures. Writes must be idempotent or have a means of verifying their outcome before retrying. MultiSubnetFailover is no replacement for DR tests or RTO and RPO planning.

## 9. DBA and developer checklist

- [ ] Correct supported driver and matching application architecture.
- [ ] TCP to the FCI VNN / AG listener using the actual port.
- [ ] MultiSubnetFailover=Yes in the application's active configuration.
- [ ] Verified DNS, IP, routing, firewall and WSFC dependencies.
- [ ] Correct TLS, trusted certificate and correct SPNs.
- [ ] Pre/post-failover testing in both directions from the application client.
- [ ] Agreed timeout, retry and transaction behavior in the application.
- [ ] Measured RTO from the user's perspective.

## Conclusion

ODBC supports MultiSubnetFailover. In SQL Server FCI, the correct virtual name, current driver, DNS and certificate matter just as much as the parameter itself. High availability of the instance is not yet high availability of the application.

**From the user's perspective, failover ends when the application can safely perform its operation again.**

## Microsoft documentation

- [ODBC Driver – high availability and disaster recovery](https://learn.microsoft.com/en-gb/sql/connect/odbc/odbc-driver-support-for-high-availability-disaster-recovery?view=sql-server-ver17)
- [SQL Server multi-subnet clustering](https://learn.microsoft.com/en-us/sql/sql-server/failover-clusters/windows/sql-server-multi-subnet-clustering-sql-server)
- [Driver and client connectivity support for availability groups](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/always-on-client-connectivity-sql-server?view=sql-server-ver16)
- [Configure ODBC connections to Microsoft SQL](https://learn.microsoft.com/en-gb/sql/connect/odbc/configure-connections?view=sql-server-ver17)
- [DSN and connection string keywords and attributes](https://learn.microsoft.com/en-us/sql/connect/odbc/dsn-connection-string-attribute)
- [Transparent Network IP Resolution](https://learn.microsoft.com/en-us/sql/connect/odbc/using-transparent-network-ip-resolution)
- [SQL Server Native Client – high availability and disaster recovery](https://learn.microsoft.com/en-us/sql/relational-databases/native-client/features/sql-server-native-client-support-for-high-availability-disaster-recovery)
- [ODBC Driver major version differences](https://learn.microsoft.com/en-us/sql/connect/odbc/major-version-differences)
