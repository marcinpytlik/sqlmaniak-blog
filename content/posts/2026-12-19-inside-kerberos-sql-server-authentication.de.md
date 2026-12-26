---
title: "Inside Kerberos #3 — Von Connect in SSMS zum SQL-Server-Dienstticket"
date: 2026-12-19T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-sql-server-authentication"
description: "Inside Kerberos #3 — Von Connect in SSMS zum SQL-Server-Dienstticket"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Ein Dienstprinzipal ist keine Netzwerkroute

Die Windows-Authentifizierung verbindet sich mit tcp:SQLA.firma.pl,1313. DNS löst die Adresse auf; der Service Principal Name (SPN) identifiziert den Dienst, typischerweise MSSQLSvc/SQLA.firma.pl:1313. SSPI (Security Support Provider Interface) kann ein vorhandenes Ticket wiederverwenden. Andernfalls sendet der Client TGS-REQ mit TGT, Authenticator und SPN. Das KDC verschlüsselt das Ticket für das AD-Konto, dem der SPN gehört, und liefert einen geschützten Sitzungsschlüssel. Windows auf SQL A kann das Ticket mit dem Dienstkontoschlüssel entschlüsseln und den AP-REQ-Authenticator prüfen. Ein berechtigter Host ruft verwaltete gMSA-Anmeldedaten ab; das Benutzerpasswort wird nicht benötigt.

![Ablauf des Diensttickets](/images/inside-kerberos/03-service-ticket.svg)

Ein doppelter oder falsch zugeordneter SPN kann den Austausch scheitern lassen; fehlende SPNs können zu NTLM oder einem Verbindungsfehler führen. Eine erfolgreiche Ticketanforderung belegt noch keine erfolgreiche SQL-Authentifizierung.

## FCI und Always On-Verfügbarkeitsgruppen

Bei einer Failover Cluster Instance (FCI) gilt der virtuelle Instanzname. Bei einer Verfügbarkeitsgruppe (Availability Group, AG) gelten Listenername und TCP-Port. Microsoft empfiehlt für Kerberos über den Listener dasselbe SQL-Dienstkonto auf allen Replikaten. Dieses Zusatzbeispiel verwendet `FIRMA\gMSA_SQLAG$`, getrennt vom A/B-Labor mit zwei Konten.

![AG-Listener](/images/inside-kerberos/03-ag-listener.svg)

```powershell
setspn -Q MSSQLSvc/AGLISTENER.firma.pl:1313
# Erst nach Prüfung des Besitzers und möglicher Konflikte:
setspn -S MSSQLSvc/AGLISTENER.firma.pl:1313 'FIRMA\gMSA_SQLAG$'
```

Der Listener-SPN gehört zum SQL-Dienstkonto, nicht zum Computerobjekt des Listeners. Client-SPNs des Listeners sind von den SPNs der Replikatendpunkte zu unterscheiden.

## MultiSubnetFailover

Bei RegisterAllProvidersIP=1 kann DNS mehrere Listener-IP-Adressen einschließlich inaktiver Adressen liefern. Ein unterstützter Treiber mit MultiSubnetFailover=True versucht TCP-Verbindungen parallel; ohne diese Option hängt das Verhalten vom Treiber ab, unter anderem von Transparent Network IP Resolution (TNIR). Bei RegisterAllProvidersIP=0 veröffentlicht DNS die aktive IP-Adresse; Aktualisierung und Cache (HostRecordTTL) beeinflussen die Wiederverbindung. Die Option ändert keine DNS-Einträge, gewährt keine Delegierung, erzwingt kein Kerberos und ändert den erwarteten SPN nicht.

![TCP-Verbindungsversuche und unveränderter SPN](/images/inside-kerberos/03-multisubnet.svg)

```text
Server=tcp:AGLISTENER.firma.pl,1313;Database=KerberosLab;Integrated Security=True;Encrypt=True;TrustServerCertificate=False;MultiSubnetFailover=True;
```

Nach einem Failover ist eine neue Verbindung erforderlich; ein gültiger SPN stellt keine unterbrochene Transaktion wieder her. Unterstützte Treiber profitieren von dieser Option auch bei Single-Subnet-Listenern und FCI.

## Labor

```powershell
setspn -Q MSSQLSvc/SQLA.firma.pl:1313
klist get MSSQLSvc/SQLA.firma.pl:1313
Test-NetConnection SQLA.firma.pl -Port 1313
```
```sql
SELECT ORIGINAL_LOGIN(), auth_scheme, net_transport, local_tcp_port
FROM sys.dm_exec_connections WHERE session_id=@@SPID;
```

Erwartet werden KERBEROS, TCP und Port 1313 in einer neuen Remotesitzung. DMV-Zugriff kann Berechtigungen erfordern. Port 88 dient Kerberos; TCP 135 ist kein notwendiger Schritt einer normalen SQL-TCP-Verbindung. TLS schützt TDS separat. Siehe [Microsoft SPN-Dokumentation](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/register-a-service-principal-name-for-kerberos-connections) und [AG-Listener-Konnektivität](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/listeners-client-connectivity-application-failover).

[Nächste Folge](/de/posts/2026-12-26-inside-kerberos-sql-server-authorization/)

[Vollständige Laboranleitung und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Expected results only; lab execution pending.

[RFC 4120](https://www.rfc-editor.org/rfc/rfc4120) · [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962)
