---
title: "Inside Kerberos #7 — Drei Identitäten, eine Anwendung: Wen authentifiziert SQL Server wirklich?"
date: 2027-01-16T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-application-identity"
description: "Inside Kerberos #7 — Drei Identitäten, eine Anwendung: Wen authentifiziert SQL Server wirklich?"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "SQL Server 2022", "Authentication", "Connection Pooling"]
---

## 1. Drei Schichten, drei mögliche Identitäten

Der Benutzer FIRMA\marcin meldet sich an einer Arbeitsstation an und öffnet https://aplikacja.firma.pl. Die Anwendung auf Server A läuft unter FIRMA\aplikacja. SQL Server 2022 auf SQLB.firma.pl lauscht auf TCP 1313. Das Beispiel setzt Windows in einer Domäne, ASP.NET Core, Microsoft.Data.SqlClient, funktionierendes DNS, vertrauenswürdiges TLS und Kerberos bei der ersten Verbindung voraus. Es ist ein isoliertes Labor, keine Produktionskonfiguration.

![Drei Identitätsmodelle](/images/inside-kerberos/07-application-identity-de.svg)

Die Authentifizierung des Anwendungsbenutzers, die Prozessidentität und die Identität der SQL-Verbindung sind verschieden. Windows-Authentifizierung identifiziert den Benutzer gegenüber der Anwendung, ändert aber nicht automatisch den Ausführungskontext. Das Dienstkonto kann ein eigenes Ticket Granting Ticket (TGT) besitzen; der Benutzer hat ein separates TGT in seiner Anmeldesitzung.

## 2. Erste Verbindung: Client zur Anwendung

Der Client fordert beim Key Distribution Center (KDC) ein Ticket für den Service Principal Name (SPN) HTTP/aplikacja.firma.pl an, sofern kein geeignetes Ticket im Cache liegt. Das KDC stellt ein Ticket für das passende Dienstkonto aus; der Client präsentiert es über Negotiate. Windows prüft das Ticket, und die Anwendung erhält die Benutzeridentität. Bei Internet Information Services (IIS) hängt das Konto, das das Ticket akzeptiert, von kernel-mode authentication und useAppPoolCredentials ab. Weise den SPN nicht ohne Prüfung dieser Konfiguration dem Prozesskonto zu.

In ASP.NET Core beschreibt HttpContext.User.Identity.Name die Identität der Anfrage; WindowsIdentity.GetCurrent().Name beschreibt die aktuelle Windows-Ausführungsidentität. Beide können unterschiedlich sein.

## 3. Szenario A — Anwendungskonto

```text
Server=tcp:SQLB.firma.pl,1313;Database=KerberosLab;
Integrated Security=True;Encrypt=True;TrustServerCertificate=False;
```

Trusted_Connection=True ist in SqlClient ein Synonym für Integrated Security=True. Beim Aufbau einer neuen physischen Verbindung verwendet der Treiber den aktuellen Windows-Sicherheitskontext. Ohne Impersonation ist dies das Anwendungskonto. Fehlt ein passendes Ticket im Cache, fordert das Anwendungskonto mit seinem eigenen TGT ein Ticket für MSSQLSvc/SQLB.firma.pl:1313 an. SQL Server akzeptiert das Ticket und prüft die Rechte des Anwendungskontos. Kerberos Constrained Delegation (KCD) ist nicht erforderlich, wenn die Benutzeridentität nicht weitergegeben wird.

```sql
-- Nur im dedizierten Labor; minimale Datenbankrechte erteilen.
CREATE LOGIN [FIRMA\aplikacja] FROM WINDOWS;
```

Der Endbenutzer benötigt kein SQL-Login. Die Anwendung setzt die fachliche Autorisierung durch. Erwartetes ORIGINAL_LOGIN(): FIRMA\aplikacja; auth_scheme: KERBEROS (oder NTLM, sofern Aushandlung und Richtlinie es erlauben).

## 4. Szenario B — Impersonation und KCD

Die Anwendung öffnet die Verbindung im Benutzerkontext, etwa über WindowsIdentity.RunImpersonatedAsync in ASP.NET Core auf Windows. Dazu braucht sie ein geeignetes Windows-Token, nicht nur einen Benutzernamen oder ClaimsPrincipal. Token und Delegierungsrichtlinie müssen den Zugriff auf den entfernten Dienst erlauben. Bei klassischer KCD mit Kerberos auf der ersten Verbindung erhält der Dienst über S4U2Proxy mithilfe seines eigenen TGT und eines Evidence Tickets ein neues Ticket für SQL im Namen des Benutzers. SQL prüft die Rechte des Benutzers oder seiner Gruppen.

```csharp
// Innerhalb einer authentifizierten Anfrage; cs enthält Integrated Security=True.
if (HttpContext.User.Identity is not WindowsIdentity identity ||
    !identity.IsAuthenticated)
    throw new InvalidOperationException("Windows identity required.");

await WindowsIdentity.RunImpersonatedAsync(identity.AccessToken, async () =>
{
    await using var connection = new SqlConnection(cs);
    await connection.OpenAsync();
    // Operation ausführen und Verbindung im selben Kontext freigeben.
});
```

Dies ist ein illustrativer Codeausschnitt, keine vollständige Anwendung. Konfiguriere klassische KCD beim tatsächlichen Dienstprinzipal, der das erste Ticket akzeptiert (zum Beispiel FIRMA\aplikacja), mit dem Ziel-SPN MSSQLSvc/SQLB.firma.pl:1313. Aktiviere keine uneingeschränkte Delegierung. KCD allein aktiviert keine Impersonation. Fehlende Delegierung kann ANONYMOUS LOGON oder einen anderen Fehler verursachen; sie ist nicht die einzige mögliche Ursache. Erwartetes ORIGINAL_LOGIN(): FIRMA\marcin; auth_scheme: KERBEROS.

## 5. Szenario C — SQL-Server-Authentifizierung

```text
Server=tcp:SQLB.firma.pl,1313;Database=KerberosLab;
Integrated Security=False;User ID=AppSqlLogin;Password=<secret>;
Encrypt=True;TrustServerCertificate=False;
```

Die erste Verbindung zur Anwendung kann weiterhin Kerberos verwenden. Die zweite verwendet SQL-Login und Passwort, kein TGT. Bei TDS 7.x (Tabular Data Stream) mit TLS ist die typische Reihenfolge TCP, PreLogin, TLS-Aushandlung, LOGIN7 und Anmeldeantwort. SQL Server prüft das Passwort anhand des gespeicherten Hashs sowie Kontostatus und Rechte. Bei SQL Server 2022 benötigt ein gewöhnliches Instanz-Login den gemischten Modus (Mixed Mode). Nicht mit einem enthaltenen Datenbankbenutzer (contained database user) verwechseln.

Bleibt Integrated Security=True in der Verbindungszeichenfolge, ignoriert SqlClient User ID und Password für die klassische SQL-Anmeldung. Speichere das Passwort niemals im Quellcode oder Repository, sondern beziehe es aus einem kontrollierten Secrets-Speicher. Erwartetes ORIGINAL_LOGIN(): AppSqlLogin; auth_scheme: SQL. SPN und KCD sind für diese SQL-Verbindung nicht erforderlich.

## 6. Weitere Windows-Identitäten

Eine Desktop-Anwendung, die der Benutzer startet und die direkt auf SQL zugreift, hat nur eine Netzwerkverbindung zu SQL; Delegierung ist nicht erforderlich. Läuft der Prozess auf A unter einem group Managed Service Account (gMSA), verwaltet Active Directory das Passwort; SQL sieht beispielsweise FIRMA\gMSA_App$. Network Service, Local System oder ein virtuelles Dienstkonto auf dem Domänencomputer SERVERA verwenden beim Netzwerkzugriff im eigenen Kontext normalerweise das Computerkonto FIRMA\SERVERA$. Local Service präsentiert anonyme Netzwerkanmeldedaten; nicht mit Network Service verwechseln. Dedizierte gMSAs reduzieren die gemeinsame Nutzung von Identitäten durch Dienste. Bei lokalen SQL-Verbindungen können diese Konten andere Identitäten zeigen.

## 7. Verbindungspooling und Audit

SqlClient gruppiert Verbindungen unter anderem nach der exakten Verbindungszeichenfolge und bei integrierter Authentifizierung nach der Windows-Identität. Ein gemeinsames Anwendungskonto oder SQL-Login ermöglicht gemeinsame Pools für Anfragen innerhalb des Prozesses, wenn die Parameter übereinstimmen. Impersonation kann getrennte Pools pro Benutzer erzeugen. Open bedeutet nicht zwingend eine neue physische Verbindung oder ein neues Ticket. Close/Dispose gibt die Verbindung normalerweise an den Pool zurück.

Die Anwendung kann die geprüfte fachliche Identität über SESSION_CONTEXT (SQL Server 2016+) übergeben. Setze sie mit einem parametrisierten Befehl nach jedem logischen Öffnen und vor fachlichen Operationen. Verwende keinen beliebigen HTTP-Header als Identität.

```csharp
await using var cmd = connection.CreateCommand();
cmd.CommandText = "EXEC sys.sp_set_session_context @key=N'BusinessUser', @value=@user;";
cmd.Parameters.Add("@user", SqlDbType.NVarChar, 256).Value = authenticatedUserName;
await cmd.ExecuteNonQueryAsync();
```

SESSION_CONTEXT enthält von der Anwendung bereitgestellte Informationen, keinen Kerberos-Nachweis. Ein Prinzipal mit Zugriff auf die Sitzung kann grundsätzlich deren Kontext setzen; das ersetzt weder Autorisierung noch unabhängiges Audit. Protokolliere keine Passwörter, Token oder Tickets. Bei read_only sind MARS-Beschränkungen und der Verbindungslebenszyklus zu beachten; das Beispiel setzt diese Option bewusst nicht.

## 8. Was sieht der DBA?

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin, SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort,
       SESSION_CONTEXT(N'BusinessUser') AS BusinessUser;
```

```sql
SELECT s.session_id,s.original_login_name,s.login_name,s.host_name,
       s.program_name,c.auth_scheme,c.client_net_address,c.local_tcp_port
FROM sys.dm_exec_sessions AS s
JOIN sys.dm_exec_connections AS c ON c.session_id=s.session_id
WHERE s.is_user_process=1;
```

Der zweite Bericht benötigt passende Diagnoseberechtigungen (beispielsweise VIEW SERVER PERFORMANCE STATE in SQL Server 2022). HOST_NAME und APP_NAME sind Clientangaben, kein Identitätsnachweis. ORIGINAL_LOGIN zeigt das ursprüngliche Login der physischen Verbindung; SUSER_SNAME kann sich durch EXECUTE AS ändern.

| Modell | Erwartetes SQL-Login | auth_scheme | Benutzerdelegierung |
|---|---|---|---|
| Anwendungskonto | FIRMA\aplikacja | KERBEROS | Nein |
| Impersonation + KCD | FIRMA\marcin | KERBEROS | Ja |
| SQL-Authentifizierung | AppSqlLogin | SQL | Nein |
| Desktop direkt | FIRMA\marcin | KERBEROS | Nein |
| gMSA | FIRMA\gMSA_App$ | KERBEROS | Nein |
| Network Service/System | FIRMA\SERVERA$ | KERBEROS oder NTLM | Nein |

Kerberos in einer dynamischen Verwaltungssicht (DMV) beweist keine Delegierung. Vergleiche ursprüngliches Login und Anwendungskontext sowie bei Bedarf KDC-Ereignis 4769. Die Tabelle zeigt erwartete, nicht gemessene Ergebnisse.

## 9. Labor und Fazit

Bereite in einer isolierten Domäne einen gewöhnlichen Benutzer, ein separates Anwendungskonto, HTTP- und SQL-SPNs, ein vertrauenswürdiges Zertifikat, die Datenbank KerberosLab und minimale Berechtigungen vor. Teste die drei Hauptvarianten mit neuen physischen Verbindungen (z. B. Pooling=False ausschließlich im Test), danach mit Pooling. Die SQL-Variante benötigt ein dediziertes Login und ein sicher verwaltetes Geheimnis. Teste fehlende KCD nur im dedizierten Labor; dokumentiere die tatsächliche Fehlermeldung. Prüfe, dass Schreibzugriffe verweigert werden, wenn die Anwendung nur lesen soll. Ändere keine bestehenden Produktionskonten oder Richtlinien.

Bevorzuge gMSA und minimale Rechte, wenn die Anwendung die fachliche Autorisierung durchsetzt. Verwende Delegierung nur, wenn SQL tatsächlich die Benutzeridentität benötigt. SQL-Authentifizierung ist ein separates Modell und erfordert Geheimnisverwaltung.

**Wer du in der Anwendung bist, muss nicht mit deiner Identität in SQL Server übereinstimmen.**

Weiter: Impersonation, Protocol Transition und Resource-Based Constrained Delegation (RBCD) in Folge 8.

## Quellen

- [ASP.NET Core Windows Authentication](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/windowsauth)
- [SqlClient connection string syntax](https://learn.microsoft.com/en-us/sql/connect/ado-net/connection-string-syntax)
- [SQL Server connection pooling](https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling)
- [SESSION_CONTEXT](https://learn.microsoft.com/en-us/sql/t-sql/functions/session-context-transact-sql)
- [MS-SFU](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/)

[Labormaterialien und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
