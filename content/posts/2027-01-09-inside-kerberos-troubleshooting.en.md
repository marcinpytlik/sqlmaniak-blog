---
title: "Inside Kerberos #6 — Troubleshooting without guesswork"
date: 2027-01-09T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-troubleshooting"
description: "Inside Kerberos #6 — Troubleshooting without guesswork"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Diagnose in layers

Separate DNS/TCP/TLS, SPN, authentication, delegation, linked server mappings and SQL authorization. A successful first hop does not prove a successful second hop.

![Diagnostic sequence](/images/inside-kerberos/06-diagnostics.svg)

| Observation | Next step |
|---|---|
| NTLM on A | Check requested name, SPN, cache and negotiation |
| Cannot generate SSPI context | Check DNS, SPN, account and KDC |
| KRB_AP_ERR_MODIFIED | Check SPN owner and key mismatch |
| ANONYMOUS LOGON on B | Check delegation and mappings |
| Error 18456 | Check State, description in Error Log and effective permissions |
| Certificate error | Check TLS trust, not SPN |

Test-NetConnection proves TCP reachability only. setspn -Q checks registration, not whether the service can decrypt a ticket. klist get proves ticket issuance, not acceptance. ORIGINAL_LOGIN on B identifies the remote user but does not independently establish the authentication protocol. Capture timestamps, exact errors and evidence before changing one variable at a time.

## FCI and AG diagnostics

Use the virtual instance name for FCI and the listener name for availability groups. In this additional example both replicas use `FIRMA\gMSA_SQLAG$`. Verify the listener SPN and DNS; an inactive IP in another subnet is not automatically a failure. MultiSubnetFailover optimizes TCP connection establishment, not delegation. On a cluster node inspect the actual network name resource and its parameters; do not change them during troubleshooting without impact analysis.

```powershell
Resolve-DnsName AGLISTENER.firma.pl -Type A
setspn -Q MSSQLSvc/AGLISTENER.firma.pl:1313
klist get MSSQLSvc/AGLISTENER.firma.pl:1313
Resolve-DnsName AGLISTENER.firma.pl -Type A |
    Where-Object IPAddress |
    ForEach-Object { Test-NetConnection -ComputerName $_.IPAddress -Port 1313 }
Get-ClusterResource | Where-Object ResourceType -eq 'Network Name' |
    Select-Object Name, OwnerGroup, State
Get-ClusterResource -Name '<actual resource name>' |
    Get-ClusterParameter |
    Where-Object Name -in 'RegisterAllProvidersIP','HostRecordTTL'
```
```sql
SELECT SERVERPROPERTY('ServerName') AS InstanceName,
       ORIGINAL_LOGIN() AS LoginName,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort,
       CONNECTIONPROPERTY('local_net_address') AS LocalAddress;
```

A resource name may resemble AG_Sales_AGLISTENER; copy the actual Name from the cluster list. Compare new physical connections before and after a controlled lab failover; expect changed instance, same login and KERBEROS. For linked servers check MSOLEDBSQL provider settings independently of client settings. Check the actual execution identity of SSIS packages, not just job ownership. Correlate DC audit events 4768/4769/4771 with SQL Error Log and DMVs. Cache and pooling affect request counts. Never purge production service caches casually. See [AG connectivity](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/listeners-client-connectivity-application-failover).



[Full lab guide and scripts](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Expected results only; lab execution pending.
