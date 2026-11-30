---
title: "Inside Kerberos #9 — Jenseits von Kerberos: NTLM, Entra ID und Token"
date: 2027-01-30T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-beyond-kerberos"
description: "Inside Kerberos #9 — Jenseits von Kerberos: NTLM, Entra ID und Token"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "NTLM", "Microsoft Entra ID", "SQL Server 2022", "SqlClient"]
---

## 1. Vier Authentifizierungsmodelle

Wir bleiben bei FIRMA.PL, dem Benutzer FIRMA\marcin und SQLB.firma.pl:1313. Kerberos und NTLM sind Windows-Authentifizierungsmechanismen; SQL-Authentifizierung prüft Login und Passwort in der Datenbank-Engine; Microsoft Entra ID verwendet ein Zugriffstoken. Es sind keine vier Kerberos-Varianten. Grundlage sind SQL Server 2022 und Microsoft.Data.SqlClient; Azure-SQL-Beispiele sind ausdrücklich gekennzeichnet. Authentifizierung gewährt keine Datenberechtigungen.

![Vier Modelle](/images/inside-kerberos/09-auth-models-de.svg)

## 2. NTLMv2 — Challenge-Response

NTLM (NT LAN Manager) verwendet weder TGT noch SPN zur Ticketausstellung. Vereinfacht sendet der Client NEGOTIATE_MESSAGE, der Server antwortet mit CHALLENGE_MESSAGE und einer zufälligen Challenge, der Client liefert AUTHENTICATE_MESSAGE mit einer kryptografischen Antwort aus passwortabgeleitetem Material, Challenge und zusätzlichen NTLMv2-Daten. Das Passwort wird nicht im Klartext übertragen. Bei Domänenkonten validiert der Server die Antwort normalerweise per Netlogon mit einem Domänencontroller; bei lokalen Konten ist die lokale Kontendatenbank möglich. AD kann also weiterhin beteiligt sein. Sitzungsschlüssel schützen Nachrichten gemäß ausgehandelten Optionen; NTLM ersetzt TLS nicht.

![NTLM Challenge-Response](/images/inside-kerberos/09-ntlm-de.svg)

NTLMv2 bietet keine mit Kerberos vergleichbaren Garantien gegenseitiger Authentifizierung. Relay-Risiken und schwache Konfigurationen erfordern NTLM-Einschränkungen, Audit, Kanalschutz und geeignete Richtlinien. NTLMv1 nicht aktivieren und Richtlinien für den Test nicht abschwächen.

## 3. Negotiate und Double Hop

Windows SSPI (Security Support Provider Interface) bietet Negotiate zur Auswahl von Kerberos oder NTLM. Kerberos wird bevorzugt, wenn das passende Ticket beschafft werden kann. Falsche SPNs, IP-Adressen oder fehlendes Vertrauen können abhängig von Client und Richtlinie zu NTLM oder einem Fehler führen. Nicht jeder Kerberos-Fehler führt zum Fallback. Teste von einem anderen Computer über TCP und FQDN; leite aus lokalen Verbindungen kein Remoteverhalten ab.

NTLM kann Benutzeranmeldedaten beim klassischen Double Hop nicht an einen zweiten Server weitergeben. Die Anwendung kann sich mit dem eigenen Konto verbinden; das ist keine Delegierung. Unterstützte Protocol Transition (Folge 8) kann einen Nicht-Kerberos-Ersthop in einen Kerberos-Zweithop überführen, benötigt aber separate Implementierung und Vertrauen. Trusted_Connection=True allein löst das Problem nicht.

```powershell
Resolve-DnsName SQLB.firma.pl
Test-NetConnection SQLB.firma.pl -Port 1313
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
klist
```

Diese Befehle ändern keine Konfiguration; klist zeigt den Cache der aktuellen Anmeldesitzung, nicht alle Dienstsitzungen.

## 4. Active Directory und Microsoft Entra ID

AD DS bietet unter anderem Kerberos, NTLM, LDAP, Domänencomputerkonten und Windows-Richtlinien. Microsoft Entra ID ist ein Identitätsdienst, der unter anderem OAuth 2.0 und OpenID Connect verwendet. Identitätssynchronisierung macht daraus kein einheitliches Protokoll. Ein ID-Token zur Anwendungsanmeldung ist kein SQL-Zugriffstoken. Das Zugriffstoken muss für die richtige Ressource bestimmt sein. Windows-Authentifizierung für SQL und Active Directory Integrated in SqlClient sind keine Synonyme: Letzteres beschafft ein Entra-Token in einer unterstützten Umgebung.

## 5. Zugriffstoken und Vertrauensgrenzen

Eine Anwendung erhält über einen geeigneten OAuth-Flow ein Token von Entra ID. Zugriffstoken sind häufig signierte JWTs, Clients sollten sie aber als opake Geheimnisse behandeln. Sie sind weder Passwort noch TGS-Ticket. Die Ressource prüft Signatur, Aussteller, Zielgruppe, Gültigkeit und erforderliche Identitätsinformationen; anschließend ordnet SQL die Identität einem Prinzipal zu und prüft Berechtigungen. JWT-Decodierung ist keine Signaturvalidierung. Token niemals protokollieren oder an Online-Decoder senden. TLS mit Zertifikatsprüfung ist erforderlich.

![Tokenfluss](/images/inside-kerberos/09-entra-token-de.svg)

Ein delegiertes Token kann einen Benutzer repräsentieren; eine Anwendung kann auch ein Token ihrer eigenen Identität erhalten. Ein Token für die Anwendungs-API ist nicht automatisch ein SQL-Token. Unterstützte OAuth-On-Behalf-Of-Szenarien erfordern einen Tokenaustausch für die richtige Ressource und passende Berechtigungen; das ist keine KCD.

## 6. Service Principal und Managed Identity

Ein Service Principal repräsentiert eine Anwendung in einem bestimmten Entra-Tenant. Application (Client) ID, Tenant ID und Object ID sind unterschiedliche Kennungen. Je nach Flow sind Secret, Zertifikat oder Identitätsföderation möglich. Der Verbindungsmodus Active Directory Service Principal nutzt Client-ID und Secret; Zertifikate erfordern eine geeignete externe Tokenbeschaffung.

Managed Identity ist eine von Azure verwaltete Identität einer unterstützten Ressource, auf der die Anwendung läuft. System-assigned ist an deren Lebenszyklus gebunden; user-assigned ist eine separate Ressource. Die Anwendung erhält Token ohne eigene Passwortverwaltung. Das gewährt keine automatischen SQL-Rechte und macht Managed Identity nicht auf beliebigen lokalen Servern verfügbar. Clientidentität und die Identität, mit der SQL Server selbst mit Entra kommuniziert, haben getrennte Rollen.

## 7. SQL Server 2022 gegenüber Azure SQL

SQL Server 2022 führt Entra-Authentifizierung auf Windows und Linux in unterstützten Konfigurationen ein. Azure Arc bietet einen Konfigurationspfad mit App-Registrierung; die Dokumentation beschreibt auch Windows-SQL-Server ohne Arc. Azure-VMs haben einen eigenen Konfigurationspfad. Installation von SQL Server 2022, Domänenbeitritt oder Kontensynchronisierung genügen nicht. Voraussetzungen umfassen Tenant-Konfiguration, Entra-Administrator, vertrauenswürdiges TLS sowie geeignete Konnektivität und Verzeichnisdienste. Laut Arc-Dokumentation ist die serverseitige Managed-Identity-Konfiguration für Entra-Authentifizierung auf SQL Server 2025 unter Windows beschränkt; sie ist von einer Managed Identity des Clients zur Tokenbeschaffung zu unterscheiden. Prüfe vor dem Einsatz die aktuellen Anforderungen der jeweiligen Plattform.

Für Azure SQL Database kann ein Administrator in der passenden Datenbank einen Entra-Benutzer erstellen (Beispiel setzt konfigurierten Administrator und eindeutige Identität voraus):

```sql
CREATE USER [AppIdentity] FROM EXTERNAL PROVIDER;
GRANT SELECT ON OBJECT::dbo.Probe TO [AppIdentity];
```

SQL Server 2022 hat eigene Regeln für externe Logins und Benutzer; verwende die Dokumentation dieser Version, statt Azure-SQL-Skripte automatisch auf lokale Instanzen zu übertragen. Kein db_owner für einen Lesetest vergeben.

## 8. SqlClient — Verbindungszeichenfolgen und Token

Die folgenden zwei Beispiele betreffen Azure SQL Database und setzen vorherige Berechtigung der Identität voraus. Das erste wählt eine system-assigned Managed Identity auf einem unterstützten Host. Für user-assigned ergänze bei modernem SqlClient User ID mit der Client-ID. Das zweite nutzt einen Service Principal; beziehe das Secret aus einem sicheren Speicher, nicht aus dem Repository.

```text
Server=tcp:example.database.windows.net,1433;Database=KerberosLab;
Authentication=Active Directory Managed Identity;
Encrypt=True;TrustServerCertificate=False;
```

```text
Server=tcp:example.database.windows.net,1433;Database=KerberosLab;
Authentication=Active Directory Service Principal;
User ID=<client-id>;Password=<secret>;
Encrypt=True;TrustServerCertificate=False;
```

Ab Microsoft.Data.SqlClient 7.0 benötigen treiberseitige Entra-Modi das passende Paket Microsoft.Data.SqlClient.Extensions.Azure. In 6.1 sind die Mechanismen im Treiber enthalten. Das nächste Beispiel nutzt ein explizites Token über Azure.Identity und SqlClient (Azure SQL Database, system-assigned Managed Identity). AccessToken nicht mit Authentication, Integrated Security, User ID oder Password kombinieren. Token niemals protokollieren.

```csharp
using Azure.Core;
using Azure.Identity;
using Microsoft.Data.SqlClient;

var credential = new ManagedIdentityCredential();
var token = await credential.GetTokenAsync(
    new TokenRequestContext(new[] { "https://database.windows.net/.default" }));
await using var connection = new SqlConnection(
    "Server=tcp:example.database.windows.net,1433;Database=KerberosLab;" +
    "Encrypt=True;TrustServerCertificate=False;Pooling=False;");
connection.AccessToken = token.Token;
await connection.OpenAsync();
```

Dies ist ein illustrativer Ausschnitt; Pooling=False dient nur einem isolierten Test. In Produktion bevorzugt Treiberauthentifizierung oder stabiles AccessTokenCallback (seit 5.2) verwenden. Sowohl rohes AccessToken als auch Callback sind Bestandteile des Poolschlüssels; wechselnde Token oder neue Callbacks können Pools fragmentieren. Ein Callback muss für denselben Poolschlüssel Token derselben Identität liefern. Verwalte Tokenlaufzeiten; nicht jedes Open erzeugt eine physische Verbindung.

## 9. DBA-Diagnose

Führe die Abfrage in der tatsächlichen Clientsitzung aus. auth_scheme ist ein Messergebnis: typische Werte sind KERBEROS, NTLM und SQL; bei föderierter Authentifizierung findet sich abhängig von der Plattform FEDAUTH. Erwartete Werte niemals als Testergebnisse dokumentieren.

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport;
```

```sql
SELECT s.session_id, s.original_login_name, s.program_name,
       c.auth_scheme, c.encrypt_option, c.client_net_address
FROM sys.dm_exec_sessions AS s
JOIN sys.dm_exec_connections AS c ON c.session_id = s.session_id
WHERE s.is_user_process = 1;
```

Der zweite Bericht benötigt passende Diagnoseberechtigungen, etwa VIEW SERVER PERFORMANCE STATE bei SQL Server 2022. Azure SQL hat andere Sichtbarkeitsregeln. Prüfe bei Kerberos SPNs, Cache und DC-Ereignis 4769; bei NTLM passende Anmelde- und Anmeldedatenvalidierungsereignisse (z. B. 4776) bei aktiviertem Audit; bei Entra Anmeldeprotokolle des jeweiligen Prinzipaltyps sowie Tenant-, Ressourcen- und SQL-Berechtigungskonfiguration. Geheimnisse niemals protokollieren. HOST_NAME und APP_NAME sind Clientangaben, keine Identitätsnachweise.

## 10. Matrix und Labor

| Modell | Clientnachweis | SQL-Identität | KCD |
|---|---|---|---|
| Kerberos | Service Ticket | Windows-Konto | Nur bei geeigneter Delegierung |
| NTLMv2 | Challenge-Response | Windows-Konto | Nicht in NTLM selbst |
| SQL-Authentifizierung | Login und Passwort | SQL-Login | Nein |
| Entra — Benutzer | Zugriffstoken | Entra-Benutzerprinzipal | Nein |
| Entra — Service Principal / Managed Identity | Zugriffstoken | Anwendungsprinzipal | Nein |

Prüfe in einem isolierten Labor Kerberos, SQL-Authentifizierung und, sofern Richtlinien es erlauben, eine vorhandene NTLMv2-Verbindung. Erzwinge NTLM nicht durch Änderung produktiver SPNs. Teste Entra auf einer vorkonfigurierten Plattform separat für Benutzer- und Anwendungsidentitäten. Prüfe erlaubtes SELECT und verweigerte Schreibzugriffe. Dokumentiere Server- und Treiberversionen, Identität, auth_scheme, TLS und Operationsergebnis. Dies sind erwartete Szenarien, keine bereits durchgeführten Messungen.

**Ein Wechsel des Authentifizierungsprotokolls ändert das Prinzip minimaler Rechte nicht. Token, Ticket und Passwort sind keine SELECT-Berechtigungen.**

Folge 10 verbindet diese Beobachtungen in einem ASP.NET-Core-Labor.

## Quellen

- <https://learn.microsoft.com/en-us/windows-server/security/kerberos/ntlm-overview>
- <https://learn.microsoft.com/en-us/windows/win32/secauthn/microsoft-negotiate>
- <https://learn.microsoft.com/en-us/sql/relational-databases/security/authentication-access/azure-ad-authentication-sql-server-overview?view=sql-server-ver16>
- <https://learn.microsoft.com/en-us/sql/connect/ado-net/sql/azure-active-directory-authentication>
- <https://learn.microsoft.com/en-us/sql/sql-server/azure-arc/managed-identity>
- <https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling>
- <https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.accesstokencallback>

[Labormaterialien](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
