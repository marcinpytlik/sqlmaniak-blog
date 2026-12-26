---
title: "Inside Kerberos #6 — Fehlerdiagnose ohne Rätselraten"
date: 2027-01-09T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-troubleshooting"
description: "Inside Kerberos #6 — Fehlerdiagnose ohne Rätselraten"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Diagnose nach Schichten

Trenne DNS/TCP/TLS, SPN, Authentifizierung, Delegierung, Linked-Server-Zuordnungen und SQL-Autorisierung. Ein erfolgreicher erster Hop beweist keinen erfolgreichen zweiten Hop.

![Diagnoseablauf](/images/inside-kerberos/06-diagnostics.svg)

| Beobachtung | Nächster Schritt |
|---|---|
| NTLM auf A | Angeforderten Namen, SPN, Cache und Aushandlung prüfen |
| Cannot generate SSPI context | DNS, SPN, Konto und KDC prüfen |
| KRB_AP_ERR_MODIFIED | SPN-Besitzer und Schlüsselabweichung prüfen |
| ANONYMOUS LOGON auf B | Delegierung und Zuordnungen prüfen |
| Fehler 18456 | State, Beschreibung im Error Log und effektive Rechte prüfen |
| Zertifikatsfehler | TLS-Vertrauen prüfen, nicht SPN |

Test-NetConnection bestätigt nur TCP-Erreichbarkeit. setspn -Q prüft die Registrierung, nicht die Entschlüsselbarkeit des Tickets. klist get bestätigt die Ausstellung, nicht die Annahme. ORIGINAL_LOGIN auf B identifiziert den Remotebenutzer, belegt aber nicht allein das Authentifizierungsprotokoll. Erfasse Zeitpunkte, genaue Fehler und Nachweise, bevor jeweils eine Variable geändert wird.

## FCI- und AG-Diagnose

Verwende bei FCI den virtuellen Instanznamen, bei Verfügbarkeitsgruppen den Listenernamen. In diesem Zusatzbeispiel nutzen beide Replikate `FIRMA\gMSA_SQLAG$`. Prüfe Listener-SPN und DNS; eine inaktive IP in einem anderen Subnetz ist nicht automatisch ein Ausfall. MultiSubnetFailover optimiert den TCP-Verbindungsaufbau, nicht die Delegierung. Prüfe auf einem Clusterknoten die tatsächliche Netzwerknamensressource und ihre Parameter; ändere sie bei der Diagnose nicht ohne Auswirkungsanalyse.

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

Ein Ressourcenname kann beispielsweise AG_Sales_AGLISTENER lauten; übernimm den tatsächlichen Name-Wert aus der Clusterliste. Vergleiche neue physische Verbindungen vor und nach einem kontrollierten Labor-Failover; erwartet werden eine andere Instanz, dasselbe Login und KERBEROS. Prüfe bei Linked Servern MSOLEDBSQL-Einstellungen unabhängig von den Clienteinstellungen. Ermittle die tatsächliche Ausführungsidentität von SSIS-Paketen, nicht nur den Jobbesitzer. Korreliere DC-Auditereignisse 4768/4769/4771 mit SQL Error Log und DMVs. Cache und Pooling beeinflussen die Anzahl der Anfragen. Produktions-Dienstcaches niemals unbedacht leeren. Siehe [AG-Konnektivität](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/listeners-client-connectivity-application-failover).



[Vollständige Laboranleitung und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Nur erwartete Ergebnisse; Laborausführung steht aus.
