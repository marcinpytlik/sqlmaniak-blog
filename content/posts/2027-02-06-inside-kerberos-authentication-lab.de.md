---
title: "Inside Kerberos #10 — Das Authentifizierungslabor"
date: 2027-02-06T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-authentication-lab"
description: "Inside Kerberos #10 — Das Authentifizierungslabor"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "ASP.NET Core", "SQL Server 2022", "SqlClient", "Connection Pooling"]
---

## 1. Laborziel

Nach neun Folgen untersuchen wir, was SQL Server 2022 tatsächlich sieht. Eine ASP.NET-Core-10-Anwendung mit Microsoft.Data.SqlClient bietet drei Profile: sql, service und delegate. Der Code liegt in [AuthenticationLab](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos/AuthenticationLab). Dies ist ein isoliertes Lernlabor, kein Produktionsprodukt.

![Laborarchitektur](/images/inside-kerberos/10-lab-de.svg)

## 2. Drei Profile

| Profil | Öffnungskontext | Erwartetes Login | Erwartetes auth_scheme |
|---|---|---|---|
| sql | SQL-Login | AppSqlLogin10 | SQL |
| service | Prozess A | FIRMA\aplikacja | KERBEROS |
| delegate | Benutzertoken | FIRMA\marcin | KERBEROS |

Der lokale Modus erlaubt nur das sql-Profil über Loopback. Im Domänenmodus erfordern alle Endpunkte Windows-Authentifizierung über Negotiate. Windows und gültige SPNs sind erforderlich, für delegate zusätzlich wirksame Delegierung. Dies sind erwartete, nicht gemessene Ergebnisse. Je nach Konfiguration kann service NTLM verwenden. Protocol Transition, RBCD und Entra sind nicht als Profile implementiert; sie benötigen separate Umgebungen.

## 3. Datenbank vorbereiten

Führe auf einer isolierten Instanz setup/01-CreateLab.sql mit sqlcmd -b aus. Das Skript erstellt KerberosAuthLab10, dbo.Probe und LabReader. Erstelle dedizierte Logins und ordne sie der Rolle zu; niemals sa verwenden. Ein vertrauenswürdiges SQL-Zertifikat mit passendem Namen ist erforderlich. SQL-Authentifizierung benötigt Mixed Mode. Die Konfiguration des Secrets steht im README der Anwendung.

```sql
USE KerberosAuthLab10;
CREATE USER [AppSqlLogin10] FOR LOGIN [AppSqlLogin10];
ALTER ROLE LabReader ADD MEMBER [AppSqlLogin10];
```

Diese Befehle setzen ein zuvor erstelltes dediziertes Login voraus. Die Rolle hat SELECT und explizites DENY INSERT, UPDATE, DELETE für dbo.Probe.

## 4. Anwendung starten

Im Verzeichnis AuthenticationLab nach Konfiguration von ConnectionStrings__Sql gemäß README:

```powershell
dotnet build
dotnet run --no-build --no-launch-profile --urls http://localhost:5080
```

Öffne http://localhost:5080. Wähle sql und starte die Probe. Schalte Pooling um. Die Anwendung akzeptiert weder beliebiges SQL noch Verbindungszeichenfolgen vom Client. Ein Secret in der Prozessumgebung ist im isolierten Labor vertretbar, ersetzt aber keinen produktiven Secrets-Speicher.

## 5. Domänenmodus

Starte auf Windows A den Prozess als FIRMA\aplikacja, setze Lab__DomainMode=true und ConnectionStrings__Windows mit Integrated Security=True. Konfiguriere HTTPS mit vertrauenswürdigem Zertifikat, den HTTP-SPN für den tatsächlichen Akzeptor und SQL-SPN MSSQLSvc/SQLB.firma.pl:1313 auf dem richtigen Dienstkonto. Ordne Anwendungskonto und vorgesehenen Benutzer oder Gruppe LabReader zu. Konfiguriere klassische KCD nur für den Ziel-SPN gemäß Folge 8. Beschränke Laborzugriff auf berechtigte Benutzer. Verwende keinen ungeprüften Reverse Proxy für Negotiate.

Das delegate-Profil führt Öffnen, Abfrage und Dispose innerhalb von WindowsIdentity.RunImpersonatedAsync aus. Ohne geeignetes Token oder wirksame Delegierung kann die Verbindung scheitern. Kontoschutzrichtlinien nicht abschwächen.

## 6. Was beobachten wir?

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin, SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       SESSION_CONTEXT(N'BusinessUser') AS BusinessUser;
```

Die Anwendung liefert außerdem Anfrage-, Prozess- und Ausführungsidentität, Impersonation-Level, SPID, ClientConnectionId, Öffnungszeit, Zeilenanzahl und CanInsert. BusinessUser wird nach jedem logischen Öffnen parametrisiert gesetzt; im anonymen lokalen Modus bleibt es NULL. Es ist kein SQL-Authentifizierungsnachweis. CanInsert ist eine Berechtigungsprüfung, kein tatsächlicher Schreibversuch.

## 7. Verbindungspooling

Jede Probe öffnet und schließt drei logische Verbindungen. Wiederhole mit pooling=true und false. Vergleiche SPID und ClientConnectionId; Wiederverwendung ist nicht garantiert, und SPID allein kann erneut vergeben werden. Öffnungszeiten sind Beobachtungen, kein Benchmark. SqlClient trennt Pools unter anderem nach Verbindungszeichenfolge und Windows-Identität. Verschiedene Benutzer im delegate-Modus können separate Pools haben.

## 8. Smoke-Test und Fazit

```powershell
./Invoke-SmokeTest.ps1 -ExpectedLogin AppSqlLogin10 -ExpectedAuth SQL
./Invoke-SmokeTest.ps1 -BaseUri https://aplikacja.firma.pl -Mode service -ExpectedLogin 'FIRMA\aplikacja' -ExpectedAuth KERBEROS -UseDefaultCredentials
./Invoke-SmokeTest.ps1 -BaseUri https://aplikacja.firma.pl -Mode delegate -ExpectedLogin 'FIRMA\marcin' -ExpectedAuth KERBEROS -UseDefaultCredentials
```

Das Skript prüft drei Stichproben mit und ohne Pooling, Login, auth_scheme, Zeilenanzahl, fehlende INSERT-Berechtigung und BusinessUser-Konsistenz. Der DMV-Bericht setup/02-Inspect.sql benötigt Diagnoseberechtigungen. Erfasse tatsächliche Ergebnisse einschließlich Fehlern. Stoppe die Anwendung, entferne das Umgebungssecret und entferne nur eigene Laborobjekte nach Eigentumsprüfung. Es gibt kein automatisches DROP.

Kompilierung und reale Tests stehen noch aus. Erwartete Ergebnisse werden nicht als Messwerte dargestellt.

**Authentifizierung beantwortet „Wer bist du?“. Autorisierung beantwortet „Was darfst du tun?“. Diagnose zeigt, was tatsächlich passiert ist.**
